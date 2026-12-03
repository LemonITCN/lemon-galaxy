package cn.lemonit.galaxy.ui.components

import androidx.compose.animation.core.Animatable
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

/**
 * iOS 式滑动操作：向右滑露出 [leading]，向左滑露出 [trailing]；松手时过半就停在打开位置，点按钮执行并收回。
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
    val offset = remember { Animatable(0f) }
    val leadW = with(density) { SwipeButtonWidth.toPx() } * leading.size
    val trailW = with(density) { SwipeButtonWidth.toPx() } * trailing.size
    val spec = spring<Float>(dampingRatio = 0.85f, stiffness = 500f)
    fun close() = scope.launch { offset.animateTo(0f, spec) }
    Box(modifier.clipToBounds()) {
        // 底下的按钮：只在滑开时画，否则卡片圆角边缘会透出按钮的颜色
        if (offset.value != 0f) {
            Row(Modifier.matchParentSize()) {
                if (offset.value > 0f) leading.forEach { a -> SwipeButton(a) { close(); a.onClick() } }
                Spacer(Modifier.weight(1f))
                if (offset.value < 0f) trailing.forEach { a -> SwipeButton(a) { close(); a.onClick() } }
            }
        }
        Box(
            Modifier
                .offset { IntOffset(offset.value.roundToInt(), 0) }
                .background(Galaxy.colors.cell)
                .draggable(
                    orientation = Orientation.Horizontal,
                    state = rememberDraggableState { d ->
                        scope.launch { offset.snapTo((offset.value + d).coerceIn(-trailW, leadW)) }
                    },
                    onDragStopped = { v ->
                        val target = when {
                            offset.value > leadW / 2 || (v > 1200f && leadW > 0f && offset.value > 0f) -> leadW
                            offset.value < -trailW / 2 || (v < -1200f && trailW > 0f && offset.value < 0f) -> -trailW
                            else -> 0f
                        }
                        offset.animateTo(target, spec, initialVelocity = v)
                    },
                ),
        ) {
            content()
            // 打开时点内容处收回，不触发行本身的点按
            if (offset.value != 0f) {
                Box(Modifier.matchParentSize().clickable(interactionSource = null, indication = null) { close() })
            }
        }
    }
}

@Composable
private fun SwipeButton(a: SwipeAction, onClick: () -> Unit) {
    Column(
        Modifier
            .width(SwipeButtonWidth)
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
