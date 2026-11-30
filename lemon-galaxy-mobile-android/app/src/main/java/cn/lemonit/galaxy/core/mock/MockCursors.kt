package cn.lemonit.galaxy.core.mock

import cn.lemonit.galaxy.core.bridge.CursorShapeInfo
import kotlin.math.roundToInt

/**
 * 模拟被控端的光标形状：箭头、I 形（文字）、手形（链接、按钮），按模拟桌面（assets/mock/desktop_preview.jpg）上的区域给。
 * 形状按 32×32 的标准光标格子画，乘这块屏的缩放（和 Windows 按 DPI 放大光标一样）；不依赖安卓图形库，JVM 测试里也能用。
 */
internal object MockCursors {
    enum class Kind { ARROW, IBEAM, HAND }

    private class Spec(val points: List<Pair<Float, Float>>, val hotX: Float, val hotY: Float, val fill: Int, val outline: Int)

    private const val WHITE = 0xFFFFFFFF.toInt()
    private const val BLACK = 0xFF000000.toInt()

    /** 格子边长（缩放 1 时的像素） */
    private const val GRID = 32

    private val specs = mapOf(
        // 尖端在 (1, 1)，留出描边
        Kind.ARROW to Spec(
            listOf(1f to 1f, 1f to 22f, 6f to 17f, 9.5f to 25f, 13f to 23.5f, 9.7f to 16f, 16.5f to 16f),
            1f, 1f, WHITE, BLACK,
        ),
        // 黑色竖线带上下横档、白色描边，热点在中间
        Kind.IBEAM to Spec(
            listOf(
                11f to 4f, 21f to 4f, 21f to 6f, 17f to 6f, 17f to 26f, 21f to 26f,
                21f to 28f, 11f to 28f, 11f to 26f, 15f to 26f, 15f to 6f, 11f to 6f,
            ),
            16f, 16f, BLACK, WHITE,
        ),
        // 竖起食指的手，热点在指尖
        Kind.HAND to Spec(
            listOf(
                9f to 4f, 10f to 2.2f, 12f to 2.2f, 13f to 4f, 13f to 11f, 15f to 10.5f, 17f to 11.2f, 17.2f to 12f,
                19f to 11.6f, 21f to 12.6f, 21.2f to 13.4f, 23f to 13.2f, 24.5f to 15f, 24.5f to 22f, 22.5f to 26f,
                22f to 29f, 11f to 29f, 10.5f to 26f, 5f to 19.5f, 4.2f to 17.2f, 5.2f to 15.6f, 7f to 15.8f, 9f to 18f,
            ),
            11f, 2f, WHITE, BLACK,
        ),
    )

    private val cache = HashMap<Pair<Kind, Float>, CursorShapeInfo>()

    /**
     * 模拟桌面上 ([fx], [fy])（占屏幕宽高的比例）处的光标形状：终端窗口的文字区是 I 形，
     * 文件窗口的文件列表与 Dock 是手形，其余是箭头。
     */
    fun kindAt(fx: Float, fy: Float): Kind = when {
        fx in 0.073f..0.583f && fy in 0.152f..0.685f -> Kind.IBEAM
        fx in 0.71f..0.927f && fy in 0.24f..0.48f -> Kind.HAND
        fx in 0.344f..0.656f && fy in 0.889f..0.978f -> Kind.HAND
        else -> Kind.ARROW
    }

    /** [kind] 在缩放 [scale] 的屏上的光标图（被控端屏幕像素，RGBA 不预乘）。 */
    fun shape(kind: Kind, scale: Float): CursorShapeInfo = synchronized(cache) {
        cache.getOrPut(kind to scale) { render(specs.getValue(kind), if (scale > 0f) scale else 1f) }
    }

    private fun render(spec: Spec, scale: Float): CursorShapeInfo {
        val size = (GRID * scale).roundToInt().coerceIn(1, 256)
        val k = size.toFloat() / GRID
        val poly = spec.points.map { (x, y) -> x * k to y * k }
        val inside = BooleanArray(size * size) { i -> contains(poly, i % size + 0.5f, i / size + 0.5f) }
        val rgba = ByteArray(size * size * 4)
        for (y in 0 until size) {
            for (x in 0 until size) {
                val i = y * size + x
                val color = when {
                    inside[i] -> spec.fill
                    // 形状外紧挨着形状的一圈像素是描边
                    touches(inside, size, x, y) -> spec.outline
                    else -> 0
                }
                rgba[i * 4] = (color ushr 16).toByte()
                rgba[i * 4 + 1] = (color ushr 8).toByte()
                rgba[i * 4 + 2] = color.toByte()
                rgba[i * 4 + 3] = (color ushr 24).toByte()
            }
        }
        val hotX = (spec.hotX * k).toInt().coerceIn(0, size - 1)
        val hotY = (spec.hotY * k).toInt().coerceIn(0, size - 1)
        return CursorShapeInfo(fingerprint(size, hotX, hotY, rgba), size.toUInt(), size.toUInt(), hotX.toUInt(), hotY.toUInt(), rgba)
    }

    private fun touches(inside: BooleanArray, size: Int, x: Int, y: Int): Boolean {
        for (dy in -1..1) {
            for (dx in -1..1) {
                val nx = x + dx
                val ny = y + dy
                if (nx in 0 until size && ny in 0 until size && inside[ny * size + nx]) return true
            }
        }
        return false
    }

    /** 奇偶规则判断点是否在多边形内。 */
    private fun contains(poly: List<Pair<Float, Float>>, px: Float, py: Float): Boolean {
        var c = false
        var j = poly.size - 1
        for (i in poly.indices) {
            val (xi, yi) = poly[i]
            val (xj, yj) = poly[j]
            if ((yi > py) != (yj > py) && px < (xj - xi) * (py - yi) / (yj - yi) + xi) c = !c
            j = i
        }
        return c
    }

    /** 和被控端一样用图像内容的指纹（FNV-1a 64）当 id。 */
    private fun fingerprint(size: Int, hotX: Int, hotY: Int, rgba: ByteArray): ULong {
        var h = 0xcbf29ce484222325uL
        fun mix(b: Int) {
            h = (h xor (b and 0xFF).toULong()) * 0x100000001b3uL
        }
        listOf(size, size, hotX, hotY).forEach { v -> mix(v); mix(v ushr 8) }
        rgba.forEach { mix(it.toInt()) }
        return h
    }
}
