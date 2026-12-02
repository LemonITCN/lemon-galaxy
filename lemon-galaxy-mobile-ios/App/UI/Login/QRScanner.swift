import SwiftUI
import GalaxyKit

/// 扫管理后台「概览」页上的服务器二维码（相机部分见 Common/CodeScanner.swift）。扫到第一个码就交给登录页判断。
struct QRScannerSheet: View {
    let onResult: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.loc) private var loc
    @State private var failure: CodeScannerView.Failure?
    @State private var done = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let failure {
                    CameraUnavailableView(failure: failure)
                } else {
                    CodeScannerView(paused: done, onCode: { text in
                        guard !done else { return }
                        done = true
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        onResult(text)
                    }, onFailure: { failure = $0 })
                    .ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.85), lineWidth: 3).frame(width: 240, height: 240)
                    VStack {
                        Spacer()
                        Text(loc("login.scanPrompt")).font(.callout).foregroundStyle(.white)
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 40)
                    }
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(loc("common.cancel")) { dismiss() }.tint(.white) } }
        }
    }
}
