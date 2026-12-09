import SwiftUI
import UIKit
import GalaxyKit

/// 设置 › 系统权限：App 实际用到的权限（见 Support/SystemPermissions.swift）、当前状态与「允许 / 去设置」。
/// 回到 App 时刷新（从系统设置改完权限回来）。
struct PermissionsSection: View {
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var listed: [SystemPermission] = SystemPermission.listed
    @State private var statuses: [SystemPermission: SystemPermission.Status] = [:]

    var body: some View {
        Section(loc("perm.title")) {
            ForEach(listed) { perm in row(perm) }
        }
        .galaxyRow()
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        listed = SystemPermission.listed
        var s: [SystemPermission: SystemPermission.Status] = [:]
        for perm in listed { s[perm] = perm.status }
        statuses = s
    }

    private func tileColor(_ perm: SystemPermission) -> Color {
        switch perm {
        case .camera: return Color(uiColor: .systemGray)
        case .photosAdd: return Color(uiColor: .systemOrange)
        case .faceID: return Color(uiColor: .systemGreen)
        case .localNetwork: return Color(uiColor: .systemBlue)
        case .microphone: return Color(uiColor: .systemRed)
        case .speech: return Color(uiColor: .systemIndigo)
        }
    }

    /// 一行：图标块、名称、i（用途），右侧是状态或按钮（与安卓 PermissionRow 一致）
    private func row(_ perm: SystemPermission) -> some View {
        let status = statuses[perm] ?? perm.status
        let action = perm.action(for: status)
        return HStack(spacing: 8) {
            HStack(spacing: 14) {
                IconTile(symbol: perm.icon + (perm == .camera ? ".fill" : ""), color: tileColor(perm))
                Text(loc(perm.titleKey)).foregroundStyle(p.text).lineLimit(1)
            }
            InfoButton(text: loc(perm.useKey) + (perm == .localNetwork ? "\n" + loc("perm.info") : ""), size: 15)
            Spacer(minLength: 8)
            if let action {
                Button(loc(action == .request ? "perm.allow" : "perm.openSettings")) { perform(action, perm) }
                .buttonStyle(action == .request ? AnyButtonStyle(CompactProminentButtonStyle()) : AnyButtonStyle(SecondaryButtonStyle(compact: true)))
            } else if status == .authorized || status == .available || status == .limited {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(p.success)
                    Text(loc("perm.status." + statusKey(status))).foregroundStyle(p.secondaryText).lineLimit(1)
                }
            } else {
                Text(loc("perm.status." + statusKey(status)))
                    .foregroundStyle(statusColor(status))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        // 没授权时整行可点（与安卓一致）
        .contentShape(Rectangle())
        .onTapGesture { if let action { perform(action, perm) } }
    }

    private func perform(_ action: SystemPermission.Action, _ perm: SystemPermission) {
        switch action {
        case .request:
            Task {
                await perm.request()
                refresh()
            }
        case .openSettings:
            SystemPermission.openSettings()
        }
    }

    private func statusKey(_ s: SystemPermission.Status) -> String {
        switch s {
        case .authorized: return "authorized"
        case .limited: return "limited"
        case .denied: return "denied"
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .available: return "available"
        case .notEnrolled: return "notEnrolled"
        case .unavailable: return "unavailable"
        case .unknown: return "system"
        }
    }

    private func statusColor(_ s: SystemPermission.Status) -> Color {
        switch s {
        case .authorized, .limited, .available: return p.success
        case .denied: return p.danger
        case .notDetermined, .unknown: return p.secondaryText
        case .restricted, .notEnrolled, .unavailable: return p.tertiaryText
        }
    }
}

/// 按条件换按钮样式用的类型擦除
struct AnyButtonStyle: ButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: ButtonStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
