import Foundation
import CoreGraphics

/// 远端光标形状（docs/protocol.md 8.3.1），已换成可以直接放进图层的 CGImage（预乘 RGBA、sRGB）。
/// 尺寸、热点都是被控端这块屏的像素（与输入坐标、`Viewport` 的被控像素同一单位）。与安卓端 CursorShapes.kt 的 PointerShape 对应。
public final class PointerShape: @unchecked Sendable {
    public let id: UInt64
    public let width: Int
    public let height: Int
    public let hotX: Int
    public let hotY: Int
    /// 整张图几乎全透明：有的程序用透明光标代替隐藏，按隐藏处理（见 `PointerLook`）
    public let blank: Bool
    public let image: CGImage

    init(id: UInt64, width: Int, height: Int, hotX: Int, hotY: Int, blank: Bool, image: CGImage) {
        self.id = id
        self.width = width
        self.height = height
        self.hotX = hotX
        self.hotY = hotY
        self.blank = blank
        self.image = image
    }
}

public enum CursorShapes {
    /// 协议规定的最大边长
    public static let maxSide = 256
    /// 不透明度低于这个值的像素当作看不见（判断整张图是不是透明光标）
    static let visibleAlpha: UInt8 = 16

    /// 尺寸、数据长度、热点都合法（不合法的形状丢掉，接着用之前的）
    public static func valid(_ s: CursorShapeInfo) -> Bool {
        let w = Int(s.width), h = Int(s.height)
        return (1...maxSide).contains(w) && (1...maxSide).contains(h) && s.rgba.count == w * h * 4
            && Int(s.hotX) < w && Int(s.hotY) < h
    }

    /// RGBA（每像素 4 字节、行优先、不预乘）→ 预乘 RGBA。CGImage 也能直接用不预乘的数据（alpha last），
    /// 但图层合成时还要再转一次；这里一次转好，之后每次画都直接用
    public static func premultiplied(_ rgba: Data) -> Data {
        var out = Data(count: rgba.count)
        rgba.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
                let s = src.bindMemory(to: UInt8.self), d = dst.bindMemory(to: UInt8.self)
                var i = 0
                while i + 3 < s.count {
                    let a = UInt32(s[i + 3])
                    d[i] = UInt8((UInt32(s[i]) * a + 127) / 255)
                    d[i + 1] = UInt8((UInt32(s[i + 1]) * a + 127) / 255)
                    d[i + 2] = UInt8((UInt32(s[i + 2]) * a + 127) / 255)
                    d[i + 3] = UInt8(a)
                    i += 4
                }
            }
        }
        return out
    }

    /// 整张图有没有看得见的像素
    static func isBlank(_ rgba: Data) -> Bool {
        var i = rgba.startIndex + 3
        while i < rgba.endIndex {
            if rgba[i] >= visibleAlpha { return false }
            i += 4
        }
        return true
    }

    /// 换算成 `PointerShape`；不合法返回 nil
    public static func convert(_ s: CursorShapeInfo) -> PointerShape? {
        guard valid(s) else { return nil }
        let w = Int(s.width), h = Int(s.height)
        let data = premultiplied(s.rgba)
        guard let provider = CGDataProvider(data: data as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return PointerShape(id: s.id, width: w, height: h, hotX: Int(s.hotX), hotY: Int(s.hotY), blank: isBlank(s.rgba), image: image)
    }
}

/// 形状按 id 缓存（id 是图像内容的指纹，跨画面流、跨会话都可以复用），最多 `capacity` 个，超了丢最久没用的。
/// 内核回调线程与主线程都可能调用
public final class CursorShapeCache: @unchecked Sendable {
    public static let defaultCapacity = 48
    private let capacity: Int
    private let lock = NSLock()
    private var shapes: [UInt64: PointerShape] = [:]
    /// 最近用过的在最后
    private var order: [UInt64] = []

    public init(capacity: Int = CursorShapeCache.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { lock.locked { shapes.count } }

    /// 认识的 id 直接给缓存里的（图像也是同一份），不认识的换算后放进缓存；不合法返回 nil
    public func get(_ s: CursorShapeInfo) -> PointerShape? {
        if let hit = lock.locked({ touch(s.id) }) { return hit }
        guard let shape = CursorShapes.convert(s) else { return nil }
        return lock.locked {
            if let raced = touch(s.id) { return raced }
            shapes[s.id] = shape
            order.append(s.id)
            while order.count > capacity { shapes[order.removeFirst()] = nil }
            return shape
        }
    }

    /// 取出并记为最近用过（调用方持锁）
    private func touch(_ id: UInt64) -> PointerShape? {
        guard let hit = shapes[id] else { return nil }
        if let i = order.lastIndex(of: id) { order.remove(at: i) }
        order.append(id)
        return hit
    }
}

/// 鼠标模式下本地画的是哪种指针
public enum PointerLook: Equatable {
    /// 远端的形状
    case shape
    /// 内置箭头（还没收到形状，或被控端不报形状）
    case arrow
    /// 半透明的内置箭头：远端隐藏了光标，或形状整张透明。对面在放全屏视频、打游戏时，鼠标模式下的指针仍是
    /// 这里唯一的位置参照（手指是相对移动的，看不到指针就不知道会点到哪），所以不能消失；半透明表示远端此刻不显示光标
    case arrowHidden

    public init(visible: Bool, shape: PointerShape?) {
        if !visible || shape?.blank == true {
            self = .arrowHidden
        } else if shape != nil {
            self = .shape
        } else {
            self = .arrow
        }
    }
}

/// 指针摆放的换算（与安卓端 LocalPointer.kt 的 shapePixelScale / shapeTopLeft 对应）
public enum PointerGeometry {
    /// 远端形状最小画多大：每个被控端逻辑像素（屏幕像素 ÷ DisplayInfo.scale）至少 0.4 视图点。
    /// 竖屏适应屏幕时 1920 宽的桌面每个逻辑像素只有约 0.2 点，32 像素的光标不到 7 点，很难找；横屏适应屏幕基本不受影响
    public static let minPointsPerLogicalPixel: CGFloat = 0.4
    /// 远端隐藏了光标（或形状全透明）时内置箭头的不透明度
    public static let hiddenArrowOpacity: Float = 0.45

    /// 远端形状每个图像像素画成多少视图点。形状图是被控端屏幕像素，和画面同一单位：按画面的缩放 `viewScale`
    /// （每个被控像素占多少视图点）画，大小就和远端画面里一样，放大画面时跟着变大；画面缩得很小时不小于 `minPointsPerLogicalPixel`
    public static func shapePixelScale(viewScale: CGFloat, displayScale: Float) -> CGFloat {
        let ds = displayScale > 0 ? CGFloat(displayScale) : 1
        return max(viewScale, minPointsPerLogicalPixel / ds)
    }

    /// 形状图在视图里的位置与大小：热点像素的中心对准指针所在被控像素的中心（`Viewport.toView`）
    public static func shapeFrame(_ v: Viewport, x: Int32, y: Int32, width: Int, height: Int, hotX: Int, hotY: Int, displayScale: Float) -> CGRect {
        let k = shapePixelScale(viewScale: v.scale, displayScale: displayScale)
        let t = v.toView(x, y)
        return CGRect(x: t.x - (CGFloat(hotX) + 0.5) * k, y: t.y - (CGFloat(hotY) + 0.5) * k,
                      width: CGFloat(width) * k, height: CGFloat(height) * k)
    }
}

/// 本机画光标（client_cursor）与远端光标形状（cursor_shape）的开关，每路画面打开后、切换操作方式时下发。与安卓端 applyClientCursor 一致
public enum RemoteCursorSync {
    /// 被控端支持本机画光标（老版本收到不认识的消息会关流，只对支持的发）
    public static func supportsClientCursor(_ capabilities: [String]) -> Bool {
        capabilities.contains("client_cursor")
    }

    /// 被控端还能报光标形状（要求同时有 "client_cursor"）
    public static func supportsShapes(_ capabilities: [String]) -> Bool {
        capabilities.contains("client_cursor") && capabilities.contains("cursor_shape")
    }

    /// 鼠标模式：被控端画面里不画光标、本机画，能报形状的要形状（打开时先报一次当前形状）；
    /// 触控模式：两个都关，光标画回画面里（点哪里点哪里，用不着本地指针）
    public static func apply(_ channel: DisplayChannel, capabilities: [String], mouseMode: Bool) {
        guard supportsClientCursor(capabilities) else { return }
        let shapes = supportsShapes(capabilities)
        if mouseMode {
            channel.setClientCursor(on: true)
            if shapes { channel.setCursorShapes(on: true) }
        } else {
            if shapes { channel.setCursorShapes(on: false) }
            channel.setClientCursor(on: false)
        }
    }
}
