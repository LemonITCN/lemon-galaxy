import SwiftUI

/// 服务器地址：host:port#sha256-指纹（security.md 第 7 节）。host 可以是域名、IPv4 或 [IPv6]。
struct ServerAddress: Equatable {
    let host: String
    let port: Int
    let fingerprint: String

    static func parse(_ raw: String) -> ServerAddress? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let hashIdx = s.firstIndex(of: "#") else { return nil }
        let hostPort = String(s[..<hashIdx])
        let fp = String(s[s.index(after: hashIdx)...])
        guard fp.hasPrefix("sha256-") else { return nil }
        let body = fp.dropFirst("sha256-".count)
        // SHA-256 摘要 base64 / base64url 编码：43 或 44 个字符
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/-_=")
        guard (43...44).contains(body.count), body.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        var host = ""
        var portStr = ""
        if hostPort.hasPrefix("[") {
            guard let close = hostPort.firstIndex(of: "]") else { return nil }
            host = String(hostPort[hostPort.index(after: hostPort.startIndex)..<close])
            let rest = hostPort[hostPort.index(after: close)...]
            guard rest.hasPrefix(":") else { return nil }
            portStr = String(rest.dropFirst())
            guard host.contains(":") else { return nil }
        } else {
            guard let colon = hostPort.lastIndex(of: ":") else { return nil }
            host = String(hostPort[..<colon])
            portStr = String(hostPort[hostPort.index(after: colon)...])
            let hostChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
            guard !host.isEmpty, host.unicodeScalars.allSatisfy(hostChars.contains), !host.hasPrefix("."), !host.hasPrefix("-") else { return nil }
        }
        guard let port = Int(portStr), (1...65535).contains(port) else { return nil }
        return ServerAddress(host: host, port: port, fingerprint: fp)
    }
}

@MainActor
final class LoginModel: ObservableObject {
    enum Step { case credentials, totp, changePassword }
    enum Mode { case password, qr }
    @Published var step: Step = .credentials
    @Published var mode: Mode = .password
    /// 扫码登录：当前二维码与状态
    @Published var qr: QrCodeImage?
    @Published var qrState: QrLoginState?
    @Published var qrLoading = false
    /// 当前二维码是用哪个服务器地址要的（地址改了才作废）
    var qrServer = ""
    var qrTask: Task<Void, Never>?
    @Published var server = ""
    @Published var username = ""
    @Published var password = ""
    @Published var totp = ""
    @Published var newPassword = ""
    @Published var confirmPassword = ""
    @Published var busy = false
    @Published var error: String?
    @Published var rememberServer = true
}

struct LoginView: View {
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var settings: AppSettings
    @Environment(\.palette) var p
    @Environment(\.loc) var loc
    @StateObject var model = LoginModel()
    var preset: ((LoginModel) -> Void)? = nil

    var body: some View {
        ZStack {
            background
            VStack(spacing: 22) {
                brand
                VStack(alignment: .leading, spacing: 16) {
                    switch model.step {
                    case .credentials: credentials
                    case .totp: totpStep
                    case .changePassword: changePasswordStep
                    }
                    if let e = model.error {
                        HStack(alignment: .top, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(p.danger)
                            Text(e).font(.system(size: 12)).foregroundStyle(p.danger).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(24)
                .frame(width: 380)
                .background(RoundedRectangle(cornerRadius: 14).fill(p.card).shadow(color: .black.opacity(p.isDark ? 0.4 : 0.08), radius: 20, y: 6))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(p.border, lineWidth: 0.5))
                footer
            }
        }
        .onAppear {
            if model.server.isEmpty { model.server = settings.lastServer }
            if model.username.isEmpty { model.username = settings.lastUsername }
            // 模拟内核：预填演示地址，方便直接体验（任意密码可登录，用户名含 totp / new 可演示两步验证与首次改密码）
            if app.core.isMock && model.server.isEmpty && !app.selfTest {
                model.server = "demo.lemongalaxy.test:7443#sha256-TW9ja0NvcmVEZW1vU2VydmVyRmluZ2VycHJpbnQwMDA"
                if model.username.isEmpty { model.username = "alice" }
            }
            preset?(model)
        }
        .onDisappear { stopQr() }
    }

    private var background: some View {
        ZStack {
            p.content
            // 克制的背景：极淡的强调色径向渐变
            RadialGradient(colors: [p.accent.opacity(p.isDark ? 0.16 : 0.10), .clear], center: .topLeading, startRadius: 0, endRadius: 700)
            RadialGradient(colors: [p.accent.opacity(p.isDark ? 0.08 : 0.05), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 600)
        }
    }

    private var brand: some View {
        VStack(spacing: 10) {
            AppMark(size: 52)
            Text("LemonGalaxy").font(.system(size: 22, weight: .semibold)).foregroundStyle(p.text)
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Menu {
                Button(loc("settings.language.system")) { settings.language = "system" }
                ForEach(Localization.shared.packs) { pack in
                    Button(pack.name) { settings.language = pack.code }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "globe")
                    Text(Localization.shared.strings.pack.name)
                }
                .font(.system(size: 12)).foregroundStyle(p.secondaryText)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            if app.core.isMock {
                Text(loc("about.mock")).font(.system(size: 11)).foregroundStyle(p.warning)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(p.warning.opacity(0.12)))
            }
        }
    }

    // MARK: 第一步：服务器、用户名、密码

    private var serverValid: Bool { ServerAddress.parse(model.server) != nil }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(loc("login.title")).font(.system(size: 16, weight: .semibold))
            Picker("", selection: Binding(get: { model.mode }, set: { switchMode($0) })) {
                Text(loc("login.mode.password")).tag(LoginModel.Mode.password)
                Text(loc("login.mode.qr")).tag(LoginModel.Mode.qr)
            }
            .pickerStyle(.segmented).labelsHidden()
            field(loc("login.server"), info: loc("login.server.info")) {
                TextField("galaxy.example.com:7443#sha256-…", text: $model.server)
                    .fieldStyle(invalid: !model.server.isEmpty && !serverValid)
                    .font(.system(size: 12.5, design: .monospaced))
                    .onChange(of: model.server) { v in
                        if model.mode == .qr && (model.qr != nil || model.qrLoading) && v.trimmingCharacters(in: .whitespaces) != model.qrServer { stopQr() }
                    }
            }
            if !model.server.isEmpty && !serverValid {
                Text(loc("login.server.invalid")).font(.system(size: 11.5)).foregroundStyle(p.danger)
            }
            if model.mode == .qr {
                qrPanel
            } else {
                field(loc("login.username"), info: nil) {
                    TextField("", text: $model.username).fieldStyle()
                }
                field(loc("login.password"), info: nil) {
                    SecureField("", text: $model.password).fieldStyle().onSubmit(login)
                }
                Toggle(loc("login.remember"), isOn: $model.rememberServer).toggleStyle(.checkbox).font(.system(size: 12))
                Button(action: login) {
                    HStack {
                        if model.busy { ProgressView().controlSize(.small).tint(p.accentText) }
                        Text(loc("login.signIn"))
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy || !serverValid || model.username.isEmpty || model.password.isEmpty)
            }
        }
    }

    // MARK: 扫码登录

    private var qrPanel: some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(Color.white).frame(width: 216, height: 216)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(p.border, lineWidth: 0.5))
                if let qr = model.qr {
                    QRCodeView(size: Int(qr.size), modules: qr.modules, side: 200)
                        .opacity(qrCovered ? 0.12 : 1)
                } else if model.qrLoading {
                    ProgressView().controlSize(.regular)
                } else {
                    Image(systemName: "qrcode").font(.system(size: 72, weight: .ultraLight)).foregroundStyle(Color.black.opacity(0.18))
                }
                qrOverlay
            }
            .frame(maxWidth: .infinity)
            HStack(spacing: 5) {
                Text(qrStatusText).font(.system(size: 12)).foregroundStyle(p.secondaryText).multilineTextAlignment(.center)
                InfoButton(text: loc("login.qr.info"))
            }
            .frame(maxWidth: .infinity)
            if model.qr == nil && !model.qrLoading {
                Button(action: startQr) { Text(loc("login.qr.get")).frame(maxWidth: .infinity) }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!serverValid)
            }
        }
    }

    /// 已扫码 / 过期 / 手机上取消 / 失败时盖在二维码上
    private var qrCovered: Bool {
        switch model.qrState {
        case .scanned, .expired, .rejected, .failed, .done: return true
        default: return false
        }
    }

    @ViewBuilder
    private var qrOverlay: some View {
        switch model.qrState {
        case .scanned, .done:
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(Color(hex: "#2E9D5B"))
                Text(loc("login.qr.scanned")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.black.opacity(0.8))
            }
        case .expired:
            qrCoverAction(icon: "clock.arrow.circlepath", title: loc("login.qr.expired"), button: loc("login.qr.refresh"))
        case .rejected:
            qrCoverAction(icon: "xmark.circle", title: loc("login.qr.rejected"), button: loc("login.qr.again"))
        case .failed:
            qrCoverAction(icon: "exclamationmark.triangle", title: "", button: loc("login.qr.again"))
        default:
            EmptyView()
        }
    }

    private func qrCoverAction(icon: String, title: String, button: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 30, weight: .light)).foregroundStyle(Color.black.opacity(0.7))
            if !title.isEmpty { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.black.opacity(0.8)) }
            Button(button, action: startQr).buttonStyle(PrimaryButtonStyle())
        }
    }

    private var qrStatusText: String {
        switch model.qrState {
        case .scanned(_, let name), .done(_, let name, _): return loc("login.qr.scannedBy", name)
        case .failed(let m): return m
        default: return serverValid ? loc("login.qr.hint") : loc("login.qr.needServer")
        }
    }

    private func switchMode(_ m: LoginModel.Mode) {
        guard m != model.mode else { return }
        model.mode = m
        model.error = nil
        if m == .qr {
            if serverValid { startQr() }
        } else {
            stopQr()
        }
    }

    /// 要一张二维码，然后一直等手机：已扫码 → 确认后登录完成；过期 / 取消 / 失败停下等用户点
    private func startQr() {
        guard serverValid else { return }
        stopQr()
        model.error = nil
        model.qrLoading = true
        let server = model.server.trimmingCharacters(in: .whitespaces)
        model.qrServer = server
        let client = app.client
        model.qrTask = Task { @MainActor in
            do {
                let img = try await client.qrLoginStart(server: server)
                if Task.isCancelled { return }
                model.qr = img
                model.qrState = .waiting
                model.qrLoading = false
                while !Task.isCancelled {
                    let st = try await client.qrLoginPoll(waitMs: 20_000)
                    if Task.isCancelled { return }
                    model.qrState = st
                    switch st {
                    case .done(let username, _, _):
                        model.username = username
                        remember()
                        app.didLogin()
                        return
                    case .expired, .rejected, .failed:
                        return
                    default:
                        continue
                    }
                }
            } catch {
                if Task.isCancelled { return }
                model.qrLoading = false
                model.error = AppModel.describe(error)
            }
        }
    }

    private func stopQr() {
        model.qrTask?.cancel()
        model.qrTask = nil
        if model.qr != nil || model.qrLoading { app.client.qrLoginCancel() }
        model.qr = nil
        model.qrState = nil
        model.qrLoading = false
    }

    // MARK: 第二步：两步验证

    private var totpStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeader(loc("login.totp.title"), icon: "lock.shield")
            Text(loc("login.totp.prompt")).font(.system(size: 12.5)).foregroundStyle(p.secondaryText)
            TextField("000000", text: $model.totp)
                .fieldStyle()
                .font(.system(size: 20, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .onSubmit(login)
            HStack {
                Button(loc("common.back")) { model.step = .credentials; model.totp = ""; model.error = nil }
                    .buttonStyle(SecondaryButtonStyle())
                Spacer()
                Button(loc("login.verify"), action: login)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.busy || model.totp.filter(\.isNumber).count != 6)
            }
        }
    }

    // MARK: 第三步：首次登录改密码

    private var passwordStrength: Int {
        let s = model.newPassword
        var score = 0
        if s.count >= 8 { score += 1 }
        if s.count >= 12 { score += 1 }
        if s.contains(where: \.isNumber) && s.contains(where: \.isLetter) { score += 1 }
        if s.contains(where: { !$0.isLetter && !$0.isNumber }) { score += 1 }
        return score
    }

    private var changePasswordStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepHeader(loc("login.change.title"), icon: "key")
            HStack(spacing: 6) {
                Text(loc("login.change.prompt")).font(.system(size: 12.5)).foregroundStyle(p.secondaryText)
                InfoButton(text: loc("login.change.info"))
            }
            field(loc("login.change.new"), info: nil) {
                SecureField("", text: $model.newPassword).fieldStyle()
            }
            HStack(spacing: 4) {
                ForEach(0..<4) { i in
                    RoundedRectangle(cornerRadius: 2).fill(i < passwordStrength ? strengthColor : p.border).frame(height: 4)
                }
            }
            field(loc("login.change.confirm"), info: nil) {
                SecureField("", text: $model.confirmPassword).fieldStyle(invalid: !model.confirmPassword.isEmpty && model.confirmPassword != model.newPassword)
                    .onSubmit(changePassword)
            }
            Button(action: changePassword) {
                HStack {
                    if model.busy { ProgressView().controlSize(.small) }
                    Text(loc("login.change.submit"))
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
            .disabled(model.busy || model.newPassword.count < 8 || model.newPassword != model.confirmPassword)
        }
    }

    private var strengthColor: Color {
        switch passwordStrength {
        case 0, 1: return p.danger
        case 2: return p.warning
        default: return p.success
        }
    }

    private func stepHeader(_ title: String, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 16)).foregroundStyle(p.accent)
            Text(title).font(.system(size: 16, weight: .semibold))
        }
    }

    private func field<C: View>(_ label: String, info: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Text(label).font(.system(size: 12)).foregroundStyle(p.secondaryText)
                if let info { InfoButton(text: info) }
            }
            content()
        }
    }

    // MARK: 动作

    private func login() {
        guard !model.busy else { return }
        model.busy = true
        model.error = nil
        let totp = model.step == .totp ? model.totp.filter(\.isNumber) : nil
        Task {
            defer { model.busy = false }
            do {
                let r = try await app.client.login(server: model.server.trimmingCharacters(in: .whitespaces),
                                                   username: model.username, password: model.password, totp: totp)
                switch r {
                case .success:
                    remember()
                    app.didLogin()
                case .needTotp:
                    model.step = .totp
                case .mustChangePassword:
                    model.step = .changePassword
                }
            } catch {
                model.error = AppModel.describe(error)
            }
        }
    }

    private func changePassword() {
        guard model.newPassword == model.confirmPassword, model.newPassword.count >= 8 else { return }
        model.busy = true
        model.error = nil
        Task {
            defer { model.busy = false }
            do {
                try await app.client.completeFirstLogin(newPassword: model.newPassword)
                remember()
                app.didLogin()
            } catch {
                model.error = AppModel.describe(error)
            }
        }
    }

    private func remember() {
        settings.lastUsername = model.username
        settings.lastServer = model.rememberServer ? model.server : ""
        model.password = ""
        model.newPassword = ""
        model.confirmPassword = ""
    }
}

/// 应用标志：深色圆角方块 + 黄绿渐变的星轨弧线（矢量自绘）。所有端的图标都按这个画（scripts/icons/make_icons.py）
struct AppMark: View {
    var size: CGFloat = 40
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(LinearGradient(colors: [Color(hex: "#1B1F2A"), Color(hex: "#0E1016")], startPoint: .top, endPoint: .bottom))
            // 拐角用圆角：addArc 前的 move 落点与弧起点有微小浮点差，会补一段极短连线，尖角拐角会在线头冒出尖刺
            GalaxyArcs()
                .stroke(LinearGradient(colors: [Color(hex: "#F5D90A"), Color(hex: "#7BD35A")], startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round, lineJoin: .round))
                .padding(size * 0.2)
            Circle().fill(Color(hex: "#F5D90A")).frame(width: size * 0.13, height: size * 0.13)
        }
        .frame(width: size, height: size)
    }
}

struct GalaxyArcs: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        p.addArc(center: c, radius: r.width * 0.5, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
        p.move(to: CGPoint(x: c.x + r.width * 0.5 * cos(.pi * 20 / 180), y: c.y + r.width * 0.5 * sin(.pi * 20 / 180)))
        p.addArc(center: c, radius: r.width * 0.5, startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
        p.move(to: CGPoint(x: c.x + r.width * 0.3 * cos(.pi * 290 / 180), y: c.y + r.width * 0.3 * sin(.pi * 290 / 180)))
        p.addArc(center: c, radius: r.width * 0.3, startAngle: .degrees(290), endAngle: .degrees(70), clockwise: false)
        return p
    }
}
