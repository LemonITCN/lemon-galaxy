import SwiftUI
import GalaxyKit

/// 点设备弹出的详情面板（与安卓 HostActionsContent 一致）：头部信息、主机名 / 架构 / 版本标签、
/// 远程桌面 / 终端 / 文件 / AI 动作方块、离线时的远程开机、升级卡片，最后是编辑 / 收藏 / 移动 / 移除。
struct DeviceDetailSheet: View {
    let deviceId: String
    var onEdit: () -> Void
    var onMove: () -> Void
    var onRemove: () -> Void
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var wakeMessage: String?
    @State private var wakeOk = false

    var body: some View {
        NavigationStack {
            if let d = account.device(deviceId) {
                content(d)
            } else {
                EmptyState(icon: "desktopcomputer", title: loc("device.offline"))
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func content(_ d: DeviceInfo) -> some View {
        let item = HostTree.items(account.hosts).first { if case .device(let x, _) = $0 { return x.id == d.id }; return false }
        let reachable = d.online || d.lanSeen
        let favorite = item?.favorite ?? false
        return List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 14) {
                        ZStack(alignment: .bottomTrailing) {
                            PlatformBadge(symbol: Icons.platform(d.platform), tint: reachable ? p.accent : p.offline, size: 48)
                            StatusDot(color: d.online ? p.success : (d.lanSeen ? p.lan : p.offline), size: 11)
                                .overlay(Circle().stroke(p.card, lineWidth: 2))
                                .offset(x: 2, y: 2)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.deviceName(d.id)).font(.headline).foregroundStyle(p.text).lineLimit(1)
                            Text(statusText(d) + " · " + d.osVersion).font(.subheadline).foregroundStyle(p.secondaryText).lineLimit(2)
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            chip(d.hostname)
                            chip(d.arch)
                            chip("v" + d.appVersion)
                            ForEach(item?.tags ?? [], id: \.self) { chip("#" + $0) }
                        }
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            Section {
                HStack(spacing: 10) {
                    if d.platform == .windows || d.platform == .macos || d.platform == .linux {
                        tile("display", loc("action.remoteDesktop"), enabled: reachable) { go { app.openRemoteDesktop(d.id) } }
                    }
                    tile("terminal", loc("action.terminal"), enabled: reachable) { go { app.openTerminal(.device(d.id)) } }
                    tile("folder", loc("action.files"), enabled: reachable) { go { app.openFiles(.device(d.id)) } }
                    tile("sparkles", loc("action.ai"), enabled: reachable) { go { app.openAI([AgentTarget(kind: .device, id: d.id)]) } }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                if !reachable {
                    Text(loc("device.offline")).font(.footnote).foregroundStyle(p.secondaryText)
                        .listRowBackground(Color.clear)
                    // 升级途中对方重启离线是正常的（不管谁发起的），不提供远程开机
                    if account.canWake(d.id) && account.shownUpgrade(d)?.inProgress != true {
                        wakeRow(d)
                    }
                }
            }
            if UpgradeCard.shown(d, account: account) {
                Section { UpgradeCard(device: d) }.galaxyRow()
            }
            Section {
                Button { dismiss(); onEdit() } label: { Label(loc("common.edit"), systemImage: "pencil") }
                Button {
                    guard let item else { return }
                    Task { do { try await account.toggleFavorite(item) } catch { app.showError(error) } }
                } label: { Label(loc(favorite ? "action.unfavorite" : "action.favorite"), systemImage: favorite ? "star.fill" : "star") }
                Button { dismiss(); onMove() } label: { Label(loc("action.move"), systemImage: "folder") }
                Button(role: .destructive) { dismiss(); onRemove() } label: { Label(loc("action.removeDevice"), systemImage: "trash") }
            }
            .galaxyRow()
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .compactSheetList()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(loc("common.close"))
            }
        }
    }

    private func go(_ action: @escaping () -> Void) {
        dismiss()
        // 面板收起后再打开（同一时间只能弹一个全屏层）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: action)
    }

    private func statusText(_ d: DeviceInfo) -> String {
        d.online ? loc("status.online") : (d.lanSeen ? loc("status.lan") : loc("status.lastSeen", Fmt.relative(d.lastSeenAt)))
    }

    private func chip(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(p.secondaryText)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(p.elevated))
    }

    private func tile(_ symbol: String, _ title: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                // 图标统一放在同样大小的框里：各符号自带高度不同（sparkles 偏高），否则四块高低不齐
                Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(p.accent)
                    .frame(width: 30, height: 26)
                Text(title).font(.caption.weight(.medium)).foregroundStyle(p.text).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, minHeight: 74)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(p.card))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    private func wakeRow(_ d: DeviceInfo) -> some View {
        let busy = app.waking.contains(d.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    Task {
                        let r = await app.wake(d.id)
                        if !r.message.isEmpty { wakeOk = r.ok; wakeMessage = r.message }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView() } else { Image(systemName: "power") }
                        Text(loc("wake.action"))
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(busy)
                InfoButton(text: loc("wake.info"))
            }
            if let wakeMessage {
                Label(wakeMessage, systemImage: wakeOk ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(wakeOk ? p.success : p.danger)
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
    }
}

/// 详情里的升级卡片（与安卓 UpgradeCard 一致），放在 List 的 Section 里，占一到两行（两行之间由列表画分隔线）：
/// 第一行版本图标、「新版本 x / 当前版本 y」、右侧「升级被控端」（进行中不可点，失败后变「重试」）；
/// 有状态时第二行：进行中显示四步（下载 → 安装 → 重启 → 以新版本上线）、进度文字（「升级到 x · 正在下载 … · 约剩 9 秒」）
/// 与下载进度条；完成、失败、已是最新、离线各一行带图标的说明。
/// 显示的状态经 GalaxyAccount.shownUpgrade：被控端经服务器报的优先（谁发起的都有），没有时用本机跟踪的。点了直接开始（不再确认）
struct UpgradeCard: View {
    let device: DeviceInfo
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    /// 详情里要不要显示：能被控，且有新版本或有要显示的升级状态
    static func shown(_ d: DeviceInfo, account: GalaxyAccount) -> Bool {
        DeviceUpgrade.supported(d) && (!d.updateVersion.isEmpty || account.shownUpgrade(d) != nil)
    }

    var body: some View {
        let state = account.shownUpgrade(device)
        let hasUpdate = !device.updateVersion.isEmpty
        let running = state?.inProgress == true
        HStack(spacing: 12) {
            IconTile(symbol: iconName(state), color: iconColor(state))
            VStack(alignment: .leading, spacing: 2) {
                Text(hasUpdate ? loc("upgrade.available", device.updateVersion) : loc("upgrade.currentTitle", device.appVersion))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
                if hasUpdate {
                    Text(loc("upgrade.current", device.appVersion)).font(.footnote).foregroundStyle(p.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if hasUpdate || running || isFailed(state) {
                Button(loc(isFailed(state) ? "upgrade.retry" : "upgrade.action")) { account.upgradeDevice(device.id) }
                    .buttonStyle(CompactProminentButtonStyle())
                    .disabled(!account.canStartUpgrade(device))
            } else {
                InfoButton(text: loc("upgrade.info"))
            }
        }
        .padding(.vertical, 4)
        if let line = statusLine(state, hasUpdate: hasUpdate) {
            VStack(alignment: .leading, spacing: 10) {
                if running { UpgradeSteps(current: DeviceUpgrade.step(device, shown: state)) }
                HStack(alignment: .top, spacing: 8) {
                    Group {
                        if running {
                            ProgressView().controlSize(.small)
                        } else if let icon = line.icon {
                            Image(systemName: icon).font(.footnote).foregroundStyle(line.color)
                        }
                    }
                    .frame(width: 16, height: 18)
                    Text(line.text).font(.footnote).monospacedDigit().foregroundStyle(line.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // 下载进度条（服务器报的下载中、知道总大小时）
                if running, let progress = DeviceUpgrade.progress(device) {
                    ProgressView(value: progress).progressViewStyle(.linear).tint(p.accent)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func isFailed(_ s: DeviceUpgrade?) -> Bool {
        if case .failed = s { return true }
        return false
    }

    private struct Line {
        let text: String
        let color: Color
        var icon: String?
    }

    private func statusLine(_ s: DeviceUpgrade?, hasUpdate: Bool) -> Line? {
        switch s {
        case .requesting(let v)?, .installing(let v)?:
            // 对方报的进度（下载多少、速度、剩余时间、正在安装）：「升级到 x · 正在下载 … · 约剩 9 秒」
            if let detail = account.shownUpgradeDetail(device) {
                var parts: [String] = []
                if !v.isEmpty { parts.append(loc("upgrade.installingTo", v)) }
                parts.append(detail.text)
                if detail.etaSecs > 0 { parts.append(loc("upgrade.eta", etaText(detail.etaSecs))) }
                return Line(text: parts.joined(separator: " · "), color: p.secondaryText)
            }
            return Line(text: v.isEmpty ? loc("upgrade.installingPlain") : loc("upgrade.installing", v), color: p.secondaryText)
        case .restarting?:
            return Line(text: loc("upgrade.restarting"), color: p.secondaryText)
        case .done(let v)?:
            return Line(text: loc("upgrade.done", v), color: p.success, icon: "checkmark.circle.fill")
        case .upToDate(let v)?:
            return Line(text: v.isEmpty ? loc("upgrade.upToDatePlain") : loc("upgrade.upToDate", v), color: p.secondaryText, icon: "checkmark.circle")
        case .failed(let e)?:
            return Line(text: loc("upgrade.failed", e), color: p.danger, icon: "exclamationmark.triangle.fill")
        case nil:
            // 离线时按钮不可用：说明要在线
            return hasUpdate && !device.online ? Line(text: loc("upgrade.needOnline"), color: p.secondaryText, icon: "powersleep") : nil
        }
    }

    /// 剩余时间：不到一分钟按秒，否则按分钟（向上取整）
    private func etaText(_ secs: UInt32) -> String {
        let e = DeviceUpgrade.eta(secs)
        return loc(e.minutes ? "upgrade.eta.minutes" : "upgrade.eta.seconds", e.value)
    }

    private func iconName(_ s: DeviceUpgrade?) -> String {
        switch s {
        case .done?, .upToDate?: return "checkmark"
        default: return "arrow.up"
        }
    }

    private func iconColor(_ s: DeviceUpgrade?) -> Color {
        switch s {
        case .done?: return p.success
        case .upToDate?: return Color(uiColor: .systemGray)
        default: return p.accent
        }
    }
}

/// 升级的四步：下载 → 安装 → 重启 → 以新版本上线；当前那步高亮，做完的打勾（current 见 DeviceUpgrade.step）
struct UpgradeSteps: View {
    let current: Int
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let names = [loc("upgrade.step.download"), loc("upgrade.step.install"), loc("upgrade.step.restart"), loc("upgrade.step.online")]
        HStack(spacing: 0) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, name in
                if i > 0 {
                    Rectangle().fill(i <= current ? p.accent : Color(uiColor: .separator))
                        .frame(minWidth: 6, maxWidth: .infinity).frame(height: 1)
                        .padding(.horizontal, 6)
                }
                HStack(spacing: 4) {
                    Image(systemName: i < current ? "checkmark.circle.fill" : (i == current ? "circle.inset.filled" : "circle"))
                        .font(.caption)
                        .foregroundStyle(i <= current ? p.accent : p.tertiaryText)
                    Text(name).font(.caption.weight(i == current ? .semibold : .regular))
                        .foregroundStyle(i == current ? p.text : p.secondaryText)
                        .lineLimit(1).fixedSize()
                }
            }
        }
    }
}

/// SSH 主机的连接路径文字：直连 / 经设备 X / 经 SSH 主机 Y（与安卓 sshViaText 一致，按条目里配置的跳转推断）。
enum SshVia {
    static func text(_ data: VaultData, hosts: HostsData, loc: Strings) -> String? {
        guard case let .sshHost(_, _, _, _, _, jumpDeviceId, jumpHostId, _, _, _, _) = data else { return nil }
        if let d = jumpDeviceId, !d.isEmpty { return loc("ssh.viaDevice", hosts.deviceName(d)) }
        if let h = jumpHostId, !h.isEmpty { return loc("ssh.viaHost", hosts.sshLabel(h)) }
        return loc("ssh.viaDirect")
    }
}
