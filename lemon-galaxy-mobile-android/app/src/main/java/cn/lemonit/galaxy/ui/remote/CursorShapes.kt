package cn.lemonit.galaxy.ui.remote

import android.graphics.Bitmap
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import cn.lemonit.galaxy.core.bridge.CursorShapeInfo

/**
 * 远端光标形状（docs/protocol.md 8.3.1），已从 RGBA 换成安卓的 ARGB 颜色值。
 * 尺寸、热点都是被控端这块屏的像素（与输入坐标、[Viewport] 的被控像素同一单位）。
 * 位图在第一次画时（主线程）才生成，之后复用；换算在收到形状的线程上做完。
 */
class PointerShape internal constructor(
    val id: ULong,
    val width: Int,
    val height: Int,
    val hotX: Int,
    val hotY: Int,
    argb: IntArray,
    /** 整张图几乎全透明：有的程序用透明光标代替隐藏，按隐藏处理（见 [LocalPointerView]） */
    val blank: Boolean,
) {
    private var pixels: IntArray? = argb
    private var bitmap: ImageBitmap? = null

    /** 只在主线程调用。 */
    fun image(): ImageBitmap = bitmap ?: Bitmap.createBitmap(pixels!!, width, height, Bitmap.Config.ARGB_8888).asImageBitmap().also {
        bitmap = it
        pixels = null
    }
}

object CursorShapes {
    /** 协议规定的最大边长 */
    const val MAX_SIDE = 256

    /** 不透明度低于这个值的像素当作看不见（判断整张图是不是透明光标） */
    private const val VISIBLE_ALPHA = 16

    /** 尺寸、数据长度、热点都合法（不合法的形状丢掉，接着用之前的）。 */
    fun valid(s: CursorShapeInfo): Boolean {
        val w = s.width.toLong()
        val h = s.height.toLong()
        return w in 1..MAX_SIDE && h in 1..MAX_SIDE && s.rgba.size.toLong() == w * h * 4 && s.hotX.toLong() < w && s.hotY.toLong() < h
    }

    /**
     * RGBA（每像素 4 字节、行优先、不预乘）→ 安卓颜色值 0xAARRGGBB（同样不预乘，[Bitmap.createBitmap] 自己预乘）。
     */
    fun rgbaToArgb(rgba: ByteArray, width: Int, height: Int): IntArray {
        val out = IntArray(width * height)
        var i = 0
        for (p in out.indices) {
            val r = rgba[i].toInt() and 0xFF
            val g = rgba[i + 1].toInt() and 0xFF
            val b = rgba[i + 2].toInt() and 0xFF
            val a = rgba[i + 3].toInt() and 0xFF
            out[p] = (a shl 24) or (r shl 16) or (g shl 8) or b
            i += 4
        }
        return out
    }

    /** 换算成 [PointerShape]；不合法返回 null。 */
    fun convert(s: CursorShapeInfo): PointerShape? {
        if (!valid(s)) return null
        val w = s.width.toInt()
        val h = s.height.toInt()
        val argb = rgbaToArgb(s.rgba, w, h)
        val blank = argb.none { (it ushr 24) >= VISIBLE_ALPHA }
        return PointerShape(s.id, w, h, s.hotX.toInt(), s.hotY.toInt(), argb, blank)
    }
}

/**
 * 形状按 id 缓存（id 是图像内容的指纹，跨画面流、跨会话都可以复用），最多 [capacity] 个，超了丢最久没用的。
 * 内核回调线程与主线程都可能调用。
 */
class CursorShapeCache(private val capacity: Int = DEFAULT_CAPACITY) {
    private val map = object : LinkedHashMap<ULong, PointerShape>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<ULong, PointerShape>?): Boolean = size > capacity
    }

    val size: Int get() = synchronized(map) { map.size }

    /** 认识的 id 直接给缓存里的（位图也是同一份），不认识的换算后放进缓存；不合法返回 null。 */
    fun get(s: CursorShapeInfo): PointerShape? {
        synchronized(map) { map[s.id] }?.let { return it }
        val shape = CursorShapes.convert(s) ?: return null
        return synchronized(map) { map.getOrPut(s.id) { shape } }
    }

    companion object {
        const val DEFAULT_CAPACITY = 48
    }
}
