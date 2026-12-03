import SwiftUI
import LocalAuthentication
import GalaxyKit

struct SettingsView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var confirmLogout = false
    @State private var changePassword = false
    @State private var totpSheet = false
    @State private var shareLog: URL?

    // 分组顺序与安卓一致：账号 → 外观 → 终端 → 语言 → 安全 → 系统权限 → 默认设置 → 关于
    var body: some View {
        Form {
            profileSection
            accountSection
            appearanceSection
            terminalSection
            Section(loc("settings.language")) {
                Picker("", selection: Binding(get: { settings.language }, set: { app.setLanguage($0) })) {
                    Text(loc("lang.system")).tag("system")
                    ForEach(Localization.shared.packs) { pack in Text(pack.name).tag(pack.code) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.vertical, 4)
            }
            .galaxyRow()
            Section(loc("settings.security")) {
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
            Section(loc("settings.defaults")) {
                Picker(selection: $settings.defaultQuality) {
                    ForEach(VideoQuality.allCases) { Text(loc("quality." + $0.rawValue)).tag($0) }
                } label: { TileLabel(title: loc("settings.defaultQuality"), symbol: "display", color: Color(uiColor: .systemIndigo)) }
                Picker(selection: $settings.remoteMouseMode) {
                    Text(loc("remote.modeTouch")).tag(false)
                    Text(loc("remote.modeMouse")).tag(true)
                } label: { TileLabel(title: loc("settings.defaultInput"), symbol: "computermouse", color: Color(uiColor: .systemOrange)) }
                Picker(selection: $settings.defaultAiMode) {
                    ForEach(AiMode.selectable(maxMode: .fullTrust), id: \.self) { Text(loc("mode." + $0.key)).tag($0) }
                } label: { TileLabel(title: loc("settings.defaultAiMode"), symbol: "sparkles", color: Color(uiColor: .systemPurple)) }
            }
            .pickerStyle(.menu)
            .galaxyRow()
            aboutSection
        }
        .galaxyList()
        .navigationTitle(loc("nav.settings"))
        .sheet(isPresented: $changePassword) { ChangePasswordSheet().environmentObject(app).environmentObject(account) }
        .sheet(isPresented: $totpSheet) { TotpSheet().environmentObject(app).environmentObject(account) }
        .sheet(item: Binding(get: { shareLog.map { ShareItem(url: $0) } }, set: { if $0 == nil { shareLog = nil } })) { s in ShareSheet(items: [s.url]) }
        .alert(loc("settings.logout"), isPresented: $confirmLogout) {
            Button(loc("common.cancel"), role: .cancel) {}
            Button(loc("settings.logout"), role: .destructive) { Task { await account.logout() } }
        } message: { Text(loc("logout.message")) }
    }

    /// 账号卡片：渐变圆形头像 + 名字 + 用户名（与安卓 ProfileRow 一致）
    @ViewBuilder private var profileSection: some View {
        if let u = account.user {
            Section {
                HStack(spacing: 14) {
                    Circle()
                        .fill(LinearGradient(colors: [p.accent.opacity(0.75), p.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 58, height: 58)
                        .overlay(Text(String((u.displayName.isEmpty ? u.username : u.displayName).prefix(1)).uppercased())
                            .font(.title2.weight(.bold)).foregroundStyle(p.accentText))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(u.displayName.isEmpty ? u.username : u.displayName).font(.title3.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
                        Text(u.username).font(.subheadline).foregroundStyle(p.secondaryText).lineLimit(1)
                    }
                }
                .padding(.vertical, 6)
            }
            .galaxyRow()
        }
    }

    private var accountSection: some View {
        Section(loc("settings.account")) {
            if let s = account.server {
                HStack(spacing: 14) {
                    IconTile(symbol: "server.rack", color: Color(uiColor: .systemGray))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(loc("settings.server")).foregroundStyle(p.text)
                        Text(s.name.isEmpty ? s.address : s.name)
                            .font(.footnote.monospaced()).foregroundStyle(p.secondaryText).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if !s.version.isEmpty { Text("v" + s.version).foregroundStyle(p.secondaryText) }
                }
            }
            navRow(loc("qr.scanEntry"), symbol: "qrcode.viewfinder", color: Color(uiColor: .systemBlue)) { app.startQrScan() }
            navRow(loc("settings.changePassword"), symbol: "key.fill", color: Color(uiColor: .systemGray)) { changePassword = true }
            navRow(loc("settings.twoFactor"), symbol: "lock.shield.fill", color: Color(uiColor: .systemGreen),
                   value: loc(account.user?.totpEnabled == true ? "tf.on" : "tf.off")) { totpSheet = true }
            Button { confirmLogout = true } label: {
                TileLabel(title: loc("settings.logout"), symbol: "rectangle.portrait.and.arrow.right", color: Color(uiColor: .systemRed), titleColor: p.danger)
            }
        }
        .galaxyRow()
    }

    /// 带彩色图标块、可选右侧值与「>」的一行
    private func navRow(_ title: String, symbol: String, color: Color, value: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                TileLabel(title: title, symbol: symbol, color: color)
                Spacer(minLength: 8)
                if let value { Text(value).foregroundStyle(p.secondaryText) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(p.tertiaryText)
            }
        }
    }

    private var appearanceSection: some View {
        Section(loc("settings.appearance")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc("settings.theme")).foregroundStyle(p.text)
                Picker("", selection: $settings.themeMode) {
                    ForEach(ThemeMode.allCases) { Text(loc("theme." + $0.rawValue)).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 10) {
                Text(loc("settings.palette")).foregroundStyle(p.text)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(Palettes.families) { f in swatch(f) }
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .galaxyRow()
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
    }

    /// 终端：配色预览卡、字号滑块、输入框、询问接续（与安卓一致）
    private var terminalSection: some View {
        Section(loc("settings.terminal")) {
            VStack(alignment: .leading, spacing: 10) {
                Text(loc("settings.terminalTheme")).foregroundStyle(p.text)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(TerminalTheme.all) { t in
                            TerminalThemeCard(theme: t, selected: settings.terminalTheme == t.id, fontSize: settings.terminalFontSize) {
                                settings.terminalTheme = t.id
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(loc("settings.fontSize")).foregroundStyle(p.text)
                    Spacer()
                    Text("\(Int(settings.terminalFontSize)) pt").foregroundStyle(p.secondaryText)
                }
                HStack(spacing: 10) {
                    Text("A").font(.footnote).foregroundStyle(p.secondaryText)
                    Slider(value: $settings.terminalFontSize, in: AppSettings.fontRange, step: 1)
                    Text("A").font(.title3).foregroundStyle(p.secondaryText)
                }
            }
            .padding(.vertical, 4)
            Toggle(loc("terminal.inputBox"), isOn: $settings.terminalInputBox).tint(Color(uiColor: .systemGreen))
            Toggle(loc("settings.askResume"), isOn: $settings.askResumeTerminal).tint(Color(uiColor: .systemGreen))
        }
        .galaxyRow()
    }

    private var aboutSection: some View {
        Section(loc("settings.about")) {
            LabeledContent(loc("about.version"), value: "\(AppInfo.version) (\(AppInfo.build))")
            LabeledContent(loc("about.core")) {
                Text(app.isMock ? loc("about.coreMock", app.account.core.coreVersion) : app.account.core.coreVersion)
            }
            if let path = CoreProvider.logPath(isMock: app.isMock) {
                Button { shareLog = URL(fileURLWithPath: path) } label: {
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

/// 终端配色预览卡：背景、提示符、文字与 6 个常用色（与安卓 TerminalThemeCard 一致）。
struct TerminalThemeCard: View {
    let theme: TerminalTheme
    let selected: Bool
    var fontSize: Double = 13
    let action: () -> Void
    @Environment(\.palette) private var p

    var body: some View {
        let t = theme
        let size = CGFloat(min(max(fontSize, 10), 13) - 1)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 0) {
                        Text("demo@web").font(.system(size: size, weight: .bold, design: .monospaced)).foregroundStyle(Color(hex: t.ansi[2]))
                        Text(":~$ ").font(.system(size: size, design: .monospaced)).foregroundStyle(Color(hex: t.ansi[4]))
                    }
                    Text("ls -la").font(.system(size: size, design: .monospaced)).foregroundStyle(t.fgColor)
                    HStack(spacing: 0) {
                        Text("docs ").font(.system(size: size, design: .monospaced)).foregroundStyle(Color(hex: t.ansi[12]))
                        Text("run.sh").font(.system(size: size, design: .monospaced)).foregroundStyle(Color(hex: t.ansi[10]))
                    }
                    HStack(spacing: 3) {
                        ForEach(1..<7) { i in Circle().fill(Color(hex: t.ansi[i])).frame(width: 10, height: 10) }
                    }
                    .padding(.top, 6)
                }
                .padding(11)
                .frame(width: 140, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(t.bgColor))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(selected ? p.accent : Color(uiColor: .separator), lineWidth: selected ? 2.5 : 0.5))
                Text(t.name).font(selected ? .caption.weight(.medium) : .caption)
                    .foregroundStyle(selected ? p.accent : p.secondaryText).lineLimit(1)
                    .frame(width: 140, alignment: .leading)
                    .padding(.leading, 2)
            }
        }
        .buttonStyle(.plain)
    }
}

/// 开源许可：依赖清单（名称、许可证），点开项目主页（与安卓一致）。
struct LicensesView: View {
    @Environment(\.loc) private var loc
    @Environment(\.palette) private var p

    struct Entry: Identifiable {
        let name: String
        let license: String
        let url: String
        var id: String { name }
    }

    static let entries: [Entry] = [
        Entry(name: "SwiftTerm", license: "MIT License", url: "https://github.com/migueldeicaza/SwiftTerm"),
        Entry(name: "UniFFI", license: "Mozilla Public License 2.0", url: "https://github.com/mozilla/uniffi-rs"),
        Entry(name: "LemonGalaxy", license: "MIT License", url: "https://github.com/LemonITCN/lemon-galaxy"),
    ]

    var body: some View {
        List {
            Section {
                ForEach(Self.entries) { e in
                    Link(destination: URL(string: e.url)!) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.name).foregroundStyle(p.text)
                                Text(e.license).font(.subheadline).foregroundStyle(p.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.forward.square").foregroundStyle(p.tertiaryText)
                        }
                    }
                }
            }
            .galaxyRow()
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .navigationTitle(loc("about.licenses"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChangePasswordSheet: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.loc) private var loc
    @State private var current = ""
    @State private var new = ""
    @State private var confirm = ""
    @State private var totp = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecretField(title: loc("cp.current"), text: $current)
                    SecretField(title: loc("cp.new"), text: $new, contentType: .newPassword)
                    SecretField(title: loc("cp.confirm"), text: $confirm, contentType: .newPassword)
                    if account.user?.totpEnabled == true {
                        TextField(loc("login.totpCode"), text: $totp).keyboardType(.numberPad).textContentType(.oneTimeCode)
                    }
                } footer: {
                    if let msg = validation { Text(msg).foregroundStyle(.red) }
                }
                .galaxyRow()
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }.galaxyRow() }
            }
            .galaxyList()
            .navigationTitle(loc("settings.changePassword"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button(loc("common.save")) {
                            saving = true
                            Task {
                                do {
                                    try await account.changePassword(old: current, new: new, totp: totp.isEmpty ? nil : totp)
                                    app.showToast(loc("cp.done"))
                                    dismiss()
                                } catch { self.error = describeError(error) }
                                saving = false
                            }
                        }
                        .disabled(current.isEmpty || new.isEmpty || validation != nil)
                    }
                }
            }
        }
    }

    private var validation: String? {
        if !new.isEmpty && new.count < 8 { return loc("password.tooShort") }
        if !confirm.isEmpty && confirm != new { return loc("password.mismatch") }
        return nil
    }
}

struct TotpSheet: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var setup: TotpSetup?
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false

    var enabled: Bool { account.user?.totpEnabled == true }

    var body: some View {
        NavigationStack {
            Form {
                if enabled {
                    Section {
                        TextField(loc("login.totpCode"), text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).font(.title3.monospacedDigit())
                    } footer: { Text(loc("totp.disablePrompt")) }
                    .galaxyRow()
                } else if let setup {
                    Section {
                        LabeledContent(loc("totp.secret")) {
                            Text(setup.secret).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        Button { UIPasteboard.general.string = setup.secret; app.showToast(loc("common.copied")) } label: { Label(loc("common.copy"), systemImage: "doc.on.doc") }
                        if let url = URL(string: setup.otpauthUri), UIApplication.shared.canOpenURL(url) {
                            Link(destination: url) { Label(loc("totp.openAuthenticator"), systemImage: "arrow.up.forward.app") }
                        }
                    } footer: {
                        HStack { Spacer(); InfoButton(text: loc("totp.setupInfo"), size: 13) }
                    }
                    .galaxyRow()
                    Section {
                        TextField(loc("login.totpCode"), text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode).font(.title3.monospacedDigit())
                    }
                    .galaxyRow()
                } else {
                    Section { HStack { ProgressView(); Text(loc("common.loading")).foregroundStyle(p.secondaryText) } }.galaxyRow()
                }
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }.galaxyRow() }
            }
            .galaxyList()
            .navigationTitle(loc(enabled ? "totp.disableTitle" : "totp.setupTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(loc(enabled ? "totp.disable" : "totp.enable"), action: submit).disabled(code.count != 6)
                    }
                }
            }
            .task {
                guard !enabled, setup == nil else { return }
                do { setup = try await account.totpSetup() } catch { self.error = describeError(error) }
            }
        }
    }

    private func submit() {
        busy = true
        Task {
            do {
                if enabled {
                    try await account.totpDisable(code)
                    app.showToast(loc("totp.disabledToast"))
                } else {
                    try await account.totpVerify(code)
                    app.showToast(loc("totp.enabledToast"))
                }
                dismiss()
            } catch { self.error = describeError(error) }
            busy = false
        }
    }
}
