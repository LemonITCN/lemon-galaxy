import SwiftUI
import LocalAuthentication
import GalaxyKit
import GalaxyIme

// 设置的二级页（行内小标题 + 返回）。功能与行为同原来单页设置一致，只是按页重新组织。

struct SettingsPageView: View {
    let page: SettingsPage
    @Environment(\.loc) private var loc

    var body: some View {
        switch page {
        case .account: AccountSecurityPage()
        case .appearance: AppearancePage()
        case .terminal: TerminalSettingsPage()
        case .language: LanguagePage()
        case .remote: RemoteSettingsPage()
        case .ai: AiSettingsPage()
        case .transfers: TransfersView(title: loc(page.titleKey))
        case .privacy: PrivacyPage()
        case .about: AboutPage()
        }
    }
}

/// 二级页的统一外观：分组列表、行内小标题
private struct SettingsPageStyle: ViewModifier {
    let title: String
    func body(content: Content) -> some View {
        content
            .listStyle(.insetGrouped)
            .galaxyList()
            .environment(\.defaultMinListRowHeight, 48)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private extension View {
    func settingsPage(_ title: String) -> some View { modifier(SettingsPageStyle(title: title)) }
}

/// 单选列表的一行：可选的行首图标、右侧次要色说明、当前项强调色对勾
private struct CheckRow: View {
    let title: String
    var icon: String? = nil
    var detail: String? = nil
    let selected: Bool
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 17)).foregroundStyle(p.accent).frame(width: 26)
                }
                Text(title).foregroundStyle(p.text).lineLimit(1)
                Spacer(minLength: 8)
                if let detail {
                    Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(p.secondaryText).lineLimit(1)
                }
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(p.accent)
                    .opacity(selected ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 带彩色图标块的一行，右侧箭头（打开面板）
private struct ActionRow: View {
    let title: String
    let symbol: String
    let color: Color
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                TileLabel(title: title, symbol: symbol, color: color)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(p.tertiaryText)
            }
            .contentShape(Rectangle())
        }
    }
}

// MARK: 账号与安全

struct AccountSecurityPage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var model: SettingsModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section(loc("settings.account")) {
                if let u = account.user {
                    LabeledContent(loc("login.username")) { Text(u.username).lineLimit(1) }
                    LabeledContent(loc("settings.displayName")) { Text(u.displayName.isEmpty ? loc("common.none") : u.displayName).lineLimit(1) }
                }
                if let s = account.server {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(loc("settings.server")).foregroundStyle(p.text)
                            Text(s.address)
                                .font(.footnote.monospaced()).foregroundStyle(p.secondaryText)
                                .lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        if !s.version.isEmpty { Text("v" + s.version).foregroundStyle(p.secondaryText).lineLimit(1) }
                    }
                }
            }
            .galaxyRow()
            Section(loc("settings.signIn")) {
                ActionRow(title: loc("settings.changePassword"), symbol: "key.fill", color: Color(uiColor: .systemGray)) { model.changePassword = true }
                ActionRow(title: loc("qr.scanEntry"), symbol: "qrcode.viewfinder", color: Color(uiColor: .systemBlue)) { app.startQrScan() }
            }
            .galaxyRow()
            if account.user != nil {
                TwoFactorSection(onAdd: { model.totpAdd = account.user?.totpEnabled == true }, onCode: { model.totpCode = $0 })
            }
            Section {
                Button { model.confirmLogout = true } label: {
                    Text(loc("settings.logout")).foregroundStyle(p.danger).frame(maxWidth: .infinity)
                }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.accountSecurity"))
        // 打开这一页（或回到这一页）时刷新两步验证的验证器列表
        .task { await account.refreshTotp() }
    }
}

// MARK: 外观

struct AppearancePage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section(loc("settings.theme")) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach([ThemeMode.light, .dark, .system]) { mode in
                        ThemePreviewCard(mode: mode, selected: settings.themeMode == mode) { settings.themeMode = mode }
                    }
                }
                .padding(.vertical, 6)
            }
            .galaxyRow()
            Section(loc("settings.palette")) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(Palettes.families) { f in swatch(f) }
                    }
                    .padding(.vertical, 6)
                }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.appearance"))
    }

    private func swatch(_ f: PaletteFamily) -> some View {
        let selected = Palettes.migrate(settings.palette) == f.id
        let color = Color(hex: p.isDark ? f.accentDark : f.accentLight)
        return Button { settings.palette = f.id } label: {
            VStack(spacing: 4) {
                Circle().fill(color).frame(width: 30, height: 30)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(p.isDark && f.darkText ? Color.black : .white).opacity(selected ? 1 : 0))
                    .padding(4)
                    .overlay(Circle().stroke(selected ? color : .clear, lineWidth: 2))
                Text(loc(f.nameKey)).font(.caption).foregroundStyle(selected ? p.text : p.secondaryText)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc(f.nameKey))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// 主题小样卡：迷你界面（背景 + 两条卡片色横条 + 一条强调色短条），跟随系统那张左半浅右半深；下面是名称与圆形勾选
private struct ThemePreviewCard: View {
    let mode: ThemeMode
    let selected: Bool
    let action: () -> Void
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 8) {
                preview
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
                    .clipShape(shape)
                    .overlay(shape.stroke(selected ? p.accent : Color(uiColor: .separator), lineWidth: selected ? 2 : 0.5))
                Text(loc("theme." + mode.rawValue)).font(.subheadline).foregroundStyle(p.text).lineLimit(1)
                ZStack {
                    if selected {
                        Circle().fill(p.accent)
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(p.accentText)
                    } else {
                        Circle().stroke(Color(uiColor: .tertiaryLabel), lineWidth: 1.5)
                    }
                }
                .frame(width: 22, height: 22)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("theme." + mode.rawValue))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var preview: some View {
        switch mode {
        case .light: MiniInterface(dark: false, accent: accent(dark: false))
        case .dark: MiniInterface(dark: true, accent: accent(dark: true))
        case .system:
            ZStack {
                MiniInterface(dark: false, accent: accent(dark: false))
                MiniInterface(dark: true, accent: accent(dark: true))
                    .mask(HStack(spacing: 0) { Color.clear; Color.black })
            }
        }
    }

    private func accent(dark: Bool) -> Color {
        let f = Palettes.family(settings.palette)
        return Color(hex: dark ? f.accentDark : f.accentLight)
    }
}

/// 迷你界面：分组背景上两条卡片色横条 + 一条强调色短条（颜色取两端统一的浅 / 深色值）
private struct MiniInterface: View {
    let dark: Bool
    let accent: Color

    var body: some View {
        let card = Color(hex: dark ? "#2C2C2E" : "#FFFFFF")
        ZStack(alignment: .topLeading) {
            Color(hex: dark ? "#000000" : "#F2F2F7")
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(card).frame(height: 18)
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(card).frame(height: 18)
                Capsule().fill(accent).frame(width: 30, height: 8)
            }
            .padding(10)
            .padding(.top, 4)
        }
    }
}

// MARK: 终端

struct TerminalSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        let theme = TerminalTheme.named(settings.terminalTheme)
        List {
            Section(loc("settings.terminalTheme")) {
                // 手机两列、iPad 三列，卡片填满列宽
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: sizeClass == .regular ? 3 : 2), spacing: 14) {
                    ForEach(TerminalTheme.all) { t in
                        TerminalThemeCard(theme: t, selected: settings.terminalTheme == t.id, fontSize: settings.terminalFontSize) {
                            settings.terminalTheme = t.id
                        }
                    }
                }
                .padding(.vertical, 8)
            }
            .galaxyRow()
            Section(loc("settings.fontSize")) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Text("A").font(.footnote).foregroundStyle(p.secondaryText)
                        Slider(value: $settings.terminalFontSize, in: AppSettings.fontRange, step: 1)
                        Text("A").font(.title3).foregroundStyle(p.secondaryText)
                        Text("\(Int(settings.terminalFontSize)) pt")
                            .font(.body.monospacedDigit()).foregroundStyle(p.secondaryText)
                            .frame(minWidth: 46, alignment: .trailing)
                    }
                    sample(theme)
                }
                .padding(.vertical, 6)
            }
            .galaxyRow()
            Section(loc("settings.input")) {
                Toggle(loc("terminal.inputBox"), isOn: $settings.terminalInputBox).tint(Color(uiColor: .systemGreen))
                Toggle(loc("settings.askResume"), isOn: $settings.askResumeTerminal).tint(Color(uiColor: .systemGreen))
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.terminal"))
    }

    /// 按当前字号与配色显示的一行示例
    private func sample(_ t: TerminalTheme) -> some View {
        let size = CGFloat(settings.terminalFontSize)
        return (Text("demo@web").font(.system(size: size, weight: .bold, design: .monospaced)).foregroundColor(Color(hex: t.ansi[2]))
            + Text(":~$ ").font(.system(size: size, design: .monospaced)).foregroundColor(Color(hex: t.ansi[4]))
            + Text("ls -la").font(.system(size: size, design: .monospaced)).foregroundColor(t.fgColor))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(t.bgColor))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(uiColor: .separator), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

// MARK: 语言

struct LanguagePage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section {
                CheckRow(title: loc("lang.system"), selected: settings.language == "system") { app.setLanguage("system") }
                ForEach(Localization.shared.packs) { pack in
                    CheckRow(title: pack.name, selected: settings.language == pack.code) { app.setLanguage(pack.code) }
                }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.language"))
    }
}

// MARK: 远程桌面

struct RemoteSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section(loc("settings.defaultQuality")) {
                ForEach(VideoQuality.allCases) { q in
                    CheckRow(title: loc("quality." + q.rawValue), detail: detail(q), selected: settings.defaultQuality == q) {
                        settings.defaultQuality = q
                    }
                }
            }
            .galaxyRow()
            Section {
                CheckRow(title: loc("remote.modeMouse"), icon: "cursorarrow", selected: settings.remoteMouseMode) { settings.remoteMouseMode = true }
                CheckRow(title: loc("remote.modeTouch"), icon: "hand.point.up.left", selected: !settings.remoteMouseMode) { settings.remoteMouseMode = false }
            } header: {
                HStack {
                    Text(loc("settings.defaultInput"))
                    Spacer()
                    InfoButton(text: loc("remote.modeInfo"), size: 15)
                }
            }
            .galaxyRow()
            Section {
                CheckRow(title: loc("ime.builtin"), icon: "keyboard.badge.ellipsis", selected: settings.imeBuiltin) { settings.imeBuiltin = true }
                CheckRow(title: loc("ime.system"), icon: "keyboard", selected: !settings.imeBuiltin) { settings.imeBuiltin = false }
            } header: {
                HStack {
                    Text(loc("ime.defaultKeyboard"))
                    Spacer()
                    InfoButton(text: loc("ime.builtinInfo"), size: 15)
                }
            }
            .galaxyRow()
            Section(loc("ime.zhLayout")) {
                ForEach([("full", "ime.zhFull"), ("t9", "ime.zhT9"), ("double", "ime.zhDouble")], id: \.0) { key, title in
                    CheckRow(title: loc(title), selected: settings.imeZhLayout == key) { settings.imeZhLayout = key }
                }
            }
            .galaxyRow()
            if settings.imeZhLayout == "double" {
                Section(loc("ime.doubleScheme")) {
                    ForEach(RimeSchema.doublePinyin, id: \.self) { schema in
                        CheckRow(title: loc("ime.dp." + schema.rawValue.replacingOccurrences(of: "lemon_dp_", with: "")),
                                 selected: settings.imeDoubleScheme == schema.rawValue) { settings.imeDoubleScheme = schema.rawValue }
                    }
                }
                .galaxyRow()
            }
            Section(loc("ime.jaLayout")) {
                CheckRow(title: loc("ime.jaRomaji"), selected: settings.imeJaLayout != "kana") { settings.imeJaLayout = "romaji" }
                CheckRow(title: loc("ime.jaKana"), selected: settings.imeJaLayout == "kana") { settings.imeJaLayout = "kana" }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.remoteDesktop"))
    }

    /// 码率与帧率上限；自动档码率由被控端按网络调整，只写帧率上限
    private func detail(_ q: VideoQuality) -> String {
        let fps = "\(q.maxFps) fps"
        guard q.bitrateKbps > 0 else { return fps }
        return "\(q.bitrateKbps / 1000) Mbps · " + fps
    }
}

// MARK: AI 助手

struct AiSettingsPage: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section {
                ForEach(AiMode.selectable(maxMode: .fullTrust), id: \.self) { m in
                    CheckRow(title: loc("mode." + m.key), selected: settings.defaultAiMode == m) { settings.defaultAiMode = m }
                }
            } header: {
                HStack {
                    Text(loc("settings.defaultAiMode"))
                    Spacer()
                    InfoButton(text: loc("ai.modeInfo"), size: 15)
                }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.aiAssistant"))
    }
}

// MARK: 隐私与权限

struct PrivacyPage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section(loc("settings.appLock")) {
                Toggle(isOn: Binding(get: { settings.appLock }, set: setAppLock)) {
                    HStack(spacing: 14) {
                        IconTile(symbol: "faceid", color: Color(uiColor: .systemGreen))
                        Text(loc("settings.appLock")).foregroundStyle(p.text)
                        InfoButton(text: loc("settings.appLockInfo"), size: 15)
                    }
                }
                .tint(Color(uiColor: .systemGreen))
            }
            .galaxyRow()
            PermissionsSection()
        }
        .settingsPage(loc("settings.privacyPermissions"))
    }

    private func setAppLock(_ on: Bool) {
        let ctx = LAContext()
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            app.showToast(loc("appLock.unavailable"), error: true)
            return
        }
        if on {
            // 打开前先验证一次，避免把自己锁在外面
            ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: loc("lock.prompt")) { ok, _ in
                DispatchQueue.main.async { if ok { settings.appLock = true } }
            }
        } else {
            settings.appLock = false
        }
    }
}

// MARK: 关于

struct AboutPage: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var model: SettingsModel
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    AppMark(size: 72)
                    Text("LemonGalaxy").font(.title2.weight(.bold)).foregroundStyle(p.text).padding(.top, 4)
                    Text(loc("settings.versionValue", AppInfo.version)).font(.subheadline).foregroundStyle(p.secondaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }
            Section(loc("settings.info")) {
                LabeledContent(loc("about.version"), value: "\(AppInfo.version) (\(AppInfo.build))")
                LabeledContent(loc("about.core")) {
                    Text(app.isMock ? loc("about.coreMock", app.account.core.coreVersion) : app.account.core.coreVersion)
                }
            }
            .galaxyRow()
            Section(loc("settings.more")) {
                if let path = CoreProvider.logPath(isMock: app.isMock) {
                    Button { model.shareLog = URL(fileURLWithPath: path) } label: {
                        HStack {
                            Text(loc("about.exportLog")).foregroundStyle(p.text)
                            Spacer()
                            Image(systemName: "square.and.arrow.up").foregroundStyle(p.tertiaryText)
                        }
                    }
                }
                NavigationLink { LicensesView() } label: { Text(loc("about.licenses")).foregroundStyle(p.text) }
                Link(destination: AppInfo.sourceURL) {
                    HStack {
                        Text(loc("about.source")).foregroundStyle(p.text)
                        Spacer()
                        Image(systemName: "arrow.up.forward.square").foregroundStyle(p.tertiaryText)
                    }
                }
            }
            .galaxyRow()
        }
        .settingsPage(loc("settings.aboutApp"))
    }
}
