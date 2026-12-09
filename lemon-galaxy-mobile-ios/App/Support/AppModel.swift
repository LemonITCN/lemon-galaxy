import Foundation
import SwiftUI
import UIKit
import GalaxyKit

enum MainTab: String, CaseIterable, Identifiable {
    case hosts, settings
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .hosts: return "server.rack"
        case .settings: return "gearshape"
        }
    }
    var titleKey: String { "nav." + rawValue }
}

/// 压栈打开的整页（与安卓 Route 对应）：凭据 / 片段 / 已知主机、文件浏览、传输、条目编辑器。
/// 压在哪一摞由 AppModel.push 按当前所在决定：会话里（终端 / 远程桌面）压在会话上面，返回回到会话；
/// iPad 不在会话里时进右栏；iPhone 压进主机页。
enum AppRoute: Hashable {
    case credentials, snippets, knownHosts
    case files(RemoteTarget)
    case transfers
    case editor(EditorTarget)

    var filesTarget: RemoteTarget? {
        if case .files(let t) = self { return t }
        return nil
    }

    var isVault: Bool {
        switch self {
        case .credentials, .snippets, .knownHosts: return true
        default: return false
        }
    }
}

typealias HostsRoute = AppRoute

/// 应用的根状态：账号（内核）、传输、打开中的会话、导航与提示。
@MainActor
final class AppModel: ObservableObject {
    let settings: AppSettings
    let account: GalaxyAccount
    let transfers: TransferCenter
    let sessions: SessionStore

    @Published var tab: MainTab = .hosts
    /// 会话（终端 / 远程桌面）是否显示：iPhone 是全屏层（收起后会话照常运行），iPad 是右栏。
    /// 每次重新显示时清掉上次压在会话上面的页面
    @Published var sessionsShown = false {
        didSet { if sessionsShown && !oldValue { sessionPath = [] } }
    }
    @Published var toast: Toast?
    /// SSH 认证要用户回答的问题（排队，一次弹一个）
    @Published private(set) var secretQueue: [SecretRequest] = []
    /// iPhone 主机页的导航栈（iPad 的主机页只有列表，点开的进右栏 detailPath）
    @Published var hostsPath: [AppRoute] = [] {
        didSet { releaseClosedFiles(oldValue) }
    }
    /// iPad 三栏：右栏（不在会话里时）压的页面；空时显示「选择左侧的一项」
    @Published var detailPath: [AppRoute] = [] {
        didSet { releaseClosedFiles(oldValue) }
    }
    /// 压在会话上面的页面（从终端 / 远程桌面进文件等）：返回回到会话
    @Published var sessionPath: [AppRoute] = [] {
        didSet { releaseClosedFiles(oldValue) }
    }
    /// 当前是不是 iPad 三栏布局（MainView 按尺寸类别设置）：切换时把主机页压着的页面在 iPhone 栈与右栏之间搬过去
    var splitLayout = false {
        didSet {
            guard splitLayout != oldValue else { return }
            if splitLayout {
                if !hostsPath.isEmpty { detailPath = hostsPath; hostsPath = [] }
            } else if !detailPath.isEmpty {
                hostsPath = detailPath
                detailPath = []
            }
        }
    }
    @Published var locked = false {
        // 锁着时收到的扫码登录链接：解锁后再打开确认页
        didSet { if !locked, let e = pendingQrLogin { pendingQrLogin = nil; presentQrLogin(e) } }
    }
    @Published var assistShown = false
    /// 经设备转发的 RDP：先提示转发会被挂起，再交给 Windows App
    @Published var rdpLaunch: RdpTarget?
    /// 没装 Windows App
    @Published var rdpAppMissing = false

    /// 扫码确认别的设备登录：扫一扫页，或系统相机扫码后打开的确认页
    struct QrLoginEntry: Identifiable {
        let id = UUID()
        /// 从链接打开时的二维码内容；nil 表示先打开相机扫
        let code: String?
    }
    @Published var qrLogin: QrLoginEntry?
    private var pendingQrLogin: QrLoginEntry?
    /// 系统相机扫到管理后台的服务器地址码打开 App（还没登录）：登录页填进去
    @Published var serverPrefill: String?

    init() {
        let settings = AppSettings()
        self.settings = settings
        Localization.shared.apply(setting: settings.language)
        // 旧版 AI 对话记录与 AI 偏好：AI 对话已移除，启动时清掉
        CoreEnvironment.removeLegacyConversations()
        settings.removeLegacyAiPrefs()
        let forceMock = CoreProvider.wantsMock()
        // 模拟内核不碰钥匙串
        let store: SecureStore = forceMock ? MemorySecureStore() : KeychainStore()
        let config = CoreEnvironment.config(appVersion: AppInfo.version, osVersion: AppInfo.osVersion,
                                            hostname: AppInfo.deviceName, locale: Localization.shared.strings.pack.coreLocale)
        let account = GalaxyAccount(config: config, store: store, forceMock: forceMock)
        self.account = account
        transfers = TransferCenter()
        sessions = SessionStore()
        sessions.app = self
        account.secretPresenter = { [weak self] req in self?.secretQueue.append(req) }
        account.onLoggedOut = { [weak self] in
            guard let self else { return }
            self.sessions.closeAll()
            self.transfers.cancelAll()
            self.sessionsShown = false
            self.tab = .hosts
            self.hostsPath = []
            self.detailPath = []
            self.sessionPath = []
            self.qrLogin = nil
            self.pendingQrLogin = nil
        }
        account.onSessionRevoked = { [weak self] in self?.showToast(L("login.revoked"), error: true) }
        // 远程升级被控端结束（设备详情里点的，详情可能已经关了）：提示一下；本来就最新的不提示
        account.onUpgradeFinished = { [weak self] id, result in
            guard let self else { return }
            let name = self.account.deviceName(id)
            switch result {
            case .done(let v): self.showToast(L("upgrade.toast.done", name, v))
            case .failed(let e): self.showToast(L("upgrade.toast.failed", name, e), error: true)
            default: break
            }
        }
        transfers.onFinished = { [weak self] item in
            guard let self else { return }
            switch item.status {
            case .done:
                self.showToast(L(item.direction == .upload ? "transfer.uploaded" : "transfer.downloaded", item.name))
            case .failed(let e):
                self.showToast(L("transfer.failed", e), error: true)
            default: break
            }
        }
        if settings.appLock { locked = true }
        account.restore()
    }

    var isMock: Bool { account.isMock }

    func setLanguage(_ code: String) {
        settings.language = code
        Localization.shared.apply(setting: code)
        CoreProvider.setLocale(Localization.shared.strings.pack.coreLocale, isMock: isMock)
    }

    // MARK: 提示

    /// 排队等着显示的提示（一条显示完再显示下一条，不互相顶掉；与安卓一致）
    private var toastQueue: [Toast] = []

    func showToast(_ text: String, error: Bool = false) {
        let t = Toast(text: text, isError: error)
        if toast == nil { presentToast(t) } else { toastQueue.append(t) }
    }

    /// 说明类轻提示（长按路径标记等）：信息图标；正显示的也是说明时直接换掉，连按不排长队
    func showHint(_ text: String) {
        let t = Toast(text: text, isError: false, isInfo: true)
        if toast == nil || toast?.isInfo == true { presentToast(t) } else { toastQueue.append(t) }
    }

    private func presentToast(_ t: Toast) {
        withAnimation(.spring(response: 0.3)) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + (t.isError ? 4.5 : 2.6)) { [weak self] in
            guard let self, self.toast == t else { return }
            self.dismissToast()
        }
    }

    /// 收起当前提示（到时或点一下），有排队的接着显示
    func dismissToast() {
        withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        guard !toastQueue.isEmpty else { return }
        let next = toastQueue.removeFirst()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.presentToast(next) }
    }

    func showError(_ error: Error) {
        guard !isCancellation(error) else { return }
        showToast(describeError(error), error: true)
    }

    // MARK: SSH 认证弹窗

    var currentSecret: SecretRequest? { secretQueue.first }

    func answerSecret(_ value: String?) {
        guard let r = secretQueue.first else { return }
        secretQueue.removeFirst()
        if case .ask(_, _, _, _, let reply) = r { reply(value) } else { r.cancel() }
    }

    func answerHostKey(_ ok: Bool) {
        guard let r = secretQueue.first else { return }
        secretQueue.removeFirst()
        if case .hostKey(_, _, _, _, _, _, let reply) = r { reply(ok) } else { r.cancel() }
    }

    // MARK: 打开连接

    func targetName(_ t: RemoteTarget) -> String { account.targetName(t) }

    /// 设备离线时不发起连接（局域网内发现的除外）
    func canConnect(_ t: RemoteTarget) -> Bool {
        switch t {
        case .device(let id):
            if account.isAssist(id) { return true }
            guard let d = account.device(id) else { return false }
            return d.online || d.lanSeen
        case .ssh: return true
        }
    }

    // MARK: 远程开机

    /// 正在发送唤醒包的设备（防重复点击、详情页显示进度）
    @Published private(set) var waking: Set<String> = []

    /// 远程开机，结果用提示条告知；返回提示文字与是否成功（设备详情是弹出页，提示条被盖住时就地显示）
    @discardableResult
    func wake(_ deviceId: String) async -> (ok: Bool, message: String) {
        guard !waking.contains(deviceId) else { return (false, "") }
        waking.insert(deviceId)
        defer { waking.remove(deviceId) }
        do {
            let via = try await account.wake(deviceId)
            let m = WakeText.sent(via)
            showToast(m)
            return (true, m)
        } catch {
            let m = L("wake.failed", describeError(error))
            showToast(m, error: true)
            return (false, m)
        }
    }

    /// 打开终端（与安卓 openTerminal 一致）：
    /// - ask 为真（默认，主机页 / 文件页 / 设备详情进来）：本机已有这个目标的标签就直接切过去；
    ///   设备终端在本机没有标签、且设置里开着「询问接续」时，先查设备上保留的会话（最多等 4 秒），
    ///   有就弹接续面板，没有、查询失败或超时都直接新开。
    /// - ask 为假（「新建会话」）：不问接续，也不切到已有标签，总是新开一个。
    /// - attach 不为空：接续那个远端会话；本机已有标签接着它时直接切过去。
    func openTerminal(_ t: RemoteTarget, attach: TerminalSessionInfo? = nil, ask: Bool = true) {
        if let attach {
            if let existing = terminal(remoteSessionId: attach.id) {
                showSession(existing.id)
            } else {
                presentTerminal(t, attach: attach)
            }
            return
        }
        guard ask else {
            presentTerminal(t, attach: nil)
            return
        }
        if let existing = sessions.items.first(where: { if case .terminal(let s) = $0 { return s.target == t }; return false }) {
            showSession(existing.id)
            return
        }
        guard settings.askResumeTerminal, case .device(let id) = t else {
            presentTerminal(t, attach: nil)
            return
        }
        Task {
            var settled = false
            let timeout = Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !settled, !Task.isCancelled else { return }
                settled = true
                presentTerminal(t, attach: nil)
            }
            let kept: [TerminalSessionInfo]
            do {
                let p = try await account.peer(id)
                kept = try await p.session.listTerminals()
            } catch {
                kept = []
            }
            guard !settled else { return }
            settled = true
            timeout.cancel()
            if kept.isEmpty {
                presentTerminal(t, attach: nil)
            } else {
                resumeChoice = ResumeChoice(target: t, sessions: kept)
            }
        }
    }

    private func terminal(remoteSessionId: String) -> SessionItem? {
        sessions.items.first { if case .terminal(let s) = $0 { return s.remoteSessionId == remoteSessionId }; return false }
    }

    /// 切到某个打开中的会话并显示（清掉压在会话上面的页面）
    func showSession(_ id: String) {
        sessions.activeId = id
        sessionPath = []
        sessionsShown = true
    }

    struct ResumeChoice: Identifiable {
        let id = UUID()
        let target: RemoteTarget
        let sessions: [TerminalSessionInfo]
    }
    @Published var resumeChoice: ResumeChoice?

    private func presentTerminal(_ t: RemoteTarget, attach: TerminalSessionInfo?) {
        let s = TerminalSession(app: self, target: t, title: targetName(t))
        sessions.add(.terminal(s))
        sessionPath = []
        sessionsShown = true
        s.start(attach: attach?.id)
    }

    func openRemoteDesktop(_ deviceId: String) {
        // 远程浮层的选中色跟用户配色走（深色值）；在画面出来之前设好
        let a = Palettes.accentOnDark(settings.palette)
        DockColors.accent = a.accent
        DockColors.onAccent = a.text
        if let existing = sessions.remote(for: deviceId) {
            showSession(existing.id)
            return
        }
        let platform = account.device(deviceId)?.platform ?? account.assistPlatform(deviceId) ?? .windows
        let s = RemoteSession(app: self, deviceId: deviceId, title: account.deviceName(deviceId), platform: platform)
        sessions.add(.remote(s))
        sessionPath = []
        sessionsShown = true
        s.start()
    }

    // MARK: 压栈（就地打开整页，返回回到原处）

    /// 当前所在的那一摞：会话显示着 → 会话上面；iPad → 右栏；iPhone → 主机页
    private enum Stack { case session, detail, hosts }

    private var currentStack: Stack {
        if sessionsShown && !sessions.items.isEmpty { return .session }
        return splitLayout ? .detail : .hosts
    }

    /// 就地压一页（与安卓 Navigator.push 一致：和栈顶相同就不重复压）。
    /// 在会话里调用时压在会话上面，返回回到终端 / 远程桌面；iPad 不在会话里时进右栏（顺带切到主机标签）；iPhone 压进主机页。
    func push(_ route: AppRoute) {
        switch currentStack {
        case .session:
            if sessionPath.last != route { sessionPath.append(route) }
        case .detail:
            tab = .hosts
            if detailPath.last != route { detailPath.append(route) }
        case .hosts:
            tab = .hosts
            if hostsPath.last != route { hostsPath.append(route) }
        }
    }

    /// 换掉栈顶（栈空时等于 push）。保管库页之间互相切换用（栈顶已经是保管库页时替换，与安卓一致）
    func replaceTop(_ route: AppRoute) {
        switch currentStack {
        case .session: if !sessionPath.isEmpty { sessionPath.removeLast() }
        case .detail: if !detailPath.isEmpty { detailPath.removeLast() }
        case .hosts: if !hostsPath.isEmpty { hostsPath.removeLast() }
        }
        push(route)
    }

    /// 打开保管库页（凭据 / 片段 / 已知主机）：栈顶已经是保管库页时替换
    func openVault(_ route: AppRoute) {
        let top: AppRoute?
        switch currentStack {
        case .session: top = sessionPath.last
        case .detail: top = detailPath.last
        case .hosts: top = hostsPath.last
        }
        if top?.isVault == true { replaceTop(route) } else { push(route) }
    }

    /// iPad 主机列表里要高亮的目标（与安卓 selectedKey 一致）：右栏当前显示的终端 / 文件 / 远程桌面对应的设备或 SSH 主机
    var selectedTarget: RemoteTarget? {
        if sessionsShown, let item = sessions.active {
            if let top = sessionPath.last { return top.filesTarget }
            return item.target
        }
        return detailPath.last?.filesTarget
    }

    /// 打开某台设备 / 主机的文件：就地压栈（从终端 / 远程桌面进来时压在会话上面，返回回到会话）
    func openFiles(_ t: RemoteTarget) { push(.files(t)) }

    /// 打开条目编辑器（整页；iPad 在右栏）
    func openEditor(_ e: EditorTarget) { push(.editor(e)) }

    /// RDP 主机：交给微软 Windows App（rdp:// 链接，不带密码）。经设备转发时先弹提示与「停止转发」
    func openRdp(_ hostId: String) {
        Task {
            do {
                let t = try await account.openRdp(hostId)
                if t.forwarded {
                    sessionsShown = false
                    rdpLaunch = t
                } else {
                    launchRdp(t)
                }
            } catch {
                showError(error)
            }
        }
    }

    /// 打开 Windows App；没装时提示去 App Store，并收掉刚开的转发
    func launchRdp(_ t: RdpTarget) {
        guard let url = RdpLink.url(for: t), UIApplication.shared.canOpenURL(url) else {
            if t.forwarded { account.closeRdp(t.forwardId) }
            rdpAppMissing = true
            return
        }
        UIApplication.shared.open(url) { [weak self] ok in
            guard !ok else { return }
            if t.forwarded { self?.account.closeRdp(t.forwardId) }
            self?.rdpAppMissing = true
        }
    }

    /// 临时协助：连上后让用户选远程桌面 / 终端 / 文件
    func connectAssist(deviceCode: String, code: String) async throws -> String {
        try await account.connectAssist(deviceCode: deviceCode, verificationCode: code)
    }

    /// 会话关掉后，没有界面在用这台设备 / 主机就断开端到端会话
    func releaseIfUnused(_ t: RemoteTarget) {
        guard !sessions.uses(t), !openFileTargets.contains(t) else { return }
        account.release(t)
    }

    /// 打开着的文件浏览的目标（三摞里的都算）
    private var openFileTargets: Set<RemoteTarget> {
        Set((hostsPath + detailPath + sessionPath).compactMap(\.filesTarget))
    }

    /// 某一摞变了（返回、换目标、切布局）：原来在里面、现在哪摞都没有的文件浏览，没别的界面在用就断开
    private func releaseClosedFiles(_ before: [AppRoute]) {
        for t in Set(before.compactMap(\.filesTarget)).subtracting(openFileTargets) { releaseIfUnused(t) }
    }

    // MARK: 扫码确认登录

    func startQrScan() { presentQrLogin(QrLoginEntry(code: nil)) }

    /// 打开 lemongalaxy:// 链接（系统相机扫码）：登录二维码进确认页（没登录先提示登录）；
    /// 管理后台的服务器地址码在登录页填进地址
    func handleOpenURL(_ url: URL) {
        guard url.scheme?.lowercased() == "lemongalaxy" else { return }
        let text = url.absoluteString
        if let code = LoginQR.normalized(text) {
            guard account.phase == .main else {
                showToast(L("qr.signInFirst"), error: true)
                return
            }
            presentQrLogin(QrLoginEntry(code: code))
        } else if let server = ServerAddress.parseScanned(text) {
            if account.phase == .login { serverPrefill = server }
        } else {
            showToast(L("qr.notLoginCode"), error: true)
        }
    }

    private func presentQrLogin(_ entry: QrLoginEntry) {
        guard account.phase == .main else { return }
        // 应用锁没解开前不弹（否则确认页盖在锁屏上面）
        if locked {
            pendingQrLogin = entry
            return
        }
        // iPhone 上会话全屏层盖着时先收起，动画结束后再弹（同一时间只能有一个全屏层）
        if sessionsShown {
            sessionsShown = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.qrLogin = entry }
        } else {
            qrLogin = entry
        }
    }

    // MARK: 前后台

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .background:
            // 切后台：远程画面停解码
            sessions.setForeground(false)
            account.setLanDiscovery(false)
            if settings.appLock, account.phase == .main {
                locked = true
                // 确认登录页是全屏层，会盖在锁屏上：上锁时一并收起，解锁后重新扫
                qrLogin = nil
            }
        case .active:
            sessions.setForeground(true)
            if tab == .hosts, account.phase == .main { account.setLanDiscovery(true) }
        default:
            break
        }
    }
}

/// 打开中的会话：终端与远程桌面（文件页不算会话）。
enum SessionItem: Identifiable {
    case terminal(TerminalSession)
    case remote(RemoteSession)

    var id: String {
        switch self {
        case .terminal(let t): return t.id
        case .remote(let r): return r.id
        }
    }

    var target: RemoteTarget {
        switch self {
        case .terminal(let t): return t.target
        case .remote(let r): return .device(r.deviceId)
        }
    }

    var icon: String {
        switch self {
        case .terminal: return "terminal"
        case .remote: return "display"
        }
    }
}

@MainActor
final class SessionStore: ObservableObject {
    @Published private(set) var items: [SessionItem] = []
    @Published var activeId: String?
    weak var app: AppModel?

    var active: SessionItem? { items.first { $0.id == activeId } ?? items.last }

    /// 列表里的顺序（侧栏、会话面板，与安卓一致）：先远程桌面后终端，各自按打开顺序
    var ordered: [SessionItem] {
        items.filter { if case .remote = $0 { return true }; return false }
            + items.filter { if case .terminal = $0 { return true }; return false }
    }

    /// 关闭某个会话（会话面板、侧栏长按）：终端只断开（设备保留会话），SSH 直接结束；远程桌面断开（与安卓 closeSession 一致）
    func closeFromList(_ item: SessionItem) {
        if case .terminal(let t) = item { close(item.id, kill: t.isSsh) } else { close(item.id) }
    }

    func add(_ item: SessionItem) {
        items.append(item)
        activeId = item.id
    }

    func title(_ item: SessionItem) -> String {
        switch item {
        case .terminal(let t): return t.title
        case .remote(let r): return r.title
        }
    }

    func remote(for deviceId: String) -> RemoteSession? {
        for i in items { if case .remote(let r) = i, r.deviceId == deviceId { return r } }
        return nil
    }

    func isOpen(remoteSessionId: String) -> Bool {
        items.contains { if case .terminal(let t) = $0 { return t.remoteSessionId == remoteSessionId }; return false }
    }

    func uses(_ t: RemoteTarget) -> Bool { items.contains { $0.target == t } }

    /// 关闭：终端默认分离（被控端保留会话，之后可以接续）；kill 为真时结束远端会话
    func close(_ id: String, kill: Bool = false) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: i)
        switch item {
        case .terminal(let t): kill ? t.kill() : t.detach()
        case .remote(let r): r.stop()
        }
        if activeId == id { activeId = items.isEmpty ? nil : items[min(i, items.count - 1)].id }
        if items.isEmpty {
            app?.sessionsShown = false
            app?.sessionPath = []
        }
        app?.releaseIfUnused(item.target)
    }

    func closeAll() {
        for i in items {
            switch i {
            case .terminal(let t): t.detach()
            case .remote(let r): r.stop()
            }
        }
        items.removeAll()
        activeId = nil
    }

    func setForeground(_ fg: Bool) {
        for i in items { if case .remote(let r) = i { r.setForeground(fg) } }
    }
}
