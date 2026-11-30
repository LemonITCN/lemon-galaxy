package cn.lemonit.galaxy.ui.remote

import androidx.compose.foundation.Canvas
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * 本机记的光标位置（被控屏幕像素）：鼠标模式相对移动、画面跟随、本地画箭头都用它。
 *
 * 位置以本机为准，手指一动立即更新（跟手）。被控端回报的位置只在本机 [QUIET_MS] 内没发过移动时才采用：
 * 那是被控端那边有人动了鼠标；本机刚动过时收到的回报多半是自己发出去的移动隔着网络绕回来的旧位置，
 * 采用了光标会往回跳。[visible] 记被控端报的是否显示；鼠标模式下指针是唯一的位置参照，隐藏时照样画（见 [LocalPointerView]）。
 */
@Stable
class LocalPointer(x: Int = 0, y: Int = 0) {
    var x by mutableIntStateOf(x)
        private set
    var y by mutableIntStateOf(y)
        private set
    var visible by mutableStateOf(true)
        private set

    /** 本机最后一次发出移动 / 点击的时刻（毫秒）。 */
    private var lastLocalAt = Long.MIN_VALUE / 2

    /** 本机发出了移动或点击（坐标就是发出去的坐标）。 */
    fun moved(nx: Int, ny: Int, now: Long) {
        x = nx
        y = ny
        lastLocalAt = now
    }

    /** 被控端回报光标；返回是否采用了位置。 */
    fun hostReport(hx: Int, hy: Int, shown: Boolean, now: Long): Boolean {
        visible = shown
        if (now - lastLocalAt < QUIET_MS) return false
        x = hx
        y = hy
        return true
    }

    /** 换屏幕 / 重开画面：放到给定位置，忘掉本机移动的时刻。 */
    fun reset(nx: Int, ny: Int) {
        x = nx
        y = ny
        visible = true
        lastLocalAt = Long.MIN_VALUE / 2
    }

    companion object {
        /** 本机停手多久之后才采用被控端回报的位置。 */
        const val QUIET_MS = 500L
    }
}

/**
 * 内置箭头的外形（尖端在原点，单位约等于 1dp 的 1/1.3）：白色填充、黑色描边。
 * 大小固定、不随画面缩放，和电脑上的光标一样始终清晰好找。
 */
private val ArrowPoints = listOf(
    0f to 0f, 0f to 16.5f, 4f to 12.8f, 6.6f to 18.8f, 9.4f to 17.6f, 6.8f to 11.8f, 12f to 11.8f,
)

/** 远端隐藏了光标（或给的是全透明的形状）时内置箭头的不透明度 */
internal const val HIDDEN_POINTER_ALPHA = 0.45f

/**
 * 远端形状最小画多大：每个被控端逻辑像素（屏幕像素 ÷ [cn.lemonit.galaxy.core.bridge.DisplayInfo.scale]）至少 0.4dp。
 * 竖屏适应屏幕时 1920 宽的桌面每个逻辑像素只有约 0.2dp，32 像素的光标不到 7dp，很难找；横屏适应屏幕约 0.37～0.45dp，基本不受影响。
 */
internal const val MIN_DP_PER_LOGICAL_PX = 0.4f

/**
 * 远端形状每个图像像素画成多少视图像素。形状图是被控端屏幕像素，和画面同一单位：按画面的缩放 [viewScale]
 * （每个被控像素占多少视图像素）画，大小就和远端画面里一样，放大画面时跟着变大；
 * 画面缩得很小时不小于 [MIN_DP_PER_LOGICAL_PX]（[displayScale] 把屏幕像素换成被控端逻辑像素，[density] 是本机每 dp 的像素）。
 */
internal fun shapePixelScale(viewScale: Float, displayScale: Float, density: Float): Float {
    val ds = if (displayScale > 0f) displayScale else 1f
    return max(viewScale, MIN_DP_PER_LOGICAL_PX * density / ds)
}

/**
 * 形状图在视图里的左上角：热点像素的中心对准指针所在被控像素的中心（[Viewport.toView]），每个图像像素 [k] 个视图像素。
 */
internal fun shapeTopLeft(v: Viewport, px: Int, py: Int, hotX: Int, hotY: Int, k: Float): Offset {
    val (tx, ty) = v.toView(px, py)
    return Offset(tx - (hotX + 0.5f) * k, ty - (hotY + 0.5f) * k)
}

/** 本地画的是哪种指针（测试用）。 */
internal enum class PointerLook { SHAPE, ARROW, ARROW_HIDDEN }

/**
 * 鼠标模式下的指针该怎么画：远端隐藏了光标，或形状整张透明 → 半透明的内置箭头（对面在放全屏视频、打游戏时
 * 这里仍是唯一的位置参照，不能消失；半透明表示远端此刻不显示光标）；有远端形状 → 画形状；还没收到形状、或被控端不报形状 → 内置箭头。
 */
internal fun pointerLook(visible: Boolean, shape: PointerShape?): PointerLook = when {
    !visible || shape?.blank == true -> PointerLook.ARROW_HIDDEN
    shape != null -> PointerLook.SHAPE
    else -> PointerLook.ARROW
}

/** 内置箭头的路径（单位见 [ArrowPoints]）。 */
internal fun arrowPath(): Path = Path().apply {
    ArrowPoints.forEachIndexed { i, (px, py) -> if (i == 0) moveTo(px, py) else lineTo(px, py) }
    close()
}

/**
 * 画指针，对准 [pointer] 所在的被控像素：有远端形状（[shape]）时按形状画（热点对齐，大小见 [shapePixelScale]），
 * 否则画内置箭头 [arrow]（尖端 = 热点），规则见 [pointerLook]。[displayScale] 是这块屏的 DisplayInfo.scale。
 */
internal fun DrawScope.drawLocalPointer(pointer: LocalPointer, v: Viewport, shape: PointerShape?, displayScale: Float, arrow: Path) {
    val look = pointerLook(pointer.visible, shape)
    if (look == PointerLook.SHAPE && shape != null) {
        val k = shapePixelScale(v.scale, displayScale, density)
        val tl = shapeTopLeft(v, pointer.x, pointer.y, shape.hotX, shape.hotY, k)
        drawImage(
            shape.image(),
            dstOffset = IntOffset(tl.x.roundToInt(), tl.y.roundToInt()),
            dstSize = IntSize((shape.width * k).roundToInt().coerceAtLeast(1), (shape.height * k).roundToInt().coerceAtLeast(1)),
            filterQuality = FilterQuality.Low,
        )
        return
    }
    val (tx, ty) = v.toView(pointer.x, pointer.y)
    val alpha = if (look == PointerLook.ARROW_HIDDEN) HIDDEN_POINTER_ALPHA else 1f
    val k = 1.3f * density
    translate(tx, ty) {
        scale(k, k, pivot = Offset.Zero) {
            drawPath(arrow, Color.White, alpha = alpha, style = Fill)
            drawPath(arrow, Color.Black, alpha = alpha, style = Stroke(width = 1.1f, join = StrokeJoin.Round))
        }
    }
}

/**
 * 在画面上本地画指针（见 [drawLocalPointer]）。
 * 只在绘制阶段读位置和画面摆放：手指移动、缩放平移只重画这一层，不重组。
 */
@Composable
internal fun LocalPointerView(
    pointer: LocalPointer,
    viewport: () -> Viewport,
    shape: PointerShape?,
    displayScale: Float,
    modifier: Modifier = Modifier,
) {
    val arrow = remember { arrowPath() }
    Canvas(modifier.testTag("remote-local-pointer")) {
        drawLocalPointer(pointer, viewport(), shape, displayScale, arrow)
    }
}
