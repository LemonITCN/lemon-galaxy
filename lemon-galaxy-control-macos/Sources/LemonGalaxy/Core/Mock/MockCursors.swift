import Foundation
import CoreGraphics

/// 模拟被控端的光标形状：箭头、I 形（文字）、手形（链接、按钮），按模拟桌面上的区域给（见 `MockDesktopRenderer.cursorKind(at:)`）。
/// 形状按 32×32 的标准光标格子画，乘这块屏的缩放（和 Windows 按 DPI 放大光标、macOS 在 Retina 屏上用 2 倍图一样）。
/// 外形与安卓端 MockCursors.kt、iOS 端 MockCursors.swift 是同一组顶点。
enum MockCursors {
    enum Kind: CaseIterable { case arrow, ibeam, hand }

    private struct Spec {
        let points: [(CGFloat, CGFloat)]
        let hotX: CGFloat
        let hotY: CGFloat
        /// 填充与描边（RGBA）
        let fill: [UInt8]
        let outline: [UInt8]
    }

    private static let white: [UInt8] = [255, 255, 255, 255]
    private static let black: [UInt8] = [0, 0, 0, 255]

    /// 格子边长（缩放 1 时的像素）
    private static let grid = 32

    private static let specs: [Kind: Spec] = [
        // 尖端在 (1, 1)，留出描边
        .arrow: Spec(points: [(1, 1), (1, 22), (6, 17), (9.5, 25), (13, 23.5), (9.7, 16), (16.5, 16)],
                     hotX: 1, hotY: 1, fill: white, outline: black),
        // 黑色竖线带上下横档、白色描边，热点在中间
        .ibeam: Spec(points: [(11, 4), (21, 4), (21, 6), (17, 6), (17, 26), (21, 26), (21, 28), (11, 28), (11, 26), (15, 26), (15, 6), (11, 6)],
                     hotX: 16, hotY: 16, fill: black, outline: white),
        // 竖起食指的手，热点在指尖
        .hand: Spec(points: [(9, 4), (10, 2.2), (12, 2.2), (13, 4), (13, 11), (15, 10.5), (17, 11.2), (17.2, 12),
                             (19, 11.6), (21, 12.6), (21.2, 13.4), (23, 13.2), (24.5, 15), (24.5, 22), (22.5, 26),
                             (22, 29), (11, 29), (10.5, 26), (5, 19.5), (4.2, 17.2), (5.2, 15.6), (7, 15.8), (9, 18)],
                    hotX: 11, hotY: 2, fill: white, outline: black),
    ]

    private struct Key: Hashable {
        let kind: Kind
        let scale: Float
    }

    private static let lock = NSLock()
    private static var cache: [Key: CursorShapeInfo] = [:]

    /// `kind` 在缩放 `scale` 的屏上的光标图（被控端屏幕像素，RGBA 不预乘）
    static func shape(_ kind: Kind, scale: Float) -> CursorShapeInfo {
        let s = scale > 0 ? scale : 1
        let key = Key(kind: kind, scale: s)
        if let hit = lock.locked({ cache[key] }) { return hit }
        let made = render(specs[kind]!, scale: CGFloat(s))
        return lock.locked {
            if let hit = cache[key] { return hit }
            cache[key] = made
            return made
        }
    }

    private static func render(_ spec: Spec, scale: CGFloat) -> CursorShapeInfo {
        let size = min(max(Int((CGFloat(grid) * scale).rounded()), 1), CursorShapeReporter.maxSide)
        let k = CGFloat(size) / CGFloat(grid)
        let poly = spec.points.map { ($0.0 * k, $0.1 * k) }
        var inside = [Bool](repeating: false, count: size * size)
        for i in 0..<(size * size) {
            inside[i] = contains(poly, CGFloat(i % size) + 0.5, CGFloat(i / size) + 0.5)
        }
        var rgba = [UInt8](repeating: 0, count: size * size * 4)
        for y in 0..<size {
            for x in 0..<size {
                let i = y * size + x
                // 形状外紧挨着形状的一圈像素是描边
                let color: [UInt8]? = inside[i] ? spec.fill : (touches(inside, size, x, y) ? spec.outline : nil)
                if let color { rgba.replaceSubrange(i * 4..<(i * 4 + 4), with: color) }
            }
        }
        let hotX = min(max(Int(spec.hotX * k), 0), size - 1)
        let hotY = min(max(Int(spec.hotY * k), 0), size - 1)
        return CursorShapeInfo(id: fingerprint(size, hotX, hotY, rgba), width: UInt32(size), height: UInt32(size),
                               hotX: UInt32(hotX), hotY: UInt32(hotY), rgba: Data(rgba))
    }

    private static func touches(_ inside: [Bool], _ size: Int, _ x: Int, _ y: Int) -> Bool {
        for dy in -1...1 {
            for dx in -1...1 {
                let nx = x + dx, ny = y + dy
                if nx >= 0, nx < size, ny >= 0, ny < size, inside[ny * size + nx] { return true }
            }
        }
        return false
    }

    /// 奇偶规则判断点是否在多边形内
    private static func contains(_ poly: [(CGFloat, CGFloat)], _ px: CGFloat, _ py: CGFloat) -> Bool {
        var c = false
        var j = poly.count - 1
        for i in poly.indices {
            let (xi, yi) = poly[i], (xj, yj) = poly[j]
            if (yi > py) != (yj > py), px < (xj - xi) * (py - yi) / (yj - yi) + xi { c.toggle() }
            j = i
        }
        return c
    }

    /// 和被控端一样用图像内容的指纹（FNV-1a 64）当 id
    private static func fingerprint(_ size: Int, _ hotX: Int, _ hotY: Int, _ rgba: [UInt8]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        func mix(_ b: Int) { h = (h ^ UInt64(b & 0xFF)) &* 0x0000_0100_0000_01b3 }
        for v in [size, size, hotX, hotY] {
            mix(v)
            mix(v >> 8)
        }
        for b in rgba { mix(Int(b)) }
        return h
    }
}
