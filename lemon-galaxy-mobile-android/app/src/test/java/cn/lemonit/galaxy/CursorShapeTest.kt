package cn.lemonit.galaxy

import android.graphics.Color as AColor
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.test.ext.junit.runners.AndroidJUnit4
import cn.lemonit.galaxy.core.bridge.CursorShapeInfo
import cn.lemonit.galaxy.ui.remote.CursorShapeCache
import cn.lemonit.galaxy.ui.remote.CursorShapes
import cn.lemonit.galaxy.ui.remote.HIDDEN_POINTER_ALPHA
import cn.lemonit.galaxy.ui.remote.LocalPointer
import cn.lemonit.galaxy.ui.remote.PointerLook
import cn.lemonit.galaxy.ui.remote.PointerShape
import cn.lemonit.galaxy.ui.remote.Viewport
import cn.lemonit.galaxy.ui.remote.arrowPath
import cn.lemonit.galaxy.ui.remote.drawLocalPointer
import cn.lemonit.galaxy.ui.remote.pointerLook
import cn.lemonit.galaxy.ui.remote.shapePixelScale
import cn.lemonit.galaxy.ui.remote.shapeTopLeft
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import kotlin.math.abs

/** 远端光标形状：RGBA → 位图、合法性、透明光标、按 id 缓存、大小与热点换算、实际画出来的位置。 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35])
class CursorShapeTest {
    private fun info(id: Int, w: Int, h: Int, hx: Int, hy: Int, rgba: ByteArray) =
        CursorShapeInfo(id.toULong(), w.toUInt(), h.toUInt(), hx.toUInt(), hy.toUInt(), rgba)

    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    /** [w]×[h] 全透明，[block] 里的像素为不透明红色。 */
    private fun redBlock(id: Int, w: Int, h: Int, hx: Int, hy: Int, block: (Int, Int) -> Boolean): CursorShapeInfo {
        val rgba = ByteArray(w * h * 4)
        for (y in 0 until h) for (x in 0 until w) {
            if (block(x, y)) {
                val i = (y * w + x) * 4
                rgba[i] = 0xFF.toByte()
                rgba[i + 3] = 0xFF.toByte()
            }
        }
        return info(id, w, h, hx, hy, rgba)
    }

    @Test
    fun rgbaBecomesStraightArgbAndBitmap() {
        // 不透明红、半透明（不预乘）蓝绿、全透明
        val rgba = bytes(0xFF, 0, 0, 0xFF, 0x20, 0x80, 0xFF, 0x80, 1, 2, 3, 0)
        val argb = CursorShapes.rgbaToArgb(rgba, 3, 1)
        assertEquals(0xFFFF0000.toInt(), argb[0])
        assertEquals(0x802080FF.toInt(), argb[1])
        assertEquals(0x00010203, argb[2])

        val shape = CursorShapes.convert(info(7, 3, 1, 2, 0, rgba))!!
        assertEquals(7uL, shape.id)
        assertEquals(3 to 1, shape.width to shape.height)
        assertEquals(2 to 0, shape.hotX to shape.hotY)
        assertFalse(shape.blank)
        val bmp = shape.image().asAndroidBitmap()
        assertEquals(3 to 1, bmp.width to bmp.height)
        assertEquals(0xFFFF0000.toInt(), bmp.getPixel(0, 0))
        // 半透明像素：不透明度原样，颜色经预乘再还原只差一点
        val p = bmp.getPixel(1, 0)
        assertEquals(0x80, AColor.alpha(p))
        assertTrue(abs(AColor.red(p) - 0x20) <= 2 && abs(AColor.green(p) - 0x80) <= 2 && abs(AColor.blue(p) - 0xFF) <= 2)
        assertEquals(0, AColor.alpha(bmp.getPixel(2, 0)))
        // 位图只生成一次
        assertSame(shape.image(), shape.image())
    }

    @Test
    fun invalidShapesAreDropped() {
        val ok = ByteArray(2 * 2 * 4) { 0xFF.toByte() }
        assertNotNull(CursorShapes.convert(info(1, 2, 2, 1, 1, ok)))
        // 数据长度不对、尺寸为 0、超过 256、热点在图外
        assertNull(CursorShapes.convert(info(1, 2, 2, 0, 0, ByteArray(15))))
        assertNull(CursorShapes.convert(info(1, 0, 2, 0, 0, ByteArray(0))))
        assertNull(CursorShapes.convert(info(1, 257, 1, 0, 0, ByteArray(257 * 4))))
        assertNull(CursorShapes.convert(info(1, 2, 2, 2, 0, ok)))
        assertNull(CursorShapes.convert(info(1, 2, 2, 0, 2, ok)))
        assertNotNull(CursorShapes.convert(info(1, 256, 256, 255, 255, ByteArray(256 * 256 * 4))))
    }

    @Test
    fun transparentShapeCountsAsHidden() {
        // 几乎全透明（最高不透明度 15）：有的程序用它代替隐藏光标
        val faint = ByteArray(4 * 4 * 4) { i -> if (i % 4 == 3) 15 else 0xFF.toByte() }
        val blank = CursorShapes.convert(info(1, 4, 4, 0, 0, faint))!!
        assertTrue(blank.blank)
        val shape = CursorShapes.convert(redBlock(2, 4, 4, 0, 0) { x, y -> x == 1 && y == 1 })!!
        assertFalse(shape.blank)

        assertEquals(PointerLook.SHAPE, pointerLook(visible = true, shape = shape))
        assertEquals(PointerLook.ARROW, pointerLook(visible = true, shape = null))
        // 远端隐藏了光标、或形状整张透明：仍然画（半透明内置箭头），鼠标模式下这是唯一的位置参照
        assertEquals(PointerLook.ARROW_HIDDEN, pointerLook(visible = false, shape = shape))
        assertEquals(PointerLook.ARROW_HIDDEN, pointerLook(visible = false, shape = null))
        assertEquals(PointerLook.ARROW_HIDDEN, pointerLook(visible = true, shape = blank))
    }

    @Test
    fun cacheReusesShapeById() {
        val cache = CursorShapeCache(capacity = 2)
        val a = cache.get(redBlock(1, 2, 2, 0, 0) { _, _ -> true })!!
        // 同一个 id 再来（内核每次都带图像）：直接用缓存里的，不再换算
        assertSame(a, cache.get(redBlock(1, 2, 2, 0, 0) { _, _ -> true }))
        val b = cache.get(redBlock(2, 2, 2, 0, 0) { x, _ -> x == 0 })!!
        assertNotSame(a, b)
        // 用过 1，超出容量时丢掉最久没用的 2
        cache.get(redBlock(1, 2, 2, 0, 0) { _, _ -> true })
        cache.get(redBlock(3, 2, 2, 0, 0) { _, y -> y == 0 })
        assertEquals(2, cache.size)
        assertSame(a, cache.get(redBlock(1, 2, 2, 0, 0) { _, _ -> true }))
        assertNotSame(b, cache.get(redBlock(2, 2, 2, 0, 0) { x, _ -> x == 0 }))
        // 不合法的不进缓存
        assertNull(cache.get(info(9, 2, 2, 0, 0, ByteArray(3))))
        assertEquals(CursorShapeCache.DEFAULT_CAPACITY, 48)
    }

    @Test
    fun drawScaleFollowsPictureWithFloor() {
        // 横屏适应屏幕（1920×1080 的 125% Windows 屏、xhdpi 手机）：每被控像素 0.74 视图像素，和画面里一样大
        assertEquals(0.74f, shapePixelScale(0.74f, 1.25f, 2f), 1e-6f)
        // 竖屏适应屏幕只有 0.4167：不小于每逻辑像素 0.4dp = 0.4 × 2 ÷ 1.25
        assertEquals(0.64f, shapePixelScale(0.4167f, 1.25f, 2f), 1e-6f)
        // 放大画面：跟着变大
        assertEquals(3.7f, shapePixelScale(3.7f, 1.25f, 2f), 1e-6f)
        // Retina（scale 2）：图是 2 倍像素，最小值按逻辑像素算
        assertEquals(0.4f, shapePixelScale(0.2f, 2f, 2f), 1e-6f)
        // 缩放未知（0）按 1
        assertEquals(0.8f, shapePixelScale(0.1f, 0f, 2f), 1e-6f)
    }

    @Test
    fun hotSpotCenterLandsOnPointerPixelCenter() {
        // 100×100 的被控屏放进 200×300 的视图：每被控像素 2 视图像素，上下各留 50
        val v = Viewport(200f, 300f, 100, 100)
        val k = 3f
        val tl = shapeTopLeft(v, 10, 20, hotX = 4, hotY = 6, k = k)
        val (tx, ty) = v.toView(10, 20)
        assertEquals(Offset(21f, 91f), Offset(tx, ty))
        assertEquals(tx, tl.x + (4 + 0.5f) * k, 1e-4f)
        assertEquals(ty, tl.y + (6 + 0.5f) * k, 1e-4f)
        assertEquals(Offset(7.5f, 71.5f), tl)
    }

    /** 在 200×200 的透明位图上画指针（本机每 dp 1 像素），返回像素。 */
    private fun render(pointer: LocalPointer, v: Viewport, shape: PointerShape?): PixelMap {
        val img = ImageBitmap(200, 200)
        CanvasDrawScope().draw(Density(1f), LayoutDirection.Ltr, Canvas(img), Size(200f, 200f)) {
            drawLocalPointer(pointer, v, shape, 1f, arrowPath())
        }
        return img.toPixelMap()
    }

    @Test
    fun drawsRemoteShapeWithHotSpotOnPointer() {
        // 5×5 的形状，热点 (2, 2)，中间 3×3 红色
        val shape = CursorShapes.convert(redBlock(1, 5, 5, 2, 2) { x, y -> x in 1..3 && y in 1..3 })!!
        val pointer = LocalPointer(10, 20)
        // 每被控像素 2 视图像素：指针在视图 (21, 41)，形状左上角 (16, 36)，红块占 (18..23, 38..43)
        val px = render(pointer, Viewport(200f, 200f, 100, 100), shape)
        val hot = px[21, 41]
        assertTrue("热点处应为红色：$hot", hot.alpha > 0.95f && hot.red > 0.9f && hot.green < 0.1f)
        assertTrue(px[19, 39].alpha > 0.9f && px[22, 42].alpha > 0.9f)
        // 红块之外透明
        assertTrue(px[16, 36].alpha < 0.1f && px[25, 45].alpha < 0.1f && px[60, 60].alpha < 0.01f)
    }

    @Test
    fun hiddenRemoteCursorStillDrawsFaintArrow() {
        val shape = CursorShapes.convert(redBlock(1, 5, 5, 2, 2) { x, y -> x in 1..3 && y in 1..3 })!!
        val pointer = LocalPointer(10, 20)
        pointer.hostReport(10, 20, shown = false, now = 0)
        val px = render(pointer, Viewport(200f, 200f, 100, 100), shape)
        // 箭头尖端在 (21, 41)，往右下一点是白色填充，按半透明画；不画远端形状（没有红色）
        val fill = px[23, 49]
        assertEquals(HIDDEN_POINTER_ALPHA, fill.alpha, 0.08f)
        assertTrue(fill.red > 0.9f && fill.green > 0.9f && fill.blue > 0.9f)
        for (y in 36..46) for (x in 16..26) {
            val c = px[x, y]
            assertFalse("($x, $y) 不该有红色", c.alpha > 0.5f && c.red > 0.8f && c.green < 0.3f)
        }
    }
}
