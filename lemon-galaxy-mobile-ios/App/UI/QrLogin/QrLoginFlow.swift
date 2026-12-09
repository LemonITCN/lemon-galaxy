import SwiftUI
import UIKit
import GalaxyKit

/// 扫码确认登录（这台手机是「已登录的手机」）：扫一扫（全屏相机）→ 读取登录请求 → 确认页 → 确认 / 取消。
/// 从系统相机扫到 lemongalaxy://login?… 打开 App 时跳过相机，直接从读取开始。
struct QrLoginFlow: View {
    let entry: AppModel.QrLoginEntry
    @EnvironmentObject var app: AppModel
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    enum Stage: Equatable {
        case scanning
        /// 正在向服务器读取登录请求；fromCamera 为真时叠在相机画面上
        case looking(code: String, fromCamera: Bool)
        case confirm(QrScanInfo)
        /// 读取或确认失败，只能重新扫码
        case failed(String)
    }

    @State private var stage: Stage
    @State private var cameraFailure: CodeScannerView.Failure?
    /// 扫码页底部的提示（不是登录二维码、过期、别的服务器……），几秒后消失，期间接着扫
    @State private var banner: String?
    @State private var bannerToken = UUID()
    /// 已经判定不能用的码：再对准它只重复提示，不再问服务器
    @State private var badCodes: [String: String] = [:]
    @State private var retryAfter: [String: Date] = [:]
    @State private var busy: Busy?
    enum Busy { case approving, rejecting }

    init(entry: AppModel.QrLoginEntry) {
        self.entry = entry
        _stage = State(initialValue: entry.code.map { .looking(code: $0, fromCamera: false) } ?? .scanning)
    }

    var body: some View {
        Group {
            switch stage {
            // 扫码与读取（相机上叠转圈）是同一个分支：相机不重建
            case .scanning, .looking(_, fromCamera: true):
                scanner(lookingUp: stage != .scanning)
            case .looking:
                loadingPage
            case .confirm(let info):
                ConfirmPage(info: info, busy: busy, onApprove: approve, onReject: reject, back: backButton(reject))
            case .failed(let message):
                failedPage(message)
            }
        }
        .task(id: lookupCode) {
            guard let code = lookupCode else { return }
            await lookup(code)
        }
        .onChange(of: account.phase) { if $0 != .main { dismiss() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 从系统设置里打开相机权限回来：重新起相机
            if cameraFailure == .denied, SystemPermission.camera.status == .authorized { cameraFailure = nil }
        }
    }

    private var lookupCode: String? {
        if case .looking(let code, _) = stage { return code }
        return nil
    }

    // MARK: 扫码页

    private func scanner(lookingUp: Bool) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let cameraFailure {
                CameraUnavailableView(failure: cameraFailure)
            } else {
                GeometryReader { geo in
                    let rect = ScannerViewfinder.windowRect(in: geo.size)
                    ZStack {
                        CodeScannerView(paused: lookingUp, onCode: handleScanned, onFailure: { cameraFailure = $0 })
                        ScannerViewfinder(rect: rect)
                        if lookingUp {
                            VStack(spacing: 12) {
                                ProgressView().tint(.white).controlSize(.large)
                                Text(loc("qr.checking")).font(.subheadline).foregroundStyle(.white)
                            }
                            .frame(width: rect.width, height: rect.height)
                            .galaxyGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), dark: true)
                            .position(x: rect.midX, y: rect.midY)
                        }
                        VStack(spacing: 14) {
                            Text(loc("qr.scanPrompt"))
                                .font(.callout)
                                .foregroundStyle(.white)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .galaxyGlass(in: Capsule(), dark: true)
                            if let banner {
                                Label(banner, systemImage: "exclamationmark.triangle.fill")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white)
                                    .multilineTextAlignment(.leading)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .galaxyGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), tint: p.danger.opacity(0.85), dark: true)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                        .frame(width: max(0, geo.size.width - 48))
                        .position(x: geo.size.width / 2, y: min(geo.size.height - 70, rect.maxY + 64))
                    }
                }
                .ignoresSafeArea()
            }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .galaxyGlass(in: Circle(), interactive: true, dark: true)
            }
            .padding(.leading, 16)
            .padding(.top, 8)
            .accessibilityLabel(loc("common.back"))
        }
        .overlay(alignment: .top) {
            Text(loc("qr.scan"))
                .font(.headline)
                .foregroundStyle(.white)
                .frame(height: 40)
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
        .statusBarHidden(true)
    }

    private func handleScanned(_ raw: String) {
        guard case .scanning = stage else { return }
        let code = LoginQR.normalized(raw)
        let key = code ?? raw
        if let known = badCodes[key] {
            showBanner(known)
            return
        }
        // 刚因为网络等原因没读成的码：等一会儿再试，别对着它连续请求
        if let until = retryAfter[key], until > Date() { return }
        guard let code else {
            let m = loc("qr.notLoginCode")
            badCodes[raw] = m
            showBanner(m)
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.easeOut(duration: 0.15)) { banner = nil }
        stage = .looking(code: code, fromCamera: true)
    }

    private func showBanner(_ text: String) {
        let token = UUID()
        bannerToken = token
        withAnimation(.easeOut(duration: 0.2)) { banner = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard bannerToken == token else { return }
            withAnimation(.easeIn(duration: 0.2)) { banner = nil }
        }
    }

    private func lookup(_ code: String) async {
        let fromCamera: Bool
        if case .looking(_, let f) = stage { fromCamera = f } else { return }
        do {
            let info = try await account.qrScan(code)
            withAnimation(.easeInOut(duration: 0.2)) { stage = .confirm(info) }
        } catch {
            guard !isCancellation(error) else { return }
            let m = LoginQR.errorText(error)
            if fromCamera {
                // 码本身有问题（过期、用过、别的服务器）：记下来不再问；网络等问题允许稍后再扫同一个码
                if LoginQR.errorCode(error) != nil { badCodes[code] = m } else { retryAfter[code] = Date().addingTimeInterval(4) }
                stage = .scanning
                showBanner(m)
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            } else {
                stage = .failed(m)
            }
        }
    }

    // MARK: 从链接打开时的读取页 / 失败页

    private var loadingPage: some View {
        NavigationStack {
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text(loc("qr.checking")).font(.subheadline).foregroundStyle(p.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(p.background.ignoresSafeArea())
            .navigationTitle(loc("qr.confirmTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { backButton { dismiss() } } }
        }
    }

    /// 左上返回（与安卓一致）：确认页上等于取消
    private func backButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: "chevron.left").fontWeight(.semibold) }
            .disabled(busy != nil)
            .accessibilityLabel(loc("common.back"))
    }

    /// 失败页（与安卓一致）：红色感叹号、标题「无法确认登录」、原因；「重新扫码」「返回」
    private func failedPage(_ message: String) -> some View {
        NavigationStack {
            VStack(spacing: 16) {
                Spacer()
                Image(systemName: "exclamationmark.circle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(p.danger)
                Text(loc("qr.failedTitle"))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(p.text)
                if !message.isEmpty {
                    Text(message)
                        .font(.subheadline)
                        .foregroundStyle(p.secondaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 32)
                }
                Spacer()
                Button(loc("qr.rescan")) { rescan() }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.horizontal, 24)
                    .frame(maxWidth: 440)
                Button(loc("common.back")) { dismiss() }
                    .font(.body.weight(.medium))
                    .frame(minHeight: 44)
                    .padding(.bottom, 12)
            }
            .frame(maxWidth: .infinity)
            .background(p.background.ignoresSafeArea())
            .navigationTitle(loc("qr.confirmTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { backButton { dismiss() } } }
        }
    }

    private func rescan() {
        banner = nil
        busy = nil
        withAnimation(.easeInOut(duration: 0.2)) { stage = .scanning }
    }

    // MARK: 确认 / 取消

    private func approve() {
        guard busy == nil else { return }
        busy = .approving
        Task {
            do {
                try await account.qrApprove()
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                app.showToast(loc("qr.approved"))
                dismiss()
            } catch {
                busy = nil
                // 内核确认时就把这次扫码用掉了：失败后只能重新扫
                withAnimation(.easeInOut(duration: 0.2)) { stage = .failed(LoginQR.errorText(error)) }
            }
        }
    }

    private func reject() {
        guard busy == nil else { return }
        busy = .rejecting
        Task {
            // 拒绝失败也照样关掉：对方的二维码到时自然过期
            try? await account.qrReject()
            app.showToast(loc("qr.rejected"))
            dismiss()
        }
    }
}

/// 确认页：是哪台设备、登录哪个账号、确认后意味着什么
private struct ConfirmPage<Back: View>: View {
    let info: QrScanInfo
    let busy: QrLoginFlow.Busy?
    let onApprove: () -> Void
    let onReject: () -> Void
    let back: Back
    @EnvironmentObject var account: GalaxyAccount
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    VStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(p.accent.opacity(0.14))
                            .frame(width: 84, height: 84)
                            .overlay(Image(systemName: deviceSymbol).font(.system(size: 38, weight: .regular)).foregroundStyle(p.accent))
                        Text(info.deviceName.isEmpty ? loc("qr.unknownDevice") : info.deviceName)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(p.text)
                            .multilineTextAlignment(.center)
                        // 「主控端 / 被控端 / 手机 · 平台」（与安卓一致）
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(p.secondaryText)
                    }
                    .padding(.top, 12)

                    // 系统、应用版本、IP、登录账号；空值整行不显示（与安卓一致）
                    let rows = [(loc("device.system"), info.osVersion), (loc("qr.appVersion"), info.appVersion),
                                (loc("qr.ip"), info.ip), (loc("qr.account"), accountText)].filter { !$0.1.isEmpty }
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.offset) { i, r in row(r.0, r.1, last: i == rows.count - 1) }
                    }
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.card))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(p.border.opacity(0.6), lineWidth: 0.5))

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: info.grantsControl ? "exclamationmark.shield.fill" : "person.badge.key.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(info.grantsControl ? p.warning : p.info)
                        Text(loc(info.grantsControl ? "qr.grantsControl" : "qr.noControl"))
                            .font(.callout)
                            .foregroundStyle(p.text)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        InfoButton(text: loc("qr.confirmInfo"))
                    }
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill((info.grantsControl ? p.warning : p.info).opacity(0.1)))
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
            }
            .background(p.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    Button(action: onApprove) {
                        if busy == .approving { ProgressView().tint(p.accentText) } else { Text(loc("qr.approve")) }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    Button(action: onReject) {
                        if busy == .rejecting { ProgressView() } else { Text(loc("common.cancel")) }
                    }
                    .font(.body.weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .contentShape(Rectangle())
                }
                .disabled(busy != nil)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .background(p.background.opacity(0.96).ignoresSafeArea())
            }
            .navigationTitle(loc("qr.confirmTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .navigationBarLeading) { back } }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let k = LoginQR.kindKey(info.deviceKind) { parts.append(loc("qr." + k)) }
        let platform: String = {
            switch LoginQR.platform(info.platform) {
            case .windows: return "Windows"
            case .macos: return "macOS"
            case .linux: return "Linux"
            case .android: return "Android"
            case .ios: return "iOS"
            case .harmonyos: return "HarmonyOS"
            default: return info.platform
            }
        }()
        if !platform.isEmpty { parts.append(platform) }
        return parts.joined(separator: " · ")
    }

    private var accountText: String {
        guard let u = account.user else { return "" }
        return u.displayName.isEmpty || u.displayName == u.username ? u.username : loc("qr.accountFormat", u.displayName, u.username)
    }

    private var deviceSymbol: String {
        if info.deviceKind == "mobile" {
            return LoginQR.platform(info.platform) == .ios ? "iphone" : "candybarphone"
        }
        guard let platform = LoginQR.platform(info.platform) else { return "desktopcomputer" }
        switch platform {
        case .macos: return "laptopcomputer"
        case .windows: return "pc"
        case .linux: return "desktopcomputer"
        default: return Icons.platform(platform)
        }
    }

    private func row(_ title: String, _ value: String, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).foregroundStyle(p.secondaryText)
                Spacer(minLength: 12)
                Text(value)
                    .foregroundStyle(p.text)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
            .font(.body)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            if !last { Divider().padding(.leading, 16) }
        }
    }
}
