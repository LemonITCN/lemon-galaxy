import SwiftUI

/// 应用标志：深色圆角方块 + 黄绿渐变的星轨弧线 + 中心圆点，与各端应用图标同一个（画法见 scripts/icons/make_icons.py，
/// 和 Mac 主控端的 AppMark 一样）
struct AppMark: View {
    var size: CGFloat = 40
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "#1B1F2A"), Color(hex: "#0E1016")], startPoint: .top, endPoint: .bottom))
            // 拐角用圆角：addArc 前的 move 落点与弧起点有微小浮点差，会补一段极短连线，尖角拐角会在线头冒出尖刺
            GalaxyArcs()
                .stroke(LinearGradient(colors: [Color(hex: "#F5D90A"), Color(hex: "#7BD35A")], startPoint: .topLeading, endPoint: .bottomTrailing),
                        style: StrokeStyle(lineWidth: size * 0.055, lineCap: .round, lineJoin: .round))
                .padding(size * 0.2)
            Circle().fill(Color(hex: "#F5D90A")).frame(width: size * 0.13, height: size * 0.13)
        }
        .frame(width: size, height: size)
    }
}

private struct GalaxyArcs: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY)
        p.addArc(center: c, radius: r.width * 0.5, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
        p.move(to: CGPoint(x: c.x + r.width * 0.5 * cos(.pi * 20 / 180), y: c.y + r.width * 0.5 * sin(.pi * 20 / 180)))
        p.addArc(center: c, radius: r.width * 0.5, startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
        p.move(to: CGPoint(x: c.x + r.width * 0.3 * cos(.pi * 290 / 180), y: c.y + r.width * 0.3 * sin(.pi * 290 / 180)))
        p.addArc(center: c, radius: r.width * 0.3, startAngle: .degrees(290), endAngle: .degrees(70), clockwise: false)
        return p
    }
}
