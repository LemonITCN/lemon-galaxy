package cn.lemonit.galaxy.ui.icons

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/** 图标的一笔：路径数据，[filled] 为真时同时填充。 */
class P(val d: String, val filled: Boolean = false)

/** 把 [Lucide] 的路径组装成 24×24 的矢量图标；线宽比 Lucide 默认的 2 细，接近 SF Symbols 常规字重。 */
object GlyphBuilder {
    const val STROKE = 1.7f

    fun build(name: String, vararg paths: P): ImageVector {
        val b = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
        paths.forEach { p ->
            b.addPath(
                pathData = addPathNodes(p.d),
                fill = if (p.filled) SolidColor(Color.Black) else null,
                stroke = SolidColor(Color.Black),
                strokeLineWidth = STROKE,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
        return b.build()
    }
}

/**
 * 系统控件用的几个字形（返回、展开、勾、叉、加号等），线比普通图标粗，对应 SF Symbols 的 semibold。
 */
object Glyphs {
    private fun heavy(name: String, width: Float, vararg d: String, filled: Boolean = false): ImageVector {
        val b = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
        d.forEach {
            b.addPath(
                pathData = addPathNodes(it),
                fill = if (filled) SolidColor(Color.Black) else null,
                stroke = if (filled) null else SolidColor(Color.Black),
                strokeLineWidth = width,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
        return b.build()
    }

    val ChevronLeft: ImageVector by lazy { heavy("chevron.left", 2.5f, "M15 4.5L7.5 12l7.5 7.5") }
    val ChevronRight: ImageVector by lazy { heavy("chevron.right", 2.5f, "M9 4.5l7.5 7.5L9 19.5") }
    val ChevronDown: ImageVector by lazy { heavy("chevron.down", 2.5f, "M4.5 9l7.5 7.5L19.5 9") }
    val ChevronUp: ImageVector by lazy { heavy("chevron.up", 2.5f, "M4.5 15l7.5-7.5 7.5 7.5") }
    val ChevronUpDown: ImageVector by lazy { heavy("chevron.up.chevron.down", 2.3f, "M7.5 9.5L12 5l4.5 4.5", "M7.5 14.5L12 19l4.5-4.5") }
    val Checkmark: ImageVector by lazy { heavy("checkmark", 2.6f, "M4.5 12.5l5 5L19.5 6.5") }
    val XMark: ImageVector by lazy { heavy("xmark", 2.4f, "M6 6l12 12", "M18 6L6 18") }
    val Plus: ImageVector by lazy { heavy("plus", 2.4f, "M12 4.5v15", "M4.5 12h15") }
    val Minus: ImageVector by lazy { heavy("minus", 2.4f, "M4.5 12h15") }
    val Ellipsis: ImageVector by lazy {
        heavy(
            "ellipsis", 0f,
            "M3.2 12a1.8 1.8 0 1 0 3.6 0a1.8 1.8 0 1 0 -3.6 0z",
            "M10.2 12a1.8 1.8 0 1 0 3.6 0a1.8 1.8 0 1 0 -3.6 0z",
            "M17.2 12a1.8 1.8 0 1 0 3.6 0a1.8 1.8 0 1 0 -3.6 0z",
            filled = true,
        )
    }
    val Dot: ImageVector by lazy { heavy("circle.fill", 0f, "M4 12a8 8 0 1 0 16 0a8 8 0 1 0 -16 0z", filled = true) }
    val Exclamation: ImageVector by lazy { heavy("exclamationmark", 2.6f, "M12 5v9", "M12 18.5v.01") }
    val Question: ImageVector by lazy { heavy("questionmark", 2.4f, "M8.5 8.5a3.5 3.5 0 1 1 5.2 3.06c-.97.55-1.7 1.3-1.7 2.44v.5", "M12 18.5v.01") }
    val ArrowUp: ImageVector by lazy { heavy("arrow.up", 2.6f, "M12 19V5.5", "M5.5 11.5L12 5l6.5 6.5") }
    val StopSquare: ImageVector by lazy { heavy("stop.fill", 0f, "M7.5 6h9a1.5 1.5 0 0 1 1.5 1.5v9a1.5 1.5 0 0 1 -1.5 1.5h-9a1.5 1.5 0 0 1 -1.5 -1.5v-9a1.5 1.5 0 0 1 1.5 -1.5z", filled = true) }
}
