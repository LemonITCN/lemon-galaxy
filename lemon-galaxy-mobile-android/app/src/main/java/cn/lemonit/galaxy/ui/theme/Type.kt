package cn.lemonit.galaxy.ui.theme

import android.content.Context
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.font.AndroidFont
import androidx.compose.ui.text.font.FontLoadingStrategy
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.sp

/**
 * 字体：Inter 可变字体（SIL OFL 1.1，https://github.com/rsms/inter ，放在 assets/fonts/），外形接近苹果的 SF Pro。
 * 中文没有字形，自动落到系统字体（与 iOS 上 SF + 苹方的搭配方式一致）。
 * 正文用 opsz 14（Inter Text），20 号以上的标题用 opsz 32（Inter Display，字距更紧，对应 SF Pro Display）。
 *
 * 每个字重单独构造字体对象，同时设好 wght / opsz 轴和字重标记：只设可变轴时字体对象的字重标记仍是 400，
 * 中文回退到系统字体时就按常规字重排，半粗 / 粗体的中文标题会变细。
 */
@OptIn(ExperimentalTextApi::class)
private class InterFont(override val weight: FontWeight, private val opsz: Float) :
    AndroidFont(FontLoadingStrategy.Blocking, Loader, FontVariation.Settings()) {
    override val style: FontStyle = FontStyle.Normal

    private object Loader : AndroidFont.TypefaceLoader {
        override fun loadBlocking(context: Context, font: AndroidFont): android.graphics.Typeface? {
            val f = font as InterFont
            return android.graphics.Typeface.Builder(context.assets, "fonts/InterVariable.ttf")
                .setFontVariationSettings("'wght' ${f.weight.weight}, 'opsz' ${f.opsz}")
                .setWeight(f.weight.weight)
                .setItalic(false)
                .build()
        }

        override suspend fun awaitLoad(context: Context, font: AndroidFont): android.graphics.Typeface? = loadBlocking(context, font)
    }

    override fun equals(other: Any?) = other is InterFont && other.weight == weight && other.opsz == opsz
    override fun hashCode() = weight.hashCode() * 31 + opsz.hashCode()
    override fun toString() = "Inter(${weight.weight}, opsz=$opsz)"
}

private val WEIGHTS = listOf(300, 400, 500, 600, 700, 800)

val InterText: FontFamily = FontFamily(WEIGHTS.map { InterFont(FontWeight(it), 14f) })
val InterDisplay: FontFamily = FontFamily(WEIGHTS.map { InterFont(FontWeight(it), 32f) })

private val CenteredLine = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None)

private fun style(family: FontFamily, size: Float, line: Float, weight: FontWeight, tracking: TextUnit) = TextStyle(
    fontFamily = family,
    fontSize = size.sp,
    lineHeight = line.sp,
    fontWeight = weight,
    letterSpacing = tracking,
    lineHeightStyle = CenteredLine,
)

/** iOS 的动态字体档位（默认「大」）：字号、行高、字重与苹果一致，字距按 Inter 调过。 */
object GalaxyType {
    val largeTitle = style(InterDisplay, 34f, 41f, FontWeight.Bold, 0.sp)
    val title1 = style(InterDisplay, 28f, 34f, FontWeight.Bold, 0.sp)
    val title2 = style(InterDisplay, 22f, 28f, FontWeight.Bold, 0.sp)
    val title3 = style(InterDisplay, 20f, 25f, FontWeight.SemiBold, 0.sp)
    val headline = style(InterText, 17f, 22f, FontWeight.SemiBold, (-0.25).sp)
    val body = style(InterText, 17f, 22f, FontWeight.Normal, (-0.25).sp)
    val bodyEmphasized = headline
    val callout = style(InterText, 16f, 21f, FontWeight.Normal, (-0.2).sp)
    val calloutEmphasized = callout.copy(fontWeight = FontWeight.SemiBold)
    val subheadline = style(InterText, 15f, 20f, FontWeight.Normal, (-0.15).sp)
    val subheadlineEmphasized = subheadline.copy(fontWeight = FontWeight.SemiBold)
    val footnote = style(InterText, 13f, 18f, FontWeight.Normal, (-0.05).sp)
    val footnoteEmphasized = footnote.copy(fontWeight = FontWeight.SemiBold)
    val caption1 = style(InterText, 12f, 16f, FontWeight.Normal, 0.sp)
    val caption1Emphasized = caption1.copy(fontWeight = FontWeight.Medium)
    val caption2 = style(InterText, 11f, 13f, FontWeight.Normal, 0.05.sp)
    val caption2Emphasized = caption2.copy(fontWeight = FontWeight.SemiBold)
}
