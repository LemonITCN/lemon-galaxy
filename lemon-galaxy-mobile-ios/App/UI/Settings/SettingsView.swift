import SwiftUI
import UIKit
import GalaxyKit

// 设置：首页（账号卡 + 两步验证状态卡 + 分组行）+ 二级页（SettingsPages.swift），三端同一份规范。
// iPhone：首页是大标题列表，点行压栈进二级页。
// iPad：三栏的中栏是首页（当前二级页那一行高亮），右栏是二级页，没选时是「账号与安全」。
// 面板与确认框（修改密码、两步验证、导出日志、退出登录）统一由 SettingsPresenters 挂在外层，在哪一页打开都能弹出。

/// 设置的二级页（首页分组行的顺序）
enum SettingsPage: String, Hashable, CaseIterable, Identifiable {
    case account, appearance, terminal, language, remote, ai, transfers, privacy, about
    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .account: return "settings.accountSecurity"
        case .appearance: return "settings.appearance"
        case .terminal: return "settings.terminal"
        case .language: return "settings.language"
        case .remote: return "settings.remoteDesktop"
        case .ai: return "settings.aiAssistant"
        case .transfers: return "settings.transfers"
        case .privacy: return "settings.privacyPermissions"
        case .about: return "settings.aboutApp"
        }
    }

    var symbol: String {
        switch self {
        case .account: return "key.fill"
        case .appearance: return "paintbrush.fill"
        case .terminal: return "terminal.fill"
        case .language: return "globe"
        case .remote: return "display"
        case .ai: return "sparkles"
        case .transfers: return "arrow.up.arrow.down"
        case .privacy: return "lock.fill"
        case .about: return "info.circle"
        }
    }

    var color: Color {
        switch self {
        case .account: return Color(uiColor: .systemBlue)
        case .appearance: return Color(uiColor: .systemIndigo)
        case .terminal: return Color(hex: "#5A5A60")
        case .language: return Color(uiColor: .systemTeal)
        case .remote: return Color(uiColor: .systemOrange)
        case .ai: return Color(uiColor: .systemPurple)
        case .transfers: return Color(uiColor: .systemCyan)
        case .privacy: return Color(uiColor: .systemGreen)
        case .about: return Color(uiColor: .systemGray)
        }
    }
}

/// 设置的导航与弹层状态。放在 MainView 上，iPhone 与 iPad 共用（分屏切换布局时不丢）。
@MainActor
final class SettingsModel: ObservableObject {
    /// iPhone：首页上压的二级页
    @Published var path: [SettingsPage] = []
    /// iPad：右栏的二级页（nil = 账号与安全）
    @Published var page: SettingsPage?
    @Published var changePassword = false
    /// 两步验证：添加面板（值 = 打开时是否已开启）
    @Published var totpAdd: Bool?
    /// 两步验证：删除 / 关闭时输验证码的面板
    @Published var totpCode: TotpCodeAction?
    @Published var shareLog: URL?
    @Published var confirmLogout = false

    /// iPad 右栏当前显示的二级页
    var splitPage: SettingsPage { page ?? .account }

    func open(_ target: SettingsPage, split: Bool) {
        if split { page = target } else { path = [target] }
    }
}

/// 设置标签页：iPhone 是带压栈的导航栈（弹层挂在这里）；iPad 中栏只放首页（弹层挂在整个三栏上）
struct SettingsView: View {
    @EnvironmentObject var model: SettingsModel
    @Environment(\.splitLayout) private var split

    var body: some View {
        if split {
            NavigationStack { SettingsHomeView() }
        } else {
            NavigationStack(path: $model.path) {
                SettingsHomeView()
                    .navigationDestination(for: SettingsPage.self) { SettingsPageView(page: $0) }
            }
            .modifier(SettingsPresenters())
        }
    }
}

/// 设置里的面板与确认框：与原来设置页上的完全一样，只是挂到外层
struct SettingsPresenters: ViewModifier {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var model: SettingsModel
    @Environment(\.loc) private var loc

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $model.changePassword) { ChangePasswordSheet().environmentObject(app).environmentObject(account) }
            .sheet(isPresented: Binding(get: { model.totpAdd != nil }, set: { if !$0 { model.totpAdd = nil } })) {
                TotpAddSheet(enabled: model.totpAdd ?? false).environmentObject(app).environmentObject(account)
            }
            .sheet(item: $model.totpCode) { a in TotpCodeSheet(action: a).environmentObject(app).environmentObject(account) }
            .sheet(item: Binding(get: { model.shareLog.map { ShareItem(url: $0) } }, set: { if $0 == nil { model.shareLog = nil } })) { s in
                ShareSheet(items: [s.url])
            }
            .alert(loc("settings.logout"), isPresented: $model.confirmLogout) {
                Button(loc("common.cancel"), role: .cancel) {}
                Button(loc("settings.logout"), role: .destructive) { Task { await account.logout() } }
            } message: { Text(loc("logout.message")) }
    }
}

/// 设置首页：账号卡、两步验证状态卡、分组行（彩色图标块 + 标题 + 当前值摘要 + 箭头）、页底标志
struct SettingsHomeView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var model: SettingsModel
    @EnvironmentObject var transfers: TransferCenter
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @Environment(\.splitLayout) private var split
    /// 没允许的系统权限个数（回到 App 时重算：可能刚从系统设置改完）
    @State private var permsNotAllowed = 0

    var body: some View {
        List {
            if let u = account.user {
                // 账号卡与两步验证卡是两张紧挨着的卡片：中间只留小间距
                Section { accountCard(u) }.tightSectionSpacing(14)
                Section { twoFactorCard(u) }
            }
            Section(loc("settings.account")) {
                row(.account) {
                    if account.user != nil { Text(loc(twoFactorOn ? "settings.tfaOnValue" : "settings.tfaOffValue")) }
                }
            }
            Section(loc("settings.general")) {
                row(.appearance) {
                    HStack(spacing: 6) {
                        Text(loc("theme." + settings.themeMode.rawValue))
                        Circle().fill(p.accent).frame(width: 10, height: 10)
                    }
                }
                row(.terminal) {
                    let t = TerminalTheme.named(settings.terminalTheme)
                    HStack(spacing: 8) {
                        TerminalThemeSwatch(theme: t)
                        Text("\(t.name) · \(Int(settings.terminalFontSize)) pt")
                    }
                }
                row(.language) { Text(languageName) }
            }
            Section(loc("settings.remoteAi")) {
                row(.remote) {
                    Text(loc("quality." + settings.defaultQuality.rawValue) + " · " + loc(settings.remoteMouseMode ? "remote.modeMouse" : "remote.modeTouch"))
                }
                row(.ai) { Text(loc("mode." + settings.defaultAiMode.key)) }
            }
            // 全部上传下载（与文件页导航栏的「传输」同一页）：不进文件页也能找到
            Section(loc("settings.files")) {
                row(.transfers) {
                    if transfers.activeCount > 0 { Text(loc("transfers.active", transfers.activeCount)) }
                }
            }
            Section(loc("settings.privacy")) {
                row(.privacy) {
                    if permsNotAllowed > 0 {
                        Text(loc("settings.permsNotAllowed", permsNotAllowed))
                    } else if settings.appLock {
                        Text(loc("settings.appLockOn"))
                    }
                }
            }
            Section(loc("settings.about")) {
                row(.about) { Text(AppInfo.version) }
            }
            Section {
                VStack(spacing: 6) {
                    AppMark(size: 28)
                    Text("LemonGalaxy").font(.footnote).foregroundStyle(p.tertiaryText)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 12)
                .listRowBackground(Color.clear)
                .accessibilityElement(children: .combine)
            }
        }
        .listStyle(.insetGrouped)
        .galaxyList()
        .environment(\.defaultMinListRowHeight, 48)
        .navigationTitle(loc("nav.settings"))
        // 打开设置页（或回到这一页）时刷新验证器列表：两步验证卡片要显示个数
        .task { await account.refreshTotp() }
        .onAppear(perform: refreshPermissions)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in refreshPermissions() }
    }

    /// 与「两步验证」一节同一口径：验证器列表读到了按列表，没读到按账号信息
    private var twoFactorOn: Bool {
        account.totpList.authenticators.map { !$0.isEmpty } ?? (account.user?.totpEnabled == true)
    }

    private var languageName: String {
        if settings.language == "system" { return loc("lang.system") }
        return Localization.shared.packs.first { $0.code == settings.language }?.name ?? settings.language
    }

    private func open(_ page: SettingsPage) { model.open(page, split: split) }

    private func refreshPermissions() {
        permsNotAllowed = SystemPermission.listed.filter { [.denied, .notDetermined].contains($0.status) }.count
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(p.tertiaryText)
    }

    /// 分组行：iPad 上当前右栏显示的那一行垫选中色。标题优先：放不下时标题折两行、右侧值省略，标题不挤成省略号
    private func row<V: View>(_ page: SettingsPage, @ViewBuilder value: () -> V) -> some View {
        let selected = split && model.splitPage == page
        return Button { open(page) } label: {
            HStack(spacing: 8) {
                TileLabel(title: loc(page.titleKey), symbol: page.symbol, color: page.color)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                value()
                    .font(.body)
                    .foregroundStyle(p.secondaryText)
                    .lineLimit(1)
                chevron
            }
            .contentShape(Rectangle())
        }
        .listRowBackground(selected ? p.accent.opacity(p.isDark ? 0.28 : 0.14) : p.card)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 账号卡：渐变圆形头像 + 显示名 / 用户名与连接状态 / 服务器与版本，点按进「账号与安全」
    private func accountCard(_ u: UserInfo) -> some View {
        let name = u.displayName.isEmpty ? u.username : u.displayName
        return Button { open(.account) } label: {
            HStack(spacing: 14) {
                Circle()
                    .fill(LinearGradient(colors: [p.accent.opacity(0.75), p.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 64, height: 64)
                    .overlay(Text(String(name.prefix(1)).uppercased()).font(.title2.weight(.bold)).foregroundStyle(p.accentText))
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.title3.weight(.semibold)).foregroundStyle(p.text).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(u.username).lineLimit(1)
                        StatusDot(color: stateColor, size: 7).padding(.leading, 2)
                        Text(stateText).lineLimit(1).fixedSize()
                    }
                    .font(.subheadline)
                    .foregroundStyle(p.secondaryText)
                    if let s = account.server {
                        HStack(spacing: 6) {
                            Text(s.name.isEmpty ? s.address : s.name)
                                .font(.footnote.monospaced()).foregroundStyle(p.secondaryText)
                                .lineLimit(1).truncationMode(.middle)
                            if !s.version.isEmpty {
                                Text("v" + s.version).font(.footnote).foregroundStyle(p.tertiaryText).lineLimit(1).fixedSize()
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                chevron
            }
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        // 右边距与普通行一致，箭头上下对齐
        .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 16, trailing: 20))
        .listRowBackground(p.card)
    }

    private var stateColor: Color {
        switch account.clientState {
        case .online: return p.success
        case .connecting: return p.warning
        case .offline, .loggedOut: return p.offline
        }
    }

    private var stateText: String {
        switch account.clientState {
        case .online: return loc("status.online")
        case .connecting: return loc("path.connecting")
        case .offline, .loggedOut: return loc("status.offline")
        }
    }

    /// 两步验证状态卡：已开启点按进「账号与安全」；未开启右侧「开启」直接打开添加验证器面板
    @ViewBuilder private func twoFactorCard(_ u: UserInfo) -> some View {
        if twoFactorOn {
            let count = account.totpList.authenticators.map { a in loc(a.count == 1 ? "settings.authenticatorsOne" : "settings.authenticators", a.count) }
            Button { open(.account) } label: {
                HStack(spacing: 8) {
                    // 「N 个验证器」放不下一行时挪到标题下面一行（英文标题长）
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            TileLabel(title: loc("settings.tfaOnTitle"), symbol: "checkmark.shield.fill", color: Color(uiColor: .systemGreen))
                                .lineLimit(1)
                                .fixedSize()
                            Spacer(minLength: 8)
                            if let count { Text(count).foregroundStyle(p.secondaryText).lineLimit(1).fixedSize() }
                        }
                        HStack(spacing: 14) {
                            IconTile(symbol: "checkmark.shield.fill", color: Color(uiColor: .systemGreen))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(loc("settings.tfaOnTitle")).foregroundStyle(p.text)
                                if let count { Text(count).font(.subheadline).foregroundStyle(p.secondaryText).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                        }
                    }
                    chevron
                }
                .contentShape(Rectangle())
            }
            .listRowBackground(p.card)
        } else {
            HStack(spacing: 8) {
                // 「开启」按钮保持完整，放不下时标题折行
                TileLabel(title: loc("settings.tfaOffTitle"), symbol: "shield.fill", color: Color(uiColor: .systemOrange))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button(loc("settings.tfaTurnOn")) { model.totpAdd = account.user?.totpEnabled == true }
                    .buttonStyle(TintedCapsuleButtonStyle())
                    .fixedSize()
            }
            .listRowBackground(p.card)
        }
    }
}

/// 强调色浅底的小胶囊按钮（两步验证卡片上的「开启」）
struct TintedCapsuleButtonStyle: ButtonStyle {
    @Environment(\.palette) private var p
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(minHeight: 30)
            .foregroundStyle(p.accent)
            .background(Capsule().fill(p.accent.opacity(p.isDark ? 0.24 : 0.14)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 终端配色小样：背景色圆角块里 3 个 ANSI 色小点（首页「终端」行的值）
struct TerminalThemeSwatch: View {
    let theme: TerminalTheme
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(theme.bgColor)
            .frame(width: 24, height: 16)
            .overlay(
                HStack(spacing: 2) {
                    ForEach([1, 2, 4], id: \.self) { i in Circle().fill(Color(hex: theme.ansi[i])).frame(width: 4, height: 4) }
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color(uiColor: .separator), lineWidth: 0.5))
    }
}

/// 终端配色预览卡：背景、提示符、文字与 6 个常用色（与安卓 TerminalThemeCard 一致），宽度填满所在网格列。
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
                .lineLimit(1)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(t.bgColor))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(selected ? p.accent : Color(uiColor: .separator), lineWidth: selected ? 2.5 : 0.5))
                Text(t.name).font(selected ? .caption.weight(.medium) : .caption)
                    .foregroundStyle(selected ? p.accent : p.secondaryText).lineLimit(1)
                    .padding(.leading, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
