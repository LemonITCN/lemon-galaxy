import SwiftUI
import AppKit

/// 设置 → 系统权限：本应用用到的全部 macOS 授权集中在这里，点一下弹出系统授权或跳到系统设置对应位置。
/// 页面打开时每 2 秒刷新、回到前台时也刷新（用户在系统设置里勾选后自动变绿）。
struct SystemPermissionsView: View {
    @EnvironmentObject var host: LocalHostModel
    @Environment(\.palette) var p
    @Environment(\.loc) var loc

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(text: loc("settings.page.permissions"), info: loc("perm.page.info"))
            if host.needsPermissions && host.status.remoteEnabled {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(p.warning)
                    Text(loc("local.perm.missing")).font(.system(size: 12.5))
                    Spacer()
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 9).fill(p.warning.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(p.warning.opacity(0.35), lineWidth: 0.8))
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: loc("perm.section.required"))
                row(icon: "rectangle.dashed.badge.record", title: loc("local.perm.screen"), info: loc("local.perm.screen.info"),
                    state: host.screenGranted ? .granted : .missing, actionTitle: loc("perm.grant")) {
                    host.screenRequested = true
                    SystemPermissions.requestScreenRecording()
                }
                if !host.screenGranted && host.screenRequested {
                    relaunchHint
                }
                row(icon: "accessibility", title: loc("local.perm.accessibility"), info: loc("local.perm.accessibility.info"),
                    state: host.accessibilityGranted ? .granted : .missing, actionTitle: loc("perm.grant")) {
                    SystemPermissions.requestAccessibility()
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: loc("perm.section.optional"))
                row(icon: "bell.badge", title: loc("perm.notifications"), info: loc("perm.notifications.info"),
                    state: notificationState, actionTitle: host.notifications == .notDetermined ? loc("perm.grant") : loc("local.perm.open")) {
                    host.requestNotifications()
                }
                row(icon: "internaldrive", title: loc("perm.fullDisk"), info: loc("perm.fullDisk.info"),
                    state: host.fullDiskGranted ? .granted : .optional, actionTitle: loc("local.perm.open")) {
                    SystemPermissions.requestFullDiskAccess()
                }
            }
            if !host.needsPermissions {
                Label(loc("local.perm.allSet"), systemImage: "checkmark.seal.fill").font(.system(size: 13)).foregroundStyle(p.success)
            }
        }
        .onAppear { host.refreshPermissions(); host.watchPermissions(true) }
        .onDisappear { host.watchPermissions(false) }
    }

    private enum RowState { case granted, missing, optional, unavailable }

    private var notificationState: RowState {
        switch host.notifications {
        case .granted: return .granted
        case .unavailable: return .unavailable
        default: return .optional
        }
    }

    /// 屏幕录制在系统设置里勾上后，有的系统版本要重开应用才生效
    private var relaunchHint: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.clockwise.circle").foregroundStyle(p.secondaryText)
            Text(loc("perm.screen.relaunch")).font(.system(size: 12)).foregroundStyle(p.secondaryText)
            Spacer()
            Button(loc("perm.relaunch")) { AppRelaunch.relaunch() }.buttonStyle(SecondaryButtonStyle())
        }
        .padding(.horizontal, 14)
    }

    private func row(icon: String, title: String, info: String, state: RowState, actionTitle: String, action: @escaping () -> Void) -> some View {
        let color: Color = {
            switch state {
            case .granted: return p.success
            case .missing: return p.warning
            case .optional, .unavailable: return p.secondaryText
            }
        }()
        return Card {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 22, weight: .light)).foregroundStyle(color).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 13.5, weight: .semibold))
                        InfoButton(text: info)
                    }
                    Text(stateText(state)).font(.system(size: 12)).foregroundStyle(color)
                }
                Spacer()
                switch state {
                case .granted:
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(p.success)
                case .unavailable:
                    EmptyView()
                case .missing:
                    Button(actionTitle, action: action).buttonStyle(PrimaryButtonStyle())
                case .optional:
                    Button(actionTitle, action: action).buttonStyle(SecondaryButtonStyle())
                }
            }
        }
    }

    private func stateText(_ s: RowState) -> String {
        switch s {
        case .granted: return loc("local.perm.granted")
        case .missing, .optional: return loc("local.perm.notGranted")
        case .unavailable: return loc("perm.unavailable")
        }
    }
}

/// 重新打开本应用：脱离本进程的小脚本等本进程退出后再打开（与升级后重开同一套）
enum AppRelaunch {
    @MainActor static func relaunch() {
        AppUpdate.relaunchAfterExit()
        NSApp.terminate(nil)
    }
}
