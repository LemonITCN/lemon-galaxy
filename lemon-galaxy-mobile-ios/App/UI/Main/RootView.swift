import SwiftUI
import LocalAuthentication
import GalaxyKit

struct RootView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var localization = Localization.shared
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let dark = (settings.themeMode.colorScheme ?? systemScheme) == .dark
        let palette = Palettes.make(settings.palette, dark: dark)
        // iPhone 上会话是全屏层：那时提示与 SSH 认证弹窗由全屏层自己弹（根视图正在展示全屏层，弹不出别的）
        let coverShown = sizeClass == .compact && app.sessionsShown && account.phase == .main
        ZStack {
            if account.phase == .login {
                LoginView()
            } else {
                MainView()
            }
            if app.locked { LockView() }
        }
        .modifier(AppOverlays(active: !coverShown))
        .environment(\.loc, localization.strings)
        .environment(\.palette, palette)
        .environment(\.locale, Locale(identifier: localization.strings.code))
        .tint(palette.accent)
        .preferredColorScheme(settings.themeMode.colorScheme)
        .sheet(isPresented: $app.assistShown) {
            AssistConnectView()
                .environmentObject(app)
                .environment(\.loc, localization.strings)
                .environment(\.palette, palette)
        }
        .sheet(item: $app.rdpLaunch) { t in
            RdpLaunchSheet(target: t)
                .environmentObject(app)
                .environmentObject(account)
                .environment(\.loc, localization.strings)
                .environment(\.palette, palette)
        }
        .alert(localization.strings("rdp.appMissingTitle"), isPresented: $app.rdpAppMissing) {
            Link(localization.strings("rdp.openAppStore"), destination: RdpLink.appStoreURL)
            Button(localization.strings("common.cancel"), role: .cancel) {}
        } message: {
            Text(localization.strings("rdp.appMissingMessage"))
        }
        .sheet(item: $app.resumeChoice) { choice in
            RemoteSessionsSheet(target: choice.target, sessions: choice.sessions)
                .environmentObject(app)
                .environment(\.loc, localization.strings)
                .environment(\.palette, palette)
        }
        .fullScreenCover(item: $app.qrLogin) { entry in
            QrLoginFlow(entry: entry)
                .environmentObject(app)
                .environmentObject(account)
                .environment(\.loc, localization.strings)
                .environment(\.palette, palette)
                .tint(palette.accent)
        }
        .onOpenURL { app.handleOpenURL($0) }
    }
}

struct MainView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// 设置页的导航与弹层状态：放在这里，iPad 分屏在两栏 / 单栏之间切换时不丢
    @StateObject private var settingsModel = SettingsModel()

    var body: some View {
        Group {
            if sizeClass == .regular {
                SplitMainView()
            } else {
                TabMainView()
            }
        }
        .environmentObject(settingsModel)
        .onAppear { app.splitLayout = sizeClass == .regular }
        .onChange(of: sizeClass) { app.splitLayout = $0 == .regular }
    }
}

/// 页面内容（iPhone 的标签页与 iPad 的中栏共用）
struct PageView: View {
    let tab: MainTab
    var body: some View {
        switch tab {
        case .hosts: HostsStack()
        case .settings: SettingsView()
        }
    }
}

/// 主机页的导航栈。iPhone 上压的整页（保管库页、文件、传输、编辑器）都在这里；iPad 的主机页只有列表，点开的进右栏
struct HostsStack: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.splitLayout) private var split

    var body: some View {
        if split {
            NavigationStack { HostsView() }
        } else {
            NavigationStack(path: $app.hostsPath) {
                HostsView().appRoutes()
            }
        }
    }
}

/// 压栈整页（AppRoute）的页面。三摞（iPhone 主机页、iPad 右栏、会话上面）共用；压进来的页面一律不显示标签栏
struct AppRouteView: View {
    let route: AppRoute
    @EnvironmentObject var app: AppModel
    @Environment(\.loc) private var loc

    var body: some View {
        Group {
            switch route {
            case .credentials: CredentialsPage()
            case .snippets: SnippetsPage()
            case .knownHosts: KnownHostsPage()
            case .files(let t): FileBrowserPage(app: app, target: t).id(t)
            case .transfers: TransfersView(title: loc("files.transfers"))
            case .editor(let e): EditorPage(target: e)
            }
        }
        .toolbar(.hidden, for: .tabBar)
    }
}

extension View {
    /// 在所在的 NavigationStack 上登记 AppRoute 的页面
    func appRoutes() -> some View {
        navigationDestination(for: AppRoute.self) { AppRouteView(route: $0) }
    }
}

/// 会话（终端 / 远程桌面）连同压在它上面的页面：从终端 / 远程桌面进文件等就压在这一摞上，返回回到会话（与安卓一致）
struct SessionsStack: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sessions: SessionStore
    var onMinimize: (() -> Void)?

    var body: some View {
        NavigationStack(path: $app.sessionPath) {
            SessionsView(store: sessions, onMinimize: onMinimize)
                .toolbar(.hidden, for: .navigationBar)
                .appRoutes()
        }
    }
}

/// 会话面板（点胶囊、有多个会话时弹出，与安卓 SessionsSheet 一致）：图标块（远程靛蓝、终端绿）、标题，当前项高亮，右侧 × 关闭
struct SessionsListSheet: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sessions: SessionStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        NavigationStack {
            List {
                if sessions.items.isEmpty {
                    Text(loc("session.none")).font(.subheadline).foregroundStyle(p.secondaryText)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(sessions.ordered) { item in row(item) }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .galaxyList()
            .compactSheetList()
            .navigationTitle(loc("session.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel(loc("common.close"))
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: sessions.items.isEmpty) { if $0 { dismiss() } }
    }

    private func row(_ item: SessionItem) -> some View {
        let isRemote: Bool = { if case .remote = item { return true }; return false }()
        let selected = sessions.active?.id == item.id
        return HStack(spacing: 12) {
            Button {
                dismiss()
                let id = item.id
                // 面板收起后再打开全屏层（同一时间只能弹一个）
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { app.showSession(id) }
            } label: {
                HStack(spacing: 12) {
                    IconTile(symbol: item.icon, color: isRemote ? Color(uiColor: .systemIndigo) : Color(uiColor: .systemGreen))
                    Text(sessions.title(item)).foregroundStyle(p.text).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { sessions.closeFromList(item) } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(p.secondaryText)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(p.elevated))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("common.close"))
        }
        .listRowBackground(selected ? p.accent.opacity(0.16) : p.card)
    }
}

/// iPhone：底部标签栏；会话是全屏层，收起后标签首页底部有个「会话」胶囊可以回去（二级页上不显示，与安卓一致）。
struct TabMainView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var settingsModel: SettingsModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var listShown = false

    /// 在标签首页上（没压二级页）
    private var onTabHome: Bool {
        switch app.tab {
        case .hosts: return app.hostsPath.isEmpty
        case .settings: return settingsModel.path.isEmpty
        }
    }

    var body: some View {
        TabView(selection: $app.tab) {
            ForEach(MainTab.allCases) { t in
                PageView(tab: t)
                    .tabItem { Label(loc(t.titleKey), systemImage: t.icon) }
                    .tag(t)
            }
        }
        .overlay(alignment: .bottom) {
            if !sessions.items.isEmpty && !app.sessionsShown && onTabHome {
                // 只有一个会话时直接回去；多个时弹会话面板（与安卓一致）
                Button {
                    if sessions.items.count == 1, let only = sessions.items.first { app.showSession(only.id) } else { listShown = true }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: sessions.active?.icon ?? "terminal")
                        Text(sessions.active.map { sessions.title($0) } ?? "").lineLimit(1)
                        if sessions.items.count > 1 {
                            Text("\(sessions.items.count)").font(.caption.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(p.accentText.opacity(0.25)))
                        }
                        Image(systemName: "chevron.up").font(.caption.weight(.semibold))
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 18)
                    .padding(.vertical, 11)
                    .foregroundStyle(p.accentText)
                    .galaxyGlass(in: Capsule(), tint: p.accent, interactive: true)
                }
                .buttonStyle(.plain)
                .padding(.bottom, 58)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityLabel(loc("session.show"))
            }
        }
        .sheet(isPresented: $listShown) {
            SessionsListSheet()
                .environmentObject(app)
                .environmentObject(sessions)
                .environment(\.loc, Localization.shared.strings)
                .environment(\.palette, p)
        }
        .fullScreenCover(isPresented: $app.sessionsShown) {
            SessionsStack(onMinimize: { app.sessionsShown = false })
                .modifier(AppOverlays(active: true))
                .environmentObject(app)
                .environmentObject(app.account)
                .environmentObject(app.settings)
                .environmentObject(app.transfers)
                .environmentObject(sessions)
                .environment(\.loc, Localization.shared.strings)
                .environment(\.palette, p)
        }
    }
}

/// iPad：三栏（与安卓平板一致）——左侧浮动侧栏（标签 + 打开中的会话 + 账号状态）、中间列表、右侧详情。
/// 详情：会话显示中时是会话（连同压在它上面的页面）；否则主机页是右栏那一摞整页（文件、编辑器、保管库页、传输，
/// 空时是提示）、设置页是二级页（没选时是账号与安全）。
struct SplitMainView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var sessions: SessionStore
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var settingsModel: SettingsModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var columns = NavigationSplitViewVisibility.all

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
        } content: {
            PageView(tab: app.tab)
                .environment(\.splitLayout, true)
                .navigationSplitViewColumnWidth(min: 320, ideal: 380, max: 440)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        // 设置的面板与确认框挂在整个三栏上：中栏首页、右栏二级页打开的都能弹出
        .modifier(SettingsPresenters())
    }

    @ViewBuilder private var detail: some View {
        if app.sessionsShown && !sessions.items.isEmpty {
            SessionsStack()
        } else {
            switch app.tab {
            case .hosts:
                NavigationStack(path: $app.detailPath) {
                    Text(loc("split.selectItem"))
                        .foregroundStyle(p.tertiaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(p.background)
                        .toolbar(.hidden, for: .navigationBar)
                        .appRoutes()
                }
            case .settings:
                NavigationStack { SettingsPageView(page: settingsModel.splitPage) }
                    .id(settingsModel.splitPage)
            }
        }
    }

    private var sidebar: some View {
        List {
            Section {
                ForEach(MainTab.allCases) { t in
                    sidebarRow(selected: !(app.sessionsShown && !sessions.items.isEmpty) && app.tab == t) {
                        Label(loc(t.titleKey), systemImage: t.icon)
                    } action: {
                        app.tab = t
                        app.sessionsShown = false
                    }
                }
            }
            if !sessions.items.isEmpty {
                Section(loc("session.title")) {
                    // 先远程桌面后终端（与安卓一致）；长按「关闭」三端统一
                    ForEach(sessions.ordered) { item in
                        sidebarRow(selected: app.sessionsShown && sessions.active?.id == item.id) {
                            Label(sessions.title(item), systemImage: item.icon).lineLimit(1)
                        } action: {
                            app.showSession(item.id)
                        }
                        .contextMenu {
                            Button(role: .destructive) { sessions.closeFromList(item) } label: { Label(loc("common.close"), systemImage: "xmark") }
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("LemonGalaxy")
        .safeAreaInset(edge: .bottom) {
            if let u = account.user {
                HStack(spacing: 8) {
                    StatusDot(color: account.clientState == .online ? p.success : p.warning, size: 7)
                    Text(u.displayName.isEmpty ? u.username : u.displayName).font(.footnote).foregroundStyle(p.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
            }
        }
    }

    private func sidebarRow<L: View>(selected: Bool, @ViewBuilder label: () -> L, action: @escaping () -> Void) -> some View {
        Button(action: action) { label().frame(maxWidth: .infinity, alignment: .leading) }
            .buttonStyle(.plain)
            .listRowBackground(Capsule().fill(selected ? p.accent : Color.clear).padding(.horizontal, 8))
            .foregroundStyle(selected ? p.accentText : p.text)
    }
}

private struct SplitLayoutKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// iPad 三栏的中间列：列表页只显示列表，点开的内容放到右侧详情（不在本栏里压栈）
    var splitLayout: Bool {
        get { self[SplitLayoutKey.self] }
        set { self[SplitLayoutKey.self] = newValue }
    }
}

/// 应用锁：回到前台要先过 Face ID / Touch ID / 锁屏密码
struct LockView: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @Environment(\.scenePhase) private var phase
    @State private var trying = false

    var body: some View {
        VStack(spacing: 18) {
            AppMark(size: 72)
            Image(systemName: "lock.fill").font(.system(size: 20)).foregroundStyle(p.secondaryText)
            Text(loc("lock.title")).font(.title3.weight(.semibold)).foregroundStyle(p.text)
            Button(loc("lock.unlock"), action: unlock).buttonStyle(PrimaryButtonStyle()).frame(maxWidth: 260)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(p.background.ignoresSafeArea())
        // 整个锁屏都接住触摸，点击、长按都不会穿到下面的界面
        .contentShape(Rectangle())
        .onTapGesture {}
        .onLongPressGesture {}
        .onAppear { if phase == .active { unlock() } }
        .onChange(of: phase) { if $0 == .active { unlock() } }
    }

    private func unlock() {
        guard !trying else { return }
        trying = true
        let ctx = LAContext()
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: loc("lock.prompt")) { ok, _ in
            DispatchQueue.main.async {
                trying = false
                if ok { app.locked = false }
            }
        }
    }
}

/// 全局提示条与 SSH 认证弹窗（密码 / 主机密钥）。内核在自己的线程上等回答，弹窗一定要弹得出来。
struct AppOverlays: ViewModifier {
    let active: Bool
    @EnvironmentObject var app: AppModel
    @Environment(\.loc) private var loc
    @Environment(\.palette) private var palette

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if active, let t = app.toast {
                    ToastView(toast: t)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .onTapGesture { app.dismissToast() }
                }
            }
            .sheet(item: Binding(get: { active ? app.currentSecret : nil }, set: { _ in })) { req in
                SecretPromptSheet(request: req)
                    .environmentObject(app)
                    .environment(\.loc, loc)
                    .environment(\.palette, palette)
            }
    }
}
