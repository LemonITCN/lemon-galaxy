package cn.lemonit.galaxy.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.runtime.Composable
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.GalaxyColors
import dev.chrisbanes.haze.HazeProgressive
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import dev.chrisbanes.haze.hazeSource

/**
 * 玻璃材质（iOS 26 Liquid Glass 的安卓近似）：
 * 背后的内容用 Haze 做真模糊（安卓 12+），再叠一层半透明底色与一圈上亮下暗的描边高光；
 * 安卓 8–11 或没有模糊来源时退化为更不透明的底色。
 *
 * 用法：可滚动的内容加 [glassSource]，浮在上面的栏 / 按钮用 [glass]。
 * [LocalGlassState] 由页面骨架（标签页、导航栏页面）提供。
 */
val LocalGlassState = compositionLocalOf<HazeState?> { null }

/** 把这块内容作为玻璃的模糊来源。 */
fun Modifier.glassSource(state: HazeState?): Modifier = if (state != null) hazeSource(state) else this

/** 玻璃的浓淡：常规（栏、按钮）、厚（菜单、面板）、深色（叠在远程画面等深色内容上）。 */
enum class GlassWeight { Regular, Thick, Dark }

private fun tintFor(c: GalaxyColors, weight: GlassWeight): Color = when (weight) {
    GlassWeight.Regular -> c.glassTint
    GlassWeight.Thick -> if (c.isDark) Color(0xD92C2C2E) else Color(0xE6F9F9F9)
    GlassWeight.Dark -> Color(0x99202022)
}

private fun rimFor(c: GalaxyColors, weight: GlassWeight): Brush {
    val dark = c.isDark || weight == GlassWeight.Dark
    return if (dark) {
        Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.28f), Color.White.copy(alpha = 0.06f), Color.White.copy(alpha = 0.12f)))
    } else {
        Brush.verticalGradient(listOf(Color.White.copy(alpha = 0.95f), Color.Black.copy(alpha = 0.04f), Color.Black.copy(alpha = 0.10f)))
    }
}

/**
 * 玻璃背景：阴影 → 裁剪 → 模糊 + 底色 → 描边高光。
 * [state] 为空（没有模糊来源，比如浮在视频上）时只画半透明底色。
 */
@Composable
fun Modifier.glass(
    shape: Shape,
    weight: GlassWeight = GlassWeight.Regular,
    state: HazeState? = LocalGlassState.current,
    elevation: Dp = 0.dp,
    rim: Boolean = true,
): Modifier {
    val c = Galaxy.colors
    val tint = tintFor(c, weight)
    // 模糊不可用时底色要更实一些，否则后面的文字会透出来
    val solid = tint.copy(alpha = maxOf(tint.alpha, if (weight == GlassWeight.Dark) 0.72f else 0.94f))
    var m = this
    if (elevation > 0.dp) m = m.shadow(elevation, shape, clip = false, ambientColor = c.glassShadow, spotColor = c.glassShadow)
    m = m.clip(shape)
    m = if (state != null) {
        m.hazeEffect(
            state,
            HazeStyle(
                backgroundColor = c.groupedBackground,
                tints = listOf(HazeTint(tint)),
                blurRadius = 22.dp,
                noiseFactor = 0f,
                fallbackTint = HazeTint(solid),
            ),
        )
    } else {
        m.background(solid)
    }
    if (rim) m = m.border(0.8.dp, rimFor(c, weight), shape)
    return m
}

/**
 * 导航栏下沿的「滚动边缘效果」（iOS 26）：内容滚到栏下面时自上而下渐进模糊并淡入底色，
 * 不画硬分隔线。[background] 是页面底色。
 */
@Composable
fun Modifier.scrollEdge(state: HazeState?, background: Color, top: Boolean = true): Modifier {
    val fade = if (top) {
        Brush.verticalGradient(listOf(background.copy(alpha = 0.92f), background.copy(alpha = 0.72f), background.copy(alpha = 0f)))
    } else {
        Brush.verticalGradient(listOf(background.copy(alpha = 0f), background.copy(alpha = 0.72f), background.copy(alpha = 0.92f)))
    }
    return if (state != null) {
        this.hazeEffect(state, HazeStyle(backgroundColor = background, tints = emptyList(), blurRadius = 12.dp, noiseFactor = 0f, fallbackTint = HazeTint(Color.Transparent))) {
            progressive = if (top) HazeProgressive.verticalGradient(startIntensity = 1f, endIntensity = 0f) else HazeProgressive.verticalGradient(startIntensity = 0f, endIntensity = 1f)
        }.background(fade)
    } else {
        this.background(fade)
    }
}
