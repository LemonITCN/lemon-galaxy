import SwiftUI
import UIKit
import GalaxyKit

/// 登录页扫管理后台「概览」页上的服务器二维码（与安卓 ServerScanDialog 一致）：全屏，界面同扫一扫（取景框、提示胶囊、左上返回）；
/// 扫到不是服务器地址的码时提示 2.5 秒、接着扫；从系统设置打开相机权限回来时重新起相机。相机部分见 Common/CodeScanner.swift。
struct QRScannerSheet: View {
    /// 扫到的服务器地址（已校验）
    let onResult: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var p
    @Environment(\.loc) private var loc
    @State private var failure: CodeScannerView.Failure?
    @State private var done = false
    @State private var banner: String?
    @State private var bannerToken = UUID()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let failure {
                CameraUnavailableView(failure: failure)
            } else {
                GeometryReader { geo in
                    let rect = ScannerViewfinder.windowRect(in: geo.size)
                    ZStack {
                        CodeScannerView(paused: done, onCode: handle, onFailure: { failure = $0 })
                        ScannerViewfinder(rect: rect)
                        VStack(spacing: 14) {
                            Text(loc("login.scanPrompt"))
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
            Text(loc("login.scan"))
                .font(.headline)
                .foregroundStyle(.white)
                .frame(height: 40)
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
        .statusBarHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 从系统设置里打开相机权限回来：重新起相机
            if failure == .denied, SystemPermission.camera.status == .authorized { failure = nil }
        }
    }

    private func handle(_ text: String) {
        guard !done else { return }
        if let server = ServerAddress.parseScanned(text) {
            done = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onResult(server)
        } else if banner == nil {
            showBanner(loc("login.scanInvalid"))
        }
    }

    private func showBanner(_ text: String) {
        let token = UUID()
        bannerToken = token
        withAnimation(.easeOut(duration: 0.2)) { banner = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard bannerToken == token else { return }
            withAnimation(.easeIn(duration: 0.2)) { banner = nil }
        }
    }
}
