import SwiftUI
import AVFoundation
import Vision
import CoreImage
import GalaxyKit

/// 相机扫二维码（登录页扫服务器地址、扫一扫确认登录共用）。
/// AVCaptureMetadataOutput 认普通二维码；终端里画的码常是反色的（深色底上的浅色块），系统的元数据识别认不出，
/// 所以同时每隔 0.3 秒取一帧，交替用原图和反色图给 Vision（VNDetectBarcodesRequest）再找一次。
/// 同一个码 1.5 秒内只回调一次；paused 为真时不回调（界面在处理上一个码）。
struct CodeScannerView: UIViewControllerRepresentable {
    enum Failure: Equatable { case denied, unavailable }

    var paused = false
    let onCode: (String) -> Void
    let onFailure: (Failure) -> Void

    func makeUIViewController(context: Context) -> CodeScannerController {
        let c = CodeScannerController()
        c.onCode = onCode
        c.onFailure = onFailure
        c.paused = paused
        return c
    }

    func updateUIViewController(_ c: CodeScannerController, context: Context) {
        c.onCode = onCode
        c.onFailure = onFailure
        c.paused = paused
    }

    static func dismantleUIViewController(_ c: CodeScannerController, coordinator: ()) {
        c.stop()
    }
}

final class CodeScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onCode: ((String) -> Void)?
    var onFailure: ((CodeScannerView.Failure) -> Void)?
    /// 主线程读写
    var paused = false

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "cn.lemonit.galaxy.scanner.session")
    private let videoQueue = DispatchQueue(label: "cn.lemonit.galaxy.scanner.video")
    private var preview: AVCaptureVideoPreviewLayer?
    private var lastCode: String?
    private var lastCodeAt = Date.distantPast
    // 下面两个只在 videoQueue 上用
    private var lastVisionAt = Date.distantPast
    private var visionInverted = true

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                DispatchQueue.main.async {
                    guard let self else { return }
                    if ok { self.configure() } else { self.onFailure?(.denied) }
                }
            }
        default:
            onFailure?(.denied)
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
            onFailure?(.unavailable)
            return
        }
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        updateOrientation()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let s = self.session
            s.beginConfiguration()
            if s.canSetSessionPreset(.hd1280x720) { s.sessionPreset = .hd1280x720 }
            guard s.canAddInput(input) else {
                s.commitConfiguration()
                DispatchQueue.main.async { self.onFailure?(.unavailable) }
                return
            }
            s.addInput(input)
            let meta = AVCaptureMetadataOutput()
            if s.canAddOutput(meta) {
                s.addOutput(meta)
                meta.setMetadataObjectsDelegate(self, queue: .main)
                if meta.availableMetadataObjectTypes.contains(.qr) { meta.metadataObjectTypes = [.qr] }
            }
            let video = AVCaptureVideoDataOutput()
            video.alwaysDiscardsLateVideoFrames = true
            video.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            if s.canAddOutput(video) {
                s.addOutput(video)
                video.setSampleBufferDelegate(self, queue: self.videoQueue)
            }
            s.commitConfiguration()
            s.startRunning()
        }
    }

    func stop() {
        sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [session] in
            if !session.isRunning, !session.inputs.isEmpty { session.startRunning() }
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        stop()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
        updateOrientation()
    }

    /// 预览跟着界面方向转（App 支持横屏）
    private func updateOrientation() {
        guard let conn = preview?.connection else { return }
        let o = view.window?.windowScene?.interfaceOrientation ?? .portrait
        if #available(iOS 17.0, *) {
            let angle: CGFloat
            switch o {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
        } else {
            let v: AVCaptureVideoOrientation
            switch o {
            case .landscapeLeft: v = .landscapeLeft
            case .landscapeRight: v = .landscapeRight
            case .portraitUpsideDown: v = .portraitUpsideDown
            default: v = .portrait
            }
            if conn.isVideoOrientationSupported { conn.videoOrientation = v }
        }
    }

    // MARK: 识别结果（主线程）

    private func deliver(_ code: String) {
        guard !paused else { return }
        if code == lastCode, Date().timeIntervalSince(lastCodeAt) < 1.5 { return }
        lastCode = code
        lastCodeAt = Date()
        onCode?(code)
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let obj = objects.first as? AVMetadataMachineReadableCodeObject, let s = obj.stringValue, !s.isEmpty else { return }
        deliver(s)
    }

    // MARK: Vision 兜底（videoQueue）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastVisionAt) >= 0.3, let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastVisionAt = now
        visionInverted.toggle()
        var image = CIImage(cvPixelBuffer: pb)
        if visionInverted { image = image.applyingFilter("CIColorInvert") }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        guard (try? handler.perform([request])) != nil,
              let s = request.results?.lazy.compactMap({ $0.payloadStringValue }).first(where: { !$0.isEmpty }) else { return }
        DispatchQueue.main.async { [weak self] in self?.deliver(s) }
    }
}

/// 扫码页的取景框：四周压暗，中间留出方形窗口（rect，与容器同一坐标系），四角描边
struct ScannerViewfinder: View {
    let rect: CGRect

    /// 取景窗口放在容器中间略偏上
    static func windowRect(in size: CGSize, side: CGFloat = 250) -> CGRect {
        let s = max(120, min(side, min(size.width, size.height) - 96))
        return CGRect(x: (size.width - s) / 2, y: (size.height - s) / 2 - size.height * 0.05, width: s, height: s)
    }

    var body: some View {
        ZStack {
            Path { p in
                p.addRect(CGRect(x: -2000, y: -2000, width: 6000, height: 6000))
                p.addRoundedRect(in: rect, cornerSize: CGSize(width: 18, height: 18), style: .continuous)
            }
            .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
            ViewfinderCorners()
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
        }
        .allowsHitTesting(false)
    }
}

private struct ViewfinderCorners: Shape {
    func path(in r: CGRect) -> Path {
        let l = min(r.width, r.height) * 0.16
        let c: CGFloat = 18
        var p = Path()
        // 左上
        p.move(to: CGPoint(x: r.minX, y: r.minY + l))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        // 右上
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + c), control: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        // 右下
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        // 左下
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}

/// 相机用不了时的说明：没给权限时带「去设置开启」
struct CameraUnavailableView: View {
    let failure: CodeScannerView.Failure
    @Environment(\.loc) private var loc
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
            Text(loc(failure == .denied ? "qr.cameraDeniedTitle" : "qr.cameraUnavailable"))
                .font(.headline)
                .foregroundStyle(.white)
            if failure == .denied {
                Text(loc("qr.cameraDenied"))
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    Text(loc("qr.openSettings"))
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 22)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(Color.white))
                        .foregroundStyle(Color.black)
                }
                .padding(.top, 6)
            }
        }
        .padding(32)
        .frame(maxWidth: 360)
    }
}
