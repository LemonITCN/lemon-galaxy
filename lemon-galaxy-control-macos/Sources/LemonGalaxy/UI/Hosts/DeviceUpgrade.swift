import SwiftUI

/// 主控端远程升级一台被控端（设备详情里的「升级被控端」，不用先开远程桌面；docs/ffi.md 5.0）。
/// 点了直接开始，不再弹确认；对方自己走完整个升级（下载、核对、替换、以新版本重新启动），全程不用人操作。
/// 进度存在 AppModel.upgrades 里，离开详情再回来还能看到；结束后刷新设备列表，不在看这台设备的详情时另弹一条提示。
enum DeviceUpgrade: Equatable {
    /// 已发出请求，等对方开始（参数是服务器报的新版本）
    case requesting(String)
    /// 对方开始升级到这个版本
    case installing(String)
    /// 对方已断开，正在替换、重启
    case restarting(String)
    /// 已以新版本重新上线
    case done(String)
    /// 对方本来就是最新（列表里的「可升级」已过时）；参数是对方现在的版本，可能为空
    case upToDate(String)
    /// 失败原因（对方版本太旧不支持远程升级、没有控制权限、超时没以新版本上线等）
    case failed(String)

    var inProgress: Bool {
        switch self {
        case .requesting, .installing, .restarting: return true
        default: return false
        }
    }

    /// 对方已经开始升级（之后的「结束」才算升级成功，否则是本来就最新）
    var started: Bool {
        switch self {
        case .installing, .restarting: return true
        default: return false
        }
    }

    var targetVersion: String? {
        switch self {
        case .requesting(let v), .installing(let v), .restarting(let v): return v.isEmpty ? nil : v
        default: return nil
        }
    }
}

extension AppModel {
    /// 能远程升级的设备：被控端，或带「本机被控」的 Mac 客户端；不含本机自己与手机
    nonisolated static func supportsRemoteUpgrade(_ d: DeviceInfo) -> Bool {
        guard !d.isSelf else { return false }
        return d.kind == .worker || (d.kind == .control && d.platform == .macos)
    }

    /// 设备列表上标「可升级」：服务器上有比它新的版本
    func hasUpgrade(_ d: DeviceInfo) -> Bool { Self.supportsRemoteUpgrade(d) && !d.updateVersion.isEmpty }

    /// 详情里能不能点「升级被控端」：正在升级时（不管谁发起的）不能
    func canStartUpgrade(_ d: DeviceInfo) -> Bool {
        Self.supportsRemoteUpgrade(d) && d.online && shownUpgrade(d)?.inProgress != true
    }

    /// 给界面看的升级状态：被控端经服务器报的状态（谁发起的都有，关掉页面、重开程序都还在）优先，
    /// 其次是本机发起后自己跟踪的（老服务器 / 老被控端没有服务器状态时就靠它）
    func shownUpgrade(_ d: DeviceInfo) -> DeviceUpgrade? {
        let local = upgrades[d.id]
        guard let s = d.updateState else { return local }
        switch s.stage {
        case .checking, .downloading, .installing: return .installing(s.version)
        case .restarting: return .restarting(s.version)
        case .done, .failed:
            // 本机这一轮还在等（服务器的是上一轮的结果）：照本机的
            if local?.inProgress == true { return local }
            return s.stage == .done ? .done(s.version) : .failed(s.error.isEmpty ? s.text : s.error)
        }
    }

    /// 升级进度那一行的文字（下载多少、速度、剩余时间）：服务器状态里有就用它，否则用本机跟踪时对方报的
    func shownUpgradeDetail(_ d: DeviceInfo) -> String? {
        if let s = d.updateState, s.stage == .downloading || s.stage == .installing || s.stage == .checking {
            return s.etaSecs > 0 ? s.text + " · " + L("upgrade.eta", Self.etaText(s.etaSecs)) : s.text
        }
        return upgradeDetail[d.id]
    }

    nonisolated static func etaText(_ secs: UInt32) -> String {
        secs < 60 ? L("upgrade.eta.seconds", secs) : L("upgrade.eta.minutes", (secs + 59) / 60)
    }

    /// 让对方升级到服务器上的最新版本：立即返回，进度经 upgrades 显示（内核连上对方发请求，再等它以新版本重新上线，最多 10 分钟）
    func upgradeDevice(_ id: String) {
        guard let d = device(id), canStartUpgrade(d) else { return }
        upgrades[id] = .requesting(d.updateVersion)
        upgradeDetail[id] = nil
        // 从点下去到对方确认开始升级这一小段不能被 App Nap 拖慢（窗口被挡住、切到别的应用时系统会节流）：请求送到对方以后它自己做完
        UpgradeActivity.begin(id)
        client.upgradeDevice(deviceId: id, listener: DeviceUpgradeListener(deviceId: id, model: self))
    }

    func upgradeStarted(_ id: String, version: String) {
        UpgradeActivity.end(id)
        upgrades[id] = .installing(version)
    }

    func upgradeProgress(_ id: String, text: String) {
        guard case .installing = upgrades[id] else { return }
        upgradeDetail[id] = text
    }

    func upgradeOffline(_ id: String) {
        upgrades[id] = .restarting(upgrades[id]?.targetVersion ?? device(id)?.updateVersion ?? "")
        upgradeDetail[id] = nil
    }

    /// 正在看这台设备的详情（结果就地显示，不另弹提示）
    func isViewingDevice(_ id: String) -> Bool {
        section == .hosts && activeTabId == nil && selection == "dev:" + id
    }

    func upgradeFinished(_ id: String, version: String?, error: String?) {
        UpgradeActivity.end(id)
        let started = upgrades[id]?.started ?? false
        let name = deviceName(id)
        let viewing = isViewingDevice(id)
        upgradeDetail[id] = nil
        if let error, !error.isEmpty {
            upgrades[id] = .failed(error)
            if !viewing { showToast(L("upgrade.toast.failed", name, error), error: true) }
        } else if started {
            let v = version ?? upgrades[id]?.targetVersion ?? ""
            upgrades[id] = .done(v)
            if !viewing { showToast(L("upgrade.toast.done", name, v)) }
            UpgradeExpiry.schedule(id, model: self)
        } else {
            upgrades[id] = .upToDate(version ?? "")
            UpgradeExpiry.schedule(id, model: self)
        }
        reloadDevices()
        Task { try? await client.refreshDevices() }
    }
}

/// 本机跟踪的完成（已升级 / 已是最新）只显示一段时间，到时从 upgrades 删掉（@Published，列表与详情跟着刷新）。
/// 和服务器、内核一致：服务器只保留完成状态 1 分钟，内核也只给界面 60 秒；失败不限时，等用户重试
@MainActor
enum UpgradeExpiry {
    /// 显示多久（秒）；自测会临时改短
    static var visibleFor: TimeInterval = 60
    /// 每台设备最近一次完成的标识：期间又开始了新一轮（或又完成一次）时旧的定时不再动它
    private static var tokens: [String: UUID] = [:]

    static func schedule(_ id: String, model: AppModel) {
        let token = UUID()
        tokens[id] = token
        let delay = visibleFor
        Task { @MainActor [weak model] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard tokens[id] == token else { return }
            tokens[id] = nil
            guard let model else { return }
            switch model.upgrades[id] {
            case .done, .upToDate: model.upgrades[id] = nil
            default: break
            }
        }
    }
}

/// 发起远程升级期间的系统活动声明（防 App Nap），按设备记，对方开始或结束时撤掉
@MainActor
enum UpgradeActivity {
    private static var tokens: [String: NSObjectProtocol] = [:]

    static func begin(_ id: String) {
        guard tokens[id] == nil else { return }
        tokens[id] = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "LemonGalaxy remote upgrade")
    }

    static func end(_ id: String) {
        if let t = tokens.removeValue(forKey: id) { ProcessInfo.processInfo.endActivity(t) }
    }
}

/// 内核线程 → 主线程
final class DeviceUpgradeListener: UpgradeListener, @unchecked Sendable {
    private let deviceId: String
    private weak var model: AppModel?

    init(deviceId: String, model: AppModel) {
        self.deviceId = deviceId
        self.model = model
    }

    func onStarted(version: String) {
        let id = deviceId
        DispatchQueue.main.async { self.model?.upgradeStarted(id, version: version) }
    }

    func onProgress(text: String) {
        let id = deviceId
        DispatchQueue.main.async { self.model?.upgradeProgress(id, text: text) }
    }

    func onOffline() {
        let id = deviceId
        DispatchQueue.main.async { self.model?.upgradeOffline(id) }
    }

    func onFinished(version: String?, error: String?) {
        let id = deviceId
        DispatchQueue.main.async { self.model?.upgradeFinished(id, version: version, error: error) }
    }
}

/// 设备列表里的小标记：有新版本时「可升级」，升级进行中「升级中」
struct UpgradeBadge: View {
    let device: DeviceInfo
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc

    var body: some View {
        switch app.shownUpgrade(device) {
        case .requesting, .installing:
            chip(busyText, color: p.accent).help(app.shownUpgradeDetail(device) ?? loc("upgrade.badge.help", device.updateVersion))
        case .restarting:
            chip(loc("upgrade.badge.restarting"), color: p.accent).help(loc("upgrade.restarting"))
        case .done(let v):
            chip(loc("upgrade.badge.done"), color: p.success).help(loc("upgrade.done", v))
        case .failed(let e):
            chip(loc("upgrade.badge.failed"), color: p.danger).help(loc("upgrade.failed", e))
        default:
            if app.hasUpgrade(device) { chip(loc("upgrade.badge"), color: p.accent).help(loc("upgrade.badge.help", device.updateVersion)) }
        }
    }

    /// 下载中带百分比
    private var busyText: String {
        if let s = device.updateState, s.stage == .downloading, s.total > 0 {
            return loc("upgrade.badge.percent", Int(min(100, s.done * 100 / s.total)))
        }
        return loc("upgrade.badge.busy")
    }

    private func chip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.12)))
            .fixedSize()
    }
}

/// 设备详情里的版本与「检查更新」：显示当前版本、可升级到的版本，进度就地显示
struct UpgradeCard: View {
    let device: DeviceInfo
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc

    /// 详情里要不要显示这张卡：能远程升级的设备一直显示（「检查更新」由对方自己去查，不靠服务器镜像到的版本）
    static func shown(_ d: DeviceInfo, app: AppModel) -> Bool {
        AppModel.supportsRemoteUpgrade(d)
    }

    var body: some View {
        let state = app.shownUpgrade(device)
        let hasUpdate = !device.updateVersion.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8).fill(iconColor(state).opacity(0.12)).frame(width: 34, height: 34)
                    .overlay(Image(systemName: iconName(state)).font(.system(size: 15)).foregroundStyle(iconColor(state)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(hasUpdate ? loc("upgrade.available", device.updateVersion) : loc("upgrade.currentTitle", device.appVersion))
                        .font(.system(size: 13, weight: .medium))
                    if hasUpdate {
                        Text(loc("upgrade.current", device.appVersion)).font(.system(size: 11.5)).foregroundStyle(p.secondaryText)
                    }
                }
                Spacer(minLength: 8)
                InfoButton(text: loc("upgrade.info"))
                // 一直有：服务器镜像新版本最多要等一个检查周期，对方自己会同时问服务器与官网
                Button { app.upgradeDevice(device.id) } label: {
                    if case .failed = state {
                        Label(loc("upgrade.retry"), systemImage: "arrow.clockwise")
                    } else {
                        Label(loc("upgrade.action"), systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!app.canStartUpgrade(device))
            }
            .padding(12)
            if let line = statusLine(state, hasUpdate: hasUpdate) {
                Rectangle().fill(p.separator).frame(height: 1)
                VStack(alignment: .leading, spacing: 8) {
                    if state?.inProgress == true { UpgradeSteps(state: state, server: device.updateState) }
                    HStack(spacing: 7) {
                        if state?.inProgress == true {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: line.icon).font(.system(size: 12)).foregroundStyle(line.color)
                        }
                        Text(line.text).font(.system(size: 12).monospacedDigit()).foregroundStyle(line.color)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    // 下载进度条（知道总大小时）
                    if let s = device.updateState, s.stage == .downloading, s.total > 0 {
                        ProgressView(value: Double(min(s.done, s.total)), total: Double(s.total)).progressViewStyle(.linear).tint(p.accent)
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(p.card))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 0.6))
    }

    private struct Line {
        let icon: String
        let text: String
        let color: Color
    }

    private func statusLine(_ s: DeviceUpgrade?, hasUpdate: Bool) -> Line? {
        switch s {
        case .requesting(let v), .installing(let v):
            // 对方报的进度（下载多少、速度、剩余时间、正在安装）：「升级到 x · 正在下载 …」
            if let detail = app.shownUpgradeDetail(device) {
                return Line(icon: "", text: v.isEmpty ? detail : loc("upgrade.installingTo", v) + " · " + detail, color: p.secondaryText)
            }
            return Line(icon: "", text: v.isEmpty ? loc("upgrade.installingPlain") : loc("upgrade.installing", v), color: p.secondaryText)
        case .restarting:
            return Line(icon: "", text: loc("upgrade.restarting"), color: p.secondaryText)
        case .done(let v):
            return Line(icon: "checkmark.circle.fill", text: loc("upgrade.done", v), color: p.success)
        case .upToDate(let v):
            return Line(icon: "checkmark.circle", text: v.isEmpty ? loc("upgrade.upToDatePlain") : loc("upgrade.upToDate", v), color: p.secondaryText)
        case .failed(let e):
            return Line(icon: "exclamationmark.triangle.fill", text: loc("upgrade.failed", e), color: p.danger)
        case nil:
            // 离线时按钮不可用：说明要在线
            if !device.online { return Line(icon: "powersleep", text: loc("upgrade.needOnline"), color: p.secondaryText) }
            return nil
        }
    }

    /// 失败时图标不变（还能重试），原因只在下面那行标红
    private func iconName(_ s: DeviceUpgrade?) -> String {
        switch s {
        case .done, .upToDate: return "checkmark.circle"
        default: return "arrow.up.circle"
        }
    }

    private func iconColor(_ s: DeviceUpgrade?) -> Color {
        switch s {
        case .done: return p.success
        case .upToDate: return p.secondaryText
        default: return p.accent
        }
    }
}

/// 升级的几步：下载 → 安装 → 重启 → 以新版本上线；当前那步高亮，做完的打勾
struct UpgradeSteps: View {
    let state: DeviceUpgrade?
    let server: DeviceUpdateInfo?
    @Environment(\.palette) var p
    @Environment(\.loc) var loc

    private var current: Int {
        if let s = server {
            switch s.stage {
            case .checking, .downloading: return 0
            case .installing: return 1
            case .restarting: return 2
            case .done: return 4
            case .failed: return 0
            }
        }
        switch state {
        case .restarting: return 2
        case .done: return 4
        default: return 0
        }
    }

    var body: some View {
        let names = [loc("upgrade.step.download"), loc("upgrade.step.install"), loc("upgrade.step.restart"), loc("upgrade.step.online")]
        HStack(spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                if i > 0 { Rectangle().fill(i <= current ? p.accent : p.separator).frame(width: 14, height: 1) }
                HStack(spacing: 4) {
                    Image(systemName: i < current ? "checkmark.circle.fill" : (i == current ? "circle.inset.filled" : "circle"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(i <= current ? p.accent : p.tertiaryText)
                    Text(name).font(.system(size: 11.5, weight: i == current ? .semibold : .regular))
                        .foregroundStyle(i == current ? p.text : p.secondaryText)
                }
            }
        }
    }
}
