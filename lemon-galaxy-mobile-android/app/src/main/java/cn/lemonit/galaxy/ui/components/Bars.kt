package cn.lemonit.galaxy.ui.components

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.rememberHazeState

/** 导航栏内容区高度（不含状态栏）。 */
val NavBarHeight = 56.dp

/** 底部浮动标签栏占去的高度（不含系统导航条），由主界面提供给各标签页，列表底部要留出这么多。 */
val LocalBottomBarInset = compositionLocalOf { 0.dp }

// ---------------- 玻璃按钮 ----------------

/** 导航栏上的玻璃圆按钮（iOS 26：返回、单个操作）。 */
@Composable
fun GlassIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color = Galaxy.colors.label,
    enabled: Boolean = true,
    size: Dp = 44.dp,
    iconSize: Dp = 21.dp,
    weight: GlassWeight = GlassWeight.Regular,
    state: HazeState? = LocalGlassState.current,
    badge: Boolean = false,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    Box(modifier) {
        Box(
            Modifier
                .size(size)
                .scale(if (pressed) 1.08f else 1f)
                .glass(CircleShape, weight, state, elevation = 6.dp)
                .clickable(enabled = enabled, interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
                .semantics { if (contentDescription != null) this.contentDescription = contentDescription },
            contentAlignment = Alignment.Center,
        ) {
            Icon(icon, null, tint = tint.copy(alpha = if (enabled) tint.alpha else 0.3f), modifier = Modifier.size(iconSize))
        }
        if (badge) BadgeDot(Modifier.align(Alignment.TopEnd).padding(top = 3.dp, end = 3.dp))
    }
}

/** 玻璃胶囊里并排几个按钮（iOS 26 导航栏右侧的按钮组）。里面用 [BarIcon]。 */
@Composable
fun GlassGroup(modifier: Modifier = Modifier, weight: GlassWeight = GlassWeight.Regular, state: HazeState? = LocalGlassState.current, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier.height(44.dp).glass(CircleShape, weight, state, elevation = 6.dp).padding(horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** [GlassGroup] 里的一个按钮。 */
@Composable
fun BarIcon(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    tint: Color = Galaxy.colors.label,
    enabled: Boolean = true,
    iconSize: Dp = 21.dp,
    badge: Boolean = false,
    /** 数字角标（比如进行中的传输个数）；为空不显示 */
    badgeText: String? = null,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    Box(
        modifier
            .size(width = 40.dp, height = 44.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
            .semantics { if (contentDescription != null) this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = tint.copy(alpha = if (!enabled) 0.3f else if (pressed) 0.5f else 1f), modifier = Modifier.size(iconSize))
        if (badge) BadgeDot(Modifier.align(Alignment.TopEnd).padding(top = 7.dp, end = 5.dp))
        if (badgeText != null) BadgeDot(Modifier.align(Alignment.TopEnd).padding(top = 3.dp), text = badgeText)
    }
}

/** 导航栏上的文字按钮（玻璃胶囊）；[prominent] 为真时是强调色实心（「完成」「保存」）。 */
@Composable
fun BarTextButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true, prominent: Boolean = false, loading: Boolean = false) {
    val c = Galaxy.colors
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val base = if (prominent && enabled) {
        Modifier.height(44.dp).clip(CircleShape).background(c.accent)
    } else {
        Modifier.height(44.dp).glass(CircleShape, elevation = 6.dp)
    }
    Row(
        modifier
            .scale(if (pressed) 1.05f else 1f)
            .then(base)
            .clickable(enabled = enabled && !loading, interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (loading) {
            ActivityIndicator(size = 16.dp, color = if (prominent) c.onAccent else c.secondaryLabel)
            Spacer(Modifier.width(6.dp))
        }
        Text(
            text,
            style = Galaxy.type.headline,
            color = when {
                !enabled -> c.tertiaryLabel
                prominent -> c.onAccent
                else -> c.label
            },
            maxLines = 1,
        )
    }
}

@Composable
fun BackButton(onClick: () -> Unit, modifier: Modifier = Modifier) {
    GlassIconButton(Glyphs.ChevronLeft, stringResource(R.string.back), onClick, modifier, iconSize = 20.dp)
}

// ---------------- 导航栏 ----------------

/**
 * iOS 26 导航栏：左侧玻璃返回按钮，中间标题，右侧玻璃按钮（组）；没有底色和分隔线，
 * 内容滚到栏下面时由 [scrollEdge] 渐进模糊。[titleAlpha] 用于大标题页滚动后才显示小标题。
 */
@Composable
fun NavBar(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    onBack: (() -> Unit)? = null,
    leading: (@Composable RowScope.() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    titleAlpha: Float = 1f,
    titleContent: (@Composable () -> Unit)? = null,
    background: Color = Galaxy.colors.groupedBackground,
    edge: Boolean = true,
    statusBar: Boolean = true,
) {
    val state = LocalGlassState.current
    // 左右按钮按实际宽度排，标题在两者之间居中（取两侧较宽的一边对称留空），放不下时带省略号
    androidx.compose.ui.layout.Layout(
        modifier = modifier
            .fillMaxWidth()
            .then(if (edge) Modifier.scrollEdge(state, background) else Modifier.background(background))
            .then(if (statusBar) Modifier.statusBarsPadding() else Modifier)
            .height(NavBarHeight)
            .padding(horizontal = 12.dp),
        content = {
            Row(verticalAlignment = Alignment.CenterVertically) {
                if (onBack != null) BackButton(onBack)
                if (leading != null) {
                    if (onBack != null) Spacer(Modifier.width(8.dp))
                    leading()
                }
            }
            Column(Modifier.alpha(titleAlpha), horizontalAlignment = Alignment.CenterHorizontally) {
                if (titleContent != null) {
                    titleContent()
                } else {
                    Text(title, style = Galaxy.type.headline, color = Galaxy.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    if (subtitle != null) {
                        Text(subtitle, style = Galaxy.type.caption1, color = Galaxy.colors.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                    }
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp), content = actions)
        },
    ) { measurables, constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val lead = measurables[0].measure(loose)
        val trail = measurables[2].measure(loose)
        val gap = 8.dp.roundToPx()
        val side = maxOf(lead.width, trail.width) + if (lead.width > 0 || trail.width > 0) gap else 0
        val titleMax = (constraints.maxWidth - side * 2).coerceAtLeast(0)
        val titleP = measurables[1].measure(loose.copy(maxWidth = titleMax))
        val h = constraints.maxHeight
        layout(constraints.maxWidth, h) {
            lead.place(0, (h - lead.height) / 2)
            trail.place(constraints.maxWidth - trail.width, (h - trail.height) / 2)
            titleP.place((constraints.maxWidth - titleP.width) / 2, (h - titleP.height) / 2)
        }
    }
}

/** 状态栏 + 导航栏的总高度。 */
@Composable
fun navBarTotalHeight(): Dp = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + NavBarHeight

/** 列表底部要留的空白：系统导航条 + 浮动标签栏 + 余量。 */
@Composable
fun listBottomPadding(extra: Dp = 24.dp): Dp = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding() + LocalBottomBarInset.current + extra

// ---------------- 页面骨架 ----------------

/**
 * 大标题页（各标签页的首页）：列表顶部是 34 号粗体大标题，滚上去以后导航栏中间淡入小标题。
 * 导航栏与浮动标签栏都对列表做玻璃模糊。
 */
@Composable
fun LargeTitlePage(
    title: String,
    modifier: Modifier = Modifier,
    onBack: (() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    state: LazyListState = rememberLazyListState(),
    background: Color = Galaxy.colors.groupedBackground,
    titleTrailing: (@Composable RowScope.() -> Unit)? = null,
    overlay: (@Composable BoxScope.() -> Unit)? = null,
    maxContentWidth: Dp = 760.dp,
    refreshing: Boolean = false,
    onRefresh: (() -> Unit)? = null,
    content: LazyListScope.() -> Unit,
) {
    val glass = rememberHazeState()
    val density = LocalDensity.current
    val collapsed by remember {
        derivedStateOf { state.firstVisibleItemIndex > 0 || state.firstVisibleItemScrollOffset > with(density) { 30.dp.toPx() } }
    }
    val titleAlpha by animateFloatAsState(if (collapsed) 1f else 0f, tween(180), label = "nav-title")
    BoxWithConstraints(modifier.fillMaxSize().background(background)) {
        // 平板上内容限宽居中（列表仍然整宽可滚动）
        val side = ((maxWidth - maxContentWidth) / 2).coerceAtLeast(0.dp)
        CompositionLocalProvider(LocalGlassState provides glass) {
            val top = navBarTotalHeight()
            val list = @Composable {
            LazyColumn(
                state = state,
                modifier = Modifier.fillMaxSize().glassSource(glass),
                contentPadding = PaddingValues(start = side, end = side, top = top - 6.dp, bottom = listBottomPadding()),
            ) {
                item(key = "__large_title", contentType = "large_title") {
                    Row(
                        Modifier.fillMaxWidth().padding(start = PageMargin + 4.dp, end = PageMargin, bottom = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(title, style = Galaxy.type.largeTitle, color = Galaxy.colors.label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                        titleTrailing?.invoke(this)
                    }
                }
                content()
            }
            }
            if (onRefresh != null) RefreshBox(refreshing, onRefresh, Modifier.fillMaxSize(), topInset = top) { list() } else list()
            NavBar(title, onBack = onBack, actions = actions, titleAlpha = titleAlpha, background = background, edge = true)
            overlay?.invoke(this@BoxWithConstraints)
        }
    }
}

/**
 * 普通页（压栈打开的详情页）：顶部导航栏浮在内容上方，[content] 拿到要留出的上下边距。
 */
@Composable
fun InlinePage(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    onBack: (() -> Unit)? = null,
    leading: (@Composable RowScope.() -> Unit)? = null,
    actions: @Composable RowScope.() -> Unit = {},
    titleContent: (@Composable () -> Unit)? = null,
    background: Color = Galaxy.colors.groupedBackground,
    edge: Boolean = true,
    content: @Composable (PaddingValues) -> Unit,
) {
    val glass = rememberHazeState()
    Box(modifier.fillMaxSize().background(background)) {
        CompositionLocalProvider(LocalGlassState provides glass) {
            Box(Modifier.fillMaxSize().glassSource(glass)) {
                content(PaddingValues(top = navBarTotalHeight(), bottom = listBottomPadding(extra = 0.dp)))
            }
            NavBar(title, subtitle = subtitle, onBack = onBack, leading = leading, actions = actions, titleContent = titleContent, background = background, edge = edge)
        }
    }
}

// ---------------- 底部浮动标签栏 ----------------

class TabBarItem(val label: String, val icon: ImageVector, val selectedIcon: ImageVector = icon, val badge: Boolean = false)

/** 标签栏本身的高度。 */
val TabBarHeight = 62.dp

/**
 * iOS 26 标签栏：浮在内容上方的玻璃胶囊，选中项下面垫一块更亮的胶囊，图标与文字用强调色。
 */
@Composable
fun FloatingTabBar(items: List<TabBarItem>, selectedIndex: Int, onSelect: (Int) -> Unit, modifier: Modifier = Modifier, state: HazeState? = LocalGlassState.current) {
    val c = Galaxy.colors
    Box(modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 10.dp), contentAlignment = Alignment.Center) {
        Row(
            Modifier
                .widthIn(max = 460.dp)
                .fillMaxWidth()
                .height(TabBarHeight)
                .glass(CircleShape, GlassWeight.Regular, state, elevation = 14.dp)
                .padding(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            items.forEachIndexed { i, item ->
                val selected = i == selectedIndex
                val source = remember { MutableInteractionSource() }
                val pressed by source.collectIsPressedAsState()
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .scale(if (pressed) 0.94f else 1f)
                        .clip(CircleShape)
                        .then(if (selected) Modifier.background(if (c.isDark) Color.White.copy(alpha = 0.12f) else Color.Black.copy(alpha = 0.06f)) else Modifier)
                        .clickable(interactionSource = source, indication = null, role = Role.Tab) { onSelect(i) },
                    contentAlignment = Alignment.Center,
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally) {
                        Box {
                            Icon(if (selected) item.selectedIcon else item.icon, null, tint = if (selected) c.accent else c.label, modifier = Modifier.size(24.dp))
                            if (item.badge) BadgeDot(Modifier.align(Alignment.TopEnd))
                        }
                        Spacer(Modifier.height(2.dp))
                        Text(
                            item.label,
                            style = Galaxy.type.caption2Emphasized.copy(fontSize = androidx.compose.ui.unit.TextUnit(10.5f, androidx.compose.ui.unit.TextUnitType.Sp)),
                            color = if (selected) c.accent else c.label,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
    }
}

/** 浮动标签栏连同外边距占的总高度（不含系统导航条）。 */
val FloatingTabBarInset = TabBarHeight + 10.dp

// ---------------- 侧栏（平板） ----------------

/** 侧栏里的一项：选中时强调色胶囊底。[compact] 为真时只显示图标和下方小字（横屏手机）。 */
@Composable
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
fun SidebarItem(
    label: String,
    icon: ImageVector,
    selected: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    compact: Boolean = false,
    selectedIcon: ImageVector = icon,
    onLongClick: (() -> Unit)? = null,
) {
    val c = Galaxy.colors
    val click = Modifier.combinedClickable(onLongClick = onLongClick, onClick = onClick)
    if (compact) {
        Column(
            modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .then(if (selected) Modifier.background(c.accent.copy(alpha = if (c.isDark) 0.24f else 0.14f)) else Modifier)
                .then(click)
                .padding(vertical = 8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(if (selected) selectedIcon else icon, null, tint = if (selected) c.accent else c.secondaryLabel, modifier = Modifier.size(24.dp))
            Spacer(Modifier.height(3.dp))
            Text(label, style = Galaxy.type.caption2Emphasized, color = if (selected) c.accent else c.secondaryLabel, maxLines = 1)
        }
    } else {
        Row(
            modifier
                .fillMaxWidth()
                .heightIn(min = 44.dp)
                .clip(CircleShape)
                .then(if (selected) Modifier.background(c.accent) else Modifier)
                .then(click)
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(if (selected) selectedIcon else icon, null, tint = if (selected) c.onAccent else c.accent, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(12.dp))
            Text(label, style = Galaxy.type.body.copy(fontWeight = if (selected) androidx.compose.ui.text.font.FontWeight.SemiBold else androidx.compose.ui.text.font.FontWeight.Normal), color = if (selected) c.onAccent else c.label, maxLines = 1)
        }
    }
}

// ---------------- 搜索框 ----------------

/** iOS 搜索框：灰底胶囊，左侧放大镜，有内容时右侧出现清除按钮。 */
@Composable
fun SearchField(value: String, onValueChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier) {
    val c = Galaxy.colors
    IosTextField(
        value = value,
        onValueChange = onValueChange,
        placeholder = placeholder,
        leadingIcon = Lucide.Search,
        modifier = modifier.fillMaxWidth().clip(CircleShape),
        textStyle = Galaxy.type.body,
        trailing = {
            if (value.isNotEmpty()) {
                CircleIconButton(
                    Glyphs.XMark, stringResource(R.string.clear), { onValueChange("") },
                    size = 20.dp, iconSize = 10.dp, tint = c.cell, background = c.tertiaryLabel,
                )
            }
        },
    )
}
