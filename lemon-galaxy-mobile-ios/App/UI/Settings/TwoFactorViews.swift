import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins
import GalaxyKit

// 设置页「两步验证」一节：一个账号可以有多个验证器（每台手机上的验证器 App 各扫一个二维码，登录时任一个的验证码都认）。
// 与安卓 ui/settings/TwoFactorViews.kt 一致。

/// 两步验证的错误：内核给的文字是中文，按 code 换成当前语言；其余（如太频繁）直接显示内核的文字。
func totpErrorText(_ error: Error, _ loc: Strings) -> String {
    if let g = error as? GalaxyError, case .Auth(let code, _) = g {
        switch code {
        case "totp_invalid": return loc("totp.errInvalid")
        case "totp_current_invalid": return loc("totp.errCurrentInvalid")
        case "totp_last": return loc("totp.errLast")
        default: break
        }
    }
    return describeError(error)
}

private func totpErrorCode(_ error: Error) -> String? {
    if let g = error as? GalaxyError, case .Auth(let code, _) = g { return code }
    return nil
}

/// 验证器的名字（空 = 没起名）
func totpName(_ a: TotpAuthenticator, _ loc: Strings) -> String {
    a.name.trimmingCharacters(in: .whitespaces).isEmpty ? loc("totp.defaultName") : a.name
}

/// 删除 / 关闭时要输入验证码的那个面板的对象
enum TotpCodeAction: Identifiable {
    case remove(TotpAuthenticator, isLast: Bool)
    case disable

    var id: String {
        switch self {
        case .remove(let a, _): return "r\(a.id)"
        case .disable: return "d"
        }
    }
}

/// 设置页里的「两步验证」一节
struct TwoFactorSection: View {
    var onAdd: () -> Void
    var onCode: (TotpCodeAction) -> Void
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        let list = account.totpList
        let auths = list.authenticators
        let on = auths.map { !$0.isEmpty } ?? (account.user?.totpEnabled == true)
        Section {
            HStack(spacing: 8) {
                TileLabel(title: loc("totp.status"), symbol: "lock.shield.fill", color: on ? Color(uiColor: .systemGreen) : Color(uiColor: .systemGray))
                Spacer(minLength: 8)
                Text(statusText(on: on, count: auths?.count)).foregroundStyle(p.secondaryText).lineLimit(1)
            }
            switch list {
            case .loading:
                if on { HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 4) }
            case .failed(let message):
                HStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 18)).foregroundStyle(Color(uiColor: .systemOrange)).frame(width: 30)
                    Text(message).font(.subheadline).foregroundStyle(p.secondaryText).lineLimit(3)
                    Spacer(minLength: 8)
                    Button(loc("common.retry")) { Task { await account.refreshTotp() } }
                        .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                }
            case .loaded(let items):
                ForEach(items, id: \.id) { a in
                    AuthenticatorRow(auth: a) { onCode(.remove(a, isLast: items.count <= 1)) }
                }
            }
            if on {
                Button(action: onAdd) {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .medium)).frame(width: 30)
                        Text(loc("totp.add"))
                    }
                    .foregroundStyle(p.accent)
                }
                Button { onCode(.disable) } label: { Text(loc("totp.disableTitle")).foregroundStyle(p.danger) }
            } else {
                Button(action: onAdd) {
                    HStack(spacing: 14) {
                        Image(systemName: "plus").font(.system(size: 18, weight: .medium)).frame(width: 30)
                        Text(loc("totp.setupTitle"))
                    }
                    .foregroundStyle(p.accent)
                }
            }
        } header: {
            HStack {
                Text(loc("settings.twoFactor"))
                Spacer()
                InfoButton(text: loc("totp.sectionInfo"), size: 15)
            }
        }
        .galaxyRow()
    }

    private func statusText(on: Bool, count: Int?) -> String {
        guard on else { return loc("tf.off") }
        guard let count else { return loc("tf.on") }
        return loc(count == 1 ? "totp.statusOnOne" : "totp.statusOn", count)
    }
}

private struct AuthenticatorRow: View {
    let auth: TotpAuthenticator
    var onRemove: () -> Void
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        HStack(spacing: 14) {
            IconTile(symbol: "iphone", color: Color(uiColor: .systemBlue))
            VStack(alignment: .leading, spacing: 2) {
                Text(totpName(auth, loc)).foregroundStyle(p.text).lineLimit(1)
                Text(detail).font(.footnote).foregroundStyle(p.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(action: onRemove) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.danger)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(p.danger.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("common.delete"))
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive, action: onRemove) { Label(loc("common.delete"), systemImage: "trash") }
        }
    }

    /// 「添加于 日期 · 最近使用 相对时间」或「… · 还没用来登录过」；旧版服务器（id 0）没有添加时间，只显示后半句
    private var detail: String {
        let used = auth.lastUsedAtMs > 0 ? loc("totp.lastUsed", Fmt.relative(auth.lastUsedAtMs, strings: loc)) : loc("totp.neverUsed")
        guard auth.createdAtMs > 0 else { return used }
        let f = DateFormatter()
        f.locale = Locale(identifier: loc.code)
        f.dateStyle = .medium
        f.timeStyle = .none
        let date = f.string(from: Date(timeIntervalSince1970: TimeInterval(auth.createdAtMs) / 1000))
        return loc("totp.added", date) + " · " + used
    }
}

/// 添加验证器（第一次开启也用它）：二维码 + 密钥（可复制、可在本机验证器中打开）+ 名字 + 新验证器的验证码，
/// 已开启时再填一个已有验证器的验证码。验证码不对时只清空对应那一栏。
struct TotpAddSheet: View {
    /// 打开面板时是否已经开着两步验证（再加一台手机）
    let enabled: Bool
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var setup: TotpSetup?
    @State private var name = ""
    @State private var code = ""
    @State private var current = ""
    @State private var error: String?
    @State private var busy = false

    private var ready: Bool { setup != nil && code.count == 6 && (!enabled || current.count == 6) }

    var body: some View {
        NavigationStack {
            Form {
                if let setup {
                    Section {
                        HStack {
                            Spacer()
                            QrCodeView(text: setup.otpauthUri, size: 184)
                                .accessibilityLabel(loc("totp.qrDesc"))
                            Spacer()
                        }
                    }
                    .listRowBackground(Color.clear)
                    Section {
                        Text(grouped(setup.secret))
                            .font(.headline.monospaced())
                            .foregroundStyle(p.text)
                            .textSelection(.enabled)
                        Button { UIPasteboard.general.string = setup.secret; app.showToast(loc("common.copied")) } label: {
                            Label(loc("common.copy"), systemImage: "doc.on.doc")
                        }
                        if let url = URL(string: setup.otpauthUri), UIApplication.shared.canOpenURL(url) {
                            Link(destination: url) { Label(loc("totp.openAuthenticator"), systemImage: "arrow.up.forward.app") }
                        }
                    } header: {
                        HStack { Text(loc("totp.secret")); Spacer(); InfoButton(text: loc("totp.setupInfo"), size: 15) }
                    }
                    .galaxyRow()
                    Section(loc("totp.name")) {
                        // 名字多是 iPhone、iPad 这类：不自动大写首字母
                        TextField(loc("totp.namePlaceholder"), text: Binding(get: { name }, set: { name = String($0.prefix(40)) }))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .galaxyRow()
                    Section(loc("totp.newCode")) {
                        codeField(loc("totp.sixDigits"), $code)
                    }
                    .galaxyRow()
                    if enabled {
                        Section(loc("totp.currentCode")) {
                            codeField(loc("totp.sixDigits"), $current)
                        }
                        .galaxyRow()
                    }
                } else if error == nil {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }.listRowBackground(Color.clear)
                }
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(p.danger) }.galaxyRow() }
            }
            .galaxyList()
            .navigationTitle(loc(enabled ? "totp.add" : "totp.setupTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(loc("totp.addDone"), action: submit).fontWeight(.semibold).disabled(!ready)
                    }
                }
            }
            .task {
                guard setup == nil else { return }
                do { setup = try await account.totpSetup() } catch { self.error = totpErrorText(error, loc) }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func codeField(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: Binding(get: { text.wrappedValue }, set: { text.wrappedValue = String($0.filter(\.isNumber).prefix(6)) }))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .monospacedDigit()
    }

    private func grouped(_ secret: String) -> String {
        stride(from: 0, to: secret.count, by: 4).map { i -> String in
            let s = secret.index(secret.startIndex, offsetBy: i)
            let e = secret.index(s, offsetBy: min(4, secret.count - i))
            return String(secret[s..<e])
        }.joined(separator: " ")
    }

    private func submit() {
        busy = true
        error = nil
        Task {
            do {
                try await account.totpAdd(code: code, name: name, currentCode: enabled ? current : nil)
                app.showToast(loc(enabled ? "totp.addedToast" : "totp.enabledToast"))
                dismiss()
            } catch {
                self.error = totpErrorText(error, loc)
                switch totpErrorCode(error) {
                case "totp_current_invalid": current = ""
                case "totp_invalid": code = ""
                default: break
                }
            }
            busy = false
        }
    }
}

/// 删除一个验证器，或关闭两步验证（删掉全部）：输入任一个验证器的验证码再执行。验证码不对时清空重填，面板不关。
struct TotpCodeSheet: View {
    let action: TotpCodeAction
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var code = ""
    @State private var error: String?
    @State private var busy = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(message).foregroundStyle(p.text)
                    TextField(loc("totp.anyCode"), text: Binding(get: { code }, set: { code = String($0.filter(\.isNumber).prefix(6)) }))
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                        .monospacedDigit()
                        .focused($focused)
                }
                .galaxyRow()
                if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(p.danger) }.galaxyRow() }
            }
            .galaxyList()
            .compactSheetList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button(role: .destructive, action: submit) { Text(confirmText).foregroundStyle(code.count == 6 ? p.danger : p.tertiaryText) }
                            .fontWeight(.semibold)
                            .disabled(code.count != 6)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .onAppear { focused = true }
    }

    private var title: String {
        switch action {
        case .remove(let a, _): return loc("totp.removeTitle", totpName(a, loc))
        case .disable: return loc("totp.disableTitle")
        }
    }

    private var message: String {
        switch action {
        case .remove(_, let last): return loc(last ? "totp.removeLastMessage" : "totp.removeMessage")
        case .disable: return loc("totp.disableMessage")
        }
    }

    private var confirmText: String {
        if case .disable = action { return loc("totp.disable") }
        return loc("common.delete")
    }

    private func submit() {
        busy = true
        error = nil
        Task {
            do {
                switch action {
                case .remove(let a, let last):
                    try await account.totpRemove(id: a.id, code: code)
                    app.showToast(loc(last ? "totp.disabledToast" : "totp.removedToast"))
                case .disable:
                    try await account.totpDisable(code)
                    app.showToast(loc("totp.disabledToast"))
                }
                dismiss()
            } catch {
                self.error = totpErrorText(error, loc)
                code = ""
            }
            busy = false
        }
    }
}

/// 二维码：白底黑块，四周留 4 格白边；每格按整数个像素放大，任何尺寸都不糊。
struct QrCodeView: View {
    let text: String
    var size: CGFloat = 184
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if let (image, modules) = Self.render(text) {
            // 一格占几个物理像素：取整，保证边缘锐利
            let cells = CGFloat(modules + 8)
            let px = max(1, floor(size * displayScale / cells))
            let side = px * cells / displayScale
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: px * CGFloat(modules) / displayScale, height: px * CGFloat(modules) / displayScale)
                .frame(width: side, height: side)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// 生成二维码位图（每格 1 像素，不含白边）与边长格数
    static func render(_ text: String) -> (CGImage, Int)? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let out = filter.outputImage else { return nil }
        // CIQRCodeGenerator 自带 1 格白边：裁掉，白边由视图自己按 4 格留
        let inner = out.cropped(to: out.extent.insetBy(dx: 1, dy: 1))
        guard let cg = CIContext(options: [.useSoftwareRenderer: false]).createCGImage(inner, from: inner.extent) else { return nil }
        return (cg, Int(inner.extent.width))
    }
}
