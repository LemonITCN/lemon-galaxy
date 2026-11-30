import AppKit
import SwiftUI

/// 远程画面上的本机光标（docs/protocol.md 8.3.1）：规则、形状换算，以及模拟内核下的整条链路。
/// 离屏截图抓不到系统光标，所以按位置断言「这一点该用的 NSCursor」的尺寸与热点；截图里的光标是 selftest 专用图层按同一个 NSCursor 画的。
extension SelfTest {
    static func checkLocalCursorRules() {
        func expect(_ ok: Bool, _ what: String) { if !ok { problems.append("本机光标：" + what) } }
        let full = ["display", "input", "client_cursor", "cursor_shape"]
        expect(LocalCursorMode.decide(capabilities: full, canControl: true, recording: false) == .remoteShape, "能控制且被控端报形状时应换成远端形状")
        expect(LocalCursorMode.decide(capabilities: ["display", "client_cursor"], canControl: true, recording: false) == .hidden, "老被控端（只有 client_cursor）应隐藏本机光标")
        expect(LocalCursorMode.decide(capabilities: ["display"], canControl: true, recording: false) == .hidden, "不支持本机画光标的被控端应隐藏本机光标")
        expect(LocalCursorMode.decide(capabilities: ["display", "cursor_shape"], canControl: true, recording: false) == .hidden, "cursor_shape 要配 client_cursor 才算")
        expect(LocalCursorMode.decide(capabilities: full, canControl: false, recording: false) == .system, "只看模式应维持系统光标")
        expect(LocalCursorMode.decide(capabilities: full, canControl: true, recording: true) == .hidden, "录像中应画面里画光标、本机隐藏")

        // 形状换算：像素 ÷ DisplayInfo.scale = 点，热点同样换算；不到 2 倍的图另做一张 2 倍表示
        for (scale, px) in [(Float(1), 32), (1.5, 48), (2, 64)] {
            let ib = MockCursors.shape(.ibeam, scale: scale)
            expect(Int(ib.width) == px, "缩放 \(scale) 的模拟 I 形应为 \(px) 像素，实际 \(ib.width)")
            guard let c = RemoteCursorImages.cursor(ib, scale: scale) else { expect(false, "缩放 \(scale) 的 I 形做不成光标"); continue }
            expect(c.image.size == NSSize(width: 32, height: 32), "缩放 \(scale) 的 I 形应为 32×32 点，实际 \(c.image.size)")
            let hot = NSPoint(x: CGFloat(ib.hotX) / CGFloat(scale), y: CGFloat(ib.hotY) / CGFloat(scale))
            expect(c.hotSpot == hot, "缩放 \(scale) 的 I 形热点应为 \(hot)，实际 \(c.hotSpot)")
            let widths = Set(c.image.representations.map(\.pixelsWide))
            expect(widths.contains(max(64, px)) && widths.contains(px), "缩放 \(scale) 的 I 形表示应有 \(px) 与 \(max(64, px)) 像素宽，实际 \(widths.sorted())")
        }
        // 缩放 1 放大到 2 倍用最近邻：每个原像素变成 2×2 同色块（不发虚）
        let arrow1 = MockCursors.shape(.arrow, scale: 1)
        if let c = RemoteCursorImages.cursor(arrow1, scale: 1),
           let rep = c.image.representations.compactMap({ $0 as? NSBitmapImageRep }).first(where: { $0.pixelsWide == 64 }) {
            var crisp = true
            for y in stride(from: 0, to: 64, by: 2) {
                for x in stride(from: 0, to: 64, by: 2) {
                    let a = rep.colorAt(x: x, y: y)?.alphaComponent ?? -1
                    for (dx, dy) in [(1, 0), (0, 1), (1, 1)] where abs((rep.colorAt(x: x + dx, y: y + dy)?.alphaComponent ?? -2) - a) > 0.01 { crisp = false }
                }
            }
            expect(crisp, "1 倍光标做 2 倍表示时应按最近邻放大")
        } else {
            expect(false, "缩放 1 的箭头没有 2 倍表示")
        }
        // 不合法的形状丢掉
        var bad = MockCursors.shape(.hand, scale: 1)
        bad.rgba.removeLast()
        expect(RemoteCursorImages.cursor(bad, scale: 1) == nil, "RGBA 长度不对的形状应丢掉")
        var badHot = MockCursors.shape(.hand, scale: 1)
        badHot.hotX = badHot.width
        expect(RemoteCursorImages.cursor(badHot, scale: 1) == nil, "热点在图外的形状应丢掉")
        // 缓存：同一 id 同一缩放给同一个对象，换缩放另做；最多 48 个
        let cache = RemoteCursorCache()
        let hand = MockCursors.shape(.hand, scale: 1.5)
        let a = cache.cursor(for: hand, scale: 1.5), b = cache.cursor(for: hand, scale: 1.5), c = cache.cursor(for: hand, scale: 1)
        expect(a != nil && a === b && c !== a, "形状缓存应按 id 与缩放复用")
        for i in 0..<60 {
            _ = cache.cursor(for: CursorShapeInfo(id: 1000 + UInt64(i), width: 1, height: 1, hotX: 0, hotY: 0, rgba: Data([0, 0, 0, 255])), scale: 1)
        }
        expect(cache.count == RemoteCursorCache.capacity, "形状缓存应限 \(RemoteCursorCache.capacity) 个，实际 \(cache.count)")
        // 被控端取形状：NSCursor → 不预乘 RGBA，按缩放取像素、热点跟着换算
        if let px = CursorShapeReporter.pixels(of: NSCursor.pointingHand, scale: 2) {
            let pts = NSCursor.pointingHand.image.size, hot = NSCursor.pointingHand.hotSpot
            expect(px.width == Int((pts.width * 2).rounded()) && px.height == Int((pts.height * 2).rounded()) && px.rgba.count == px.width * px.height * 4,
                   "被控端取手形光标的像素尺寸不对：\(px.width)×\(px.height)")
            expect(px.hotX == Int(hot.x * 2) && px.hotY == Int(hot.y * 2), "被控端取手形光标的热点不对：\(px.hotX),\(px.hotY)")
            // 不预乘：不透明像素颜色原样，半透明像素的颜色分量不会被 alpha 压暗到 0
            let opaque = stride(from: 3, to: px.rgba.count, by: 4).filter { px.rgba[$0] == 255 }.count
            expect(opaque > 0, "被控端取手形光标没有不透明像素")
        } else {
            expect(false, "被控端取不到手形光标的像素")
        }
        if let big = CursorShapeReporter.pixels(of: NSCursor.pointingHand, scale: 12) {
            expect(max(big.width, big.height) == CursorShapeReporter.maxSide && big.hotX < big.width && big.hotY < big.height,
                   "超过 256 的光标应等比缩小且热点在图内：\(big.width)×\(big.height) 热点 \(big.hotX),\(big.hotY)")
        }
        // 上报器：开始后马上报一次系统当前光标（只读，不动光标），之后没变不重复报（测试期间有人动鼠标时可能多报，只要求相邻两次不同）
        let probe = ShapeProbeSink()
        let reporter = CursorShapeReporter(displayId: CGMainDisplayID(), sink: probe)
        reporter.start()
        if wait("被控端开始采集后报一次光标形状", timeout: 3, { !probe.reports.isEmpty }) {
            pump(0.35)
            let all = probe.reports
            expect(all.allSatisfy { $0.width > 0 && $0.height > 0 && $0.rgba.count == $0.width * $0.height * 4 && $0.hotX < $0.width && $0.hotY < $0.height },
                   "被控端报的光标形状不合法")
            expect(zip(all, all.dropFirst()).allSatisfy { $0 != $1 }, "光标形状没变时不应重复报")
        }
        reporter.stop()
        let n = probe.reports.count
        pump(0.25)
        expect(probe.reports.count == n, "停止后不应再报光标形状")
    }

    /// 模拟内核下的整条链路：开两个开关、按区域换形状、远端隐藏、画面外与浮层、分辨率变化、换屏
    static func checkLocalCursor(_ r: RemoteDesktopModel, prefix: String, window: NSWindow, host: NSHostingView<RootView>) {
        func expect(_ ok: Bool, _ what: String) { if !ok { problems.append("本机光标：" + what) } }
        let view = r.videoView
        guard let mock = r.displayChannel as? MockDisplayChannel, let display = r.display else {
            problems.append("本机光标：模拟内核应返回 MockDisplayChannel")
            return
        }
        expect(r.cursorShapesSupported && r.localCursor == .remoteShape, "模拟的 Windows 被控端应换成远端形状，实际 \(r.localCursor)")
        expect(mock.clientCursorOn && mock.cursorShapesOn, "打开画面后应开本机画光标并要形状")
        wait("收到当前光标形状") { r.remoteShapeCursor != nil }

        func move(to n: CGPoint) -> NSPoint {
            let cr = view.contentRect
            let p = NSPoint(x: cr.minX + n.x * cr.width, y: cr.minY + n.y * cr.height)
            if let e = NSEvent.mouseEvent(with: .mouseMoved, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0) {
                view.mouseMoved(with: e)
            }
            return p
        }
        let spots = mock.sampleCursorSpots
        for kind in [MockCursors.Kind.ibeam, .hand, .arrow] {
            guard let spot = spots[kind] else { continue }
            let want = MockCursors.shape(kind, scale: display.scale)
            let p = move(to: spot)
            guard wait("移到\(kind)区域后收到形状", { r.remoteShape?.id == want.id }) else { continue }
            let c = view.cursorFor(viewPoint: p)
            let pts = NSSize(width: CGFloat(want.width) / CGFloat(display.scale), height: CGFloat(want.height) / CGFloat(display.scale))
            let hot = NSPoint(x: CGFloat(want.hotX) / CGFloat(display.scale), y: CGFloat(want.hotY) / CGFloat(display.scale))
            expect(c != nil && c === r.remoteShapeCursor, "\(kind)区域里本机光标应是远端形状")
            expect(c?.image.size == pts && c?.hotSpot == hot, "\(kind)：本机光标应为 \(pts) 点、热点 \(hot)，实际 \(String(describing: c?.image.size))、\(String(describing: c?.hotSpot))")
            if kind != .arrow { shot("\(prefix)-40\(kind == .ibeam ? "b" : "c")-remote-cursor-\(kind)", r.app!, window: window, host: host, settle: 0.25) }
        }
        let center = NSPoint(x: view.contentRect.midX, y: view.contentRect.midY)
        // 画面区域外（上下或左右的黑边）用系统光标
        let cr = view.contentRect, b = view.bounds
        if cr.minY - b.minY > 4 {
            expect(view.cursorFor(viewPoint: NSPoint(x: cr.midX, y: (b.minY + cr.minY) / 2)) == nil, "画面区域外应用系统光标")
        } else if cr.minX - b.minX > 4 {
            expect(view.cursorFor(viewPoint: NSPoint(x: (b.minX + cr.minX) / 2, y: cr.midY)) == nil, "画面区域外应用系统光标")
        }
        // 远端隐藏光标：画面区域里本机光标也隐藏（全透明光标，不用 NSCursor.hide）
        mock.simulateCursorHidden(true)
        wait("远端隐藏光标") { !r.remoteCursorVisible }
        expect(view.cursorFor(viewPoint: center) === RemoteCursorImages.invisible, "远端隐藏光标时画面区域里本机光标应隐藏")
        mock.simulateCursorHidden(false)
        wait("远端光标重新显示") { r.remoteCursorVisible }
        expect(view.cursorFor(viewPoint: center) === r.remoteShapeCursor, "远端光标重新显示后应恢复远端形状")
        // 没在出画面（重连中，上面盖着提示）时用系统光标
        r.phase = .reconnecting
        expect(view.cursorFor(viewPoint: center) == nil, "重连中画面区域里应用系统光标")
        r.phase = .streaming
        // 被控端改分辨率（同一路画面）：两个开关重新下发
        let before = mock.shapeRequests
        let size = r.streamSize
        r.configured(codec: r.codec, width: UInt32(size.width) - 2, height: UInt32(size.height) - 2)
        r.configured(codec: r.codec, width: UInt32(size.width), height: UInt32(size.height))
        expect(mock.shapeRequests >= before + 2 && mock.clientCursorOn && mock.cursorShapesOn, "被控端改分辨率后应重新下发本机画光标与要形状")
        pump(0.2)
        // 换屏：新画面流重新下发，形状按新屏的缩放做
        if let other = r.displays.first(where: { $0.id != display.id }) {
            let back = display.id
            var opened = false
            Task { opened = await r.open(other.id) }
            wait("换到另一块屏") { opened && r.phase == .streaming }
            let m2 = r.displayChannel as? MockDisplayChannel
            expect(m2 !== mock && m2?.clientCursorOn == true && m2?.cursorShapesOn == true, "换屏后新画面流应重新开本机画光标并要形状")
            wait("换屏后收到形状") { r.remoteShape.map { Int($0.width) == Int((32 * other.scale).rounded()) } ?? false }
            opened = false
            Task { opened = await r.open(back) }
            wait("换回原来的屏") { opened && r.phase == .streaming }
            wait("换回后收到形状") { r.remoteShape.map { Int($0.width) == Int((32 * display.scale).rounded()) } ?? false }
        }
        // 移开鼠标：截图里不再画本机光标
        if let e = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, eventNumber: 0, trackingNumber: 0, userData: nil) {
            view.mouseExited(with: e)
        }
    }
}

/// 记下平台层报给内核的光标形状（自检用）
final class ShapeProbeSink: EncodedFrameSink, @unchecked Sendable {
    required init(unsafeFromHandle handle: UInt64) { fatalError("自检对象不能由内核指针构造") }
    private let lock = NSLock()
    private var _reports: [CursorShapePixels] = []
    var reports: [CursorShapePixels] { lock.locked { _reports } }
    init() { super.init(noHandle: NoHandle()) }
    override func push(data: Data, ptsUs: UInt64, keyframe: Bool) {}
    override func setResolution(width: UInt32, height: UInt32) {}
    override func setCursor(x: Int32, y: Int32, visible: Bool) {}
    override func setCursorShape(width: UInt32, height: UInt32, hotX: UInt32, hotY: UInt32, rgba: Data) {
        lock.locked { _reports.append(CursorShapePixels(width: Int(width), height: Int(height), hotX: Int(hotX), hotY: Int(hotY), rgba: rgba)) }
    }
}
