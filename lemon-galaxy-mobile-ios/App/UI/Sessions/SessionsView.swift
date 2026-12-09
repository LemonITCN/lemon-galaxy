import SwiftUI
import GalaxyKit

/// 打开中的会话（终端 / 远程桌面）。iPhone 上是全屏层（可以收起，会话照常运行）；iPad 上放在分栏的详情区。
struct SessionsView: View {
    @EnvironmentObject var app: AppModel
    @ObservedObject var store: SessionStore
    /// iPhone：收起全屏层
    var onMinimize: (() -> Void)?
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        if let item = store.active {
            switch item {
            case .terminal(let t):
                TerminalPage(session: t, store: store, onMinimize: onMinimize)
                    .id(t.id)
            case .remote(let r):
                RemoteScreen(session: r, onMinimize: onMinimize)
                    .id(r.id)
            }
        } else {
            EmptyState(icon: "rectangle.stack", title: loc("session.none"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(p.background)
        }
    }
}

/// 终端页：顶栏、多会话时的标签条、终端。顶栏与键条跟着终端实际配色（含 SSH 主机单独配色）的深浅走，和终端连成一体（与安卓一致）
struct TerminalPage: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var store: SessionStore
    var onMinimize: (() -> Void)?
    @EnvironmentObject var app: AppModel

    var body: some View {
        let dark = session.theme.dark
        VStack(spacing: 0) {
            TerminalTopBar(session: session, store: store, onMinimize: onMinimize)
            TerminalTabStrip(store: store, active: session)
            TerminalScreen(session: session)
        }
        .background(session.theme.bgColor.ignoresSafeArea())
        // 外壳把会话放进导航栈（从终端进文件就地压栈）时不显示导航栏
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.palette, Palettes.make(app.settings.palette, dark: dark))
    }
}

/// 终端顶栏（与安卓一致）：返回 ｜ 居中两行（标题 + 连接路径）｜ [会话][⋯]。关闭会话在 ⋯ 菜单里（断开保留会话 / 结束会话）。
/// 标题在打开了多个会话时可以点开切换终端与远程桌面（iOS 独有，保留）
struct TerminalTopBar: View {
    @ObservedObject var session: TerminalSession
    @ObservedObject var store: SessionStore
    var onMinimize: (() -> Void)?
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var sessionsPanel = false
    @State private var confirmKill = false

    var body: some View {
        ZStack {
            HStack(spacing: 10) {
                if let onMinimize {
                    Button(action: onMinimize) {
                        Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .galaxyGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("common.back"))
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { sessionsPanel = true } label: {
                        Image(systemName: "list.bullet").font(.system(size: 16, weight: .medium)).frame(width: 40, height: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("terminal.sessions"))
                    actionsMenu
                }
                .padding(.horizontal, 2)
                .galaxyGlass(in: Capsule())
            }
            VStack(spacing: 1) {
                title
                TerminalPathLine(session: session)
            }
            .padding(.horizontal, onMinimize == nil ? 100 : 104)
        }
        .foregroundStyle(p.text)
        .padding(.horizontal, 12)
        .frame(height: 56)
        .sheet(isPresented: $sessionsPanel) {
            RemoteSessionsSheet(target: session.target, store: store)
                .environmentObject(app)
                .environment(\.palette, p)
        }
        .alert(loc("terminal.killTitle"), isPresented: $confirmKill) {
            Button(loc("common.cancel"), role: .cancel) {}
            Button(loc("terminal.kill"), role: .destructive) { store.close(session.id, kill: true) }
        } message: {
            Text(loc("terminal.killMessage"))
        }
    }

    @ViewBuilder private var title: some View {
        let text = Text(session.title).font(.headline).lineLimit(1).truncationMode(.middle)
        if store.items.count > 1 {
            Menu {
                ForEach(store.items) { item in
                    Button {
                        store.activeId = item.id
                    } label: {
                        Label(store.title(item), systemImage: item.id == store.active?.id ? "checkmark" : item.icon)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    text
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(p.secondaryText)
                }
            }
            .buttonStyle(.plain)
        } else {
            text
        }
    }

    /// ⋯ 菜单（顺序与安卓一致）：粘贴、片段、放大字号、缩小字号（点完不收起）、输入框 ｜ 文件 ｜ 新建会话、重新连接（连接中置灰）、断开（保留会话，只限设备）、结束会话（要确认）
    private var actionsMenu: some View {
        Menu {
            Section {
                Button { session.paste() } label: { Label(loc("common.paste"), systemImage: "doc.on.clipboard") }
                Button { session.onShowSnippets?() } label: { Label(loc("terminal.snippets"), systemImage: "chevron.left.forwardslash.chevron.right") }
                Button { session.setFontSize(session.fontSize + 1) } label: { Label(loc("terminal.larger"), systemImage: "plus.magnifyingglass") }
                    .keepsMenuOpen()
                Button { session.setFontSize(session.fontSize - 1) } label: { Label(loc("terminal.smaller"), systemImage: "minus.magnifyingglass") }
                    .keepsMenuOpen()
                Toggle(isOn: $session.inputBox) { Text(loc("terminal.inputBox")) }
            }
            Section {
                // 从终端进文件：就地压栈、返回回到终端由外壳负责（见 AppModel.openFiles 的调用点）
                Button { app.openFiles(session.target) } label: { Label(loc("action.files"), systemImage: "folder") }
            }
            Section {
                Button { app.openTerminal(session.target, ask: false) } label: { Label(loc("terminal.newSession"), systemImage: "plus") }
                Button { session.reconnect() } label: { Label(loc("terminal.reconnect"), systemImage: "arrow.clockwise") }
                    .disabled(session.status == .connecting)
                if !session.isSsh {
                    Button { store.close(session.id, kill: false) } label: { Label(loc("terminal.detach"), systemImage: "personalhotspot.slash") }
                }
                Button(role: .destructive) { confirmKill = true } label: { Label(loc("terminal.kill"), systemImage: "power") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).frame(width: 40, height: 40)
        }
        .accessibilityLabel(loc("terminal.more"))
    }
}

private extension View {
    /// 菜单项点完不收起菜单（iOS 16.4 起）
    @ViewBuilder func keepsMenuOpen() -> some View {
        if #available(iOS 16.4, *) { menuActionDismissBehavior(.disabled) } else { self }
    }
}

/// 标题下的连接路径（与安卓一致）：状态点 + 局域网 / 直连 / 中转（SSH 显示「SSH · 经由」）+ 往返延迟 + 目标名，i 里说明。
/// 设备会话长按路径说明具体怎么走（iOS 独有，保留）
struct TerminalPathLine: View {
    @ObservedObject var session: TerminalSession
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        if !session.isSsh, let d = session.target.deviceId, let peer = app.account.existingPeer(d) {
            PeerLine(peer: peer, target: targetSuffix).pathHintOnLongPress(peer)
        } else {
            line(session.isSsh ? sshLabel : "—", color: session.isSsh ? p.success : p.offline, rtt: "")
        }
    }

    private var sshLabel: String {
        var s = loc("path.ssh")
        if let h = session.target.sshHostId, let e = app.account.entry(h),
           let via = SshVia.text(e.data, hosts: app.account.hosts, loc: loc) {
            s += "  ·  " + via
        }
        return s
    }

    private var targetSuffix: String {
        let name = app.targetName(session.target)
        return name != session.title ? "  ·  " + name : ""
    }

    fileprivate func line(_ label: String, color: Color, rtt: String) -> some View {
        Self.row(label + rtt + targetSuffix, color: color, p: p, loc: loc)
    }

    fileprivate static func row(_ text: String, color: Color, p: Palette, loc: Strings) -> some View {
        HStack(spacing: 5) {
            StatusDot(color: color, size: 6)
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(p.secondaryText).lineLimit(1)
            InfoButton(text: loc("path.info"), size: 12)
        }
    }

    private struct PeerLine: View {
        @ObservedObject var peer: PeerConnection
        let target: String
        @Environment(\.palette) private var p
        @Environment(\.loc) private var loc
        var body: some View {
            let k = peer.path.kind
            let rtt = (k == .connecting || k == .closed) ? "" : "  ·  " + loc("path.rtt", peer.path.rttMs)
            TerminalPathLine.row(PathStyle.label(k, loc) + rtt + target, color: PathStyle.color(k, p), p: p, loc: loc)
        }
    }
}
/// 显示一条端到端会话的路径（随路径切换刷新）
struct PeerPathView: View {
    @ObservedObject var peer: PeerConnection
    var light = false
    /// 长按弹出具体怎么走（经主服务器 / 经哪台中转节点中转等）
    var body: some View { PathBadge(path: peer.path, light: light).pathHintOnLongPress(peer) }
}

/// 会话面板（与安卓一致）。两种用法：
/// - 终端顶栏「会话」（传 store）：先弹出再加载；① 本机打开的终端（当前项打勾，组头 i）② 「<设备> 上的会话」（过滤掉本机已打开的，点整行接续，× 结束要确认，结束后重新拉列表）③ 底部「新建会话」。
/// - 打开设备终端时询问接续（传 sessions）：标题「接续会话」，组头「<设备> 上的会话」，底部「新建会话」。
/// 左滑结束、显示创建时间是 iOS 独有，保留。
struct RemoteSessionsSheet: View {
    let target: RemoteTarget
    /// nil：正在加载
    @State private var sessions: [TerminalSessionInfo]?
    /// 传了就是终端顶栏的会话面板：列出本机打开的终端，并自己拉设备上的会话
    var store: SessionStore? = nil
    @State private var killing: TerminalSessionInfo?
    @EnvironmentObject var app: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    init(target: RemoteTarget, sessions: [TerminalSessionInfo]? = nil, store: SessionStore? = nil) {
        self.target = target
        self.store = store
        _sessions = State(initialValue: sessions)
    }

    private var openTerminals: [TerminalSession] {
        (store?.items ?? []).compactMap { i -> TerminalSession? in if case .terminal(let t) = i { return t }; return nil }
    }

    /// 设备上的会话（从终端打开时去掉本机已经连着的）
    private var shownRemote: [TerminalSessionInfo]? {
        guard let sessions else { return nil }
        guard let store else { return sessions }
        return sessions.filter { !store.isOpen(remoteSessionId: $0.id) }
    }

    var body: some View {
        NavigationStack {
            List {
                if store != nil {
                    Section {
                        ForEach(openTerminals) { t in
                            OpenTerminalRow(session: t, selected: store?.active?.id == t.id) {
                                store?.activeId = t.id
                                dismiss()
                            }
                        }
                    } header: {
                        HStack {
                            Text(loc("terminal.openSessions"))
                            Spacer()
                            InfoButton(text: loc("terminal.sessionsInfo"), size: 14)
                        }
                    }
                }
                if target.deviceId != nil {
                    Section(loc("terminal.remoteSessionsOn", app.targetName(target))) {
                        if let list = shownRemote {
                            if list.isEmpty {
                                Text(loc("terminal.noRemoteSessions")).foregroundStyle(p.secondaryText).galaxyRow()
                            }
                            ForEach(list, id: \.id) { s in remoteRow(s) }
                        } else {
                            HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 8).galaxyRow()
                        }
                    }
                }
                Section {
                    Button {
                        dismiss()
                        app.openTerminal(target, ask: false)
                    } label: {
                        Label(loc("terminal.newSession"), systemImage: "plus")
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
            }
            .galaxyList()
            .alert(loc("terminal.killTitle"), isPresented: Binding(get: { killing != nil }, set: { if !$0 { killing = nil } }), presenting: killing) { s in
                Button(loc("common.cancel"), role: .cancel) {}
                Button(loc("terminal.kill"), role: .destructive) { kill(s) }
            } message: { _ in
                Text(loc("terminal.killMessage"))
            }
            .navigationTitle(loc(store != nil ? "terminal.sessions" : "terminal.resumeTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.close")) { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .task { if store != nil { await reload() } }
    }

    private func remoteRow(_ s: TerminalSessionInfo) -> some View {
        Button {
            dismiss()
            app.openTerminal(target, attach: s)
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 30, height: 30)
                    StatusDot(color: s.attached ? p.warning : p.offline, size: 8)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.title.isEmpty ? String(s.id.prefix(8)) : s.title).font(.body.weight(.medium)).foregroundStyle(p.text).lineLimit(1)
                    Text((s.attached ? loc("terminal.attachedElsewhere") : loc("terminal.detachedState")) + " · " + Fmt.relative(s.createdAt))
                        .font(.caption).foregroundStyle(p.secondaryText)
                }
                Spacer()
                if store != nil {
                    Button { killing = s } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(p.danger)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("terminal.kill"))
                }
                Text(loc("terminal.attach")).font(.body).foregroundStyle(p.accent)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .galaxyRow()
        .swipeActions {
            Button(role: .destructive) { killing = s } label: { Label(loc("terminal.kill"), systemImage: "xmark.octagon") }
        }
    }

    private func kill(_ s: TerminalSessionInfo) {
        Task {
            do {
                if let d = target.deviceId { try await app.account.peer(d).session.killTerminal(sessionId: s.id) }
            } catch { app.showError(error) }
            // 结束后重新拉列表（与安卓一致）；没法重拉时就在本地去掉
            if store != nil { await reload() } else { sessions?.removeAll { $0.id == s.id } }
        }
    }

    private func reload() async {
        guard let d = target.deviceId else { sessions = []; return }
        do {
            sessions = try await app.account.peer(d).session.listTerminals()
        } catch {
            app.showError(error)
            sessions = []
        }
    }
}

/// 会话面板里本机打开的一个终端：状态点、标题、目标名，当前项打勾
private struct OpenTerminalRow: View {
    @ObservedObject var session: TerminalSession
    let selected: Bool
    let action: () -> Void
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().fill(Color(uiColor: .tertiarySystemFill)).frame(width: 30, height: 30)
                    StatusDot(color: TerminalStatusColor.of(session.status, p), size: 8)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.title).font(.body.weight(.medium)).foregroundStyle(p.text).lineLimit(1)
                    Text(app.targetName(session.target)).font(.caption).foregroundStyle(p.secondaryText).lineLimit(1)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(p.accent) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .galaxyRow()
    }
}

enum TerminalStatusColor {
    static func of(_ s: TerminalSession.Status, _ p: Palette) -> Color {
        switch s {
        case .connected: return p.success
        case .connecting: return p.warning
        default: return p.offline
        }
    }
}

/// 多个终端会话时顶栏下的标签条（与安卓一致）：胶囊标签（状态点 + 标题 + ×）与「+」新建。× 一律只断开（设备上保留会话）
struct TerminalTabStrip: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var active: TerminalSession
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let terms = store.items.compactMap { i -> TerminalSession? in if case .terminal(let t) = i { return t }; return nil }
        if terms.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(terms) { t in
                        TerminalTab(session: t, selected: t.id == active.id, store: store)
                    }
                    Button { app.openTerminal(active.target, ask: false) } label: {
                        Image(systemName: "plus").font(.system(size: 13, weight: .semibold))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color(uiColor: .tertiarySystemFill)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("terminal.newSession"))
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
        }
    }
}

private struct TerminalTab: View {
    @ObservedObject var session: TerminalSession
    let selected: Bool
    let store: SessionStore
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        HStack(spacing: 6) {
            Button { store.activeId = session.id } label: {
                HStack(spacing: 6) {
                    StatusDot(color: TerminalStatusColor.of(session.status, p), size: 6)
                    Text(session.title).font(.footnote.weight(selected ? .semibold : .regular)).lineLimit(1)
                        .frame(maxWidth: 160)
                }
            }
            Button { store.close(session.id, kill: false) } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 24, height: 24)
                    .foregroundStyle(p.secondaryText)
            }
            .accessibilityLabel(loc("common.close"))
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .frame(height: 32)
        .background(Capsule().fill(Color(uiColor: selected ? .systemFill : .quaternarySystemFill)))
        .foregroundStyle(selected ? p.text : p.secondaryText)
    }
}
