import XCTest
@testable import GalaxyKit

/// 长按路径标记的说明（Logic/PathHint.swift）：中转经主服务器 / 经哪台节点、TCP 注明、局域网 / 直连各一句
final class PathHintTests: XCTestCase {
    func strings(_ code: String) throws -> Strings {
        let pack = try XCTUnwrap(LanguagePack.load(AppResources.url("Locales/\(code).json")))
        return Strings(pack: pack, fallback: nil)
    }

    func hint(_ kind: PathKind, _ node: String?, _ s: Strings) -> String? {
        PathHint.text(kind, relayNode: node).map { s.format($0.key, $0.args) }
    }

    func testRelayHints() throws {
        let zh = try strings("zh-Hans")
        XCTAssertEqual(hint(.relayUdp, nil, zh), "经主服务器中转")
        XCTAssertEqual(hint(.relayUdp, "hk-relay-01", zh), "经中转节点「hk-relay-01」中转")
        XCTAssertEqual(hint(.relayTcp, nil, zh), "经主服务器中转（TCP）")
        XCTAssertEqual(hint(.relayTcp, "hk-relay-01", zh), "经中转节点「hk-relay-01」中转（TCP）")
        // 节点名为空白：按主服务器
        XCTAssertEqual(hint(.relayUdp, "  ", zh), "经主服务器中转")
    }

    func testOtherPaths() throws {
        let zh = try strings("zh-Hans"), en = try strings("en")
        XCTAssertTrue(hint(.lan, nil, zh)?.hasPrefix("局域网") == true)
        XCTAssertTrue(hint(.direct, nil, zh)?.hasPrefix("直连") == true)
        XCTAssertNil(PathHint.text(.connecting, relayNode: nil))
        XCTAssertNil(PathHint.text(.closed, relayNode: "x"))
        for kind in [PathKind.lan, .direct, .relayUdp, .relayTcp] {
            for node in [nil, "n1"] {
                let k = try XCTUnwrap(PathHint.text(kind, relayNode: node)).key
                XCTAssertTrue(zh.has(k) && en.has(k), k)
            }
        }
        XCTAssertEqual(hint(.relayTcp, "n1", en), "Relayed through relay node “n1” (TCP)")
    }

    /// 模拟内核：GPU 服务器走 UDP 中转，经香港节点
    func testMockRelayNode() async throws {
        let config = CoreConfig(dataDir: NSTemporaryDirectory(), cacheDir: NSTemporaryDirectory(), logLevel: "info", platform: .ios,
                                deviceKind: .mobile, appVersion: "test", osVersion: "test", hostname: "test", locale: "zh-CN")
        let a = await GalaxyAccount(config: config, store: MemorySecureStore(), forceMock: true,
                                    mockOptions: MockOptions(latencyScale: 0, liveSimulation: false))
        _ = try await a.login(server: "127.0.0.1:17443#sha256-vS0YoCAj63KxITahXYerlvFetFcrpl-Yz0rZJ7ecgw8", username: "alice", password: "x", totp: nil)
        let gpu = try await a.client.connect(deviceId: "dev-gpu")
        XCTAssertEqual(gpu.path().kind, .relayUdp)
        XCTAssertEqual(gpu.relayNode(), "hk-relay-01")
        let build = try await a.client.connect(deviceId: "dev-build")
        XCTAssertNotEqual(build.path().kind, .relayUdp)
        XCTAssertNil(build.relayNode())
    }
}
