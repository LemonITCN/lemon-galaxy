import XCTest
@testable import GalaxyKit

/// 扫码登录（手机端）：认出登录二维码、错误文字、模拟内核的扫码 → 确认 / 拒绝。
@MainActor
final class LoginQRTests: XCTestCase {
    let server = "127.0.0.1:17443#sha256-vS0YoCAj63KxITahXYerlvFetFcrpl-Yz0rZJ7ecgw8"
    let code = "lemongalaxy://login?v=1&s=127.0.0.1%3A17443%23sha256-vS0YoCAj63KxITahXYerlvFetFcrpl-Yz0rZJ7ecgw8&t=abc-DEF_123&k=BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc"

    func testRecognizesLoginCodes() {
        XCTAssertEqual(LoginQR.normalized(code), code)
        XCTAssertEqual(LoginQR.normalized("  \(code)\n"), code)
        // 系统把 scheme 写成大写时也认，交给内核前统一成小写前缀
        XCTAssertEqual(LoginQR.normalized(code.replacingOccurrences(of: "lemongalaxy://", with: "LemonGalaxy://")), code)
        XCTAssertEqual(LoginQR.param(code, "t"), "abc-DEF_123")
        // 管理后台的服务器地址码前缀相同，但不是登录二维码
        XCTAssertFalse(LoginQR.isLoginCode("lemongalaxy://login?server=10.0.0.5:7443%23sha256-x"))
        XCTAssertFalse(LoginQR.isLoginCode("lemongalaxy://login?v=1&s=a&t=&k=b"))
        XCTAssertFalse(LoginQR.isLoginCode("https://example.com/login?v=1&s=a&t=b&k=c"))
        XCTAssertFalse(LoginQR.isLoginCode("lemongalaxy://login?"))
    }

    func testErrorTextAndPlatform() {
        XCTAssertEqual(LoginQR.errorCode(GalaxyError.Auth(code: "qr_expired", detail: "x")), "qr_expired")
        XCTAssertNil(LoginQR.errorCode(GalaxyError.Auth(code: "invalid_credentials", detail: "x")))
        XCTAssertNil(LoginQR.errorCode(GalaxyError.Network(detail: "x")))
        XCTAssertEqual(LoginQR.errorText(GalaxyError.Auth(code: "qr_invalid", detail: "不是 LemonGalaxy 的登录二维码")), L("qr.notLoginCode"))
        XCTAssertEqual(LoginQR.errorText(GalaxyError.Auth(code: "qr_used", detail: "This QR code has already been used")), "This QR code has already been used")
        XCTAssertEqual(LoginQR.platform("Windows"), .windows)
        XCTAssertEqual(LoginQR.platform("macos"), .macos)
        XCTAssertNil(LoginQR.platform("plan9"))
        XCTAssertEqual(LoginQR.kindKey("worker"), "kind.worker")
        XCTAssertNil(LoginQR.kindKey("robot"))
    }

    func testMockScanApproveReject() async throws {
        let config = CoreConfig(dataDir: NSTemporaryDirectory(), cacheDir: NSTemporaryDirectory(), logLevel: "info", platform: .ios,
                                deviceKind: .mobile, appVersion: "test", osVersion: "test", hostname: "test", locale: "en")
        let a = GalaxyAccount(config: config, store: MemorySecureStore(), forceMock: true, mockOptions: MockOptions(latencyScale: 0, liveSimulation: false))
        _ = try await a.login(server: server, username: "alice", password: "x", totp: nil)

        let info = try await a.qrScan(code)
        XCTAssertEqual(info.deviceKind, "worker")
        XCTAssertEqual(info.platform, "windows")
        XCTAssertTrue(info.grantsControl)
        try await a.qrApprove()
        // 确认过一次就用掉了
        do { try await a.qrApprove(); XCTFail("同一次扫码不能确认两次") } catch {}

        _ = try await a.qrScan(code.replacingOccurrences(of: "t=abc", with: "t=mac"))
        try await a.qrReject()
        do { try await a.qrApprove(); XCTFail("拒绝后不能再确认") } catch {}

        do {
            _ = try await a.qrScan("lemongalaxy://login?server=x")
            XCTFail("服务器地址码不是登录二维码")
        } catch {
            XCTAssertEqual(LoginQR.errorCode(error), "qr_invalid")
        }
        do {
            _ = try await a.qrScan(code.replacingOccurrences(of: "t=abc", with: "t=expired"))
            XCTFail("过期的码应当报错")
        } catch {
            XCTAssertEqual(LoginQR.errorCode(error), "qr_expired")
        }
    }
}
