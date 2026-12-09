import XCTest
import Combine
@testable import GalaxyKit

/// 远程升级被控端（Logic/DeviceUpgrade.swift + GalaxyAccount.upgradeDevice）：用模拟内核走成功、失败、本来就最新三条路。
/// 模拟内核里构建服务器能走完整个升级，前台电脑离线且版本太旧，Design-iMac 没有新版本
@MainActor
final class UpgradeTests: XCTestCase {
    let server = "127.0.0.1:17443#sha256-vS0YoCAj63KxITahXYerlvFetFcrpl-Yz0rZJ7ecgw8"

    func loggedIn() async throws -> GalaxyAccount {
        let config = CoreConfig(dataDir: NSTemporaryDirectory(), cacheDir: NSTemporaryDirectory(), logLevel: "info", platform: .ios,
                                deviceKind: .mobile, appVersion: "test", osVersion: "test", hostname: "test", locale: "zh-CN")
        let a = GalaxyAccount(config: config, store: MemorySecureStore(), forceMock: true, mockOptions: MockOptions(latencyScale: 0, liveSimulation: false))
        _ = try await a.login(server: server, username: "alice", password: "x", totp: nil)
        return a
    }

    func waitFor(_ what: String, timeout seconds: Double = 5, _ cond: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !cond() {
            if Date() > deadline { XCTFail("超时：\(what)"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testWhichDevicesCanUpgrade() async throws {
        let a = try await loggedIn()
        let badged = Set(a.devices.filter { a.hasUpgrade($0) }.map(\.id))
        XCTAssertEqual(badged, ["dev-build", "dev-reception"])
        let supported = Set(a.devices.filter { DeviceUpgrade.supported($0) }.map(\.id))
        // 被控端与别的 Mac 客户端能升级；本机（手机）、安卓、Windows 客户端（被控交给系统服务那个设备）不能
        XCTAssertTrue(supported.isSuperset(of: ["dev-build", "dev-gpu", "dev-imac", "dev-nas", "dev-reception", "dev-mbp"]))
        XCTAssertTrue(supported.isDisjoint(with: ["dev-self", "dev-phone", "dev-office"]))
        // 离线时不能点
        XCTAssertFalse(a.canStartUpgrade(try XCTUnwrap(a.device("dev-reception"))))
        XCTAssertTrue(a.canStartUpgrade(try XCTUnwrap(a.device("dev-build"))))
    }

    func testUpgradeSucceeds() async throws {
        let a = try await loggedIn()
        var seen: [DeviceUpgrade] = []
        let sub = a.$upgrades.sink { all in
            if let s = all["dev-build"], seen.last != s { seen.append(s) }
        }
        var details: [String] = []
        let sub2 = a.$upgradeDetail.sink { all in
            if let t = all["dev-build"], details.last != t { details.append(t) }
        }
        var finished: (String, DeviceUpgrade)?
        a.onUpgradeFinished = { id, s in finished = (id, s) }
        a.upgradeDevice("dev-build")
        // 进行中再点不会重复发，也不能点
        XCTAssertFalse(a.canStartUpgrade(try XCTUnwrap(a.device("dev-build"))))
        a.upgradeDevice("dev-build")
        try await waitFor("升级完成") { finished != nil }
        sub.cancel()
        sub2.cancel()
        XCTAssertEqual(seen, [.requesting("0.2.0"), .installing("0.2.0"), .restarting("0.2.0"), .done("0.2.0")])
        // 对方报的进度（下载、安装）显示过，结束后清掉
        XCTAssertTrue(details.contains { $0.contains("MB") }, "\(details)")
        XCTAssertEqual(details.last.map { $0.contains("安装") || $0.contains("Installing") }, true, "\(details)")
        XCTAssertNil(a.upgradeDetail["dev-build"])
        XCTAssertEqual(finished?.0, "dev-build")
        XCTAssertEqual(finished?.1, .done("0.2.0"))
        try await waitFor("设备列表刷新") { a.device("dev-build")?.appVersion == "0.2.0" }
        let d = try XCTUnwrap(a.device("dev-build"))
        XCTAssertTrue(d.online)
        XCTAssertEqual(d.updateVersion, "")
        XCTAssertFalse(a.hasUpgrade(d))
    }

    /// 本机跟踪的「已升级」只显示 DeviceUpgrade.doneShownSecs（60 秒，与内核对服务器已完成状态的时限一致）：
    /// 到时清掉，服务器状态为空时不再一直标「已升级」，列表与详情跟着刷新（$upgrades 发出变化）
    func testLocalDoneExpires() async throws {
        XCTAssertEqual(DeviceUpgrade.doneShownSecs, 60)
        let a = try await loggedIn()
        XCTAssertEqual(a.upgradeDoneShownSecs, 60)
        a.upgradeDoneShownSecs = 0.3
        var changes = 0
        let sub = a.$upgrades.dropFirst().sink { _ in changes += 1 }
        a.upgradeDevice("dev-build")
        try await waitFor("升级完成") { a.upgrades["dev-build"] == .done("0.2.0") }
        let d = try XCTUnwrap(a.device("dev-build"))
        XCTAssertNil(d.updateState)
        XCTAssertEqual(DeviceUpgrade.badge(d, shown: a.shownUpgrade(d)), .done)
        let before = changes
        try await waitFor("「已升级」到时清掉") { a.upgrades["dev-build"] == nil }
        XCTAssertGreaterThan(changes, before, "清掉时要发出变化，界面才会刷新")
        sub.cancel()
        let after = try XCTUnwrap(a.device("dev-build"))
        XCTAssertNil(a.shownUpgrade(after))
        // 升级后没有新版本：什么标记都不显示（不再停在「已升级」）
        XCTAssertNil(DeviceUpgrade.badge(after, shown: a.shownUpgrade(after)))
    }

    /// 到时清「已升级」前又发起了新一轮：不清新一轮的状态
    func testLocalDoneExpiryKeepsNewerRound() async throws {
        let a = try await loggedIn()
        a.upgradeDoneShownSecs = 0.4
        a.upgradeDevice("dev-build")
        try await waitFor("升级完成") { a.upgrades["dev-build"] == .done("0.2.0") }
        // 让构建服务器又有新版本，再升一轮
        let mock = try XCTUnwrap(a.client as? MockGalaxyClient)
        mock.mockUpdateDevice("dev-build") { $0.updateVersion = "0.3.0" }
        try await waitFor("新版本到达") { a.device("dev-build")?.updateVersion == "0.3.0" }
        // 新一轮的时限放长：上一轮的计时到了也不能清掉新一轮的「已升级」
        a.upgradeDoneShownSecs = 30
        a.upgradeDevice("dev-build")
        XCTAssertEqual(a.upgrades["dev-build"]?.inProgress, true)
        try await waitFor("第二轮完成") { a.upgrades["dev-build"] == .done("0.3.0") }
        try await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(a.upgrades["dev-build"], .done("0.3.0"), "新一轮的状态不应被上一轮的到时清掉")
    }

    func testUpgradeFailsWhenTooOld() async throws {
        let a = try await loggedIn()
        // 失败不限时：时限设得很短也一直留着
        a.upgradeDoneShownSecs = 0.1
        let mock = try XCTUnwrap(a.client as? MockGalaxyClient)
        mock.mockUpdateDevice("dev-reception") { $0.online = true }
        try await waitFor("前台电脑上线") { a.device("dev-reception")?.online == true }
        a.upgradeDevice("dev-reception")
        try await waitFor("升级失败") { if case .failed = a.upgrades["dev-reception"] { return true }; return false }
        guard case .failed(let reason) = a.upgrades["dev-reception"] else { return XCTFail() }
        XCTAssertTrue(reason.contains("太旧"), reason)
        XCTAssertEqual(a.device("dev-reception")?.appVersion, "0.1.0")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(a.upgrades["dev-reception"], .failed(reason))
        // 失败后可以重试
        XCTAssertTrue(a.canStartUpgrade(try XCTUnwrap(a.device("dev-reception"))))
    }

    func testAlreadyUpToDate() async throws {
        let a = try await loggedIn()
        a.upgradeDevice("dev-imac")
        try await waitFor("已是最新") { a.upgrades["dev-imac"]?.inProgress == false }
        XCTAssertEqual(a.upgrades["dev-imac"], .upToDate("0.1.0"))
    }

    /// 被控端经服务器报的升级状态（别的主控端或被控端自己发起的，本机没跟踪）：账号层照它显示，进行中不能再点
    func testServerReportedStateIsShownAndBlocksStarting() async throws {
        let a = try await loggedIn()
        let mock = try XCTUnwrap(a.client as? MockGalaxyClient)
        mock.mockUpdateDevice("dev-build") { $0.updateState = MockData.updateState(.downloading, zh: true) }
        try await waitFor("服务器状态到达") { a.device("dev-build")?.updateState != nil }
        let d = try XCTUnwrap(a.device("dev-build"))
        XCTAssertEqual(a.shownUpgrade(d), .installing("0.2.0"))
        XCTAssertEqual(a.shownUpgradeDetail(d), UpgradeDetail(text: "正在下载 13.0 / 32.0 MB（40%，2.3 MB/s）", etaSecs: 9))
        XCTAssertFalse(a.canStartUpgrade(d))
        a.upgradeDevice("dev-build")
        XCTAssertNil(a.upgrades["dev-build"], "别处发起的升级进行中时不应再发起")
        // 失败后可以重试
        mock.mockUpdateDevice("dev-build") { $0.updateState = MockData.updateState(.failed, zh: true) }
        try await waitFor("失败状态到达") { a.device("dev-build")?.updateState?.stage == .failed }
        let failed = try XCTUnwrap(a.device("dev-build"))
        XCTAssertEqual(a.shownUpgrade(failed), .failed("下载更新包停住了"))
        XCTAssertTrue(a.canStartUpgrade(failed))
    }

    func testOfflineDeviceIsNotRequested() async throws {
        let a = try await loggedIn()
        a.upgradeDevice("dev-reception")
        XCTAssertNil(a.upgrades["dev-reception"])
        a.upgradeDevice("dev-self")
        XCTAssertNil(a.upgrades["dev-self"])
    }
}

/// 「显示的升级状态」规则（Logic/DeviceUpgrade.swift，与安卓 RemoteUpgrade、Mac shownUpgrade 同一套）：
/// 被控端经服务器报的状态优先，本机跟踪的兜底；列表标记、四步、进度文字、进度条
final class UpgradeDisplayTests: XCTestCase {
    let v = "0.2.0"
    var build: DeviceInfo { MockData.devices(zh: true).first { $0.id == "dev-build" }! }

    func server(_ stage: DeviceUpdateStage, zh: Bool = true) -> DeviceInfo {
        var d = build
        d.updateState = MockData.updateState(stage, zh: zh)
        return d
    }

    func testServerStateComesFirst() {
        XCTAssertEqual(DeviceUpgrade.shown(server(.checking), local: nil), .installing(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.downloading), local: nil), .installing(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.installing), local: nil), .installing(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.restarting), local: nil), .restarting(v))
        var done = server(.done)
        done.updateVersion = ""
        XCTAssertEqual(DeviceUpgrade.shown(done, local: nil), .done(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.failed), local: nil), .failed("下载更新包停住了"))
        // 失败原因为空时用那行文字
        var noReason = server(.failed)
        noReason.updateState?.error = ""
        noReason.updateState?.text = "没装上"
        XCTAssertEqual(DeviceUpgrade.shown(noReason, local: nil), .failed("没装上"))
        // 服务器在进行中时盖过本机的旧结果
        XCTAssertEqual(DeviceUpgrade.shown(server(.downloading), local: .failed("x")), .installing(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.restarting), local: .requesting(v)), .restarting(v))
    }

    func testLocalRoundInProgressWinsOverFinishedServerState() {
        // 服务器那条已完成 / 失败是上一轮的结果：本机这一轮还在进行中时照本机的
        XCTAssertEqual(DeviceUpgrade.shown(server(.done), local: .requesting(v)), .requesting(v))
        XCTAssertEqual(DeviceUpgrade.shown(server(.failed), local: .installing(v)), .installing(v))
        // 本机这一轮已结束：照服务器的
        XCTAssertEqual(DeviceUpgrade.shown(server(.failed), local: .done(v)), .failed("下载更新包停住了"))
    }

    func testWithoutServerStateLocalTrackingIsUsed() {
        XCTAssertNil(DeviceUpgrade.shown(build, local: nil))
        XCTAssertEqual(DeviceUpgrade.shown(build, local: .restarting(v)), .restarting(v))
        // 升级完成后服务器又报了更新的版本：按「有新版本」显示
        var newer = build
        newer.updateVersion = "0.3.0"
        XCTAssertNil(DeviceUpgrade.shown(newer, local: .done(v)))
    }

    func testListBadge() {
        func badge(_ d: DeviceInfo, _ local: DeviceUpgrade? = nil) -> UpgradeBadgeKind? {
            DeviceUpgrade.badge(d, shown: DeviceUpgrade.shown(d, local: local))
        }
        XCTAssertEqual(badge(server(.downloading)), .busy(percent: 40))
        XCTAssertEqual(badge(server(.checking)), .busy(percent: nil))
        XCTAssertEqual(badge(server(.installing)), .busy(percent: nil))
        // 不知道总大小：不带百分比
        var unknownSize = server(.downloading)
        unknownSize.updateState?.total = 0
        XCTAssertEqual(badge(unknownSize), .busy(percent: nil))
        XCTAssertEqual(badge(server(.restarting)), .restarting)
        var done = server(.done)
        done.updateVersion = ""
        XCTAssertEqual(badge(done), .done)
        XCTAssertEqual(badge(server(.failed)), .failed)
        // 本机跟踪的
        XCTAssertEqual(badge(build, .requesting(v)), .busy(percent: nil))
        XCTAssertEqual(badge(build, .restarting(v)), .restarting)
        XCTAssertEqual(badge(build, .failed("x")), .failed)
        // 没有升级状态：有新版本「可升级」；本来就最新的不算「已升级」
        XCTAssertEqual(badge(build), .available)
        XCTAssertEqual(badge(build, .upToDate("0.1.0")), .available)
        var latest = build
        latest.updateVersion = ""
        XCTAssertNil(badge(latest))
        // 不能被控的设备（Windows 主控端）不标「可升级」
        var office = MockData.devices(zh: true).first { $0.id == "dev-office" }!
        office.updateVersion = v
        XCTAssertNil(badge(office))
    }

    func testSteps() {
        func step(_ d: DeviceInfo, _ local: DeviceUpgrade? = nil) -> Int {
            DeviceUpgrade.step(d, shown: DeviceUpgrade.shown(d, local: local))
        }
        XCTAssertEqual(step(server(.checking)), 0)
        XCTAssertEqual(step(server(.downloading)), 0)
        XCTAssertEqual(step(server(.installing)), 1)
        XCTAssertEqual(step(server(.restarting)), 2)
        var done = server(.done)
        done.updateVersion = ""
        XCTAssertEqual(step(done), DeviceUpgrade.steps)
        XCTAssertEqual(step(build, .requesting(v)), 0)
        XCTAssertEqual(step(build, .restarting(v)), 2)
        // 显示的是本机这一轮（服务器是上一轮的完成）：从头算
        XCTAssertEqual(step(server(.done), .requesting(v)), 0)
    }

    func testProgressLineAndBar() {
        let down = server(.downloading)
        let shown = DeviceUpgrade.shown(down, local: nil)
        XCTAssertEqual(DeviceUpgrade.detail(down, shown: shown, local: nil), UpgradeDetail(text: "正在下载 13.0 / 32.0 MB（40%，2.3 MB/s）", etaSecs: 9))
        XCTAssertEqual(DeviceUpgrade.detail(server(.downloading, zh: false), shown: shown, local: "旧的")?.text, "Downloading 13.0 / 32.0 MB (40%, 2.3 MB/s)")
        XCTAssertEqual(DeviceUpgrade.progress(down) ?? 0, 13.0 / 32.0, accuracy: 1e-9)
        XCTAssertEqual(DeviceUpgrade.percent(down), 40)
        // 安装中：有文字没有进度条
        XCTAssertEqual(DeviceUpgrade.detail(server(.installing), shown: .installing(v), local: nil), UpgradeDetail(text: "正在安装"))
        XCTAssertNil(DeviceUpgrade.progress(server(.installing)))
        // 重启、失败不走进度文字
        XCTAssertNil(DeviceUpgrade.detail(server(.restarting), shown: .restarting(v), local: nil))
        XCTAssertNil(DeviceUpgrade.detail(server(.failed), shown: .failed("x"), local: nil))
        // 没有服务器状态：进行中时用本机跟踪时对方报的
        XCTAssertEqual(DeviceUpgrade.detail(build, shown: .installing(v), local: "正在下载 3.4 / 8.0 MB"), UpgradeDetail(text: "正在下载 3.4 / 8.0 MB"))
        XCTAssertNil(DeviceUpgrade.detail(build, shown: .done(v), local: "正在下载 3.4 / 8.0 MB"))
        XCTAssertNil(DeviceUpgrade.progress(build))
    }

    func testEtaUnits() {
        XCTAssertTrue(DeviceUpgrade.eta(9) == (9, false))
        XCTAssertTrue(DeviceUpgrade.eta(59) == (59, false))
        XCTAssertTrue(DeviceUpgrade.eta(60) == (1, true))
        XCTAssertTrue(DeviceUpgrade.eta(61) == (2, true))
        XCTAssertTrue(DeviceUpgrade.eta(600) == (10, true))
    }

    /// 模拟器自测用的环境变量：构建服务器一开始就带着服务器报的升级状态
    func testMockScenarioFromEnvironment() {
        var devices = MockData.devices(zh: false)
        MockData.applyUpgradeScenario(&devices, zh: false, env: ["LEMONGALAXY_MOCK_UPGRADE": "restarting"])
        let d = devices.first { $0.id == "dev-build" }!
        XCTAssertEqual(d.updateState?.stage, .restarting)
        XCTAssertFalse(d.online)
        var untouched = MockData.devices(zh: false)
        MockData.applyUpgradeScenario(&untouched, zh: false, env: [:])
        XCTAssertNil(untouched.first { $0.id == "dev-build" }?.updateState)
    }
}
