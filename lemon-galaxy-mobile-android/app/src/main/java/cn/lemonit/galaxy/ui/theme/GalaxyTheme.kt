package cn.lemonit.galaxy.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.foundation.LocalIndication
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R

enum class ThemeMode(val key: String, val label: Int) {
    SYSTEM("system", R.string.theme_system),
    LIGHT("light", R.string.theme_light),
    DARK("dark", R.string.theme_dark),
    ;

    companion object {
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: SYSTEM
    }
}

/**
 * 界面强调色（iOS 的 tint）。每套给出浅色、深色两个值，取苹果系统色系；
 * [darkText] 为真时深色模式下强调色上的文字用深色（浅色强调色上白字看不清）。
 */
enum class Palette(val key: String, val label: Int, val darkAccent: Color, val lightAccent: Color, val darkText: Boolean = false) {
    GALAXY("galaxy", R.string.palette_galaxy, Color(0xFF0091FF), Color(0xFF0088FF)),
    LEMON("lemon", R.string.palette_lemon, Color(0xFFC6E35A), Color(0xFF5E7A00), darkText = true),
    OCEAN("ocean", R.string.palette_ocean, Color(0xFF40C8E0), Color(0xFF0B8FA8)),
    GRAPHITE("graphite", R.string.palette_graphite, Color(0xFFAEAEB2), Color(0xFF5A5A60), darkText = true),
    ROSE("rose", R.string.palette_rose, Color(0xFFFF375F), Color(0xFFFF2D55)),
    ;

    companion object {
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: GALAXY
    }
}

/**
 * 苹果 iOS 的系统语义色（UIColor.systemBackground / label / separator / systemFill …），
 * 加上本应用自己的语义色（在线状态、风险级别）。所有界面只取这里的颜色。
 */
@Immutable
data class GalaxyColors(
    val isDark: Boolean,
    // 强调色
    val accent: Color,
    val onAccent: Color,
    // 永远深色的界面（远程桌面浮层等）上用的强调色与其上的文字色
    val accentOnDark: Color,
    val onAccentOnDark: Color,
    // 底色：普通页面 / 分组列表页 / 分组里的单元格 / 浮层
    val background: Color,
    val secondaryBackground: Color,
    val groupedBackground: Color,
    val cell: Color,
    val cellPressed: Color,
    val elevated: Color,
    // 文字
    val label: Color,
    val secondaryLabel: Color,
    val tertiaryLabel: Color,
    val quaternaryLabel: Color,
    // 分隔线与填充
    val separator: Color,
    val opaqueSeparator: Color,
    val fill: Color,
    val secondaryFill: Color,
    val tertiaryFill: Color,
    val quaternaryFill: Color,
    // 系统色
    val gray: Color,
    val gray2: Color,
    val gray3: Color,
    val gray4: Color,
    val gray5: Color,
    val gray6: Color,
    val red: Color,
    val orange: Color,
    val yellow: Color,
    val green: Color,
    val mint: Color,
    val teal: Color,
    val cyan: Color,
    val blue: Color,
    val indigo: Color,
    val purple: Color,
    val pink: Color,
    val brown: Color,
    // 玻璃材质：底色叠加、描边高光
    val glassTint: Color,
    val glassRim: Color,
    val glassShadow: Color,
    val scrim: Color,
    // 应用语义色
    val online: Color,
    val lan: Color,
    val offline: Color,
    val riskRead: Color,
    val riskNormal: Color,
    val riskDangerous: Color,
    val riskUnknown: Color,
    val riskForbidden: Color,
    val success: Color,
    val warning: Color,
    val danger: Color,
    val codeBackground: Color,
)

private fun lightColors(accent: Color, onAccent: Color, accentOnDark: Color, onAccentOnDark: Color): GalaxyColors {
    val red = Color(0xFFFF383C)
    val orange = Color(0xFFFF8D28)
    val green = Color(0xFF34C759)
    val blue = Color(0xFF0088FF)
    return GalaxyColors(
        isDark = false,
        accent = accent, onAccent = onAccent, accentOnDark = accentOnDark, onAccentOnDark = onAccentOnDark,
        background = Color.White,
        secondaryBackground = Color(0xFFF2F2F7),
        groupedBackground = Color(0xFFF2F2F7),
        cell = Color.White,
        cellPressed = Color(0xFFD1D1D6),
        elevated = Color.White,
        label = Color.Black,
        secondaryLabel = Color(0x993C3C43),
        tertiaryLabel = Color(0x4D3C3C43),
        quaternaryLabel = Color(0x2E3C3C43),
        separator = Color(0x4A3C3C43),
        opaqueSeparator = Color(0xFFC6C6C8),
        fill = Color(0x33787880),
        secondaryFill = Color(0x29787880),
        tertiaryFill = Color(0x1F767680),
        quaternaryFill = Color(0x14747480),
        gray = Color(0xFF8E8E93), gray2 = Color(0xFFAEAEB2), gray3 = Color(0xFFC7C7CC),
        gray4 = Color(0xFFD1D1D6), gray5 = Color(0xFFE5E5EA), gray6 = Color(0xFFF2F2F7),
        red = red, orange = orange, yellow = Color(0xFFFFCC00), green = green,
        mint = Color(0xFF00C8B3), teal = Color(0xFF00C3D0), cyan = Color(0xFF00C0E8), blue = blue,
        indigo = Color(0xFF6155F5), purple = Color(0xFFCB30E0), pink = Color(0xFFFF2D55), brown = Color(0xFFAC7F5E),
        glassTint = Color(0xB8FFFFFF),
        glassRim = Color(0x99FFFFFF),
        glassShadow = Color(0x24000000),
        scrim = Color(0x33000000),
        online = green, lan = blue, offline = Color(0xFFAEAEB2),
        riskRead = green, riskNormal = blue, riskDangerous = orange, riskUnknown = Color(0xFFD9A400), riskForbidden = red,
        success = green, warning = Color(0xFFE08600), danger = red,
        codeBackground = Color(0xFFF2F2F7),
    )
}

private fun darkColors(accent: Color, onAccent: Color, accentOnDark: Color, onAccentOnDark: Color): GalaxyColors {
    val red = Color(0xFFFF4245)
    val orange = Color(0xFFFF9230)
    val green = Color(0xFF30D158)
    val blue = Color(0xFF0091FF)
    return GalaxyColors(
        isDark = true,
        accent = accent, onAccent = onAccent, accentOnDark = accentOnDark, onAccentOnDark = onAccentOnDark,
        background = Color.Black,
        secondaryBackground = Color(0xFF1C1C1E),
        groupedBackground = Color.Black,
        cell = Color(0xFF1C1C1E),
        cellPressed = Color(0xFF3A3A3C),
        elevated = Color(0xFF2C2C2E),
        label = Color.White,
        secondaryLabel = Color(0x99EBEBF5),
        tertiaryLabel = Color(0x4DEBEBF5),
        quaternaryLabel = Color(0x29EBEBF5),
        separator = Color(0x99545458),
        opaqueSeparator = Color(0xFF38383A),
        fill = Color(0x5C787880),
        secondaryFill = Color(0x52787880),
        tertiaryFill = Color(0x3D767680),
        quaternaryFill = Color(0x2E767680),
        gray = Color(0xFF8E8E93), gray2 = Color(0xFF636366), gray3 = Color(0xFF48484A),
        gray4 = Color(0xFF3A3A3C), gray5 = Color(0xFF2C2C2E), gray6 = Color(0xFF1C1C1E),
        red = red, orange = orange, yellow = Color(0xFFFFD600), green = green,
        mint = Color(0xFF00DAC3), teal = Color(0xFF00D2E0), cyan = Color(0xFF3CD3FE), blue = blue,
        indigo = Color(0xFF6D7CFF), purple = Color(0xFFDB34F2), pink = Color(0xFFFF375F), brown = Color(0xFFB78A66),
        glassTint = Color(0xA6262628),
        glassRim = Color(0x33FFFFFF),
        glassShadow = Color(0x66000000),
        scrim = Color(0x66000000),
        online = green, lan = blue, offline = Color(0xFF636366),
        riskRead = green, riskNormal = blue, riskDangerous = orange, riskUnknown = Color(0xFFFFD600), riskForbidden = red,
        success = green, warning = Color(0xFFFFB340), danger = red,
        codeBackground = Color(0xFF1C1C1E),
    )
}

fun galaxyColors(palette: Palette, dark: Boolean, dynamicAccent: Color? = null): GalaxyColors {
    val accent = dynamicAccent ?: if (dark) palette.darkAccent else palette.lightAccent
    val onAccent = if (dynamicAccent == null && dark && palette.darkText) Color(0xFF111114) else Color.White
    val accentOnDark = dynamicAccent ?: palette.darkAccent
    val onAccentOnDark = if (dynamicAccent == null && palette.darkText) Color(0xFF111114) else Color.White
    return if (dark) darkColors(accent, onAccent, accentOnDark, onAccentOnDark) else lightColors(accent, onAccent, accentOnDark, onAccentOnDark)
}

val LocalGalaxyColors = staticCompositionLocalOf { galaxyColors(Palette.GALAXY, dark = false) }

object Galaxy {
    val colors: GalaxyColors @Composable get() = LocalGalaxyColors.current
    val type: GalaxyType get() = GalaxyType
}

/** 给残留的 Material 组件（文本框光标、选择手柄等）用的色板，取值与 [GalaxyColors] 一致。 */
private fun materialScheme(c: GalaxyColors): ColorScheme {
    val base = if (c.isDark) darkColorScheme() else lightColorScheme()
    return base.copy(
        primary = c.accent,
        onPrimary = c.onAccent,
        primaryContainer = c.accent.copy(alpha = 0.16f).compositeOver(c.cell),
        onPrimaryContainer = c.accent,
        secondary = c.accent,
        onSecondary = c.onAccent,
        secondaryContainer = c.tertiaryFill.compositeOver(c.cell),
        onSecondaryContainer = c.label,
        tertiary = c.orange,
        onTertiary = Color.White,
        background = c.groupedBackground,
        onBackground = c.label,
        surface = c.groupedBackground,
        onSurface = c.label,
        surfaceVariant = c.cell,
        onSurfaceVariant = c.secondaryLabel.compositeOver(c.cell),
        surfaceTint = Color.Transparent,
        inverseSurface = if (c.isDark) Color(0xFFE5E5EA) else Color(0xFF2C2C2E),
        inverseOnSurface = if (c.isDark) Color.Black else Color.White,
        outline = c.opaqueSeparator,
        outlineVariant = c.opaqueSeparator,
        error = c.red,
        onError = Color.White,
        errorContainer = c.red.copy(alpha = 0.14f).compositeOver(c.cell),
        onErrorContainer = c.red,
        scrim = Color.Black,
        surfaceBright = c.cell,
        surfaceDim = c.groupedBackground,
        surfaceContainerLowest = c.cell,
        surfaceContainerLow = c.cell,
        surfaceContainer = c.cell,
        surfaceContainerHigh = c.elevated,
        surfaceContainerHighest = c.elevated,
    )
}

private fun Color.compositeOver(bg: Color): Color {
    val a = alpha
    return Color(
        red = red * a + bg.red * (1 - a),
        green = green * a + bg.green * (1 - a),
        blue = blue * a + bg.blue * (1 - a),
        alpha = 1f,
    )
}

private fun materialTypography(): Typography {
    val t = GalaxyType
    return Typography(
        displayLarge = t.largeTitle, displayMedium = t.largeTitle, displaySmall = t.title1,
        headlineLarge = t.title1, headlineMedium = t.title2, headlineSmall = t.title3,
        titleLarge = t.title3, titleMedium = t.headline, titleSmall = t.subheadlineEmphasized,
        bodyLarge = t.body, bodyMedium = t.subheadline, bodySmall = t.footnote,
        labelLarge = t.subheadlineEmphasized, labelMedium = t.footnoteEmphasized, labelSmall = t.caption2Emphasized,
    )
}

val MonoStyle = TextStyle(fontFamily = FontFamily.Monospace, fontSize = GalaxyType.footnote.fontSize, lineHeight = GalaxyType.footnote.lineHeight)

private val GalaxyShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(10.dp),
    medium = RoundedCornerShape(14.dp),
    large = RoundedCornerShape(22.dp),
    extraLarge = RoundedCornerShape(34.dp),
)

@Composable
fun isDarkTheme(mode: ThemeMode): Boolean = when (mode) {
    ThemeMode.SYSTEM -> isSystemInDarkTheme()
    ThemeMode.LIGHT -> false
    ThemeMode.DARK -> true
}

@Composable
fun GalaxyTheme(
    mode: ThemeMode = ThemeMode.SYSTEM,
    palette: Palette = Palette.GALAXY,
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit,
) {
    val dark = isDarkTheme(mode)
    // 「动态取色」：强调色取系统壁纸配色（安卓 12+），其余仍是 iOS 系统色
    val dynamicAccent = if (dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        val ctx = LocalContext.current
        (if (dark) dynamicDarkColorScheme(ctx) else dynamicLightColorScheme(ctx)).primary
    } else {
        null
    }
    val colors = galaxyColors(palette, dark, dynamicAccent)
    CompositionLocalProvider(LocalGalaxyColors provides colors) {
        MaterialTheme(colorScheme = materialScheme(colors), typography = materialTypography(), shapes = GalaxyShapes) {
            // iOS 没有水波纹：按下只变暗（各控件自己画按下态）
            CompositionLocalProvider(
                LocalIndication provides PressHighlight,
                LocalContentColor provides colors.label,
                content = content,
            )
        }
    }
}
