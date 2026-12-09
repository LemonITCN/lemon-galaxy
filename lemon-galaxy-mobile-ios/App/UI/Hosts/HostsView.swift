import SwiftUI
import GalaxyKit

/// 加密库编辑器。SSH / RDP / 凭据 / 片段 / 设备是整页（AppModel.openEditor 压栈，iPad 在右栏）；
/// 文件夹新建 / 重命名、移动到… 是面板（与安卓的对话框对应）
enum EditorTarget: Identifiable, Hashable {
    static func == (a: EditorTarget, b: EditorTarget) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    /// 是不是整页编辑器（其余是面板）
    var isPage: Bool {
        switch self {
        case .folder, .moveItem, .moveFolder: return false
        default: return true
        }
    }

    case folder(VaultEntry?, parent: String?)
    case ssh(VaultEntry?, folder: String?)
    case rdp(VaultEntry?, folder: String?)
    case credential(VaultEntry?)
    case snippet(VaultEntry?)
    case device(String)
    case moveItem(HostItem)
    case moveFolder(VaultEntry)

    var id: String {
        switch self {
        case .folder(let e, let p): return "folder-\(e?.id ?? "new")-\(p ?? "")"
        case .ssh(let e, let f): return "ssh-\(e?.id ?? "new")-\(f ?? "")"
        case .rdp(let e, let f): return "rdp-\(e?.id ?? "new")-\(f ?? "")"
        case .credential(let e): return "cred-\(e?.id ?? "new")"
        case .snippet(let e): return "snip-\(e?.id ?? "new")"
        case .device(let d): return "device-" + d
        case .moveItem(let i): return "move-" + i.key
        case .moveFolder(let f): return "movef-" + f.id
        }
    }
}

struct HostsView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var sessions: SessionStore
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var query = ""
    @State private var favoritesOnly = false
    @State private var tag: String?
    @State private var editor: EditorTarget?
    @State private var detail: DetailTarget?
    @State private var confirm: ConfirmAction?

    struct DetailTarget: Identifiable {
        let item: HostItem
        var id: String { item.key }
    }

    struct ConfirmAction: Identifiable {
        let id = UUID()
        let title: String
        let message: String
        let button: String
        let action: () -> Void
    }

    var body: some View {
        List {
            Section {
                // 筛选胶囊（与安卓一致）：全部、收藏、#标签；和下面的列表之间只留小间距
                filterChips
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 2, trailing: 0))
            }
            .tightSectionSpacing()
            hostsSection
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .searchable(text: $query, prompt: loc("hosts.search"))
        .refreshable { do { try await account.refreshDevices() } catch { app.showError(error) } }
        .navigationTitle(loc("nav.hosts"))
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) { connectionState }
            ToolbarItemGroup(placement: .primaryAction) {
                addMenu
                moreMenu
            }
        }
        .onAppear { account.setLanDiscovery(true) }
        .onDisappear { account.setLanDiscovery(false) }
        // 面板式的编辑：文件夹新建 / 重命名、移动到…（整页编辑器走 app.openEditor）
        .sheet(item: $editor) { target in
            EditorSheet(target: target)
                .environmentObject(app)
                .environmentObject(account)
        }
        .sheet(item: $detail) { t in
            // 点设备：安卓式详情面板（信息、动作、远程开机、升级、编辑 / 收藏 / 移动 / 移除）
            if case .device(let d, _) = t.item {
                DeviceDetailSheet(
                    deviceId: d.id,
                    onEdit: { later { open(.device(d.id)) } },
                    onMove: { later { editor = .moveItem(t.item) } },
                    onRemove: { later { confirmRemove(t.item) } }
                )
                .environmentObject(app)
                .environmentObject(account)
            }
        }
        .alert(confirm?.title ?? "", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }), presenting: confirm) { c in
            Button(c.button, role: .destructive) { c.action() }
            Button(loc("common.cancel"), role: .cancel) {}
        } message: { c in Text(c.message) }
    }

    private var connectionState: some View {
        HStack(spacing: 6) {
            switch account.clientState {
            case .online: StatusDot(color: p.success, size: 7)
            case .connecting: ProgressView().controlSize(.mini)
            case .offline: StatusDot(color: p.warning, size: 7)
            case .loggedOut: StatusDot(color: p.offline, size: 7)
            }
            if account.clientState != .online {
                Text(loc("state." + stateKey)).font(.caption).foregroundStyle(p.secondaryText)
            }
        }
    }

    private var stateKey: String {
        switch account.clientState {
        case .online: return "online"
        case .connecting: return "connecting"
        case .offline: return "offline"
        case .loggedOut: return "loggedOut"
        }
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { favoritesOnly = false; tag = nil } label: { TagChip(text: loc("hosts.filter.all"), selected: !favoritesOnly && tag == nil) }
                Button { favoritesOnly.toggle() } label: { TagChip(text: loc("hosts.filter.favorites"), selected: favoritesOnly, icon: "star.fill", iconColor: p.warning) }
                ForEach(HostTree.allTags(account.hosts), id: \.self) { t in
                    Button { tag = tag == t ? nil : t } label: { TagChip(text: "#" + t, selected: tag == t) }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 2)
        }
    }

    private var addMenu: some View {
        Menu {
            Button { open(.ssh(nil, folder: nil)) } label: { Label(loc("add.ssh"), systemImage: "terminal") }
            Button { open(.rdp(nil, folder: nil)) } label: { Label(loc("add.rdp"), systemImage: "display") }
            Button { editor = .folder(nil, parent: nil) } label: { Label(loc("add.folder"), systemImage: "folder.badge.plus") }
            Divider()
            Button { app.assistShown = true } label: { Label(loc("add.assist"), systemImage: "person.badge.key") }
            // 扫码登录别的设备（原来导航栏上单独的扫码按钮，与安卓一致并进加号菜单）
            Button { app.startQrScan() } label: { Label(loc("add.scanLogin"), systemImage: "qrcode.viewfinder") }
        } label: { Image(systemName: "plus") }
        .accessibilityLabel(loc("hosts.add"))
    }

    /// 「更多」：凭据、片段、已知主机各是一页，就地压栈（iPhone 压进主机页，iPad 进右栏；栈顶已是保管库页时替换）
    private var moreMenu: some View {
        Menu {
            Button { app.openVault(.credentials) } label: { Label(loc("hosts.page.credentials"), systemImage: "key") }
            Button { app.openVault(.snippets) } label: { Label(loc("hosts.page.snippets"), systemImage: "chevron.left.forwardslash.chevron.right") }
            Button { app.openVault(.knownHosts) } label: { Label(loc("hosts.page.knownHosts"), systemImage: "checkmark.shield") }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel(loc("hosts.more"))
    }

    // MARK: 主机树

    @ViewBuilder private var hostsSection: some View {
        let rows = HostTree.rows(account.hosts, query: query, tag: tag, favoritesOnly: favoritesOnly)
        if !account.rdpForwards.isEmpty {
            Section {
                ForEach(account.rdpForwards) { f in
                    RdpForwardRow(forward: f).galaxyRow()
                }
            } header: {
                HStack {
                    Text(loc("rdp.forwards"))
                    Spacer()
                    if account.rdpForwards.count > 1 {
                        Button(loc("rdp.stopAll")) { account.closeAllRdp() }
                            .font(.footnote.weight(.semibold)).foregroundStyle(p.danger).textCase(nil)
                    }
                }
            } footer: {
                HStack { Spacer(); InfoButton(text: loc("rdp.suspendInfo"), size: 13) }
            }
        }
        if rows.isEmpty {
            // 有任何筛选（搜索词、收藏、标签）时是「没有匹配的结果」，否则是「还没有设备」（与安卓一致）
            let filtered = !query.trimmingCharacters(in: .whitespaces).isEmpty || favoritesOnly || tag != nil
            EmptyState(icon: filtered ? "magnifyingglass" : "server.rack", title: loc(filtered ? "search.empty" : "hosts.empty"))
                .listRowBackground(Color.clear)
        } else {
            Section {
                ForEach(rows) { row in
                    if let f = row.folder {
                        FolderRow(row: row)
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { account.setFolderExpanded(f, !row.expanded) } }
                            .contextMenu { folderMenu(f, name: row.folderName) }
                            .galaxyRow()
                    } else if let item = row.item {
                        HostRow(item: item, depth: row.depth, path: row.path)
                            .contentShape(Rectangle())
                            .onTapGesture { activate(item) }
                            .contextMenu { itemMenu(item) }
                            // 只从右往左滑：右侧露出「收藏」「编辑」（与安卓一致）。吸附全开 / 收回、同一时间只开一行是系统行为；
                            // 不要整行滑到底直接触发，免得误点
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                // 写在前面的在最右边：从左到右是「收藏」「编辑」
                                Button { edit(item) } label: { Label(loc("common.edit"), systemImage: "pencil") }.tint(p.accent)
                                Button { Task { do { try await account.toggleFavorite(item) } catch { app.showError(error) } } } label: {
                                    Label(loc(item.favorite ? "action.unfavorite" : "action.favorite"), systemImage: item.favorite ? "star.slash" : "star")
                                }
                                .tint(p.warning)
                            }
                            // iPad：当前打开着的终端 / 文件 / 远程桌面对应的那一行高亮（与安卓平板一致）
                            .listRowBackground(isSelected(item) ? p.accent.opacity(0.16) : p.card)
                    }
                }
            } footer: {
                HStack(spacing: 4) {
                    Spacer()
                    InfoButton(text: loc("status.info"), size: 13)
                }
            }
        }
    }

    private func activate(_ item: HostItem) {
        switch item {
        case .device:
            // 设备：详情面板（离线时面板里有远程开机）
            detail = DetailTarget(item: item)
        case .ssh(let e):
            app.openTerminal(.ssh(e.id))
        case .rdp(let e):
            app.openRdp(e.id)
        }
    }

    /// 编辑：整页的压栈（iPad 进右栏），文件夹 / 移动弹面板
    private func open(_ t: EditorTarget) {
        if t.isPage { app.openEditor(t) } else { editor = t }
    }

    private func isSelected(_ item: HostItem) -> Bool {
        guard app.splitLayout, let t = app.selectedTarget else { return false }
        switch item {
        case .device(let d, _): return t == .device(d.id)
        case .ssh(let e): return t == .ssh(e.id)
        case .rdp: return false
        }
    }

    /// 面板收起后再弹下一个
    private func later(_ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: action)
    }

    private func confirmRemove(_ item: HostItem) {
        guard case .device(let d, _) = item else { return }
        confirm = ConfirmAction(title: loc("action.removeDevice"), message: loc("device.removeMessage", item.title), button: loc("common.remove")) {
            Task { do { try await account.removeDevice(d.id) } catch { app.showError(error) } }
        }
    }

    static func isOffline(_ item: HostItem) -> Bool {
        if case .device(let d, _) = item { return !(d.online || d.lanSeen) }
        return false
    }

    private func edit(_ item: HostItem) {
        switch item {
        case .device(let d, _): open(.device(d.id))
        case .ssh(let e): open(.ssh(e, folder: e.folderId))
        case .rdp(let e): open(.rdp(e, folder: e.folderId))
        }
    }

    @ViewBuilder private func itemMenu(_ item: HostItem) -> some View {
        ConnectButtons(item: item)
        Divider()
        Button { edit(item) } label: { Label(loc("common.edit"), systemImage: "pencil") }
        Button { editor = .moveItem(item) } label: { Label(loc("action.move"), systemImage: "folder") }
        Button { Task { do { try await account.toggleFavorite(item) } catch { app.showError(error) } } } label: {
            Label(loc(item.favorite ? "action.unfavorite" : "action.favorite"), systemImage: item.favorite ? "star.slash" : "star")
        }
        Divider()
        if case .device(let d, _) = item {
            Button(role: .destructive) {
                confirm = ConfirmAction(title: loc("action.removeDevice"), message: loc("device.removeMessage", item.title), button: loc("common.remove")) {
                    Task { do { try await account.removeDevice(d.id) } catch { app.showError(error) } }
                }
            } label: { Label(loc("action.removeDevice"), systemImage: "trash") }
        } else if let e = item.vaultEntry {
            Button(role: .destructive) {
                confirm = ConfirmAction(title: loc("common.delete"), message: loc("vault.deleteMessage", item.title), button: loc("common.delete")) {
                    Task { do { try await account.delete(e.id) } catch { app.showError(error) } }
                }
            } label: { Label(loc("common.delete"), systemImage: "trash") }
        }
    }

    /// 文件夹长按菜单（与安卓一致）：重命名文件夹、新建文件夹、在此新建 SSH 主机、移动到… ─ 删除
    @ViewBuilder private func folderMenu(_ f: VaultEntry, name: String) -> some View {
        Button { open(.folder(f, parent: f.folderId)) } label: { Label(loc("folder.rename"), systemImage: "pencil") }
        Button { open(.folder(nil, parent: f.id)) } label: { Label(loc("folder.new"), systemImage: "folder.badge.plus") }
        Button { open(.ssh(nil, folder: f.id)) } label: { Label(loc("folder.newSshHere"), systemImage: "terminal") }
        Button { open(.moveFolder(f)) } label: { Label(loc("action.move"), systemImage: "folder") }
        Divider()
        Button(role: .destructive) {
            confirm = ConfirmAction(title: loc("common.delete"), message: loc("folder.deleteMessage", name), button: loc("common.delete")) {
                Task { do { try await account.delete(f.id) } catch { app.showError(error) } }
            }
        } label: { Label(loc("common.delete"), systemImage: "trash") }
    }
}

/// 连接方式（点设备弹出、长按菜单里也有）
struct ConnectButtons: View {
    let item: HostItem
    @EnvironmentObject var app: AppModel
    @Environment(\.loc) private var loc

    var body: some View {
        switch item {
        case .device(let d, _):
            if d.online || d.lanSeen {
                deviceButtons(d)
            } else if app.account.canWake(d.id) {
                // 离线设备只能远程开机（连接类操作连不上）
                Button { Task { await app.wake(d.id) } } label: { Label(loc("wake.action"), systemImage: "power") }
                    .disabled(app.waking.contains(d.id))
            }
        case .ssh(let e):
            Button { app.openTerminal(.ssh(e.id)) } label: { Label(loc("action.terminal"), systemImage: "terminal") }
            Button { app.openFiles(.ssh(e.id)) } label: { Label(loc("action.files"), systemImage: "folder") }
        case .rdp(let e):
            Button { app.openRdp(e.id) } label: { Label(loc("action.remoteDesktop"), systemImage: "display") }
        }
    }

    @ViewBuilder private func deviceButtons(_ d: DeviceInfo) -> some View {
        if d.platform == .windows || d.platform == .macos || d.platform == .linux {
            Button { app.openRemoteDesktop(d.id) } label: { Label(loc("action.remoteDesktop"), systemImage: "display") }
        }
        Button { app.openTerminal(.device(d.id)) } label: { Label(loc("action.terminal"), systemImage: "terminal") }
        Button { app.openFiles(.device(d.id)) } label: { Label(loc("action.files"), systemImage: "folder") }
    }
}

struct FolderRow: View {
    let row: TreeRow
    @Environment(\.palette) private var p
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(p.tertiaryText)
                .rotationEffect(.degrees(row.expanded ? 90 : 0))
                .frame(width: 12)
            Image(systemName: row.expanded ? "folder.fill" : "folder")
                .foregroundStyle(row.folderColor.map { Color(hex: $0) } ?? p.accent)
            Text(row.folderName).font(.body.weight(.semibold)).foregroundStyle(p.text)
            Spacer()
            Text("\(row.count)").font(.footnote.monospacedDigit()).foregroundStyle(p.tertiaryText)
        }
        .padding(.leading, CGFloat(row.depth) * 18)
        .padding(.vertical, 2)
    }
}

struct HostRow: View {
    let item: HostItem
    var depth = 0
    var path: String?
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        HStack(spacing: 12) {
            PlatformBadge(symbol: symbol, tint: tint)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(item.title).font(.body.weight(.medium)).foregroundStyle(p.text).lineLimit(1)
                    if item.favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(p.warning) }
                    if case .device(let d, _) = item { upgradeChip(d) }
                }
                HStack(spacing: 6) {
                    if case .device = item { StatusDot(color: statusColor, size: 6) }
                    Text(subtitle).font(.caption).foregroundStyle(p.secondaryText).lineLimit(1)
                }
                if case .ssh(let e) = item, let via = SshVia.text(e.data, hosts: account.hosts, loc: loc) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.branch").font(.caption2)
                        Text(via).font(.caption2).lineLimit(1)
                    }
                    .foregroundStyle(p.tertiaryText)
                }
                if let path {
                    HStack(spacing: 4) {
                        Image(systemName: "folder").font(.caption2)
                        Text(path).font(.caption2).lineLimit(1)
                    }
                    .foregroundStyle(p.tertiaryText)
                }
            }
            Spacer(minLength: 4)
            if !item.tags.isEmpty {
                Text(item.tags.prefix(2).joined(separator: " · ")).font(.caption2).foregroundStyle(p.tertiaryText).lineLimit(1)
            }
        }
        .padding(.leading, CGFloat(depth) * 18)
        .padding(.vertical, 2)
        .opacity(dimmed ? 0.55 : 1)
    }

    private var dimmed: Bool {
        if case .device(let d, _) = item { return !(d.online || d.lanSeen) }
        return false
    }

    /// 远程升级的小标记（与安卓一致）：升级中（下载中且知道总大小时带百分比）/ 正在重启 / 已升级 / 升级失败 / 可升级。
    /// 状态经 GalaxyAccount.shownUpgrade：被控端经服务器报的优先（谁发起的都有），没有时用本机跟踪的
    @ViewBuilder private func upgradeChip(_ d: DeviceInfo) -> some View {
        if let badge = DeviceUpgrade.badge(d, shown: account.shownUpgrade(d)) {
            let (text, color) = chipStyle(badge)
            Text(text)
                .font(.caption2.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(color)
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(Capsule().fill(color.opacity(0.12)))
                .fixedSize()
        }
    }

    private func chipStyle(_ badge: UpgradeBadgeKind) -> (String, Color) {
        switch badge {
        case .busy(let percent): return (percent.map { loc("upgrade.badge.percent", $0) } ?? loc("upgrade.badge.busy"), p.accent)
        case .restarting: return (loc("upgrade.badge.restarting"), p.accent)
        case .done: return (loc("upgrade.badge.done"), p.success)
        case .failed: return (loc("upgrade.badge.failed"), p.danger)
        case .available: return (loc("upgrade.badge"), p.accent)
        }
    }

    private var symbol: String {
        switch item {
        case .device(let d, _): return Icons.platform(d.platform)
        case .ssh: return "terminal"
        case .rdp: return "display"
        }
    }

    private var tint: Color {
        switch item {
        case .device(let d, _): return d.online || d.lanSeen ? p.accent : p.offline
        case .ssh: return p.success
        case .rdp: return p.info
        }
    }

    private var statusColor: Color {
        guard case .device(let d, _) = item else { return p.offline }
        if d.online { return p.success }
        if d.lanSeen { return p.lan }
        return p.offline
    }

    private var subtitle: String {
        switch item {
        case .device(let d, _):
            let state = d.online ? loc("status.online") : (d.lanSeen ? loc("status.lan") : loc("status.lastSeen", Fmt.relative(d.lastSeenAt)))
            return state + " · " + d.osVersion
        default:
            return item.subtitle
        }
    }
}
