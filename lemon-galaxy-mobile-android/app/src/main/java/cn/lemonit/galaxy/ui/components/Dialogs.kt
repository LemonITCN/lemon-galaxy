package cn.lemonit.galaxy.ui.components

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntRect
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Popup
import androidx.compose.ui.window.PopupPositionProvider
import androidx.compose.ui.window.PopupProperties
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.GalaxyColors
import cn.lemonit.galaxy.ui.theme.LocalGalaxyColors
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow

// ---------------- 提示框 ----------------

enum class AlertRole { Default, Preferred, Cancel, Destructive }

/** [loading] 时按钮显示转圈（如提交中）。 */
class AlertAction(val text: String, val role: AlertRole = AlertRole.Default, val enabled: Boolean = true, val loading: Boolean = false, val onClick: () -> Unit)

/** 浮层（提示框、面板）里用的抬高一层的配色：深色模式下底色与卡片都更亮一级。 */
fun GalaxyColors.elevatedVariant(): GalaxyColors = if (isDark) {
    copy(groupedBackground = Color(0xFF1C1C1E), background = Color(0xFF1C1C1E), cell = Color(0xFF2C2C2E), cellPressed = Color(0xFF3A3A3C), elevated = Color(0xFF3A3A3C))
} else {
    copy(groupedBackground = Color(0xFFF2F2F7), cell = Color.White)
}

/**
 * iOS 26 提示框：大圆角卡片，标题与说明左对齐，按钮是并排（三个以上或文字太长时竖排）的胶囊。
 * [content] 放在说明下面（输入框等）。
 */
@Composable
fun IosAlert(
    onDismissRequest: () -> Unit,
    title: String?,
    message: String? = null,
    actions: List<AlertAction>,
    dismissOnOutside: Boolean = true,
    icon: (@Composable () -> Unit)? = null,
    content: (@Composable ColumnScope.() -> Unit)? = null,
) {
    Dialog(
        onDismissRequest = onDismissRequest,
        properties = DialogProperties(usePlatformDefaultWidth = false, dismissOnClickOutside = dismissOnOutside),
    ) {
        CompositionLocalProvider(LocalGalaxyColors provides Galaxy.colors.elevatedVariant()) {
            val c = Galaxy.colors
            val shape = RoundedCornerShape(32.dp)
            Column(
                Modifier
                    .padding(horizontal = 28.dp)
                    .widthIn(max = 340.dp)
                    .fillMaxWidth()
                    .imePadding()
                    .shadow(24.dp, shape, ambientColor = Color.Black.copy(alpha = 0.35f), spotColor = Color.Black.copy(alpha = 0.35f))
                    .clip(shape)
                    .background(if (c.isDark) Color(0xFF2C2C2E) else Color.White)
                    .padding(start = 22.dp, end = 22.dp, top = 22.dp, bottom = 18.dp),
            ) {
                Column(Modifier.weight(1f, fill = false).verticalScroll(rememberScrollState())) {
                    if (icon != null) {
                        icon()
                        Spacer(Modifier.height(12.dp))
                    }
                    if (title != null) Text(title, style = Galaxy.type.headline, color = c.label)
                    if (message != null) {
                        if (title != null) Spacer(Modifier.height(6.dp))
                        Text(message, style = Galaxy.type.subheadline, color = c.label.copy(alpha = 0.85f))
                    }
                    if (content != null) {
                        Spacer(Modifier.height(14.dp))
                        content()
                    }
                }
                Spacer(Modifier.height(20.dp))
                val stacked = actions.size > 2 || actions.any { it.text.length > 12 }
                val ordered = if (stacked) actions.sortedBy { if (it.role == AlertRole.Cancel) 1 else 0 } else actions.sortedBy { if (it.role == AlertRole.Cancel) 0 else 1 }
                if (stacked) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        ordered.forEach { AlertButton(it, Modifier.fillMaxWidth()) }
                    }
                } else {
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        ordered.forEach { AlertButton(it, Modifier.weight(1f)) }
                    }
                }
            }
        }
    }
}

@Composable
private fun AlertButton(a: AlertAction, modifier: Modifier) {
    IosButton(
        text = a.text,
        onClick = a.onClick,
        modifier = modifier,
        enabled = a.enabled,
        loading = a.loading,
        size = ButtonSize.Large,
        style = when (a.role) {
            AlertRole.Preferred -> ButtonStyle.Filled
            AlertRole.Destructive -> ButtonStyle.DestructiveGray
            AlertRole.Cancel -> ButtonStyle.Neutral
            AlertRole.Default -> ButtonStyle.Gray
        },
    )
}

@Composable
fun ConfirmDialog(
    title: String,
    message: String?,
    confirmText: String,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
    destructive: Boolean = false,
) {
    IosAlert(
        onDismissRequest = onDismiss,
        title = title,
        message = message,
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(confirmText, if (destructive) AlertRole.Destructive else AlertRole.Preferred) {
                onConfirm()
                onDismiss()
            },
        ),
    )
}

@Composable
fun TextInputDialog(
    title: String,
    label: String,
    initial: String = "",
    confirmText: String = stringResource(R.string.ok),
    validate: (String) -> String? = { if (it.isBlank()) "" else null },
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    var value by remember { mutableStateOf(initial) }
    val error = validate(value)
    IosAlert(
        onDismissRequest = onDismiss,
        title = title,
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(confirmText, AlertRole.Preferred, enabled = error == null) {
                onConfirm(value.trim())
                onDismiss()
            },
        ),
    ) {
        IosTextField(value, { value = it }, placeholder = label, isError = !error.isNullOrEmpty(), modifier = Modifier.fillMaxWidth())
        if (!error.isNullOrEmpty()) {
            Text(error, style = Galaxy.type.footnote, color = Galaxy.colors.red, modifier = Modifier.padding(start = 6.dp, top = 6.dp))
        }
    }
}

// ---------------- 底部面板 ----------------

/**
 * iOS 26 面板：从底部升起、四边留空的大圆角卡片，顶部有小把手；
 * 有 [title] 时显示居中标题与左上关闭按钮。里面的颜色自动用抬高一层的配色。
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun IosSheet(
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    title: String? = null,
    showClose: Boolean = title != null,
    onConfirm: (() -> Unit)? = null,
    confirmEnabled: Boolean = true,
    confirmBusy: Boolean = false,
    /** 确认是删除这类危险操作时，确认勾用红色 */
    confirmDestructive: Boolean = false,
    content: @Composable ColumnScope.() -> Unit,
) {
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val outer = Galaxy.colors
    ModalBottomSheet(
        onDismissRequest = onDismissRequest,
        sheetState = sheetState,
        shape = RectangleShape,
        containerColor = Color.Transparent,
        contentColor = outer.label,
        tonalElevation = 0.dp,
        scrimColor = Color.Black.copy(alpha = if (outer.isDark) 0.5f else 0.25f),
        dragHandle = null,
        contentWindowInsets = { WindowInsets(0) },
    ) {
        CompositionLocalProvider(LocalGalaxyColors provides outer.elevatedVariant()) {
            val c = Galaxy.colors
            val shape = RoundedCornerShape(34.dp)
            // 面板里有输入框时键盘弹起把面板顶上去（取导航栏与键盘中较高的那个）
            val nav = WindowInsets.navigationBars.union(WindowInsets.ime).asPaddingValues().calculateBottomPadding()
            Column(
                modifier
                    .padding(start = 8.dp, end = 8.dp, bottom = 8.dp + nav)
                    .fillMaxWidth()
                    .shadow(18.dp, shape, ambientColor = Color.Black.copy(alpha = 0.25f), spotColor = Color.Black.copy(alpha = 0.25f))
                    .clip(shape)
                    .background(c.groupedBackground),
            ) {
                Box(Modifier.fillMaxWidth().padding(top = 6.dp), contentAlignment = Alignment.Center) {
                    Box(Modifier.size(36.dp, 5.dp).clip(CircleShape).background(c.tertiaryLabel))
                }
                if (title != null || showClose || onConfirm != null) {
                    Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 14.dp), contentAlignment = Alignment.Center) {
                        if (title != null) {
                            Text(title, style = Galaxy.type.headline, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 52.dp))
                        }
                        // 表单面板（iOS 26）：左上关闭、右上强调色的确认勾；普通面板只有左上关闭
                        // （与 iOS 端 toolbar 的 cancellationAction 位置一致）
                        if (onConfirm != null) {
                            CircleIconButton(
                                Glyphs.XMark, stringResource(R.string.cancel), onDismissRequest,
                                modifier = Modifier.align(Alignment.CenterStart), size = 36.dp, iconSize = 14.dp,
                            )
                            Box(Modifier.align(Alignment.CenterEnd), contentAlignment = Alignment.Center) {
                                val confirmColor = if (confirmDestructive) c.red else c.accent
                                if (confirmBusy) {
                                    Box(Modifier.size(36.dp).clip(CircleShape).background(confirmColor), contentAlignment = Alignment.Center) {
                                        ActivityIndicator(size = 16.dp, color = c.onAccent)
                                    }
                                } else {
                                    CircleIconButton(
                                        Glyphs.Checkmark, stringResource(R.string.done), onConfirm,
                                        size = 36.dp, iconSize = 16.dp,
                                        tint = if (confirmEnabled) (if (confirmDestructive) Color.White else c.onAccent) else c.tertiaryLabel,
                                        background = if (confirmEnabled) confirmColor else c.tertiaryFill,
                                        enabled = confirmEnabled,
                                    )
                                }
                            }
                        } else if (showClose) {
                            CircleIconButton(
                                Glyphs.XMark, stringResource(R.string.close), onDismissRequest,
                                modifier = Modifier.align(Alignment.CenterStart), size = 36.dp, iconSize = 14.dp,
                            )
                        }
                    }
                } else {
                    Spacer(Modifier.height(10.dp))
                }
                content()
            }
        }
    }
}

// ---------------- 菜单 ----------------

/** iOS 26 弹出菜单：大圆角浮层，文字在左、图标在右，没有逐项分隔线（分组之间用 [IosMenuDivider]）。 */
@Composable
fun IosMenu(
    expanded: Boolean,
    onDismissRequest: () -> Unit,
    modifier: Modifier = Modifier,
    offset: DpOffset = DpOffset(0.dp, 6.dp),
    width: Dp = 250.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val c = Galaxy.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismissRequest,
        modifier = modifier.width(width),
        offset = offset,
        shape = RoundedCornerShape(22.dp),
        containerColor = if (c.isDark) Color(0xFF2C2C2E) else Color(0xFFFAFAFA),
        tonalElevation = 0.dp,
        shadowElevation = 18.dp,
        border = BorderStroke(0.5.dp, if (c.isDark) Color.White.copy(alpha = 0.10f) else Color.Black.copy(alpha = 0.06f)),
    ) {
        content()
    }
}

@Composable
fun IosMenuItem(
    text: String,
    onClick: () -> Unit,
    icon: ImageVector? = null,
    destructive: Boolean = false,
    checked: Boolean? = null,
    enabled: Boolean = true,
    subtitle: String? = null,
) {
    val c = Galaxy.colors
    val color = if (destructive) c.red else c.label
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .heightIn(min = 44.dp)
            .padding(horizontal = 16.dp, vertical = 8.dp)
            .alpha(if (enabled) 1f else 0.4f),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (checked != null) {
            Box(Modifier.width(26.dp)) {
                if (checked) Icon(Glyphs.Checkmark, null, tint = color, modifier = Modifier.size(16.dp))
            }
        }
        Column(Modifier.weight(1f)) {
            Text(text, style = Galaxy.type.body, color = color, maxLines = 2, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) Text(subtitle, style = Galaxy.type.footnote, color = c.secondaryLabel, maxLines = 2)
        }
        if (icon != null) {
            Spacer(Modifier.width(12.dp))
            Icon(icon, null, tint = color, modifier = Modifier.size(20.dp))
        }
    }
}

/** 菜单里的分组间隔。 */
@Composable
fun IosMenuDivider() {
    Box(Modifier.fillMaxWidth().padding(vertical = 4.dp).height(6.dp).background(Galaxy.colors.quaternaryFill))
}

/** 菜单里的小标题。 */
@Composable
fun IosMenuHeader(text: String) {
    Text(text, style = Galaxy.type.footnote, color = Galaxy.colors.secondaryLabel, modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = 4.dp))
}

// ---------------- 顶部提示 ----------------

/**
 * 依次显示 [messages] 里的提示：顶部居中的玻璃胶囊，左侧成功绿勾 / 出错红叹号（与 iOS 端一致）；
 * 普通提示停 2.6 秒，出错停 4.5 秒，多条排队；点一下收起。
 */
@Composable
fun ToastHost(messages: Flow<cn.lemonit.galaxy.app.ToastMessage>, modifier: Modifier = Modifier) {
    var current by remember { mutableStateOf<cn.lemonit.galaxy.app.ToastMessage?>(null) }
    var shown by remember { mutableStateOf(false) }
    LaunchedEffect(messages) {
        messages.collect { m ->
            current = m
            shown = true
            val end = System.currentTimeMillis() + if (m.error) 4500 else 2600
            while (shown && System.currentTimeMillis() < end) delay(100)
            shown = false
            delay(250)
        }
    }
    val c = Galaxy.colors
    Box(modifier.fillMaxWidth().statusBarsPadding().padding(top = 6.dp, start = 24.dp, end = 24.dp), contentAlignment = Alignment.TopCenter) {
        AnimatedVisibility(
            visible = shown,
            enter = slideInVertically(tween(320)) { -it } + fadeIn(tween(200)) + scaleIn(initialScale = 0.9f),
            exit = slideOutVertically(tween(260)) { -it } + fadeOut(tween(200)),
        ) {
            val m = current
            Row(
                Modifier
                    .widthIn(max = 440.dp)
                    .glass(RoundedCornerShape(26.dp), GlassWeight.Thick, state = null, elevation = 14.dp)
                    .clickable { shown = false }
                    .padding(start = 14.dp, end = 18.dp, top = 12.dp, bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (m != null) {
                    CircleGlyph(if (m.error) Glyphs.Exclamation else Glyphs.Checkmark, if (m.error) c.red else c.green, size = 22.dp)
                    Spacer(Modifier.width(10.dp))
                }
                Text(
                    m?.text.orEmpty(),
                    style = Galaxy.type.subheadline.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium),
                    color = c.label,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

// ---------------- 说明气泡 ----------------

/** 小 i 图标：点开显示说明气泡（界面上不铺说明文字）。 */
@Composable
fun InfoButton(text: String, modifier: Modifier = Modifier, size: Dp = 18.dp, tint: Color = Galaxy.colors.tertiaryLabel) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        Icon(
            Lucide.Info,
            contentDescription = stringResource(R.string.info),
            tint = tint,
            modifier = Modifier
                .clip(CircleShape)
                .clickable { open = true }
                .padding(5.dp)
                .size(size),
        )
        if (open) {
            Popup(popupPositionProvider = BelowAnchor, onDismissRequest = { open = false }, properties = PopupProperties(focusable = true)) {
                CompositionLocalProvider(LocalGalaxyColors provides Galaxy.colors.elevatedVariant()) {
                    Text(
                        text,
                        style = Galaxy.type.subheadline,
                        color = Galaxy.colors.label,
                        modifier = Modifier
                            .padding(horizontal = 12.dp, vertical = 4.dp)
                            .widthIn(max = 320.dp)
                            .glass(RoundedCornerShape(20.dp), GlassWeight.Thick, state = null, elevation = 16.dp)
                            .padding(horizontal = 16.dp, vertical = 13.dp),
                    )
                }
            }
        }
    }
}

/** 弹在锚点下方、左右不出屏幕。 */
private object BelowAnchor : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val x = (anchorBounds.center.x - popupContentSize.width / 2).coerceIn(0, (windowSize.width - popupContentSize.width).coerceAtLeast(0))
        val below = anchorBounds.bottom
        val y = if (below + popupContentSize.height <= windowSize.height) below else (anchorBounds.top - popupContentSize.height).coerceAtLeast(0)
        return IntOffset(x, y)
    }
}
