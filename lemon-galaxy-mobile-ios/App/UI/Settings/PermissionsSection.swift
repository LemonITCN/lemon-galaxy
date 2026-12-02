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
        Section {
            ForEach(listed) { perm in row(perm) }
        } header: {
            Text(loc("perm.title"))
        } footer: {
            HStack { Spacer(); InfoButton(text: infoText, size: 13) }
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

    private var infoText: String {
        (listed.map { loc("perm.useLine", loc($0.titleKey), loc($0.useKey)) } + [loc("perm.info")]).joined(separator: "\n")
    }

    private func row(_ perm: SystemPermission) -> some View {
        let status = statuses[perm] ?? perm.status
        return HStack(spacing: 10) {
            Label {
                Text(loc(perm.titleKey)).foregroundStyle(p.text).lineLimit(1)
            } icon: {
                Image(systemName: perm.icon).foregroundStyle(p.accent)
            }
            Spacer(minLength: 8)
            Text(loc("perm.status." + statusKey(status)))
                .font(.subheadline)
                .foregroundStyle(statusColor(status))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let action = perm.action(for: status) {
                Button(loc(action == .request ? "perm.allow" : "perm.openSettings")) {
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
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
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
