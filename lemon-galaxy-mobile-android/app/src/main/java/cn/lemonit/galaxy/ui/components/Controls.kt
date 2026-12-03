package cn.lemonit.galaxy.ui.components

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.sin

// ---------------- 开关 ----------------

/** iOS 开关：绿色胶囊轨道 + 带阴影的白色圆钮。 */
@Composable
fun IosSwitch(checked: Boolean, onCheckedChange: ((Boolean) -> Unit)?, modifier: Modifier = Modifier, enabled: Boolean = true) {
    val c = Galaxy.colors
    val track by animateColorAsState(if (checked) c.green else c.fill, tween(200), label = "switch-track")
    val x by animateDpAsState(if (checked) 22.dp else 0.dp, spring(dampingRatio = 0.72f, stiffness = 520f), label = "switch-knob")
    val toggle = if (onCheckedChange != null) {
        Modifier.toggleable(
            value = checked,
            enabled = enabled,
            role = Role.Switch,
            interactionSource = remember { MutableInteractionSource() },
            indication = null,
            onValueChange = onCheckedChange,
        )
    } else {
        Modifier
    }
    Box(
        modifier
            .then(toggle)
            .alpha(if (enabled) 1f else 0.45f)
            .size(51.dp, 31.dp)
            .clip(CircleShape)
            .background(track)
            .padding(2.dp),
    ) {
        Box(
            Modifier
                .offset(x = x)
                .size(27.dp)
                .shadow(2.5.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.3f), spotColor = Color.Black.copy(alpha = 0.3f))
                .background(Color.White, CircleShape),
        )
    }
}

// ---------------- 分段控件 ----------------

/** iOS 26 分段控件：胶囊轨道里一个会滑动的胶囊滑块。 */
@Composable
fun SegmentedControl(
    options: List<String>,
    selectedIndex: Int,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
    height: Dp = 34.dp,
    enabled: Boolean = true,
) {
    val c = Galaxy.colors
    val n = options.size.coerceAtLeast(1)
    val pos by animateFloatAsState(selectedIndex.coerceAtLeast(0).toFloat(), spring(dampingRatio = 0.8f, stiffness = 600f), label = "segment")
    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(height)
            .clip(CircleShape)
            .background(c.tertiaryFill)
            .padding(2.dp)
            .alpha(if (enabled) 1f else 0.5f),
    ) {
        val w = maxWidth / n
        if (selectedIndex >= 0) {
            Box(
                Modifier
                    .offset(x = w * pos)
                    .width(w)
                    .fillMaxHeight()
                    .shadow(3.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.18f), spotColor = Color.Black.copy(alpha = 0.18f))
                    .background(if (c.isDark) Color(0xFF636366) else Color.White, CircleShape),
            )
        }
        Row(Modifier.fillMaxSize()) {
            options.forEachIndexed { i, label ->
                val selected = i == selectedIndex
                Box(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .clip(CircleShape)
                        .clickable(enabled = enabled, interactionSource = remember { MutableInteractionSource() }, indication = null, role = Role.Tab) { onSelect(i) },
                    contentAlignment = Alignment.Center,
                ) {
                    // 放不下时像 iOS 一样缩小字号（最小 10sp），不截断
                    androidx.compose.foundation.text.BasicText(
                        label,
                        style = (if (selected) Galaxy.type.footnoteEmphasized else Galaxy.type.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium)).copy(color = c.label),
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        autoSize = androidx.compose.foundation.text.TextAutoSize.StepBased(minFontSize = 10.sp, maxFontSize = Galaxy.type.footnote.fontSize, stepSize = 0.5.sp),
                        modifier = Modifier.padding(horizontal = 6.dp),
                    )
                }
            }
        }
    }
}

// ---------------- 按钮 ----------------

enum class ButtonStyle {
    /** 强调色实心胶囊（主要操作） */
    Filled,

    /** 强调色浅底 + 强调色文字 */
    Tinted,

    /** 灰底 + 强调色文字 */
    Gray,

    /** 灰底 + 正文色文字 */
    Neutral,

    /** 只有强调色文字 */
    Plain,

    /** 红色实心 */
    Destructive,

    /** 灰底 + 红字 */
    DestructiveGray,
}

enum class ButtonSize(val height: Dp, val hPad: Dp, val icon: Dp) { Large(50.dp, 22.dp, 20.dp), Medium(40.dp, 18.dp, 18.dp), Small(32.dp, 14.dp, 16.dp), Mini(28.dp, 11.dp, 14.dp) }

/** iOS 按钮：胶囊形，按下变淡并略缩小，没有水波纹。 */
@Composable
fun IosButton(
    text: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    style: ButtonStyle = ButtonStyle.Filled,
    size: ButtonSize = ButtonSize.Large,
    enabled: Boolean = true,
    loading: Boolean = false,
    icon: ImageVector? = null,
    fullWidth: Boolean = size == ButtonSize.Large,
) {
    val c = Galaxy.colors
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val active = enabled && !loading
    val (bg, fg) = when {
        !enabled -> c.tertiaryFill to c.tertiaryLabel
        else -> when (style) {
            ButtonStyle.Filled -> c.accent to c.onAccent
            ButtonStyle.Tinted -> c.accent.copy(alpha = if (c.isDark) 0.24f else 0.14f) to c.accent
            ButtonStyle.Gray -> c.tertiaryFill to c.accent
            ButtonStyle.Neutral -> c.tertiaryFill to c.label
            ButtonStyle.Plain -> Color.Transparent to c.accent
            ButtonStyle.Destructive -> c.red to Color.White
            ButtonStyle.DestructiveGray -> c.tertiaryFill to c.red
        }
    }
    val textStyle = when (size) {
        ButtonSize.Large -> Galaxy.type.headline
        ButtonSize.Medium -> Galaxy.type.subheadlineEmphasized
        ButtonSize.Small -> Galaxy.type.footnoteEmphasized
        ButtonSize.Mini -> Galaxy.type.caption1Emphasized
    }
    Row(
        modifier
            .then(if (fullWidth) Modifier.fillMaxWidth() else Modifier)
            .heightIn(min = size.height)
            .scale(if (pressed && active) 0.97f else 1f)
            .clip(CircleShape)
            .background(bg)
            .clickable(enabled = active, interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
            .alpha(if (pressed && active) 0.7f else 1f)
            .padding(horizontal = if (style == ButtonStyle.Plain) 6.dp else size.hPad),
        horizontalArrangement = Arrangement.Center,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (loading) {
            ActivityIndicator(size = size.icon, color = fg)
            Spacer(Modifier.width(8.dp))
        } else if (icon != null) {
            Icon(icon, null, tint = fg, modifier = Modifier.size(size.icon))
            if (text.isNotEmpty()) Spacer(Modifier.width(6.dp))
        }
        if (text.isNotEmpty()) {
            Text(text, style = textStyle, color = fg, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
        }
    }
}

/** 圆形图标按钮（不带玻璃）：灰底或透明底，用于面板里的关闭、加减等。 */
@Composable
fun CircleIconButton(
    icon: ImageVector,
    contentDescription: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    size: Dp = 30.dp,
    iconSize: Dp = size * 0.5f,
    tint: Color = Galaxy.colors.secondaryLabel,
    background: Color = Galaxy.colors.tertiaryFill,
    enabled: Boolean = true,
) {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    Box(
        modifier
            .size(size)
            .clip(CircleShape)
            .background(background)
            .clickable(enabled = enabled, interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
            .alpha(if (!enabled) 0.35f else if (pressed) 0.55f else 1f)
            .semantics { if (contentDescription != null) this.contentDescription = contentDescription },
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(iconSize))
    }
}

/** 实心圆里放一个字形（checkmark.circle.fill、xmark.circle.fill 这类）。 */
@Composable
fun CircleGlyph(icon: ImageVector, background: Color, modifier: Modifier = Modifier, size: Dp = 22.dp, tint: Color = Color.White, iconScale: Float = 0.58f) {
    Box(modifier.size(size).clip(CircleShape).background(background), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(size * iconScale))
    }
}

/** 列表多选用的圆形勾选框（iOS 编辑模式的样子）。 */
@Composable
fun CheckCircle(checked: Boolean, modifier: Modifier = Modifier, size: Dp = 22.dp) {
    val c = Galaxy.colors
    if (checked) {
        CircleGlyph(Glyphs.Checkmark, c.accent, modifier, size, tint = c.onAccent, iconScale = 0.56f)
    } else {
        Canvas(modifier.size(size)) {
            drawCircle(c.tertiaryLabel, radius = this.size.minDimension / 2 - 1.dp.toPx(), style = androidx.compose.ui.graphics.drawscope.Stroke(1.5.dp.toPx()))
        }
    }
}

// ---------------- 筛选胶囊 ----------------

/** 筛选用的胶囊（选中：强调色实心）。 */
@Composable
fun FilterPill(text: String, selected: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, iconTint: Color? = null) {
    val c = Galaxy.colors
    Row(
        modifier
            .height(32.dp)
            .clip(CircleShape)
            .background(if (selected) c.accent else c.tertiaryFill)
            .clickable(onClick = onClick)
            .padding(horizontal = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            Icon(icon, null, tint = if (selected) c.onAccent else iconTint ?: c.label, modifier = Modifier.size(15.dp))
            Spacer(Modifier.width(5.dp))
        }
        Text(text, style = Galaxy.type.subheadline.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium), color = if (selected) c.onAccent else c.label, maxLines = 1)
    }
}

// ---------------- 输入框 ----------------

/**
 * iOS 输入框。[filled] 为真时是圆角灰底的独立输入框；为假时没有底，放在分组列表的行里。
 * [secure] 为真时是密码框，右侧带显示 / 隐藏切换。
 */
@Composable
fun IosTextField(
    value: String,
    onValueChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    leadingIcon: ImageVector? = null,
    secure: Boolean = false,
    filled: Boolean = true,
    singleLine: Boolean = true,
    minLines: Int = 1,
    maxLines: Int = if (singleLine) 1 else Int.MAX_VALUE,
    enabled: Boolean = true,
    isError: Boolean = false,
    textStyle: TextStyle = Galaxy.type.body,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    visualTransformation: VisualTransformation = VisualTransformation.None,
    textAlign: TextAlign = TextAlign.Start,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    var reveal by remember { mutableStateOf(false) }
    val c = Galaxy.colors
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        enabled = enabled,
        singleLine = singleLine,
        minLines = minLines,
        maxLines = maxLines,
        textStyle = textStyle.copy(color = if (enabled) c.label else c.secondaryLabel, textAlign = textAlign),
        cursorBrush = SolidColor(c.accent),
        keyboardOptions = if (secure) keyboardOptions.copy(keyboardType = KeyboardType.Password, autoCorrectEnabled = false) else keyboardOptions,
        keyboardActions = keyboardActions,
        visualTransformation = if (secure && !reveal) PasswordVisualTransformation() else visualTransformation,
        modifier = modifier,
        decorationBox = { inner ->
            FieldFrame(filled, isError, singleLine, leadingIcon, placeholder.takeIf { value.isEmpty() }, textStyle, textAlign, inner) {
                if (secure) {
                    Icon(
                        if (reveal) Lucide.EyeOff else Lucide.Eye,
                        stringResource(if (reveal) R.string.login_hide_password else R.string.login_show_password),
                        tint = c.tertiaryLabel,
                        modifier = Modifier.size(34.dp).clip(CircleShape).clickable { reveal = !reveal }.padding(7.dp),
                    )
                }
                trailing?.invoke(this)
            }
        },
    )
}

/** [IosTextField] 的 TextFieldValue 版本（需要控制光标位置时用）。 */
@Composable
fun IosTextField(
    value: TextFieldValue,
    onValueChange: (TextFieldValue) -> Unit,
    modifier: Modifier = Modifier,
    placeholder: String = "",
    filled: Boolean = true,
    singleLine: Boolean = false,
    minLines: Int = 1,
    maxLines: Int = Int.MAX_VALUE,
    enabled: Boolean = true,
    textStyle: TextStyle = Galaxy.type.body,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    keyboardActions: KeyboardActions = KeyboardActions.Default,
    contentPadding: PaddingValues? = null,
    trailing: (@Composable RowScope.() -> Unit)? = null,
) {
    val c = Galaxy.colors
    BasicTextField(
        value = value,
        onValueChange = onValueChange,
        enabled = enabled,
        singleLine = singleLine,
        minLines = minLines,
        maxLines = maxLines,
        textStyle = textStyle.copy(color = c.label),
        cursorBrush = SolidColor(c.accent),
        keyboardOptions = keyboardOptions,
        keyboardActions = keyboardActions,
        modifier = modifier,
        decorationBox = { inner ->
            FieldFrame(filled, false, singleLine, null, placeholder.takeIf { value.text.isEmpty() }, textStyle, TextAlign.Start, inner, contentPadding) {
                trailing?.invoke(this)
            }
        },
    )
}

@Composable
private fun FieldFrame(
    filled: Boolean,
    isError: Boolean,
    singleLine: Boolean,
    leadingIcon: ImageVector?,
    placeholder: String?,
    textStyle: TextStyle,
    textAlign: TextAlign,
    inner: @Composable () -> Unit,
    contentPadding: PaddingValues? = null,
    trailing: @Composable RowScope.() -> Unit,
) {
    val c = Galaxy.colors
    val shape = RoundedCornerShape(if (singleLine) 14.dp else 16.dp)
    Row(
        Modifier
            .then(
                if (filled) {
                    Modifier
                        .clip(shape)
                        .background(c.tertiaryFill)
                        .then(if (isError) Modifier.background(c.red.copy(alpha = 0.10f)) else Modifier)
                } else {
                    Modifier
                },
            )
            .heightIn(min = if (filled) 48.dp else 24.dp)
            .padding(contentPadding ?: if (filled) PaddingValues(start = 14.dp, end = 6.dp, top = 12.dp, bottom = 12.dp) else PaddingValues(0.dp)),
        verticalAlignment = if (singleLine) Alignment.CenterVertically else Alignment.Top,
    ) {
        if (leadingIcon != null) {
            Icon(leadingIcon, null, tint = c.secondaryLabel, modifier = Modifier.size(19.dp))
            Spacer(Modifier.width(8.dp))
        }
        Box(Modifier.weight(1f).padding(end = if (filled) 8.dp else 0.dp)) {
            if (placeholder != null) {
                Text(
                    placeholder,
                    style = textStyle.copy(textAlign = textAlign),
                    color = c.tertiaryLabel,
                    maxLines = if (singleLine) 1 else Int.MAX_VALUE,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            inner()
        }
        trailing()
    }
}

// ---------------- 滑块 ----------------

/** iOS 滑块：细轨道 + 白色圆钮。[steps] 与 Material Slider 含义相同（中间的刻度数）。 */
@Composable
fun IosSlider(
    value: Float,
    onValueChange: (Float) -> Unit,
    modifier: Modifier = Modifier,
    valueRange: ClosedFloatingPointRange<Float> = 0f..1f,
    steps: Int = 0,
    enabled: Boolean = true,
    onValueChangeFinished: (() -> Unit)? = null,
) {
    val c = Galaxy.colors
    val density = LocalDensity.current
    val span = valueRange.endInclusive - valueRange.start
    val fraction = if (span == 0f) 0f else ((value - valueRange.start) / span).coerceIn(0f, 1f)
    val onChange by rememberUpdatedState(onValueChange)
    val onFinish by rememberUpdatedState(onValueChangeFinished)
    fun snap(f: Float): Float {
        val clamped = f.coerceIn(0f, 1f)
        val v = valueRange.start + clamped * span
        if (steps <= 0) return v
        val stepSize = span / (steps + 1)
        return (valueRange.start + ((v - valueRange.start) / stepSize).roundToInt() * stepSize).coerceIn(valueRange)
    }
    val thumb = 28.dp
    BoxWithConstraints(
        modifier
            .fillMaxWidth()
            .height(36.dp)
            .alpha(if (enabled) 1f else 0.45f)
            .pointerInput(enabled, valueRange, steps) {
                if (!enabled) return@pointerInput
                detectTapGestures { o ->
                    val t = with(density) { thumb.toPx() }
                    onChange(snap((o.x - t / 2) / (size.width - t)))
                    onFinish?.invoke()
                }
            }
            .pointerInput(enabled, valueRange, steps) {
                if (!enabled) return@pointerInput
                detectHorizontalDragGestures(onDragEnd = { onFinish?.invoke() }) { change, _ ->
                    val t = with(density) { thumb.toPx() }
                    onChange(snap((change.position.x - t / 2) / (size.width - t)))
                }
            },
        contentAlignment = Alignment.CenterStart,
    ) {
        val travel = maxWidth - thumb
        Box(Modifier.padding(horizontal = thumb / 2).fillMaxWidth().height(4.dp).clip(CircleShape).background(c.fill))
        Box(Modifier.padding(start = thumb / 2).width(travel * fraction).height(4.dp).clip(CircleShape).background(c.accent))
        Box(
            Modifier
                .offset { IntOffset((travel * fraction).roundToPx(), 0) }
                .size(thumb)
                .shadow(3.dp, CircleShape, ambientColor = Color.Black.copy(alpha = 0.28f), spotColor = Color.Black.copy(alpha = 0.28f))
                .background(Color.White, CircleShape),
        )
    }
}

// ---------------- 进度 ----------------

/** 细线进度条；[progress] 为空时是来回移动的不定进度。 */
@Composable
fun ProgressBar(progress: Float?, modifier: Modifier = Modifier, color: Color = Galaxy.colors.accent, height: Dp = 4.dp) {
    val c = Galaxy.colors
    Box(modifier.fillMaxWidth().height(height).clip(CircleShape).background(c.fill)) {
        if (progress != null) {
            val p by animateFloatAsState(progress.coerceIn(0f, 1f), tween(250), label = "progress")
            Box(Modifier.fillMaxWidth(p).fillMaxHeight().clip(CircleShape).background(color))
        } else {
            val t = rememberInfiniteTransition(label = "progress-indeterminate")
            val x by t.animateFloat(-0.35f, 1f, infiniteRepeatable(tween(1100, easing = LinearEasing), RepeatMode.Restart), label = "x")
            BoxWithConstraints(Modifier.fillMaxSize()) {
                Box(Modifier.offset(x = maxWidth * x).width(maxWidth * 0.35f).fillMaxHeight().clip(CircleShape).background(color))
            }
        }
    }
}

/** iOS 的菊花转圈（八根辐条，逐格变淡）。 */
@Composable
fun ActivityIndicator(modifier: Modifier = Modifier, size: Dp = 20.dp, color: Color = Galaxy.colors.secondaryLabel) {
    val t = rememberInfiniteTransition(label = "spinner")
    val step by t.animateFloat(0f, 8f, infiniteRepeatable(tween(800, easing = LinearEasing)), label = "spinner-step")
    Canvas(modifier.size(size)) {
        val r = this.size.minDimension / 2
        val w = r * 0.19f
        val head = step.toInt()
        for (i in 0 until 8) {
            val angle = (i * 45.0 - 90.0) * PI / 180.0
            val age = ((head - i) % 8 + 8) % 8
            val alpha = 1f - age * 0.1f
            val start = Offset(center.x + (r * 0.48f) * cos(angle).toFloat(), center.y + (r * 0.48f) * sin(angle).toFloat())
            val end = Offset(center.x + (r - w / 2) * cos(angle).toFloat(), center.y + (r - w / 2) * sin(angle).toFloat())
            drawLine(color.copy(alpha = color.alpha * alpha.coerceAtLeast(0.25f)), start, end, strokeWidth = w, cap = StrokeCap.Round)
        }
    }
}

/** 等待中的整页占位：居中的菊花。 */
@Composable
fun LoadingBox(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxSize(), contentAlignment = Alignment.Center) { ActivityIndicator(size = 26.dp) }
}

// ---------------- 角标 ----------------

/** 红色数字角标 / 小红点。 */
@Composable
fun BadgeDot(modifier: Modifier = Modifier, text: String? = null) {
    val c = Galaxy.colors
    if (text == null) {
        Box(modifier.size(9.dp).clip(CircleShape).background(c.red))
    } else {
        Box(modifier.heightIn(min = 18.dp).widthIn(min = 18.dp).clip(CircleShape).background(c.red).padding(horizontal = 5.dp), contentAlignment = Alignment.Center) {
            Text(text, style = Galaxy.type.caption2Emphasized, color = Color.White)
        }
    }
}

/** 一次性旋转动画（刷新按钮点下时转一圈）。 */
@Composable
fun Modifier.spinWhile(active: Boolean): Modifier {
    val angle = remember { Animatable(0f) }
    LaunchedEffect(active) {
        if (active) {
            while (true) {
                angle.animateTo(angle.value + 360f, tween(900, easing = LinearEasing))
            }
        } else {
            angle.snapTo(0f)
        }
    }
    return this.rotate(angle.value)
}
