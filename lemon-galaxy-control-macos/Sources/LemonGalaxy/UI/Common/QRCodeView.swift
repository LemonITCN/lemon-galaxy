import SwiftUI
import CoreImage.CIFilterBuiltins

/// 按内核给的点阵画二维码：白底黑块、四周留 4 格白边，每格取整数点（不插值，扫起来不糊）。
/// 深色主题下也保持白底。
struct QRCodeView: View {
    let size: Int
    let modules: Data
    var side: CGFloat = 200

    var body: some View {
        let n = size + 8
        let cell = max(1, floor(side / CGFloat(n)))
        let total = cell * CGFloat(n)
        Canvas { ctx, _ in
            ctx.fill(Path(CGRect(x: 0, y: 0, width: total, height: total)), with: .color(.white))
            var path = Path()
            let bytes = [UInt8](modules)
            guard bytes.count >= size * size else { return }
            for y in 0..<size {
                for x in 0..<size where bytes[y * size + x] != 0 {
                    path.addRect(CGRect(x: CGFloat(x + 4) * cell, y: CGFloat(y + 4) * cell, width: cell, height: cell))
                }
            }
            ctx.fill(path, with: .color(.black))
        }
        .frame(width: total, height: total)
    }
}

/// 模拟内核与自测用：用系统的二维码生成器得到点阵（与内核给的格式相同）
enum QRMatrix {
    static func make(_ text: String) -> (size: Int, modules: Data) {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let img = f.outputImage, let cg = CIContext().createCGImage(img, from: img.extent) else { return (0, Data()) }
        let w = cg.width, h = cg.height
        var px = [UInt8](repeating: 0, count: w * h)
        let cs = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: cs, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return (0, Data()) }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 生成器四周自带一圈白边：找到深色格的范围再裁掉
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[y * w + x] < 128 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) } }
        guard maxX >= minX else { return (0, Data()) }
        let n = maxX - minX + 1
        var out = Data(count: n * n)
        for y in 0..<n { for x in 0..<n { out[y * n + x] = px[(minY + y) * w + minX + x] < 128 ? 1 : 0 } }
        return (n, out)
    }
}
