import XCTest
import CoreGraphics
@testable import GalaxyKit

/// 远端光标形状（docs/protocol.md 8.3.1）：RGBA 换算、按 id 缓存、像素 / 热点换算、指针画法、开关下发、模拟被控端按区域报形状。
/// 与安卓端 CursorShapeTest.kt / RemoteCursorShapeTest.kt 对应
final class CursorShapeTests: XCTestCase {
    private func info(id: UInt64 = 1, w: Int, h: Int, hot: (Int, Int) = (0, 0), pixel: [UInt8] = [255, 255, 255, 255]) -> CursorShapeInfo {
        var rgba = [UInt8]()
        for _ in 0..<(w * h) { rgba += pixel }
        return CursorShapeInfo(id: id, width: UInt32(w), height: UInt32(h), hotX: UInt32(hot.0), hotY: UInt32(hot.1), rgba: Data(rgba))
    }

    // MARK: 换算

    func testInvalidShapesAreRejected() {
        XCTAssertTrue(CursorShapes.valid(info(w: 32, h: 32, hot: (31, 31))))
        XCTAssertFalse(CursorShapes.valid(info(w: 0, h: 32)), "宽为 0")
        XCTAssertFalse(CursorShapes.valid(info(w: 257, h: 1)), "超过 256")
        XCTAssertFalse(CursorShapes.valid(info(w: 4, h: 4, hot: (4, 0))), "热点在图外")
        var short = info(w: 4, h: 4)
        short.rgba = short.rgba.dropLast(4)
        XCTAssertFalse(CursorShapes.valid(short), "数据长度不对")
        XCTAssertNil(CursorShapes.convert(short))
    }

    /// 不预乘 → 预乘，画出来的颜色与原图一致
    func testPremultipliedImageDrawsOriginalColors() throws {
        let rgba = Data([255, 0, 0, 128, 0, 0, 255, 255, 10, 20, 30, 0])
        XCTAssertEqual([UInt8](CursorShapes.premultiplied(rgba)), [128, 0, 0, 128, 0, 0, 255, 255, 0, 0, 0, 0])
        let shape = try XCTUnwrap(CursorShapes.convert(CursorShapeInfo(id: 7, width: 3, height: 1, hotX: 0, hotY: 0, rgba: rgba)))
        XCTAssertEqual(shape.image.width, 3)
        XCTAssertEqual(shape.image.height, 1)
        XCTAssertEqual(shape.image.alphaInfo, .premultipliedLast)
        XCTAssertFalse(shape.blank)
        // 画进同样格式的位图读回来
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 3, height: 1, bitsPerComponent: 8, bytesPerRow: 12,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(shape.image, in: CGRect(x: 0, y: 0, width: 3, height: 1))
        let base = try XCTUnwrap(ctx.data)
        let out = (0..<12).map { base.load(fromByteOffset: $0, as: UInt8.self) }
        XCTAssertEqual(Array(out[0..<4]), [128, 0, 0, 128])
        XCTAssertEqual(Array(out[4..<8]), [0, 0, 255, 255])
        XCTAssertEqual(out[11], 0)
    }

    func testTransparentShapeIsBlank() throws {
        let clear = try XCTUnwrap(CursorShapes.convert(info(w: 8, h: 8, pixel: [0, 0, 0, 15])))
        XCTAssertTrue(clear.blank)
        let faint = try XCTUnwrap(CursorShapes.convert(info(w: 8, h: 8, pixel: [0, 0, 0, 16])))
        XCTAssertFalse(faint.blank)
    }

    func testCacheReusesByIdAndEvictsOldest() throws {
        let cache = CursorShapeCache(capacity: 2)
        let a = try XCTUnwrap(cache.get(info(id: 1, w: 4, h: 4)))
        // 同一 id 直接给缓存里的那一份（图像不再换算）
        XCTAssertTrue(cache.get(info(id: 1, w: 4, h: 4)) === a)
        _ = cache.get(info(id: 2, w: 4, h: 4))
        // 用过 1，再放 3：最久没用的是 2，被挤掉
        _ = cache.get(info(id: 1, w: 4, h: 4))
        _ = cache.get(info(id: 3, w: 4, h: 4))
        XCTAssertEqual(cache.count, 2)
        XCTAssertTrue(cache.get(info(id: 1, w: 4, h: 4)) === a)
        // 不合法的不进缓存
        XCTAssertNil(cache.get(info(id: 9, w: 0, h: 4)))
        XCTAssertEqual(cache.count, 2)
    }

    // MARK: 像素 / 热点换算

    func testPixelScaleFollowsViewWithFloor() {
        // 和画面一样大：每个被控像素占多少视图点就画多少
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 0.5, displayScale: 1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 3, displayScale: 2), 3, accuracy: 1e-9)
        // 缩得很小时有下限：每个被控端逻辑像素至少 0.4 点（Retina 屏 2 倍图每个屏幕像素 0.2 点）
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 0.2, displayScale: 1), 0.4, accuracy: 1e-9)
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 0.1, displayScale: 2), 0.2, accuracy: 1e-9)
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 0.1, displayScale: 1.5), 0.4 / 1.5, accuracy: 1e-6)
        // 没有缩放信息按 1 算
        XCTAssertEqual(PointerGeometry.shapePixelScale(viewScale: 0.1, displayScale: 0), 0.4, accuracy: 1e-9)
    }

    func testShapeFrameAlignsHotspotWithPointer() {
        // 1000×500 的视图放 2000×1000 的屏：每个被控像素 0.5 点
        let v = Viewport(containerW: 1000, containerH: 500, remoteW: 2000, remoteH: 1000)
        let f = PointerGeometry.shapeFrame(v, x: 100, y: 200, width: 32, height: 32, hotX: 4, hotY: 6, displayScale: 1)
        XCTAssertEqual(f.width, 16, accuracy: 1e-9)
        XCTAssertEqual(f.height, 16, accuracy: 1e-9)
        // 热点像素的中心正好落在光标所在被控像素的中心
        let tip = v.toView(100, 200)
        XCTAssertEqual(f.minX + 4.5 * 0.5, tip.x, accuracy: 1e-9)
        XCTAssertEqual(f.minY + 6.5 * 0.5, tip.y, accuracy: 1e-9)
        XCTAssertEqual(f.minX, 48, accuracy: 1e-9)
        XCTAssertEqual(f.minY, 97, accuracy: 1e-9)

        // 放大 4 倍：光标跟着画面变大，热点仍对齐
        let z = v.zoomedTo(4, fx: 500, fy: 250)
        let fz = PointerGeometry.shapeFrame(z, x: 1000, y: 500, width: 32, height: 32, hotX: 16, hotY: 16, displayScale: 1)
        XCTAssertEqual(fz.width, 64, accuracy: 1e-6)
        let tz = z.toView(1000, 500)
        XCTAssertEqual(fz.minX + 16.5 * 2, tz.x, accuracy: 1e-6)
        XCTAssertEqual(fz.minY + 16.5 * 2, tz.y, accuracy: 1e-6)

        // 竖屏适应屏幕看 1920 宽的桌面：每个被控像素约 0.2 点，按下限 0.4 画，32 像素的光标画成 12.8 点
        let portrait = Viewport(containerW: 390, containerH: 700, remoteW: 1920, remoteH: 1080)
        let fp = PointerGeometry.shapeFrame(portrait, x: 960, y: 540, width: 32, height: 32, hotX: 1, hotY: 1, displayScale: 1)
        XCTAssertEqual(fp.width, 12.8, accuracy: 1e-6)
        let tp = portrait.toView(960, 540)
        XCTAssertEqual(fp.minX + 1.5 * 0.4, tp.x, accuracy: 1e-6)
    }

    // MARK: 指针画法

    func testPointerLook() throws {
        let shape = try XCTUnwrap(CursorShapes.convert(info(w: 4, h: 4)))
        let clear = try XCTUnwrap(CursorShapes.convert(info(w: 4, h: 4, pixel: [0, 0, 0, 0])))
        XCTAssertEqual(PointerLook(visible: true, shape: nil), .arrow, "还没收到形状：内置箭头")
        XCTAssertEqual(PointerLook(visible: true, shape: shape), .shape)
        // 远端隐藏光标、或给的是全透明的形状：仍画（半透明）箭头，鼠标模式下这是唯一的位置参照
        XCTAssertEqual(PointerLook(visible: false, shape: nil), .arrowHidden)
        XCTAssertEqual(PointerLook(visible: false, shape: shape), .arrowHidden)
        XCTAssertEqual(PointerLook(visible: true, shape: clear), .arrowHidden)
        XCTAssertGreaterThan(PointerGeometry.hiddenArrowOpacity, 0.2)
        XCTAssertLessThan(PointerGeometry.hiddenArrowOpacity, 1)
    }

    // MARK: 开关下发

    final class RecordingChannel: DisplayChannel, @unchecked Sendable {
        required init(unsafeFromHandle handle: UInt64) { fatalError() }
        init() { super.init(noHandle: NoHandle()) }
        var calls: [String] = []
        override func setClientCursor(on: Bool) { calls.append("client:\(on)") }
        override func setCursorShapes(on: Bool) { calls.append("shapes:\(on)") }
    }

    func testCursorSyncByModeAndCapabilities() {
        let both = ["display", "client_cursor", "cursor_shape"]
        let ch = RecordingChannel()
        RemoteCursorSync.apply(ch, capabilities: both, mouseMode: true)
        XCTAssertEqual(ch.calls, ["client:true", "shapes:true"], "鼠标模式：本机画光标并要形状")
        ch.calls = []
        RemoteCursorSync.apply(ch, capabilities: both, mouseMode: false)
        XCTAssertEqual(ch.calls, ["shapes:false", "client:false"], "触控模式：两个都关，光标画回画面里")

        // 老被控端只有 client_cursor：不发形状（收到不认识的消息会关流）
        let old = RecordingChannel()
        RemoteCursorSync.apply(old, capabilities: ["client_cursor"], mouseMode: true)
        RemoteCursorSync.apply(old, capabilities: ["client_cursor"], mouseMode: false)
        XCTAssertEqual(old.calls, ["client:true", "client:false"])

        // 更老的什么都不支持；只报 cursor_shape 不报 client_cursor 的也不开
        let none = RecordingChannel()
        RemoteCursorSync.apply(none, capabilities: ["display"], mouseMode: true)
        RemoteCursorSync.apply(none, capabilities: ["cursor_shape"], mouseMode: true)
        XCTAssertEqual(none.calls, [])
        XCTAssertFalse(RemoteCursorSync.supportsShapes(["cursor_shape"]))
        XCTAssertTrue(RemoteCursorSync.supportsShapes(both))
    }

    // MARK: 模拟被控端

    func testMockCursorsScaleWithDisplay() {
        let arrow = MockCursors.shape(.arrow, scale: 1)
        XCTAssertEqual(arrow.width, 32)
        XCTAssertEqual(arrow.hotX, 1)
        XCTAssertTrue(CursorShapes.valid(arrow))
        // Retina 屏是 2 倍图，热点跟着放大
        let retina = MockCursors.shape(.arrow, scale: 2)
        XCTAssertEqual(retina.width, 64)
        XCTAssertEqual(retina.hotX, 2)
        XCTAssertNotEqual(retina.id, arrow.id)
        let ibeam = MockCursors.shape(.ibeam, scale: 1.5)
        XCTAssertEqual(ibeam.width, 48)
        XCTAssertEqual(ibeam.hotX, 24)
        XCTAssertEqual(ibeam.hotY, 24)
        // 同一形状同一 id，不同形状不同 id
        XCTAssertEqual(MockCursors.shape(.hand, scale: 1).id, MockCursors.shape(.hand, scale: 1).id)
        XCTAssertEqual(Set(MockCursors.Kind.allCases.map { MockCursors.shape($0, scale: 1).id }).count, 3)
        // 箭头尖端（热点）处是看得见的像素
        let i = (Int(arrow.hotY) * Int(arrow.width) + Int(arrow.hotX)) * 4
        XCTAssertGreaterThan(arrow.rgba[i + 3], 0)
    }

    func testMockDesktopRegions() {
        let d = DisplayInfo(id: 1, name: "x", width: 2560, height: 1440, scale: 1.5, primary: true, isVirtual: false)
        let win = MockData.devices(zh: false).first { $0.platform == .windows }!
        let r = MockDesktopRenderer(device: win, display: d, zh: false, size: CGSize(width: 1280, height: 720))
        // 记事本文字区 I 形、桌面空白处箭头、任务栏图标手形
        XCTAssertEqual(r.cursorKind(at: CGPoint(x: 384, y: 324)), .ibeam)
        XCTAssertEqual(r.cursorKind(at: CGPoint(x: 640, y: 600)), .arrow)
        let u: CGFloat = 720.0 / 900
        XCTAssertEqual(r.cursorKind(at: CGPoint(x: 640 - 150 * u + 16 * u, y: 720 - 48 * u + 24 * u)), .hand)
        // 记事本标题栏还是箭头
        XCTAssertEqual(r.cursorKind(at: CGPoint(x: 384, y: 144 + 10 * u)), .arrow)
    }
}

/// 模拟内核：要了形状后先报一次当前形状，光标移到别的区域换形状，关了就不再报
@MainActor
final class MockCursorShapeTests: XCTestCase {
    let server = "127.0.0.1:17443#sha256-vS0YoCAj63KxITahXYerlvFetFcrpl-Yz0rZJ7ecgw8"

    func makeAccount() -> GalaxyAccount {
        let config = CoreConfig(dataDir: NSTemporaryDirectory(), cacheDir: NSTemporaryDirectory(), logLevel: "info", platform: .ios,
                                deviceKind: .mobile, appVersion: "test", osVersion: "test", hostname: "test", locale: "en")
        return GalaxyAccount(config: config, store: MemorySecureStore(), forceMock: true, mockOptions: MockOptions(latencyScale: 0, liveSimulation: false))
    }

    func waitFor(_ what: String, timeout seconds: Double = 5, _ cond: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while !cond() {
            if Date() > deadline { XCTFail("超时：\(what)"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    final class ShapeBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _shapes: [CursorShapeInfo] = []
        func add(_ s: CursorShapeInfo) { lock.locked { _shapes.append(s) } }
        var shapes: [CursorShapeInfo] { lock.locked { _shapes } }
    }

    func testMockReportsShapesByRegion() async throws {
        let a = makeAccount()
        _ = try await a.login(server: server, username: "alice", password: "x", totp: nil)
        let p = try await a.peer("dev-office")
        XCTAssertTrue(RemoteCursorSync.supportsShapes(p.info.capabilities), "模拟的新版被控端报 client_cursor 与 cursor_shape")
        let list = try await p.session.listDisplays()
        let d = try XCTUnwrap(list.first { $0.primary })
        let sink = VideoSinkAdapter()
        let box = ShapeBox()
        sink.onShape = { box.add($0) }
        let ch = try await p.session.openDisplay(options: DisplayOptions(displayId: d.id, maxFps: 20, bitrateKbps: 4000, codecs: [.h264], viewOnly: false), sink: sink)
        defer { ch.stop() }
        let mock = try XCTUnwrap(ch as? MockDisplayChannel)

        // 没要形状时不报
        ch.sendInput(event: .mouseMove(x: 768, y: 648))
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertTrue(box.shapes.isEmpty)

        RemoteCursorSync.apply(ch, capabilities: p.info.capabilities, mouseMode: true)
        XCTAssertTrue(mock.clientCursorOn)
        XCTAssertTrue(mock.cursorShapesOn)
        // 打开时先报一次当前形状：光标在记事本文字区，I 形；屏幕缩放 1.5，48 像素
        try await waitFor("当前形状") { box.shapes.count == 1 }
        let first = box.shapes[0]
        XCTAssertEqual(first.id, MockCursors.shape(.ibeam, scale: d.scale).id)
        XCTAssertEqual(first.width, 48)

        // 同一区域里移动不重复报；移到桌面空白处换成箭头
        ch.sendInput(event: .mouseMove(x: 770, y: 650))
        ch.sendInput(event: .mouseMove(x: 1280, y: 1200))
        try await waitFor("箭头") { box.shapes.count == 2 }
        XCTAssertEqual(box.shapes[1].id, MockCursors.shape(.arrow, scale: d.scale).id)

        // 切到触控模式：两个都关，之后不再报
        RemoteCursorSync.apply(ch, capabilities: p.info.capabilities, mouseMode: false)
        XCTAssertFalse(mock.clientCursorOn)
        XCTAssertFalse(mock.cursorShapesOn)
        ch.sendInput(event: .mouseMove(x: 768, y: 648))
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(box.shapes.count, 2)

        // 再切回鼠标模式：重新先报一次当前形状（I 形，缓存里的同一 id）
        RemoteCursorSync.apply(ch, capabilities: p.info.capabilities, mouseMode: true)
        try await waitFor("重新报当前形状") { box.shapes.count == 3 }
        XCTAssertEqual(box.shapes[2].id, first.id)
    }
}
