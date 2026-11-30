import AppKit

/// 远程画面上本机光标的做法（docs/protocol.md 8.3.1）。远端光标画进画面会比本机鼠标慢一截（采集、编码、网络、解码），
/// 和本机光标叠在一起就是两个箭头、快速移动时重影。所以：
///   - 能控制、被控端能报光标形状（能力 "client_cursor" + "cursor_shape"）：画面里不画光标，本机光标换成远端的形状
///     （文字上 I 形、链接上手形、拉伸箭头……），零延迟；远端隐藏了光标（全屏播视频等）时本机光标在画面区域里也隐藏。
///   - 能控制、被控端不报形状（老版本）：画面里照旧画远端光标，本机光标在画面区域里隐藏，保证只有一个箭头。
///   - 录像中：录下来的画面里要有光标，同上一条（画面里画、本机隐藏），录完恢复。
///   - 只看（没有控制权限）：维持原样，画面里画远端光标，本机光标照常。
enum LocalCursorMode: Equatable {
    /// 本机光标照常（系统光标，不管）
    case system
    /// 画面区域里隐藏本机光标，只看画面里的远端光标
    case hidden
    /// 画面区域里本机光标显示远端的形状，画面里不画光标
    case remoteShape

    /// 按被控端能力、有没有控制权限、录不录像决定
    static func decide(capabilities: [String], canControl: Bool, recording: Bool) -> LocalCursorMode {
        guard canControl else { return .system }
        if !recording, RemoteCursorImages.supportsShapes(capabilities) { return .remoteShape }
        return .hidden
    }
}

/// 远端光标形状 → 本机 NSCursor
enum RemoteCursorImages {
    static let maxSide = 256

    /// 被控端能报光标形状（要求同时有 "client_cursor"：形状只在画面里不画光标时才有意义）
    static func supportsShapes(_ capabilities: [String]) -> Bool {
        capabilities.contains("client_cursor") && capabilities.contains("cursor_shape")
    }

    /// 尺寸、数据长度、热点都合法（不合法的丢掉，接着用之前的形状）
    static func valid(_ s: CursorShapeInfo) -> Bool {
        let w = Int(s.width), h = Int(s.height)
        return (1...maxSide).contains(w) && (1...maxSide).contains(h) && s.rgba.count == w * h * 4
            && Int(s.hotX) < w && Int(s.hotY) < h
    }

    /// RGBA（不预乘）→ 预乘后的 CGImage（sRGB）；不合法返回 nil
    static func cgImage(_ s: CursorShapeInfo) -> CGImage? {
        guard valid(s) else { return nil }
        let w = Int(s.width), h = Int(s.height)
        var data = s.rgba
        data.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            let b = p.bindMemory(to: UInt8.self)
            var i = 0
            while i + 3 < b.count {
                let a = UInt32(b[i + 3])
                if a < 255 {
                    b[i] = UInt8((UInt32(b[i]) * a + 127) / 255)
                    b[i + 1] = UInt8((UInt32(b[i + 1]) * a + 127) / 255)
                    b[i + 2] = UInt8((UInt32(b[i + 2]) * a + 127) / 255)
                }
                i += 4
            }
        }
        guard let provider = CGDataProvider(data: data as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// 做成本机光标：形状是被控端屏幕像素，除以这块屏的 DisplayInfo.scale 得到点（与远端屏幕上看到的大小一致），热点同样换算。
    /// 图里放两张表示：原图（每点 scale 个像素），以及每点 2 个像素的一张（原图不到 2 倍时放大做出来，整数倍用最近邻、不发虚），
    /// Retina 屏用后者，不会把 1 倍图拉糊
    static func cursor(_ s: CursorShapeInfo, scale: Float) -> NSCursor? {
        guard let img = cgImage(s) else { return nil }
        let k = CGFloat(scale > 0 ? scale : 1)
        let pts = NSSize(width: CGFloat(s.width) / k, height: CGFloat(s.height) / k)
        let image = NSImage(size: pts)
        let base = NSBitmapImageRep(cgImage: img)
        base.size = pts
        image.addRepresentation(base)
        if k < 2, let retina = resample(img, width: Int((pts.width * 2).rounded()), height: Int((pts.height * 2).rounded()),
                                         nearest: (2 / k).rounded() == 2 / k) {
            let rep = NSBitmapImageRep(cgImage: retina)
            rep.size = pts
            image.addRepresentation(rep)
        }
        // NSCursor 的热点以图的左上角为原点、单位是点
        return NSCursor(image: image, hotSpot: NSPoint(x: CGFloat(s.hotX) / k, y: CGFloat(s.hotY) / k))
    }

    private static func resample(_ img: CGImage, width: Int, height: Int, nearest: Bool) -> CGImage? {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = nearest ? .none : .high
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// 全透明的光标：画面区域里要隐藏本机光标时用它（不用 NSCursor.hide()：那是计数式的，一处多调一次就会把系统光标藏丢）
    static let invisible: NSCursor = {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 16, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 64, bitsPerPixel: 32)!
        if let p = rep.bitmapData { memset(p, 0, 16 * 64) }
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.addRepresentation(rep)
        return NSCursor(image: image, hotSpot: .zero)
    }()
}

/// 做好的本机光标按 (形状 id, 缩放) 缓存（id 是图像内容的指纹，跨画面流、换屏都能复用），最多 48 个，超了丢最久没用的。只在主线程用
final class RemoteCursorCache {
    static let capacity = 48
    private struct Key: Hashable {
        let id: UInt64
        let scale: Float
    }
    private var cursors: [Key: NSCursor] = [:]
    /// 最近用过的在最后
    private var order: [Key] = []

    var count: Int { cursors.count }

    /// 认识的直接给缓存里的同一个对象；不合法返回 nil
    func cursor(for s: CursorShapeInfo, scale: Float) -> NSCursor? {
        let key = Key(id: s.id, scale: scale)
        if let hit = cursors[key] {
            if let i = order.lastIndex(of: key) { order.remove(at: i) }
            order.append(key)
            return hit
        }
        guard let made = RemoteCursorImages.cursor(s, scale: scale) else { return nil }
        cursors[key] = made
        order.append(key)
        while order.count > Self.capacity { cursors[order.removeFirst()] = nil }
        return made
    }
}
