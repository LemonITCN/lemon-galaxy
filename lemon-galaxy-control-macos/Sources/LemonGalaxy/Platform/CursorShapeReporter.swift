import AppKit

/// 一张光标形状：RGBA 每像素 4 字节、行优先（第一行在上）、不预乘；尺寸与热点是被控端这块屏的像素（docs/protocol.md 8.3.1）
struct CursorShapePixels: Equatable {
    var width: Int
    var height: Int
    var hotX: Int
    var hotY: Int
    var rgba: Data

    /// 内容指纹（FNV-1a 64，含尺寸与热点）：只用来判断形状变没变
    var fingerprint: UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ b: UInt8) { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        for v in [width, height, hotX, hotY] {
            for i in 0..<4 { mix(UInt8(truncatingIfNeeded: v >> (i * 8))) }
        }
        rgba.withUnsafeBytes { for b in $0 { mix(b) } }
        return h
    }
}

/// 被控端上报光标形状（能力 "cursor_shape"，docs/protocol.md 8.3.1）。主控端据此把本机光标换成远端的形状
/// （文字上 I 形、链接上手形、窗口边上的拉伸箭头……），画面里不再画光标，就不会出现本机、远端两个箭头。
///
/// 取的是 `NSCursor.currentSystem`：系统此刻显示的光标，不管是哪个应用设的。它只在连着窗口服务器的图形会话里有意义
/// （本应用、被控端菜单栏应用、各会话里的会话代理都是；launchd 守护进程不调它，经会话代理转来）。取不到（登录界面等）时
/// 这一次不报，能力照报——主控端没收到形状时用默认箭头。它不需要 NSApplication（实测调用后 NSApp 仍为空），
/// 不会让会话代理登记到 LaunchServices；在后台线程上调用也没问题。
///
/// 开始采集后马上报一次，之后每 100 毫秒取一次，内容变了才报（内核也按内容去重）。
/// 尺寸按这块屏的缩放（像素 ÷ 点）取像素，超过 256 等比缩小、热点跟着缩。
final class CursorShapeReporter: @unchecked Sendable {
    static let maxSide = 256
    let displayId: CGDirectDisplayID
    private let sink: EncodedFrameSink
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var last: UInt64?
    private static let queue = DispatchQueue(label: "galaxy.cursorshape", qos: .utility)

    init(displayId: CGDirectDisplayID, sink: EncodedFrameSink) {
        self.displayId = displayId
        self.sink = sink
    }

    deinit { timer?.cancel() }

    func start() {
        lock.locked {
            guard timer == nil else { return }
            // 重新开始时第一次一定报
            last = nil
            let t = DispatchSource.makeTimerSource(queue: Self.queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(100), leeway: .milliseconds(20))
            t.setEventHandler { [weak self] in self?.tick() }
            timer = t
            t.resume()
        }
    }

    func stop() {
        lock.locked {
            timer?.cancel()
            timer = nil
        }
    }

    private func tick() {
        guard let cursor = NSCursor.currentSystem,
              let px = Self.pixels(of: cursor, scale: displayScale(displayId)) else { return }
        let key = px.fingerprint
        let changed = lock.locked { () -> Bool in
            guard timer != nil, last != key else { return false }
            last = key
            return true
        }
        if changed {
            sink.setCursorShape(width: UInt32(px.width), height: UInt32(px.height), hotX: UInt32(px.hotX), hotY: UInt32(px.hotY), rgba: px.rgba)
        }
    }

    /// 光标图按 `scale`（每点多少像素）取像素：NSImage 按目标像素挑最合适的表示（Retina 屏取 2x 那张），
    /// 转成不预乘 RGBA；边长超过 256 等比缩小，热点跟着缩并夹在图内。图是空的返回 nil
    static func pixels(of cursor: NSCursor, scale: CGFloat) -> CursorShapePixels? {
        let image = cursor.image
        let size = image.size
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        var w = max(1, Int((size.width * scale).rounded()))
        var h = max(1, Int((size.height * scale).rounded()))
        let longest = max(w, h)
        if longest > maxSide {
            let f = CGFloat(maxSide) / CGFloat(longest)
            w = min(maxSide, max(1, Int((CGFloat(w) * f).rounded())))
            h = min(maxSide, max(1, Int((CGFloat(h) * f).rounded())))
        }
        // 每点多少像素（两个方向各算，取整后的尺寸为准）
        let kx = CGFloat(w) / size.width, ky = CGFloat(h) / size.height
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: kx, y: ky)
        // NSGraphicsContext.current 是每个线程各自的，在后台线程上画没问题
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        guard let base = ctx.data else { return nil }
        // 位图第一行就是图的最上一行；预乘 → 不预乘
        let count = w * h * 4
        var rgba = Data(bytes: base, count: count)
        rgba.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            let b = p.bindMemory(to: UInt8.self)
            var i = 0
            while i < count {
                let a = Int(b[i + 3])
                if a == 0 {
                    b[i] = 0; b[i + 1] = 0; b[i + 2] = 0
                } else if a < 255 {
                    b[i] = UInt8(min(255, (Int(b[i]) * 255 + a / 2) / a))
                    b[i + 1] = UInt8(min(255, (Int(b[i + 1]) * 255 + a / 2) / a))
                    b[i + 2] = UInt8(min(255, (Int(b[i + 2]) * 255 + a / 2) / a))
                }
                i += 4
            }
        }
        // NSCursor 的热点以图的左上角为原点、单位是点
        let hot = cursor.hotSpot
        let hx = min(max(Int((hot.x * kx).rounded(.down)), 0), w - 1)
        let hy = min(max(Int((hot.y * ky).rounded(.down)), 0), h - 1)
        return CursorShapePixels(width: w, height: h, hotX: hx, hotY: hy, rgba: rgba)
    }
}
