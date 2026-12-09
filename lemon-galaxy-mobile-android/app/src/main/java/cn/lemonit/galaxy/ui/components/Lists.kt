package cn.lemonit.galaxy.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 分组列表的圆角（iOS 26 的分组卡片比旧版圆得多）。 */
val SectionShape = RoundedCornerShape(26.dp)

/** 列表页左右边距。 */
val PageMargin = 16.dp

/** 行左侧图标块尺寸（设置页那种彩色圆角方块）。 */
val IconTileSize = 30.dp

/** 有图标块的行：分隔线从文字起点开始。 */
val IconRowInset = PageMargin + IconTileSize + 14.dp

private class SeparatorInset(val inset: Dp) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = this@SeparatorInset
}

/** 指定这一行上方分隔线的左缩进（默认 16dp；有图标的行用 [IconRowInset]）。[ListRow] 会自己设置。 */
fun Modifier.separatorInset(inset: Dp): Modifier = this.then(SeparatorInset(inset))

private class SeparatorPositions {
    var ys = FloatArray(0)
    var insets = FloatArray(0)
}

/**
 * 圆角分组卡片：子项竖排，相邻两行之间自动画缩进的细分隔线（高度为 0 的子项跳过）。
 */
@Composable
fun SectionCard(
    modifier: Modifier = Modifier,
    background: Color = Galaxy.colors.cell,
    shape: Shape = SectionShape,
    separators: Boolean = true,
    content: @Composable () -> Unit,
) {
    val sep = Galaxy.colors.separator
    val positions = remember { SeparatorPositions() }
    Layout(
        content = content,
        modifier = modifier
            .clip(shape)
            .background(background)
            .drawWithContent {
                drawContent()
                if (!separators) return@drawWithContent
                val hair = 1f
                for (i in positions.ys.indices) {
                    val y = positions.ys[i]
                    drawLine(sep, Offset(positions.insets[i], y - hair / 2), Offset(size.width, y - hair / 2), strokeWidth = hair)
                }
            },
    ) { measurables, constraints ->
        val width = constraints.maxWidth
        val placeables = measurables.map { it.measure(constraints.copy(minWidth = width, minHeight = 0, maxHeight = androidx.compose.ui.unit.Constraints.Infinity)) }
        val ys = ArrayList<Float>()
        val insets = ArrayList<Float>()
        var y = 0
        var seenVisible = false
        placeables.forEachIndexed { i, p ->
            if (p.height > 0) {
                if (seenVisible) {
                    ys += y.toFloat()
                    insets += ((measurables[i].parentData as? SeparatorInset)?.inset ?: PageMargin).toPx()
                }
                seenVisible = true
            }
            y += p.height
        }
        positions.ys = ys.toFloatArray()
        positions.insets = insets.toFloatArray()
        layout(width, y) {
            var top = 0
            placeables.forEach {
                it.place(0, top)
                top += it.height
            }
        }
    }
}

/** 分组标题（卡片上方的小字）。 */
@Composable
fun SectionHeaderText(text: String, modifier: Modifier = Modifier, trailing: (@Composable RowScope.() -> Unit)? = null) {
    Row(
        modifier.fillMaxWidth().padding(start = PageMargin + 16.dp, end = PageMargin + 8.dp, bottom = 7.dp),
        verticalAlignment = Alignment.Bottom,
    ) {
        Text(
            text,
            style = Galaxy.type.footnote,
            color = Galaxy.colors.secondaryLabel,
            modifier = Modifier.weight(1f),
        )
        trailing?.invoke(this)
    }
}

/** 分组脚注（卡片下方的说明）。 */
@Composable
fun SectionFooterText(text: String, modifier: Modifier = Modifier) {
    Text(
        text,
        style = Galaxy.type.footnote,
        color = Galaxy.colors.secondaryLabel,
        modifier = modifier.fillMaxWidth().padding(start = PageMargin + 16.dp, end = PageMargin + 16.dp, top = 7.dp),
    )
}

/**
 * 一个完整的分组：标题 + 圆角卡片 + 脚注，下方留 iOS 的分组间距。
 */
@Composable
fun GroupedSection(
    modifier: Modifier = Modifier,
    header: String? = null,
    headerTrailing: (@Composable RowScope.() -> Unit)? = null,
    footer: String? = null,
    margin: Dp = PageMargin,
    background: Color = Galaxy.colors.cell,
    content: @Composable () -> Unit,
) {
    Column(modifier.fillMaxWidth().padding(bottom = 28.dp)) {
        if (header != null) SectionHeaderText(header, trailing = headerTrailing)
        SectionCard(Modifier.padding(horizontal = margin).fillMaxWidth(), background = background, content = content)
        if (footer != null) SectionFooterText(footer)
    }
}

/** 设置页那种彩色圆角方块里的白色图标。 */
@Composable
fun IconTile(icon: ImageVector, background: Color, modifier: Modifier = Modifier, size: Dp = IconTileSize, tint: Color = Color.White) {
    Box(modifier.size(size).clip(RoundedCornerShape(size * 0.26f)).background(background), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(size * 0.6f))
    }
}

/** 行尾的「>」。 */
@Composable
fun Chevron(modifier: Modifier = Modifier, tint: Color = Galaxy.colors.tertiaryLabel) {
    Icon(Glyphs.ChevronRight, null, tint = tint, modifier = modifier.size(14.dp))
}

/**
 * iOS 列表行：可选的左侧图标（[icon] + [iconBackground] 画成彩色方块；[iconBackground] 为空时只画强调色线描图标）
 * 或自定义 [leading]；标题、副标题；右侧的值文字、自定义 [trailing] 与「>」。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ListRow(
    title: String,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    iconBackground: Color? = null,
    iconTint: Color? = null,
    leading: (@Composable () -> Unit)? = null,
    leadingWidth: Dp = IconTileSize,
    titleAccessory: (@Composable RowScope.() -> Unit)? = null,
    value: String? = null,
    trailing: (@Composable RowScope.() -> Unit)? = null,
    chevron: Boolean = false,
    titleColor: Color = Galaxy.colors.label,
    titleStyle: TextStyle = Galaxy.type.body,
    titleMaxLines: Int = 1,
    subtitleStyle: TextStyle = Galaxy.type.subheadline,
    subtitleColor: Color = Galaxy.colors.secondaryLabel,
    subtitleMaxLines: Int = 1,
    enabled: Boolean = true,
    selected: Boolean = false,
    minHeight: Dp = 48.dp,
    onClick: (() -> Unit)? = null,
    onLongClick: (() -> Unit)? = null,
    /** 副标题下方的自定义内容（如可选中复制的文字） */
    belowSubtitle: (@Composable () -> Unit)? = null,
) {
    val c = Galaxy.colors
    val hasLeading = leading != null || icon != null
    Row(
        modifier
            .separatorInset(if (hasLeading) PageMargin + leadingWidth + 14.dp else PageMargin)
            .fillMaxWidth()
            .then(if (selected) Modifier.background(c.accent.copy(alpha = if (c.isDark) 0.22f else 0.12f)) else Modifier)
            .then(
                if (onClick != null || onLongClick != null) {
                    Modifier.combinedClickable(enabled = enabled, onLongClick = onLongClick, onClick = { onClick?.invoke() })
                } else {
                    Modifier
                },
            )
            .heightIn(min = minHeight)
            .padding(start = PageMargin, end = PageMargin - 2.dp, top = 9.dp, bottom = 9.dp)
            .alpha(if (enabled) 1f else 0.45f),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        when {
            leading != null -> {
                Box(Modifier.width(leadingWidth), contentAlignment = Alignment.Center) { leading() }
                Spacer(Modifier.width(14.dp))
            }
            icon != null -> {
                if (iconBackground != null) {
                    IconTile(icon, iconBackground, tint = iconTint ?: Color.White)
                } else {
                    Box(Modifier.size(IconTileSize), contentAlignment = Alignment.Center) {
                        Icon(icon, null, tint = iconTint ?: c.accent, modifier = Modifier.size(23.dp))
                    }
                }
                Spacer(Modifier.width(14.dp))
            }
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.Center) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    title,
                    style = titleStyle,
                    color = titleColor,
                    maxLines = titleMaxLines,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                titleAccessory?.invoke(this)
            }
            if (subtitle != null) {
                Text(subtitle, style = subtitleStyle, color = subtitleColor, maxLines = subtitleMaxLines, overflow = TextOverflow.Ellipsis)
            }
            belowSubtitle?.invoke()
        }
        if (value != null) {
            Spacer(Modifier.width(8.dp))
            Text(
                value,
                style = Galaxy.type.body,
                color = c.secondaryLabel,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 200.dp),
            )
        }
        if (trailing != null) {
            Spacer(Modifier.width(8.dp))
            trailing()
        }
        if (chevron) {
            Spacer(Modifier.width(8.dp))
            Chevron()
        }
    }
}

/** 带开关的行：点整行也能切换。 */
@Composable
fun ToggleRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    subtitle: String? = null,
    icon: ImageVector? = null,
    iconBackground: Color? = null,
    titleAccessory: (@Composable RowScope.() -> Unit)? = null,
    enabled: Boolean = true,
) {
    ListRow(
        title = title,
        modifier = modifier,
        subtitle = subtitle,
        icon = icon,
        iconBackground = iconBackground,
        titleAccessory = titleAccessory,
        enabled = enabled,
        onClick = { onCheckedChange(!checked) },
        trailing = { IosSwitch(checked, onCheckedChange, enabled = enabled) },
    )
}

/**
 * 选择一项的行（iOS 的弹出菜单式 Picker）：右侧显示当前值和上下箭头，点开是带勾的菜单。
 */
@Composable
fun <T> MenuPickerRow(
    title: String,
    options: List<T>,
    selected: T,
    label: @Composable (T) -> String,
    onSelect: (T) -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    iconBackground: Color? = null,
    titleAccessory: (@Composable RowScope.() -> Unit)? = null,
    enabled: Boolean = true,
) {
    var open by remember { mutableStateOf(false) }
    val c = Galaxy.colors
    ListRow(
        title = title,
        modifier = modifier,
        icon = icon,
        iconBackground = iconBackground,
        titleAccessory = titleAccessory,
        enabled = enabled,
        onClick = { open = true },
        trailing = {
            Box {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(label(selected), style = Galaxy.type.body, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 150.dp))
                    Spacer(Modifier.width(4.dp))
                    Icon(Glyphs.ChevronUpDown, null, tint = c.secondaryLabel, modifier = Modifier.size(15.dp))
                }
                IosMenu(expanded = open, onDismissRequest = { open = false }) {
                    options.forEach { o ->
                        IosMenuItem(label(o), checked = o == selected, onClick = {
                            open = false
                            onSelect(o)
                        })
                    }
                }
            }
        },
    )
}

/**
 * 分组表单里的一行输入框（iOS 表单式：没有边框，占位文字即标签）。[label] 不为空时左侧显示固定宽度的标签。
 */
@Composable
fun FieldRow(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
    label: String? = null,
    secure: Boolean = false,
    enabled: Boolean = true,
    singleLine: Boolean = true,
    minLines: Int = 1,
    textStyle: TextStyle = Galaxy.type.body,
    keyboardOptions: androidx.compose.foundation.text.KeyboardOptions = androidx.compose.foundation.text.KeyboardOptions.Default,
    keyboardActions: androidx.compose.foundation.text.KeyboardActions = androidx.compose.foundation.text.KeyboardActions.Default,
    /** 加在输入框本身上（如 focusRequester） */
    fieldModifier: Modifier = Modifier,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    Row(
        modifier.separatorInset(PageMargin).fillMaxWidth().heightIn(min = 48.dp).padding(start = PageMargin, end = PageMargin - 4.dp, top = 6.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (label != null) {
            Text(label, style = Galaxy.type.body, color = Galaxy.colors.label, maxLines = 1, modifier = Modifier.width(104.dp))
        }
        IosTextField(
            value, onValueChange,
            modifier = Modifier.weight(1f).then(fieldModifier),
            placeholder = placeholder,
            secure = secure,
            filled = false,
            enabled = enabled,
            singleLine = singleLine,
            minLines = minLines,
            textStyle = textStyle,
            keyboardOptions = keyboardOptions,
            keyboardActions = keyboardActions,
            trailing = trailing,
        )
    }
}

/** 表单下方的红色错误提示。 */
@Composable
fun FormError(text: String, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth().padding(horizontal = PageMargin + 4.dp, vertical = 4.dp), verticalAlignment = Alignment.Top) {
        Icon(cn.lemonit.galaxy.ui.icons.Lucide.TriangleAlert, null, tint = Galaxy.colors.red, modifier = Modifier.size(16.dp).padding(top = 1.dp))
        Spacer(Modifier.width(8.dp))
        Text(text, style = Galaxy.type.footnote, color = Galaxy.colors.red)
    }
}
