import AppKit
import ServiceManagement

/// 登录时自动打开（设置 → 通用）：用系统的登录项（SMAppService.mainApp，macOS 13 起），不用另装辅助程序。
/// 登录时打开的只在菜单栏运行、不打开主窗口（AppDelegate 看 launchedAtLogin）。
/// 状态以系统为准：用户在「系统设置 → 通用 → 登录项」里关掉的，这里也显示关；需要用户在那里允许的显示提示。
/// selftest 不碰系统登录项（fake 不为空时读写它）。
@MainActor
final class LoginItem: ObservableObject {
    enum State: Equatable { case off, on, needsApproval }

    @Published private(set) var state: State = .off
    private var fake: State?

    init(fake: Bool) {
        if fake { self.fake = .off }
        refresh()
    }

    func refresh() {
        if let fake { state = fake; return }
        switch SMAppService.mainApp.status {
        case .enabled: state = .on
        case .requiresApproval: state = .needsApproval
        default: state = .off
        }
    }

    /// 打开或关闭；失败时抛出（界面上提示）
    func set(_ on: Bool) throws {
        if fake != nil {
            fake = on ? .on : .off
            refresh()
            return
        }
        defer { refresh() }
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        NSLog("LemonGalaxy: %@", on ? "已打开登录时自动打开" : "已关闭登录时自动打开")
    }

    /// selftest：显示「需要在系统设置里允许」的样子
    func fakeNeedsApproval() {
        guard fake != nil else { return }
        fake = .needsApproval
        refresh()
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    /// 这次是不是作为登录项被系统打开的（在 applicationDidFinishLaunching 里调用：那时处理的正是「打开应用」事件）
    static var launchedAtLogin: Bool {
        guard let ev = NSAppleEventManager.shared().currentAppleEvent, ev.eventID == AEEventID(kAEOpenApplication) else { return false }
        return ev.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
