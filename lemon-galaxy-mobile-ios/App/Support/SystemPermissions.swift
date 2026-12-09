import Foundation
import UIKit
import AVFoundation
import Photos
import LocalAuthentication
import Speech

/// App 实际用到的系统权限（设置 › 系统权限）。对着 Info.plist 的用途说明与代码逐项核过：
///   相机       NSCameraUsageDescription：登录页扫服务器地址码、扫一扫确认登录（Common/CodeScanner.swift）
///   添加到相册 NSPhotoLibraryAddUsageDescription：远程桌面录像存相册（Remote/RecordingViews.swift，只要「仅添加」）
///   面容 ID    NSFaceIDUsageDescription：应用锁（LAContext）；触控 ID 不需要授权，只在有面容 ID 的设备上列出
///   本地网络   NSLocalNetworkUsageDescription：内核的局域网发现与直连；iOS 没有读取这项授权状态的接口
///   麦克风     NSMicrophoneUsageDescription：远程桌面悬浮输入的按住说话（Support/VoiceInput.swift，本机识别）
///   语音识别   NSSpeechRecognitionUsageDescription：iOS 26 以下按住说话用 SFSpeechRecognizer；iOS 26 起用 SpeechAnalyzer 不需要这项，不列出
/// 不列的：NSPhotoLibraryUsageDescription（上传照片用系统照片选择器，在独立进程里选，不需要授权）；
/// 远端声音只用 AVAudioSession 播放，不需要麦克风权限（麦克风只给悬浮输入的按住说话）。
enum SystemPermission: String, CaseIterable, Identifiable {
    case camera, photosAdd, faceID, localNetwork, microphone, speech

    enum Status: Equatable {
        case authorized, limited, denied, notDetermined, restricted
        /// 面容 ID：能用（系统在第一次用时才询问，之前与「已允许」分不出来）
        case available
        /// 面容 ID：这台设备还没录入面容
        case notEnrolled
        /// 设备不支持
        case unavailable
        /// 系统不提供读取接口（本地网络）
        case unknown
    }

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .camera: return "camera"
        case .photosAdd: return "photo.on.rectangle"
        case .faceID: return SystemPermission.biometry == .touchID ? "touchid" : "faceid"
        case .localNetwork: return "network"
        case .microphone: return "mic"
        case .speech: return "waveform"
        }
    }

    var titleKey: String {
        if self == .faceID {
            switch SystemPermission.biometry {
            case .touchID: return "perm.touchID"
            case .faceID, .opticID: return "perm.faceID"
            default: return "perm.biometric"
            }
        }
        return "perm." + rawValue
    }
    var useKey: String { "perm." + rawValue + "Use" }

    /// 这台设备上要列出的权限
    static var listed: [SystemPermission] {
        allCases.filter { p in
            // 面容 / 指纹一行三端都总显示（没有生物识别时写「不支持」）
            if p == .speech, #available(iOS 26, *) { return false }
            return true
        }
    }

    static var biometry: LABiometryType {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return c.biometryType
    }

    var status: Status {
        switch self {
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: return .authorized
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .unknown
            }
        case .photosAdd:
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .authorized: return .authorized
            case .limited: return .limited
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .unknown
            }
        case .faceID:
            let c = LAContext()
            var err: NSError?
            if c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) { return .available }
            switch err.flatMap({ LAError.Code(rawValue: $0.code) }) {
            // 有面容 ID 却「不可用」：用户在系统询问时选了不允许，或在设置里关掉了
            case .biometryNotAvailable? where c.biometryType == .faceID: return .denied
            case .biometryNotEnrolled?: return .notEnrolled
            // 失败次数太多被锁：权限本身还在
            case .biometryLockout?: return .available
            default: return .unavailable
            }
        case .localNetwork:
            return .unknown
        case .microphone:
            switch AVAudioSession.sharedInstance().recordPermission {
            case .granted: return .authorized
            case .denied: return .denied
            case .undetermined: return .notDetermined
            @unknown default: return .unknown
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .authorized
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            @unknown default: return .unknown
            }
        }
    }

    enum Action { case request, openSettings }

    /// 这个状态下能做的事：还没问过就在 App 里弹系统询问，拒绝了只能去系统设置
    func action(for status: Status) -> Action? {
        switch (self, status) {
        case (.camera, .notDetermined), (.photosAdd, .notDetermined), (.microphone, .notDetermined), (.speech, .notDetermined): return .request
        // 面容 / 指纹没设置：点了去系统设置（三端一致）
        case (_, .denied), (.localNetwork, _), (.faceID, .notEnrolled): return .openSettings
        default: return nil
        }
    }

    /// 弹系统询问（只有相机、相册能这样问；面容 ID 要真的验证一次才会问，在开应用锁时问）
    func request() async {
        switch self {
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .photosAdd:
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        case .microphone:
            try? await VoiceInput.requestMic()
        case .speech:
            try? await VoiceInput.requestSpeech()
        case .faceID, .localNetwork:
            break
        }
    }

    @MainActor
    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}
