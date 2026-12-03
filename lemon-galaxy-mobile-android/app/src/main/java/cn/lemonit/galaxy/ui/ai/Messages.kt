package cn.lemonit.galaxy.ui.ai

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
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
import cn.lemonit.galaxy.app.ChatItem
import cn.lemonit.galaxy.app.PLAN_TOOL
import cn.lemonit.galaxy.app.PlanStatus
import cn.lemonit.galaxy.app.ToolPhase
import cn.lemonit.galaxy.app.isSimpleApproval
import cn.lemonit.galaxy.app.parsePlan
import cn.lemonit.galaxy.app.planProgress
import cn.lemonit.galaxy.core.bridge.ContextRef
import cn.lemonit.galaxy.core.bridge.ImageData
import cn.lemonit.galaxy.core.bridge.RiskLevel
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.GlassIconButton
import cn.lemonit.galaxy.ui.components.GlassWeight
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.Pill
import cn.lemonit.galaxy.ui.components.elevatedVariant
import cn.lemonit.galaxy.ui.components.glass
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.LocalGalaxyColors

/** 输出默认最多显示的行数，更多的点「显示全部」。 */
private const val OUTPUT_PREVIEW_LINES = 12

/** 对话里卡片（审批、提问、密码、计划、展开的工具）的底色：白底页面上的浅灰卡片（iOS secondarySystemBackground）。 */
@Composable
internal fun cardColor(): Color = Galaxy.colors.secondaryBackground

/** 卡片里代码框的底色：比卡片再亮一级。 */
@Composable
private fun codeOnCard(): Color = Galaxy.colors.elevated

/** 引用标签：灰底胶囊，图标 + 名称（+ 删除叉）。[detail] 不为空时长按弹出说明气泡（文件的完整路径与所在设备）。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun RefChip(ref: ContextRef, icon: ImageVector, detail: String?, onRemove: (() -> Unit)?, modifier: Modifier = Modifier) {
    val c = Galaxy.colors
    var showDetail by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier
                .heightIn(min = 30.dp)
                .clip(CircleShape)
                .background(c.tertiaryFill)
                .combinedClickable(enabled = detail != null, onLongClick = { showDetail = true }, onClick = {})
                .padding(start = 10.dp, end = if (onRemove != null) 3.dp else 11.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(icon, null, tint = c.secondaryLabel, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(5.dp))
            Text(
                ref.label,
                style = Galaxy.type.footnote.copy(fontWeight = androidx.compose.ui.text.font.FontWeight.Medium),
                color = c.label,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 200.dp),
            )
            if (onRemove != null) {
                Spacer(Modifier.width(2.dp))
                CircleIconButton(
                    Glyphs.XMark, stringResource(R.string.ai_ref_remove), onRemove,
                    size = 24.dp, iconSize = 9.dp, tint = c.secondaryLabel, background = Color.Transparent,
                )
            }
        }
        if (showDetail && detail != null) {
            Popup(popupPositionProvider = AboveAnchor, onDismissRequest = { showDetail = false }, properties = PopupProperties(focusable = true)) {
                CompositionLocalProvider(LocalGalaxyColors provides Galaxy.colors.elevatedVariant()) {
                    Text(
                        detail,
                        style = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                        color = Galaxy.colors.label,
                        modifier = Modifier
                            .padding(horizontal = 12.dp, vertical = 4.dp)
                            .widthIn(max = 320.dp)
                            .glass(RoundedCornerShape(18.dp), GlassWeight.Thick, state = null, elevation = 14.dp)
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                    )
                }
            }
        }
    }
}

/** 弹在锚点上方（放不下时在下方），左右不出屏幕。 */
private object AboveAnchor : PopupPositionProvider {
    override fun calculatePosition(anchorBounds: IntRect, windowSize: IntSize, layoutDirection: LayoutDirection, popupContentSize: IntSize): IntOffset {
        val x = (anchorBounds.center.x - popupContentSize.width / 2).coerceIn(0, (windowSize.width - popupContentSize.width).coerceAtLeast(0))
        val above = anchorBounds.top - popupContentSize.height
        val y = if (above >= 0) above else anchorBounds.bottom
        return IntOffset(x, y)
    }
}

/** 用户消息：靠右的强调色气泡（iOS 信息 App 式），引用标签在气泡上方；文字可选中复制。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun UserMessage(item: ChatItem.User, refIcon: (ContextRef) -> ImageVector, refDetail: (ContextRef) -> String?) {
    val c = Galaxy.colors
    Column(Modifier.fillMaxWidth().padding(start = 52.dp), horizontalAlignment = Alignment.End) {
        if (item.refs.isNotEmpty()) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                item.refs.forEach { RefChip(it, refIcon(it), refDetail(it), null) }
            }
            if (item.text.isNotEmpty()) Spacer(Modifier.height(6.dp))
        }
        if (item.text.isNotEmpty()) {
            SelectionContainer {
                Text(
                    item.text,
                    style = Galaxy.type.body,
                    color = c.onAccent,
                    modifier = Modifier
                        .widthIn(max = 560.dp)
                        .clip(RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp, bottomEnd = 6.dp, bottomStart = 20.dp))
                        .background(c.accent)
                        .padding(horizontal = 14.dp, vertical = 9.dp),
                )
            }
        }
    }
}

/** 模型回复：不用气泡、占满宽度；上方一行可折叠的思考过程。文字可选中复制。 */
@Composable
fun AssistantMessage(item: ChatItem.Assistant) {
    val c = Galaxy.colors
    var showThinking by remember { mutableStateOf(false) }
    val thinkingNow = item.streaming && item.text.isEmpty()
    Column(Modifier.fillMaxWidth()) {
        if (!item.thinking.isNullOrBlank()) {
            Row(
                Modifier.clip(CircleShape).clickable { showThinking = !showThinking }.padding(vertical = 5.dp, horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (thinkingNow) ActivityIndicator(size = 14.dp) else Icon(Lucide.Lightbulb, null, tint = c.secondaryLabel, modifier = Modifier.size(15.dp))
                Spacer(Modifier.width(6.dp))
                Text(
                    stringResource(if (thinkingNow) R.string.ai_thinking_now else R.string.ai_thinking),
                    style = Galaxy.type.footnoteEmphasized,
                    color = c.secondaryLabel,
                )
                Spacer(Modifier.width(4.dp))
                Icon(if (showThinking) Glyphs.ChevronUp else Glyphs.ChevronDown, null, tint = c.tertiaryLabel, modifier = Modifier.size(11.dp))
            }
            if (showThinking) {
                Row(Modifier.height(IntrinsicSize.Min).padding(start = 8.dp, top = 4.dp, bottom = 8.dp)) {
                    Box(Modifier.width(3.dp).fillMaxHeight().clip(CircleShape).background(c.fill))
                    Spacer(Modifier.width(10.dp))
                    SelectionContainer {
                        Text(item.thinking, style = Galaxy.type.subheadline, color = c.secondaryLabel)
                    }
                }
            }
        }
        if (item.text.isNotEmpty()) {
            SelectionContainer { MarkdownText(item.text, streaming = item.streaming) }
        } else if (item.streaming && item.thinking.isNullOrBlank()) {
            TypingIndicator()
        }
    }
}

/** 等模型开口时的小指示（iOS 菊花）。 */
@Composable
fun TypingIndicator() {
    ActivityIndicator(Modifier.padding(vertical = 6.dp, horizontal = 2.dp), size = 18.dp)
}

/** 工具调用：需要确认时是醒目的卡片，任务清单是勾选清单，否则是一行紧凑的条目（点击展开）。[latestPlan] 为这一轮最后一份任务清单。 */
@Composable
fun ToolEntry(
    item: ChatItem.Tool,
    latestPlan: Boolean,
    onImage: (ImageData) -> Unit,
    onAllowOnce: () -> Unit,
    onAllowSimilar: () -> Unit,
    onDeny: () -> Unit,
    onEdit: () -> Unit,
) {
    if (item.phase == ToolPhase.AWAITING && item.needsApproval) {
        if (isSimpleApproval(item.call.tool)) ConnectCard(item, onAllow = onAllowOnce, onDeny = onDeny) else ApprovalCard(item, onImage, onAllowOnce, onAllowSimilar, onDeny, onEdit)
    } else if (item.call.tool == PLAN_TOOL) {
        PlanCard(item, latestPlan)
    } else {
        ToolRow(item, onImage)
    }
}

@Composable
private fun ToolRow(item: ChatItem.Tool, onImage: (ImageData) -> Unit) {
    val c = Galaxy.colors
    val call = item.call
    var expanded by remember { mutableStateOf(false) }
    val (label, icon) = toolInfo(call.tool)
    val bad = item.phase == ToolPhase.FAILED || item.phase == ToolPhase.DENIED
    val shape = RoundedCornerShape(18.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (expanded) cardColor() else Color.Transparent)
            .animateContentSize(),
    ) {
        Row(
            Modifier.fillMaxWidth().clip(shape).clickable { expanded = !expanded }.padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(26.dp).clip(CircleShape).background(c.tertiaryFill), contentAlignment = Alignment.Center) {
                Icon(icon, null, tint = c.secondaryLabel, modifier = Modifier.size(14.dp))
            }
            Spacer(Modifier.width(10.dp))
            Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    call.summary.ifBlank { label?.let { stringResource(it) } ?: call.tool },
                    style = if (call.tool == "run_command") Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace) else Galaxy.type.subheadline,
                    color = if (bad) c.red else c.secondaryLabel,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (call.targetName.isNotBlank()) {
                    Spacer(Modifier.width(8.dp))
                    Text(
                        call.targetName,
                        style = Galaxy.type.caption1,
                        color = c.tertiaryLabel,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.widthIn(max = 120.dp),
                    )
                }
            }
            Spacer(Modifier.width(8.dp))
            PhaseIcon(item.phase)
            Spacer(Modifier.width(4.dp))
        }
        if (expanded) ToolDetail(item, onImage, Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp, top = 2.dp))
    }
}

/** update_plan 的任务清单：每轮最后一份展开成勾选清单，前面的收成一行摘要（点开可看）。 */
@Composable
private fun PlanCard(item: ChatItem.Tool, latest: Boolean) {
    val c = Galaxy.colors
    val call = item.call
    val plan = remember(call.detail) { parsePlan(call.detail) }
    val (done, total) = planProgress(plan)
    var toggled by remember { mutableStateOf<Boolean?>(null) }
    val expanded = toggled ?: latest
    val shape = RoundedCornerShape(18.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (expanded) cardColor() else Color.Transparent)
            .animateContentSize(),
    ) {
        Row(
            Modifier.fillMaxWidth().clip(shape).clickable { toggled = !expanded }.padding(horizontal = 6.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(Modifier.size(26.dp).clip(CircleShape).background(if (expanded) c.accent.copy(alpha = 0.15f) else c.tertiaryFill), contentAlignment = Alignment.Center) {
                Icon(Lucide.ListChecks, null, tint = if (expanded) c.accent else c.secondaryLabel, modifier = Modifier.size(14.dp))
            }
            Spacer(Modifier.width(10.dp))
            Text(
                if (expanded || call.summary.isBlank()) stringResource(R.string.plan_title) else call.summary,
                style = if (expanded) Galaxy.type.subheadlineEmphasized else Galaxy.type.subheadline,
                color = if (expanded) c.label else c.secondaryLabel,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            Spacer(Modifier.width(8.dp))
            Text("$done/$total", style = Galaxy.type.footnote, color = c.tertiaryLabel)
            Spacer(Modifier.width(6.dp))
            Icon(if (expanded) Glyphs.ChevronUp else Glyphs.ChevronDown, null, tint = c.tertiaryLabel, modifier = Modifier.size(11.dp))
            Spacer(Modifier.width(6.dp))
        }
        if (expanded) {
            Column(Modifier.padding(start = 14.dp, end = 14.dp, bottom = 14.dp, top = 2.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                plan.forEach { p ->
                    Row(verticalAlignment = Alignment.Top) {
                        Box(Modifier.padding(top = 1.dp).size(18.dp), contentAlignment = Alignment.Center) {
                            when (p.status) {
                                PlanStatus.DONE -> CircleGlyph(Glyphs.Checkmark, c.green, size = 18.dp)
                                PlanStatus.IN_PROGRESS -> Icon(Lucide.CircleDot, stringResource(R.string.tool_running), tint = c.accent, modifier = Modifier.size(18.dp))
                                PlanStatus.PENDING -> Icon(Lucide.Circle, null, tint = c.tertiaryLabel, modifier = Modifier.size(18.dp))
                            }
                        }
                        Spacer(Modifier.width(10.dp))
                        Text(
                            p.text,
                            style = if (p.status == PlanStatus.IN_PROGRESS) Galaxy.type.subheadlineEmphasized else Galaxy.type.subheadline,
                            color = if (p.status == PlanStatus.DONE) c.tertiaryLabel else c.label,
                            textDecoration = if (p.status == PlanStatus.DONE) TextDecoration.LineThrough else null,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun PhaseIcon(phase: ToolPhase) {
    val c = Galaxy.colors
    Box(Modifier.size(18.dp), contentAlignment = Alignment.Center) {
        when (phase) {
            ToolPhase.AWAITING, ToolPhase.RUNNING -> ActivityIndicator(size = 15.dp)
            ToolPhase.DONE -> CircleGlyph(Glyphs.Checkmark, c.green, size = 17.dp)
            ToolPhase.FAILED -> CircleGlyph(Glyphs.Exclamation, c.red, size = 17.dp)
            ToolPhase.DENIED -> Icon(Lucide.Ban, stringResource(R.string.tool_denied), tint = c.red, modifier = Modifier.size(17.dp))
        }
    }
}

/** 展开后的内容：完整命令或参数、理由、风险原因、输出、截图。 */
@Composable
private fun ToolDetail(item: ChatItem.Tool, onImage: (ImageData) -> Unit, modifier: Modifier = Modifier) {
    val c = Galaxy.colors
    val call = item.call
    Column(modifier, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (call.detail.isNotBlank()) CodeBox(call.detail)
        if (call.modelReason.isNotBlank()) LabeledLine(stringResource(R.string.tool_model_reason), call.modelReason)
        if (call.risk != RiskLevel.READ) {
            LabeledLine(
                stringResource(R.string.tool_risk),
                (listOf(stringResource(riskLabel(call.risk))) + call.riskReasons).joinToString("  ·  "),
                riskColor(call.risk),
            )
        }
        item.result?.summary?.takeIf { it.isNotBlank() }?.let {
            val bad = item.phase == ToolPhase.FAILED || item.phase == ToolPhase.DENIED
            LabeledLine(stringResource(R.string.tool_result), it, if (bad) c.red else c.secondaryLabel)
        }
        val output = item.output.trimEnd()
        if (output.isNotEmpty()) OutputBox(output)
        val img = item.result?.image ?: call.image
        Thumbnail(img, onImage)
    }
}

@Composable
private fun Thumbnail(img: ImageData?, onImage: (ImageData) -> Unit) {
    val bmp = rememberBitmap(img) ?: return
    Image(
        bmp, stringResource(R.string.image_viewer),
        contentScale = ContentScale.Crop,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 170.dp)
            .clip(RoundedCornerShape(14.dp))
            .border(0.5.dp, Galaxy.colors.separator, RoundedCornerShape(14.dp))
            .clickable { onImage(img!!) },
    )
}

@Composable
private fun CodeBox(text: String, color: Color = Galaxy.colors.label) {
    SelectionContainer {
        Text(
            text,
            style = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace, letterSpacing = androidx.compose.ui.unit.TextUnit.Unspecified),
            color = color,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(codeOnCard())
                .heightIn(max = 320.dp)
                .horizontalScroll(rememberScrollState())
                .padding(12.dp),
        )
    }
}

@Composable
private fun OutputBox(output: String) {
    var all by remember { mutableStateOf(false) }
    val lines = output.lines()
    val cut = !all && lines.size > OUTPUT_PREVIEW_LINES
    Column {
        CodeBox(if (cut) lines.take(OUTPUT_PREVIEW_LINES).joinToString("\n") else output, Galaxy.colors.secondaryLabel)
        if (lines.size > OUTPUT_PREVIEW_LINES) {
            IosButton(
                if (all) stringResource(R.string.tool_hide_output) else stringResource(R.string.tool_show_all, lines.size),
                { all = !all },
                style = ButtonStyle.Plain,
                size = ButtonSize.Small,
                fullWidth = false,
                modifier = Modifier.padding(top = 2.dp),
            )
        }
    }
}

/** 小标题在上、内容在下的一段（iOS 卡片里的写法）。 */
@Composable
private fun LabeledLine(label: String, text: String, color: Color = Galaxy.colors.secondaryLabel) {
    Column {
        Text(label, style = Galaxy.type.caption2Emphasized, color = Galaxy.colors.tertiaryLabel)
        Spacer(Modifier.height(2.dp))
        SelectionContainer { Text(text, style = Galaxy.type.footnote, color = color) }
    }
}

/** 卡片外框：浅灰圆角卡片，[accent] 是描边颜色（审批卡随风险等级）。 */
@Composable
private fun CardFrame(accent: Color?, content: @Composable () -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(cardColor())
            .then(if (accent != null) Modifier.border(1.2.dp, accent.copy(alpha = 0.85f), shape) else Modifier)
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) { content() }
}

/** 卡片头：圆角方块里的图标 + 标题 + 副标题，右侧可放标记。 */
@Composable
private fun CardHeader(icon: ImageVector, color: Color, title: String, subtitle: String?, trailing: @Composable RowScope.() -> Unit = {}) {
    val c = Galaxy.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(34.dp).clip(RoundedCornerShape(10.dp)).background(color.copy(alpha = if (c.isDark) 0.24f else 0.14f)), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = color, modifier = Modifier.size(18.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = Galaxy.type.headline, color = c.label)
            if (!subtitle.isNullOrBlank()) {
                Text(subtitle, style = Galaxy.type.footnote, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        trailing()
    }
}

/** 卡片里的按钮：圆角块，最多两行文字（「本对话内同类都允许」这类长文案在半宽里换行，不截断）。 */
@Composable
private fun CardButton(text: String, style: ButtonStyle, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val c = Galaxy.colors
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val (bg, fg) = when (style) {
        ButtonStyle.Filled -> c.accent to c.onAccent
        ButtonStyle.DestructiveGray -> c.tertiaryFill to c.red
        ButtonStyle.Neutral -> c.tertiaryFill to c.label
        else -> c.tertiaryFill to c.accent
    }
    Box(
        modifier
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(bg)
            .clickable(interactionSource = source, indication = null, role = Role.Button, onClick = onClick)
            .alpha(if (pressed) 0.65f else 1f)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = Galaxy.type.subheadlineEmphasized, color = fg, textAlign = TextAlign.Center, maxLines = 2, overflow = TextOverflow.Ellipsis)
    }
}

/** 需要确认的操作：目标、完整命令 / 改动 / 点击位置、风险与原因、模型理由；按钮 2×2，边框随风险等级。 */
@Composable
private fun ApprovalCard(
    item: ChatItem.Tool,
    onImage: (ImageData) -> Unit,
    onAllowOnce: () -> Unit,
    onAllowSimilar: () -> Unit,
    onDeny: () -> Unit,
    onEdit: () -> Unit,
) {
    val call = item.call
    val color = riskColor(call.risk)
    val (label, icon) = toolInfo(call.tool)
    CardFrame(color) {
        CardHeader(icon, color, label?.let { stringResource(it) } ?: call.tool, call.targetName) {
            Spacer(Modifier.width(8.dp))
            Pill(stringResource(riskLabel(call.risk)), color, filled = true)
        }
        CodeBox(call.detail.ifBlank { call.summary })
        if (call.riskReasons.isNotEmpty()) {
            Row(verticalAlignment = Alignment.Top) {
                Icon(Lucide.TriangleAlert, null, tint = color, modifier = Modifier.padding(top = 1.dp).size(15.dp))
                Spacer(Modifier.width(6.dp))
                Text(call.riskReasons.joinToString("  ·  "), style = Galaxy.type.footnote, color = color)
            }
        }
        if (call.modelReason.isNotBlank()) LabeledLine(stringResource(R.string.tool_model_reason), call.modelReason)
        Thumbnail(call.image, onImage)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                CardButton(stringResource(R.string.approve_once), ButtonStyle.Filled, onAllowOnce, Modifier.weight(1f))
                CardButton(stringResource(R.string.approve_similar), ButtonStyle.Gray, onAllowSimilar, Modifier.weight(1f))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                CardButton(stringResource(R.string.approve_deny), ButtonStyle.DestructiveGray, onDeny, Modifier.weight(1f))
                if (call.tool == "run_command") {
                    CardButton(stringResource(R.string.approve_edit), ButtonStyle.Gray, onEdit, Modifier.weight(1f))
                } else {
                    Spacer(Modifier.weight(1f))
                }
                InfoButton(stringResource(R.string.approve_similar_info))
            }
        }
    }
}

/** use_target：「AI 想连接 某设备」；use_app：标题用摘要「AI 想操作「某应用」」。只有允许与拒绝。 */
@Composable
private fun ConnectCard(item: ChatItem.Tool, onAllow: () -> Unit, onDeny: () -> Unit) {
    val c = Galaxy.colors
    val call = item.call
    CardFrame(c.accent) {
        CardHeader(
            toolInfo(call.tool).second,
            c.accent,
            if (call.tool == "use_target") stringResource(R.string.ai_wants_connect, call.targetName) else call.summary.ifBlank { toolInfo(call.tool).first?.let { stringResource(it) } ?: call.tool },
            null,
        )
        if (call.detail.isNotBlank()) Text(call.detail, style = Galaxy.type.footnote, color = c.secondaryLabel)
        if (call.modelReason.isNotBlank()) LabeledLine(stringResource(R.string.tool_model_reason), call.modelReason)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            CardButton(stringResource(R.string.approve_allow), ButtonStyle.Filled, onAllow, Modifier.weight(1f))
            CardButton(stringResource(R.string.approve_deny), ButtonStyle.DestructiveGray, onDeny, Modifier.weight(1f))
        }
    }
}

/** ask_user：选项按钮 + 自由回答。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun AskCard(item: ChatItem.Ask, onAnswer: (String) -> Unit) {
    val c = Galaxy.colors
    var text by remember { mutableStateOf("") }
    CardFrame(if (item.answer == null) c.accent else null) {
        Row(verticalAlignment = Alignment.Top) {
            CircleGlyph(Glyphs.Question, if (item.answer == null) c.accent else c.gray, Modifier.padding(top = 1.dp), size = 20.dp)
            Spacer(Modifier.width(10.dp))
            SelectionContainer { Text(item.question, style = Galaxy.type.headline, color = c.label) }
        }
        if (item.answer != null) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CircleGlyph(Glyphs.Checkmark, c.green, size = 18.dp)
                Spacer(Modifier.width(8.dp))
                Text(item.answer, style = Galaxy.type.subheadline, color = c.secondaryLabel)
            }
        } else {
            if (item.options.isNotEmpty()) {
                FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    item.options.forEach { o -> IosButton(o, { onAnswer(o) }, style = ButtonStyle.Gray, size = ButtonSize.Medium, fullWidth = false) }
                }
            }
            val send = { if (text.isNotBlank()) onAnswer(text.trim()) }
            Row(verticalAlignment = Alignment.CenterVertically) {
                IosTextField(
                    text, { text = it },
                    placeholder = stringResource(R.string.ask_answer_hint),
                    modifier = Modifier.weight(1f),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { send() }),
                )
                Spacer(Modifier.width(8.dp))
                CircleIconButton(
                    Glyphs.ArrowUp, stringResource(R.string.ai_send), send,
                    size = 36.dp, iconSize = 17.dp,
                    tint = if (text.isNotBlank()) c.onAccent else c.tertiaryLabel,
                    background = if (text.isNotBlank()) c.accent else c.tertiaryFill,
                    enabled = text.isNotBlank(),
                )
            }
        }
    }
}

/** request_secret：卡片里一个不回显的输入框，内容走 provide_secret、不进入消息流。 */
@Composable
fun SecretCard(item: ChatItem.Secret, onSubmit: (CharArray) -> Unit) {
    val c = Galaxy.colors
    var value by remember { mutableStateOf("") }
    CardFrame(if (item.provided) null else c.orange) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(Lucide.LockFill, null, tint = c.orange, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(10.dp))
            Text(item.prompt.ifBlank { stringResource(R.string.secret_title) }, style = Galaxy.type.headline, color = c.label, modifier = Modifier.weight(1f, fill = false))
            InfoButton(stringResource(R.string.secret_info))
        }
        if (item.provided) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                CircleGlyph(Glyphs.Checkmark, c.green, size = 18.dp)
                Spacer(Modifier.width(8.dp))
                Text(stringResource(R.string.secret_provided), style = Galaxy.type.subheadline, color = c.secondaryLabel)
            }
        } else {
            val submit = {
                if (value.isNotEmpty()) {
                    onSubmit(value.toCharArray())
                    value = ""
                }
            }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                IosTextField(
                    value, { value = it },
                    placeholder = stringResource(R.string.secret_hint),
                    secure = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { submit() }),
                    modifier = Modifier.weight(1f),
                )
                IosButton(stringResource(R.string.ai_send), submit, enabled = value.isNotEmpty(), size = ButtonSize.Medium, fullWidth = false)
            }
        }
    }
}

/** 错误：消息流里一行红色提示。[onContinue] 不为空时后面跟一个小的「继续」按钮（连续执行太多步后暂停）。 */
@Composable
fun ErrorLine(message: String, onContinue: (() -> Unit)? = null) {
    val c = Galaxy.colors
    Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.Top) {
        CircleGlyph(Glyphs.Exclamation, c.red, Modifier.padding(top = 1.dp), size = 17.dp)
        Spacer(Modifier.width(8.dp))
        SelectionContainer(Modifier.weight(1f, fill = false)) {
            Text(message, color = c.red, style = Galaxy.type.subheadline)
        }
        if (onContinue != null) {
            Spacer(Modifier.width(8.dp))
            IosButton(stringResource(R.string.ai_continue), onContinue, style = ButtonStyle.Gray, size = ButtonSize.Mini, fullWidth = false)
        }
    }
}

/** 看图：黑底全屏，双指缩放、拖动，双击放大 / 还原，右上角关闭。 */
@Composable
fun ImageViewer(img: ImageData, onClose: () -> Unit) {
    val bmp = rememberBitmap(img)
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black)
                .pointerInput(Unit) {
                    detectTransformGestures { _, pan, zoom, _ ->
                        scale = (scale * zoom).coerceIn(1f, 6f)
                        offset = if (scale <= 1f) Offset.Zero else offset + pan
                    }
                }
                .pointerInput(Unit) {
                    detectTapGestures(onDoubleTap = {
                        if (scale > 1f) {
                            scale = 1f
                            offset = Offset.Zero
                        } else {
                            scale = 2.5f
                        }
                    })
                },
            contentAlignment = Alignment.Center,
        ) {
            bmp?.let {
                Image(
                    it, stringResource(R.string.image_viewer),
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxWidth().graphicsLayer {
                        scaleX = scale
                        scaleY = scale
                        translationX = offset.x
                        translationY = offset.y
                    },
                )
            }
            GlassIconButton(
                Glyphs.XMark, stringResource(R.string.close), onClose,
                tint = Color.White, weight = GlassWeight.Dark, state = null, iconSize = 16.dp,
                modifier = Modifier.align(Alignment.TopEnd).statusBarsPadding().padding(16.dp),
            )
        }
    }
}

@Composable
fun DenyDialog(onDeny: (String) -> Unit, onDismiss: () -> Unit) {
    var reason by remember { mutableStateOf("") }
    IosAlert(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.approve_deny),
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(stringResource(R.string.approve_deny), AlertRole.Destructive) {
                onDeny(reason.trim())
                onDismiss()
            },
        ),
    ) {
        IosTextField(reason, { reason = it }, placeholder = stringResource(R.string.deny_reason_hint), singleLine = false, minLines = 2, modifier = Modifier.fillMaxWidth())
    }
}

@Composable
fun EditCommandDialog(initial: String, onRun: (String) -> Unit, onDismiss: () -> Unit) {
    var cmd by remember { mutableStateOf(initial) }
    IosAlert(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.edit_command_title),
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(stringResource(R.string.run), AlertRole.Preferred, enabled = cmd.isNotBlank()) {
                onRun(cmd.trim())
                onDismiss()
            },
        ),
    ) {
        IosTextField(
            cmd, { cmd = it },
            singleLine = false,
            minLines = 3,
            textStyle = Galaxy.type.subheadline.copy(fontFamily = FontFamily.Monospace),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
