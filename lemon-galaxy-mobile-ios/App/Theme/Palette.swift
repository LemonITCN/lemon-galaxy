import SwiftUI
import UIKit

/// 界面配色：底色、文字、分隔线一律用系统语义色（自动跟随深浅色与浮层层级，和 iOS 自带应用一致），
/// 只有强调色按用户选的配色来。安卓端 GalaxyColors 用同一套取值。
struct Palette: Equatable {
    var id: String
    var isDark: Bool
    var accent: Color
    /// 强调色实心块上的文字
    var accentText: Color
    /// 分组页背景（systemGroupedBackground）
    var background: Color
    /// 分组里的卡片 / 行（secondarySystemGroupedBackground）
    var card: Color
    /// 灰色填充：输入框、小标签、代码块（tertiarySystemFill）
    var elevated: Color
    var border: Color
    var text: Color
    var secondaryText: Color
    var tertiaryText: Color
    var success: Color
    var warning: Color
    var danger: Color
    var info: Color
    var lan: Color
    var offline: Color
}

struct PaletteFamily: Identifiable {
    let id: String
    let nameKey: String
    let accentLight: String
    let accentDark: String
    /// 深色模式下强调色太亮，上面的文字要用深色
    let darkText: Bool
}

enum Palettes {
    /// 与安卓 ui/theme/GalaxyTheme.kt 的 Palette 同值、同顺序
    static let families: [PaletteFamily] = [
        PaletteFamily(id: "galaxy", nameKey: "palette.galaxy", accentLight: "#0088FF", accentDark: "#0091FF", darkText: false),
        PaletteFamily(id: "lemon", nameKey: "palette.lemon", accentLight: "#5E7A00", accentDark: "#C6E35A", darkText: true),
        PaletteFamily(id: "ocean", nameKey: "palette.ocean", accentLight: "#0B8FA8", accentDark: "#40C8E0", darkText: false),
        PaletteFamily(id: "graphite", nameKey: "palette.graphite", accentLight: "#5A5A60", accentDark: "#AEAEB2", darkText: true),
        PaletteFamily(id: "rose", nameKey: "palette.rose", accentLight: "#FF2D55", accentDark: "#FF375F", darkText: false),
    ]

    /// 旧版本存的配色名迁到现在的五套
    static func migrate(_ id: String) -> String {
        switch id {
        case "teal": return "ocean"
        case "violet": return "galaxy"
        default: return families.contains { $0.id == id } ? id : "galaxy"
        }
    }

    static func family(_ id: String) -> PaletteFamily { families.first { $0.id == migrate(id) } ?? families[0] }

    static func make(_ id: String, dark: Bool) -> Palette {
        let f = family(id)
        let accent = Color(hex: dark ? f.accentDark : f.accentLight)
        let accentText: Color = (dark && f.darkText) ? Color(hex: "#111114") : .white
        return Palette(
            id: f.id, isDark: dark, accent: accent, accentText: accentText,
            background: Color(uiColor: .systemGroupedBackground),
            card: Color(uiColor: .secondarySystemGroupedBackground),
            elevated: Color(uiColor: .tertiarySystemFill),
            border: Color(uiColor: .separator),
            text: Color(uiColor: .label),
            secondaryText: Color(uiColor: .secondaryLabel),
            tertiaryText: Color(uiColor: .tertiaryLabel),
            success: Color(uiColor: .systemGreen),
            warning: Color(uiColor: .systemOrange),
            danger: Color(uiColor: .systemRed),
            info: Color(uiColor: .systemBlue),
            lan: Color(uiColor: .systemBlue),
            offline: Color(uiColor: .systemGray)
        )
    }

    /// 远程桌面等永远深色的界面：强调色取深色值
    static func accentOnDark(_ id: String) -> (accent: Color, text: Color) {
        let f = family(id)
        return (Color(hex: f.accentDark), f.darkText ? Color(hex: "#111114") : .white)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = Palettes.make("galaxy", dark: false)
}

extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r, g, b, a: Double
        if s.count == 8 {
            r = Double((v >> 24) & 0xff) / 255; g = Double((v >> 16) & 0xff) / 255; b = Double((v >> 8) & 0xff) / 255; a = Double(v & 0xff) / 255
        } else {
            r = Double((v >> 16) & 0xff) / 255; g = Double((v >> 8) & 0xff) / 255; b = Double(v & 0xff) / 255; a = 1
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}
