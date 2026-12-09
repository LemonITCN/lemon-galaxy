import Foundation
import Combine

/// 一条与被控设备的端到端会话。同一台设备的终端、文件、桌面共用它。
@MainActor
public final class PeerConnection: ObservableObject {
    public let deviceId: String
    public let session: PeerSession
    @Published public private(set) var path: PathInfo
    @Published public private(set) var info: PeerInfo
    @Published public private(set) var closedReason: String?
    private let adapter = PeerListenerAdapter()

    public init(deviceId: String, session: PeerSession) {
        self.deviceId = deviceId
        self.session = session
        self.path = session.path()
        self.info = session.info()
        adapter.onPath = { [weak self] p in onMain { self?.path = p } }
        adapter.onClose = { [weak self] r in onMain { self?.closedReason = r } }
        session.setListener(listener: adapter)
    }

    public var isAlive: Bool { closedReason == nil && !session.isClosed() }

    /// 路径是中转时经哪台中转节点（节点名称）；空 = 经主服务器中转（非中转路径也是空）。用时现取，跟着路径切换走
    public var relayNode: String? { session.relayNode() }
}

/// 设置页「两步验证」一节读到的验证器列表：读取中 / 读到了 / 读失败（显示错误与重试，不整页报错）。
public enum TotpListState: Equatable {
    case loading
    case loaded([TotpAuthenticator])
    case failed(String)

    public var authenticators: [TotpAuthenticator]? {
        if case .loaded(let a) = self { return a }
        return nil
    }
}

/// 账号、设备列表、加密库与连接池。界面只通过它和内核打交道（传输有自己的模型）。
@MainActor
public final class GalaxyAccount: ObservableObject {
    public enum Phase: Equatable { case login, main }

    public let core: CoreProvider.Context
    public var client: GalaxyClient { core.client }
    public var isMock: Bool { core.isMock }

    @Published public private(set) var phase: Phase = .login
    @Published public private(set) var clientState: ClientState = .loggedOut
    @Published public private(set) var user: UserInfo?
    @Published public private(set) var server: ServerInfo?
    @Published public private(set) var devices: [DeviceInfo] = []
    @Published public private(set) var vault: [VaultEntry] = []
    @Published public private(set) var refreshing = false
    /// 两步验证的验证器（一台手机一个；与安卓 AccountController.totpList 一致）
    @Published public private(set) var totpList: TotpListState = .loading
    /// 进行中的 RDP 端口转发
    @Published public internal(set) var rdpForwards: [RdpForward] = []
    /// 远程升级被控端的进度（设备 id → 状态；Logic/DeviceUpgrade.swift），离开详情再回来还能看到
    @Published public private(set) var upgrades: [String: DeviceUpgrade] = [:]
    /// 升级进行中对方报的进度（「正在下载 3.2 / 8.0 MB（40%，85 KB/s）」），按设备；对方断开或结束后清掉
    @Published public private(set) var upgradeDetail: [String: String] = [:]
    /// 本机跟踪的「已升级」显示多久（秒）后清掉，与内核对服务器报的已完成状态的时限一致；测试里改短
    var upgradeDoneShownSecs = DeviceUpgrade.doneShownSecs
    /// 每台设备发起升级的轮次：到时清「已升级」前核对，期间又发起了新一轮就不动
    private var upgradeRounds: [String: Int] = [:]

    /// 服务器吊销了本机会话（回登录页，界面提示一下）
    public var onSessionRevoked: (() -> Void)?
    /// 登录完成（含启动时恢复）
    public var onLoggedIn: (() -> Void)?
    /// 登出或被吊销：界面关掉所有会话
    public var onLoggedOut: (() -> Void)?
    /// 远程升级结束（设备 id、结束状态）：界面弹提示
    public var onUpgradeFinished: ((String, DeviceUpgrade) -> Void)?

    private var peers: [String: PeerConnection] = [:]
    private var sshSessions: [String: SshConnection] = [:]
    /// SSH 认证要问用户时（密码、主机密钥），界面在这里弹窗；没设置就按取消处理
    public var secretPresenter: (@MainActor (SecretRequest) -> Void)?
    private var assistNames: [String: String] = [:]
    private let listener: ClientListenerAdapter

    public init(config: CoreConfig, store: SecureStore, forceMock: Bool = false, mockOptions: MockOptions = MockOptions()) {
        let adapter = ClientListenerAdapter()
        listener = adapter
        core = CoreProvider.make(config: config, store: store, listener: adapter, forceMock: forceMock, mockOptions: mockOptions)
        adapter.onStateChange = { [weak self] s in onMain { self?.handleState(s) } }
        adapter.onDevices = { [weak self] in onMain { self?.reloadDevices() } }
        adapter.onVault = { [weak self] in onMain { self?.reloadVault() } }
        adapter.onRevoked = { [weak self] in onMain { self?.handleRevoked() } }
    }

    /// 启动时恢复登录（离线也能显示缓存的设备与加密库）
    @discardableResult
    public func restore() -> Bool {
        guard client.restore() else { return false }
        didLogin()
        return true
    }

    public var hosts: HostsData { HostsData(devices: devices, vault: vault) }

    // MARK: 登录

    public func login(server: String, username: String, password: String, totp: String?) async throws -> LoginResult {
        let r = try await client.login(server: server, username: username, password: password, totp: totp)
        if r == .success { didLogin() }
        return r
    }

    public func completeFirstLogin(newPassword: String) async throws {
        try await client.completeFirstLogin(newPassword: newPassword)
        didLogin()
    }

    public func changePassword(old: String, new: String, totp: String?) async throws {
        try await client.changePassword(oldPassword: old, newPassword: new, totp: totp)
    }

    // MARK: 扫码登录（这台手机确认别的设备登录）

    /// 扫到登录二维码后：看是哪台设备要登录（对方同时显示「已扫码」）
    public func qrScan(_ text: String) async throws -> QrScanInfo { try await client.qrScan(text: text) }
    /// 确认登录（对象是最近一次 qrScan 的那台设备；不论成败这次扫码都用掉了，再试要重新扫）
    public func qrApprove() async throws { try await client.qrApprove() }
    /// 拒绝登录
    public func qrReject() async throws { try await client.qrReject() }

    public func totpSetup() async throws -> TotpSetup { try await client.totpSetup() }

    public func totpVerify(_ code: String) async throws {
        try await client.totpVerify(code: code)
        user = client.currentUser()
    }

    /// 关闭两步验证（删掉全部验证器），code 是任一个验证器的验证码
    public func totpDisable(_ code: String) async throws {
        try await client.totpDisable(code: code)
        user = client.currentUser()
        totpList = .loaded([])
    }

    /// 打开设置页（或回到这一页）时刷新验证器列表；已有数据时刷新期间保留旧列表，读失败也不覆盖已读到的列表
    public func refreshTotp() async {
        if totpList.authenticators == nil { totpList = .loading }
        await loadTotp()
    }

    private func loadTotp() async {
        do {
            let list = try await client.totpList()
            totpList = .loaded(list)
            user = client.currentUser()
        } catch {
            if totpList.authenticators == nil { totpList = .failed(describeError(error)) }
        }
    }

    /// 添加一个验证器（第一次开启时 currentCode 为空）。错误：Auth(totp_invalid) 新验证码不对，Auth(totp_current_invalid) 已有验证码不对
    public func totpAdd(code: String, name: String?, currentCode: String?) async throws {
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        try await client.totpAdd(code: code, name: (n?.isEmpty ?? true) ? nil : n, currentCode: (currentCode?.isEmpty ?? true) ? nil : currentCode)
        user = client.currentUser()
        await loadTotp()
    }

    /// 删除一个验证器（删掉最后一个就关闭了两步验证；管理员要求开启时报 totp_last）
    public func totpRemove(id: Int64, code: String) async throws {
        try await client.totpRemove(id: id, code: code)
        user = client.currentUser()
        await loadTotp()
    }

    public func logout() async {
        closeAllPeers()
        onLoggedOut?()
        do { try await client.logout() } catch {}
        resetState()
    }

    private func resetState() {
        phase = .login
        user = nil
        server = nil
        devices = []
        vault = []
        upgrades = [:]
        upgradeDetail = [:]
        upgradeRounds = [:]
        totpList = .loading
        clientState = client.state()
    }

    private func didLogin() {
        user = client.currentUser()
        server = client.server()
        clientState = client.state()
        reloadDevices()
        reloadVault()
        phase = .main
        onLoggedIn?()
        Task { try? await client.refreshDevices() }
    }

    private func handleState(_ s: ClientState) {
        clientState = s
        if s == .loggedOut, phase == .main {
            closeAllPeers()
            onLoggedOut?()
            resetState()
        }
        if s == .online, phase == .main {
            user = client.currentUser()
            server = client.server()
        }
    }

    private func handleRevoked() {
        closeAllPeers()
        onLoggedOut?()
        resetState()
        onSessionRevoked?()
    }

    // MARK: 设备

    public func reloadDevices() { devices = client.devices() }
    public func reloadVault() { vault = client.vault() }

    public func refreshDevices() async throws {
        refreshing = true
        defer { refreshing = false }
        try await client.refreshDevices()
        reloadDevices()
    }

    /// 设备列表页打开期间让内核做局域网发现
    public func setLanDiscovery(_ active: Bool) {
        guard phase == .main else { return }
        client.setLanDiscovery(active: active)
    }

    public func removeDevice(_ id: String) async throws {
        try await client.removeDevice(deviceId: id)
        if let m = hosts.metaFor(id) { try? await client.vaultDelete(id: m.id) }
        reloadDevices()
        reloadVault()
    }

    /// 能不能远程开机：服务器认为离线、局域网里也没发现，且内核说能唤醒（能被控、上报过网卡地址）
    public func canWake(_ id: String) -> Bool {
        guard let d = device(id), !d.online, !d.lanSeen, !d.isSelf else { return false }
        return client.canWake(deviceId: id)
    }

    /// 远程开机：返回代发设备名（空字符串表示本机）
    public func wake(_ id: String) async throws -> [String] {
        try await client.wakeDevice(deviceId: id)
    }

    // MARK: 远程升级被控端

    /// 设备列表上标「可升级」：能被控，且服务器上有比它新的版本
    public func hasUpgrade(_ d: DeviceInfo) -> Bool { DeviceUpgrade.supported(d) && !d.updateVersion.isEmpty }

    /// 详情里能不能点「升级被控端」：能被控、在线、没有正在进行的升级（不管谁发起的：本机跟踪的或服务器报的）
    public func canStartUpgrade(_ d: DeviceInfo) -> Bool {
        DeviceUpgrade.supported(d) && d.online && upgrades[d.id]?.inProgress != true && shownUpgrade(d)?.inProgress != true
    }

    /// 给界面看的升级状态：被控端经服务器报的优先，没有时用本机发起后自己跟踪的（Logic/DeviceUpgrade.swift 的 shown）
    public func shownUpgrade(_ d: DeviceInfo) -> DeviceUpgrade? { DeviceUpgrade.shown(d, local: upgrades[d.id]) }

    /// 升级进度那一行的补充文字（下载多少、速度、剩余时间）
    public func shownUpgradeDetail(_ d: DeviceInfo) -> UpgradeDetail? {
        DeviceUpgrade.detail(d, shown: shownUpgrade(d), local: upgradeDetail[d.id])
    }

    /// 让对方升级到服务器上的最新版本（不再确认）：立即返回，进度经 upgrades；
    /// 内核连上对方发请求，再等它以新版本重新上线（最多 10 分钟）。结束后刷新设备列表并调 onUpgradeFinished
    public func upgradeDevice(_ id: String) {
        guard let d = device(id), canStartUpgrade(d) else { return }
        upgrades[id] = .requesting(d.updateVersion)
        upgradeDetail[id] = nil
        upgradeRounds[id, default: 0] += 1
        let l = UpgradeListenerAdapter()
        l.started = { [weak self] v in onMain { self?.upgrades[id] = .installing(v) } }
        l.progress = { [weak self] t in
            onMain {
                guard let self, case .installing = self.upgrades[id] else { return }
                self.upgradeDetail[id] = t
            }
        }
        l.offline = { [weak self] in onMain { self?.upgradeWentOffline(id) } }
        l.finished = { [weak self] v, e in onMain { self?.upgradeFinished(id, version: v, error: e) } }
        client.upgradeDevice(deviceId: id, listener: l)
    }

    private func upgradeWentOffline(_ id: String) {
        upgrades[id] = .restarting(upgrades[id]?.targetVersion ?? device(id)?.updateVersion ?? "")
        upgradeDetail[id] = nil
    }

    private func upgradeFinished(_ id: String, version: String?, error: String?) {
        let prev = upgrades[id]
        upgradeDetail[id] = nil
        let result: DeviceUpgrade
        if let error, !error.isEmpty {
            result = .failed(error)
        } else if prev?.started == true {
            result = .done(version ?? prev?.targetVersion ?? "")
        } else {
            result = .upToDate(version ?? "")
        }
        upgrades[id] = result
        if case .done = result { expireUpgradeDone(id) }
        reloadDevices()
        onUpgradeFinished?(id, result)
        // 内核等对方上线时已刷新过；再要一次，列表里的「可升级」跟着服务器更新（结果经 on_devices_changed 回来）
        let c = client
        Task { try? await c.refreshDevices() }
    }

    /// 本机跟踪的「已升级」只显示 upgradeDoneShownSecs：到时清掉（@Published 变化，列表与详情跟着刷新），
    /// 不然服务器状态为空时会一直退回显示本机的完成。失败、本来就最新不限时
    private func expireUpgradeDone(_ id: String) {
        let round = upgradeRounds[id]
        let secs = upgradeDoneShownSecs
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, secs) * 1_000_000_000))
            guard let self, self.upgradeRounds[id] == round, case .done? = self.upgrades[id] else { return }
            self.upgrades[id] = nil
        }
    }

    public func device(_ id: String) -> DeviceInfo? { devices.first { $0.id == id } }
    public func entry(_ id: String) -> VaultEntry? { vault.first { $0.id == id } }

    public func deviceName(_ id: String) -> String {
        if let n = assistNames[id] { return n }
        return hosts.deviceName(id)
    }

    // MARK: 加密库

    @discardableResult
    public func save(_ entry: VaultEntry) async throws -> VaultEntry {
        // 先改本地，界面立即响应；内核保存后以返回值为准
        if !entry.id.isEmpty, let i = vault.firstIndex(where: { $0.id == entry.id }) { vault[i] = entry }
        do {
            let saved = try await client.vaultSave(entry: entry)
            if let i = vault.firstIndex(where: { $0.id == saved.id }) { vault[i] = saved } else { vault.append(saved) }
            return saved
        } catch {
            reloadVault()
            throw error
        }
    }

    public func saveData(id: String?, folderId: String?, data: VaultData) async throws {
        if let id, var e = entry(id) {
            e.data = data
            e.folderId = folderId
            try await save(e)
        } else {
            let sort = (vault.map(\.sort).max() ?? 0) + 1
            try await save(VaultEntry(id: "", folderId: folderId, sort: sort, data: data, updatedAt: Clock.nowMs))
        }
    }

    public func delete(_ id: String) async throws {
        try await client.vaultDelete(id: id)
        reloadVault()
    }

    /// 设备的别名、标签、备注、收藏、所在文件夹存在 DeviceMeta 里；还没有就新建一条
    public func updateDeviceMeta(_ deviceId: String, folder: String?? = nil,
                                 _ change: (inout String?, inout [String], inout String, inout Bool) -> Void = { _, _, _, _ in }) async throws {
        var e = hosts.metaFor(deviceId) ?? VaultEntry(id: "", folderId: nil, sort: 0,
                                                       data: .deviceMeta(deviceId: deviceId, alias: nil, tags: [], note: "", favorite: false), updatedAt: 0)
        guard case .deviceMeta(_, var alias, var tags, var note, var fav) = e.data else { return }
        change(&alias, &tags, &note, &fav)
        if let folder { e.folderId = folder }
        e.data = .deviceMeta(deviceId: deviceId, alias: alias, tags: tags, note: note, favorite: fav)
        try await save(e)
    }

    public func toggleFavorite(_ item: HostItem) async throws {
        switch item {
        case .device(let d, _):
            try await updateDeviceMeta(d.id) { _, _, _, fav in fav.toggle() }
        case .ssh(var e):
            if case .sshHost(let a, let b, let c, let d, let f, let g, let h, let i, let j, let fav, let k) = e.data {
                e.data = .sshHost(label: a, host: b, port: c, username: d, auth: f, jumpDeviceId: g, jumpHostId: h, tags: i, note: j, favorite: !fav, terminalTheme: TerminalThemeId.migrate(k))
                try await save(e)
            }
        case .rdp(var e):
            if case .rdpHost(let a, let b, let c, let d, let f, let g, let h, let i, let j, let fav) = e.data {
                e.data = .rdpHost(label: a, host: b, port: c, username: d, password: f, domain: g, jumpDeviceId: h, tags: i, note: j, favorite: !fav)
                try await save(e)
            }
        }
    }

    public func move(_ item: HostItem, to folderId: String?) async throws {
        switch item {
        case .device(let d, _): try await updateDeviceMeta(d.id, folder: .some(folderId))
        case .ssh(var e), .rdp(var e):
            e.folderId = folderId
            try await save(e)
        }
    }

    public func moveFolder(_ folder: VaultEntry, to parent: String?) async throws {
        guard parent == nil || !HostTree.descendants(hosts, of: folder.id).contains(parent!) else { return }
        var f = folder
        f.folderId = parent
        try await save(f)
    }

    public func setFolderExpanded(_ folder: VaultEntry, _ expanded: Bool) {
        guard case .folder(let name, let color, _) = folder.data else { return }
        var f = folder
        f.data = .folder(name: name, color: color, expanded: expanded)
        if let i = vault.firstIndex(where: { $0.id == f.id }) { vault[i] = f }
        Task { try? await save(f) }
    }

    // MARK: 连接池

    public func peer(_ deviceId: String) async throws -> PeerConnection {
        if let p = peers[deviceId], p.isAlive { return p }
        let session = try await client.connect(deviceId: deviceId)
        let p = PeerConnection(deviceId: deviceId, session: session)
        peers[deviceId] = p
        return p
    }

    /// 已经连着的会话（不新建）
    public func existingPeer(_ deviceId: String) -> PeerConnection? {
        guard let p = peers[deviceId], p.isAlive else { return nil }
        return p
    }

    /// 临时协助：输入设备码与验证码，等被控端本人点允许
    public func connectAssist(deviceCode: String, verificationCode: String) async throws -> String {
        let s = try await client.connectAssist(deviceCode: deviceCode, verificationCode: verificationCode)
        return registerAssistPeer(s)
    }

    /// 临时协助连上的设备不在本账号设备列表里：用合成 id 放进连接池，会话照常按 id 取
    public func registerAssistPeer(_ s: PeerSession) -> String {
        let info = s.info()
        let id = "assist:" + info.deviceId
        peers[id] = PeerConnection(deviceId: id, session: s)
        assistNames[id] = info.hostname
        return id
    }

    public func isAssist(_ id: String) -> Bool { id.hasPrefix("assist:") }

    public func assistPlatform(_ id: String) -> Platform? { peers[id]?.info.platform }

    /// 没有界面在用了就断开（inUse 由界面判断：还有没有终端、桌面、文件页用这台设备）
    public func release(_ deviceId: String) {
        guard let p = peers[deviceId] else { return }
        p.session.disconnect()
        peers[deviceId] = nil
    }

    public func closeAllPeers() {
        closeAllRdp()
        for p in peers.values { p.session.disconnect() }
        peers.removeAll()
        for s in sshSessions.values { s.session.disconnect() }
        sshSessions.removeAll()
    }

    // MARK: SSH 直连

    /// 连接加密库里的 SSH 主机（可经由设备或另一台 SSH 主机跳转）。认证与主机密钥确认经 secretPresenter 问用户
    public func ssh(_ hostId: String) async throws -> SshConnection {
        if let s = sshSessions[hostId], s.isAlive { return s }
        let bridge = SecretPromptBridge(title: hosts.sshLabel(hostId)) { [weak self] req in
            if let present = self?.secretPresenter { present(req) } else { req.cancel() }
        }
        let session = try await client.connectSsh(hostId: hostId, prompt: bridge)
        let c = SshConnection(hostId: hostId, session: session)
        sshSessions[hostId] = c
        return c
    }

    public func existingSsh(_ hostId: String) -> SshConnection? {
        guard let s = sshSessions[hostId], s.isAlive else { return nil }
        return s
    }

    public func releaseSsh(_ hostId: String) {
        sshSessions.removeValue(forKey: hostId)?.session.disconnect()
    }

    public func release(_ t: RemoteTarget) {
        switch t {
        case .device(let d): release(d)
        case .ssh(let h): releaseSsh(h)
        }
    }
}
