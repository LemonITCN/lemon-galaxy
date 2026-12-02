import SwiftUI
import AppKit
import UserNotifications

/// 本机被控：HostService 的界面状态。注册平台能力（MacHostPlatform），接收被控提示、协助请求。
@MainActor
final class LocalHostModel: ObservableObject {
    weak var app: AppModel?
    let selfTest: Bool
    @Published var status = HostStatus(online: false, remoteEnabled: true, deviceId: "", publicIp: "", accounts: [], sessions: [], assist: nil)
    @Published var accounts: [HostAccount] = []
    @Published var events: [HostEvent] = []
    @Published var aiActivity: [String: String] = [:]        // session_id → 正在做什么
    @Published var pendingRequest: AssistRequest?
    @Published var screenGranted = false
    @Published var accessibilityGranted = false
    /// 可选授权：通知（MCP 待批准、缺授权提醒）与完全磁盘访问（远程管理文件时不弹系统询问）
    @Published var notifications: NotificationAuth = .notDetermined
    @Published var fullDiskGranted = false
    /// 点过「授权」去开屏幕录制：还没生效时提示重开应用
    @Published var screenRequested = false

    enum NotificationAuth { case notDetermined, granted, denied, unavailable }
    @Published var customCode = ""
    @Published var eventFilter = "all"
    /// 远程看过桌面的会话都结束 10 秒后自动锁屏（被控服务里的本机设置）
    @Published var lockOnEnd = false
    /// 无头兜底屏设置（""=默认 / "off" / "宽x高@刷新率"，见 HeadlessDisplaySetting）
    @Published var headlessDisplay = ""
    private(set) var service: HostService?
    private var adapter: HostListenerAdapter?
    private var platform: MacHostPlatform?
    private var permTimer: Timer?

    struct AssistRequest: Identifiable, Equatable {
        let id: String
        let user: String
        let device: String
        let at = Date()
    }

    private var activeObserver: NSObjectProtocol?

    init(selfTest: Bool) {
        self.selfTest = selfTest
        // 从系统设置切回来时刷新授权状态
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    func attach(_ s: HostService) {
        service = s
        let a = HostListenerAdapter()
        a.owner = self
        adapter = a
        s.setListener(listener: a)
        if !selfTest {
            let p = MacHostPlatform()
            platform = p
            // 换了被控服务（重新登录）：旧服务加的虚拟屏没人管了，删掉（新服务需要时会再加）
            if !VirtualDisplays.shared.ids.isEmpty { DispatchQueue.global().async { VirtualDisplays.shared.removeAll() } }
            s.setPlatform(platform: p)
        }
        refresh()
        refreshPermissions()
    }

    func refresh() {
        guard let s = service else { return }
        status = s.status()
        accounts = s.accounts()
        events = s.recentEvents(limit: 200)
        lockOnEnd = s.lockOnEnd()
        headlessDisplay = s.headlessDisplay()
        ControlBanner.shared.update(self)
        StatusMenu.shared.update(self)
    }

    func refreshPermissions() {
        screenGranted = SystemPermissions.screenRecordingGranted
        accessibilityGranted = SystemPermissions.accessibilityGranted
        fullDiskGranted = SystemPermissions.fullDiskAccessGranted
        if selfTest || SystemPermissions.fake != nil {
            notifications = .granted
            return
        }
        guard MCPNotifier.available else {
            notifications = .unavailable
            return
        }
        UNUserNotificationCenter.current().getNotificationSettings { st in
            let v: NotificationAuth
            switch st.authorizationStatus {
            case .notDetermined: v = .notDetermined
            case .denied: v = .denied
            default: v = .granted
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.notifications = v } }
        }
    }

    /// 没问过时弹系统询问；问过（拒绝了）就打开系统设置里本应用的通知页
    func requestNotifications() {
        guard MCPNotifier.available else { return }
        if notifications == .notDetermined {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { self.refreshPermissions() } }
            }
        } else {
            SystemPermissions.openNotificationSettings()
        }
    }

    /// 权限页打开时每 2 秒刷新授权状态（用户在系统设置里勾选后自动变绿）
    func watchPermissions(_ on: Bool) {
        permTimer?.invalidate()
        permTimer = nil
        guard on, !selfTest else { return }
        permTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        }
    }

    var needsPermissions: Bool { !screenGranted || !accessibilityGranted }

    /// 有没有 AI 正在操作本机
    var aiActive: Bool { status.sessions.contains { $0.aiActive } }

    /// 需要醒目标出的事件（被拒绝、认证失败等）
    static func isWarning(_ e: HostEvent) -> Bool {
        e.level == .warning
    }

    // MARK: 操作

    func setRemoteEnabled(_ on: Bool) {
        if on, needsPermissions, let app {
            app.showPermissions()
        }
        service?.setRemoteEnabled(enabled: on)
        refresh()
    }

    func disconnectAll() { service?.disconnectAll(); aiActivity = [:]; refresh() }

    func setLockOnEnd(_ on: Bool) {
        guard let service else { return }
        service.setLockOnEnd(on: on)
        lockOnEnd = service.lockOnEnd()
    }

    /// 改无头兜底屏设置；被控服务不接受（写法不对）时返回 false
    @discardableResult
    func setHeadlessDisplay(_ v: String) -> Bool {
        guard let service else { return false }
        let ok = service.setHeadlessDisplay(value: v)
        headlessDisplay = service.headlessDisplay()
        return ok
    }
    func stopAi() { service?.stopAi(); aiActivity = [:]; refresh() }

    func startAssist() {
        guard let service else { return }
        Task {
            do { _ = try await service.startAssist() } catch { app?.showError(error) }
            refresh()
        }
    }
    func stopAssist() { service?.stopAssist(); refresh() }
    func refreshCode() { service?.setAssistCode(code: nil); refresh() }
    func applyCustomCode() {
        let c = customCode.trimmingCharacters(in: .whitespaces)
        guard (8...16).contains(c.count) else { return }
        service?.setAssistCode(code: c)
        refresh()
    }

    func respond(_ allow: Bool) {
        guard let r = pendingRequest else { return }
        service?.respondAssist(requestId: r.id, allow: allow)
        pendingRequest = nil
        AssistRequestPanel.shared.close()
        refresh()
    }

    func updatePolicy(_ account: HostAccount, _ change: (inout HostPolicy) -> Void) {
        var p = account.policy
        change(&p)
        service?.updateAccountPolicy(userId: account.userId, policy: p)
        refresh()
    }

    // MARK: 回调

    func received(status s: HostStatus) {
        status = s
        accounts = s.accounts
        events = service?.recentEvents(limit: 200) ?? events
        ControlBanner.shared.update(self)
        StatusMenu.shared.update(self)
    }

    func assistRequested(id: String, user: String, device: String) {
        pendingRequest = AssistRequest(id: id, user: user, device: device)
        if !selfTest { AssistRequestPanel.shared.show(self) }
    }

    func sessionStarted(_ info: HostSessionInfo) { refresh() }

    func sessionEnded(_ id: String) {
        aiActivity[id] = nil
        refresh()
    }

    func aiActivity(_ id: String, _ text: String) {
        aiActivity[id] = text
        ControlBanner.shared.update(self)
        StatusMenu.shared.update(self)
    }

    var filteredEvents: [HostEvent] {
        switch eventFilter {
        case "ai": return events.filter(\.ai)
        case "warning": return events.filter(Self.isWarning)
        case "all": return events
        case "connect": return events.filter { $0.kind == "connect" || $0.kind == "disconnect" || $0.kind == "reject" }
        default: return events.filter { $0.kind == eventFilter }
        }
    }
}

final class HostListenerAdapter: HostListener, @unchecked Sendable {
    weak var owner: LocalHostModel?
    private func main(_ f: @escaping @MainActor (LocalHostModel) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let o = self?.owner else { return }
            MainActor.assumeIsolated { f(o) }
        }
    }
    func onStatus(status: HostStatus) { main { $0.received(status: status) } }
    func onAssistRequest(requestId: String, fromUser: String, fromDevice: String) { main { $0.assistRequested(id: requestId, user: fromUser, device: fromDevice) } }
    func onSessionStarted(info: HostSessionInfo) { main { $0.sessionStarted(info) } }
    func onSessionEnded(sessionId: String) { main { $0.sessionEnded(sessionId) } }
    func onAiActivity(sessionId: String, description: String) { main { $0.aiActivity(sessionId, description) } }
}
