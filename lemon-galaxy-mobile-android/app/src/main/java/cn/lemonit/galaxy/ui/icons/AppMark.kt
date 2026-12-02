package cn.lemonit.galaxy.ui.icons

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/**
 * 应用标志：深色圆角方块 + 黄绿渐变的星轨弧线 + 中心圆点，与各端应用图标同一个（画法见 scripts/icons/make_icons.py，
 * 这里按 100×100 换算）。自带颜色，用 Image 显示，不要再着色。
 */
val AppMark: ImageVector by lazy {
    ImageVector.Builder("AppMark", 24.dp, 24.dp, 100f, 100f)
        .addPath(
            pathData = addPathNodes(
                "M36.688 0 L63.312 0 C73.876 0 79.158 0 83.922 1.572 L84.844 1.798 C91.052 4.057 95.943 8.948 98.202 15.156 " +
                    "L98.428 16.078 C100 20.842 100 26.124 100 36.688 L100 63.312 C100 73.876 100 79.158 98.428 83.922 " +
                    "L98.202 84.844 C95.943 91.052 91.052 95.943 84.844 98.202 L83.922 98.428 C79.158 100 73.876 100 63.312 100 " +
                    "L36.688 100 C26.124 100 20.842 100 16.078 98.428 L15.156 98.202 C8.948 95.943 4.057 91.052 1.798 84.844 " +
                    "L1.572 83.922 C0 79.158 0 73.876 0 63.312 L0 36.688 C0 26.124 0 20.842 1.572 16.078 L1.798 15.156 " +
                    "C4.057 8.948 8.948 4.057 15.156 1.798 L16.078 1.572 C20.842 0 26.124 0 36.688 0 Z",
            ),
            fill = Brush.linearGradient(listOf(Color(0xFF1B1F2A), Color(0xFF0E1016)), start = Offset(0f, 0f), end = Offset(0f, 100f)),
        )
        .addPath(
            pathData = addPathNodes(
                "M21.809 39.739 A30 30 0 0 1 78.191 39.739 M78.191 60.261 A30 30 0 0 1 21.809 60.261 " +
                    "M56.156 33.086 A18 18 0 0 1 56.156 66.914",
            ),
            fill = null,
            stroke = Brush.linearGradient(listOf(Color(0xFFF5D90A), Color(0xFF7BD35A)), start = Offset(20f, 20f), end = Offset(80f, 80f)),
            strokeLineWidth = 5.5f,
            strokeLineCap = StrokeCap.Round,
        )
        .addPath(
            pathData = addPathNodes("M43.5 50 a6.5 6.5 0 1 1 13 0 a6.5 6.5 0 1 1 -13 0 Z"),
            fill = SolidColor(Color(0xFFF5D90A)),
        )
        .build()
}
