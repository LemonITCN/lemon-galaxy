package cn.lemonit.galaxy.ui.components

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animate
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import kotlinx.coroutines.Job
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.ui.theme.Galaxy
import kotlinx.coroutines.launch
import kotlin.math.roundToInt

/** 行左右滑出的一个操作按钮（iOS swipeActions）。 */
class SwipeAction(val label: String, val icon: ImageVector, val color: Color, val onClick: () -> Unit)

private val SwipeButtonWidth = 74.dp

/** 松手时速度超过这个（每秒）按甩动方向决定打开 / 收回，否则按露出是否过半。 */
private val SwipeFlingVelocity = 400.dp

/**
 * 一组滑动行（一个列表）：同一时间只有一行打开。开始拖另一行时之前打开的那行动画收回；
 * 列表滚动、点别处时调用 [closeAll]（见 [closeSwipeRowsOnOutsideTap]）。经 [LocalSwipeRowGroup] 提供给行。
 */
@Stable
class SwipeRowGroup {
    internal var openRow by mutableStateOf<Any?>(null)

    /** 打开的那一行在根坐标系里的范围（点到范围外即收回）。 */
    internal var openBounds: (() -> Rect?)? = null

    val hasOpen: Boolean get() = openRow != null

    fun closeAll() {
        openRow = null
        openBounds = null
    }
}

/** 当前列表的滑动行分组；没有提供时每行各自独立。 */
val LocalSwipeRowGroup = staticCompositionLocalOf<SwipeRowGroup?> { null }

@Composable
fun rememberSwipeRowGroup(): SwipeRowGroup = remember { SwipeRowGroup() }

/**
 * 挂在页面最外层：有行打开时，点到打开那行以外的地方先收回它（这一下不再传给下面的点按；拖动 / 滚动照常）。
 */
@Composable
fun Modifier.closeSwipeRowsOnOutsideTap(group: SwipeRowGroup): Modifier {
    val holder = remember { arrayOfNulls<LayoutCoordinates>(1) }
    return this
        .onGloballyPositioned { holder[0] = it }
        .pointerInput(group) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                if (!group.hasOpen) return@awaitEachGesture
                val coords = holder[0]
                val bounds = group.openBounds?.invoke()
                val inside = coords != null && coords.isAttached && bounds != null && bounds.contains(coords.localToRoot(down.position))
                if (!inside) {
                    group.closeAll()
                    down.consume()
                }
            }
        }
}

/**
 * iOS 式滑动操作：向右滑露出 [leading]，向左滑露出 [trailing]（只给一侧就只能往那一侧滑）。
 * 松手时按露出比例与甩动速度决定完全打开或收回（弹簧过渡，不会停在中间）；拉过打开宽度有阻尼。
 * 打开时点内容处先收回、不触发行本身的点按；点按钮执行并收回。放在 [LocalSwipeRowGroup] 里时同组只开一行。
 * 放在 [SectionCard] 里时，按钮被卡片圆角裁剪，与 iOS 一致。
 */
@Composable
fun SwipeActionsRow(
    modifier: Modifier = Modifier,
    leading: List<SwipeAction> = emptyList(),
    trailing: List<SwipeAction> = emptyList(),
    content: @Composable () -> Unit,
) {
    if (leading.isEmpty() && trailing.isEmpty()) {
        Box(modifier) { content() }
        return
    }
    val density = LocalDensity.current
    val scope = rememberCoroutineScope()
    val group = LocalSwipeRowGroup.current ?: rememberSwipeRowGroup()
    val me = remember { Any() }
    val buttonW = with(density) { SwipeButtonWidth.toPx() }
    val leadW = buttonW * leading.size
    val trailW = buttonW * trailing.size
    val flingV = with(density) { SwipeFlingVelocity.toPx() }
    val rubber = with(density) { 48.dp.toPx() }
    val spec = spring<Float>(dampingRatio = 0.78f, stiffness = Spring.StiffnessMediumLow)

    var offset by remember { mutableFloatStateOf(0f) }
    val state = remember { SwipeRowState() }
    val coords = remember { arrayOfNulls<LayoutCoordinates>(1) }

    fun settle(target: Float, velocity: Float = 0f) {
        state.job?.cancel()
        state.target = target
        if (target != 0f) {
            group.openRow = me
            group.openBounds = { coords[0]?.takeIf { it.isAttached }?.boundsInRoot() }
        }
        state.job = scope.launch {
            animate(offset, target, velocity, spec) { v, _ -> offset = v }
            if (target == 0f && group.openRow === me) group.closeAll()
        }
    }
    fun close() = settle(0f)

    // 别的行打开 / 整组收回时，自己动画收回
    LaunchedEffect(group, me) {
        snapshotFlow { group.openRow }.collect { open ->
            if (open !== me && !state.dragging && (offset != 0f || state.target != 0f)) close()
        }
    }

    Box(modifier.clipToBounds().onGloballyPositioned { coords[0] = it }) {
        // 底下的按钮：只在滑开时画，否则卡片圆角边缘会透出按钮的颜色；拉过头时按钮跟着变宽，不露空
        if (offset != 0f) {
            Row(Modifier.matchParentSize()) {
                if (offset > 0f) {
                    Row(Modifier.width(with(density) { maxOf(leadW, offset).toDp() }).fillMaxHeight()) {
                        leading.forEach { a -> SwipeButton(a, Modifier.weight(1f)) { close(); a.onClick() } }
                    }
                }
                Spacer(Modifier.weight(1f))
                if (offset < 0f) {
                    Row(Modifier.width(with(density) { maxOf(trailW, -offset).toDp() }).fillMaxHeight()) {
                        trailing.forEach { a -> SwipeButton(a, Modifier.weight(1f)) { close(); a.onClick() } }
                    }
                }
            }
        }
        Box(
            Modifier
                .offset { IntOffset(offset.roundToInt(), 0) }
                .background(Galaxy.colors.cell)
                .draggable(
                    orientation = Orientation.Horizontal,
                    state = rememberDraggableState { d ->
                        // 拖动时同步改位置（不另起协程，避免和松手后的动画互相打断）
                        val next = offset + d
                        offset = when {
                            next < -trailW -> if (trailW == 0f) 0f else if (d < 0f) offset + d * rubberFactor(-trailW - offset, rubber) else next
                            next > leadW -> if (leadW == 0f) 0f else if (d > 0f) offset + d * rubberFactor(offset - leadW, rubber) else next
                            else -> next
                        }
                    },
                    onDragStarted = {
                        state.job?.cancel()
                        state.dragging = true
                        // 开始拖这一行：之前打开的别的行收回
                        group.openRow = me
                        group.openBounds = { coords[0]?.takeIf { it.isAttached }?.boundsInRoot() }
                    },
                    onDragStopped = { v ->
                        state.dragging = false
                        val target = when {
                            offset < 0f -> when {
                                v < -flingV -> -trailW
                                v > flingV -> 0f
                                -offset > trailW / 2 -> -trailW
                                else -> 0f
                            }
                            offset > 0f -> when {
                                v > flingV -> leadW
                                v < -flingV -> 0f
                                offset > leadW / 2 -> leadW
                                else -> 0f
                            }
                            else -> 0f
                        }
                        settle(target, v)
                    },
                ),
        ) {
            content()
            // 打开时点内容处收回，不触发行本身的点按
            if (offset != 0f) {
                Box(Modifier.matchParentSize().clickable(interactionSource = null, indication = null) { close() })
            }
        }
    }
}

/** 拉过打开宽度后的阻尼：越往外越拉不动。 */
private fun rubberFactor(over: Float, scale: Float): Float = 0.45f / (1f + over.coerceAtLeast(0f) / scale)

/** 一行滑动的非界面状态（松手后的动画、是否正在拖）。 */
private class SwipeRowState {
    var job: Job? = null
    var target = 0f
    var dragging = false
}

@Composable
private fun SwipeButton(a: SwipeAction, modifier: Modifier, onClick: () -> Unit) {
    Column(
        modifier
            .fillMaxHeight()
            .background(a.color)
            .clickable(onClick = onClick)
            .padding(horizontal = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
    ) {
        Icon(a.icon, null, tint = Color.White, modifier = Modifier.size(20.dp))
        Spacer(Modifier.height(3.dp))
        Text(a.label, style = Galaxy.type.caption1Emphasized, color = Color.White, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/**
 * iOS 式下拉刷新：顶部出现菊花，拉到位松手刷新。[refreshing] 为真时菊花一直转。
 * 内容一般是 LazyColumn（大标题页的列表）。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RefreshBox(refreshing: Boolean, onRefresh: () -> Unit, modifier: Modifier = Modifier, topInset: androidx.compose.ui.unit.Dp = 0.dp, content: @Composable () -> Unit) {
    val state = rememberPullToRefreshState()
    PullToRefreshBox(
        isRefreshing = refreshing,
        onRefresh = onRefresh,
        modifier = modifier,
        state = state,
        indicator = {
            val f = if (refreshing) 1f else state.distanceFraction.coerceIn(0f, 1f)
            if (f > 0f) {
                Box(Modifier.align(Alignment.TopCenter).padding(top = topInset + 6.dp + 24.dp * f).alpha(f)) {
                    ActivityIndicator(size = 22.dp)
                }
            }
        },
    ) {
        content()
    }
}
