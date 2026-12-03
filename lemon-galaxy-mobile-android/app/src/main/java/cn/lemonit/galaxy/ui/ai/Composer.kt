package cn.lemonit.galaxy.ui.ai

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.MentionCandidate
import cn.lemonit.galaxy.app.MentionQuery
import cn.lemonit.galaxy.app.Refs
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.app.canSend
import cn.lemonit.galaxy.app.filterCandidates
import cn.lemonit.galaxy.app.findMention
import cn.lemonit.galaxy.app.removeMention
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.AiModel
import cn.lemonit.galaxy.core.bridge.ContextRef
import cn.lemonit.galaxy.core.bridge.ContextRefKind
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.GlassWeight
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.StatusDot
import cn.lemonit.galaxy.ui.components.glass
import cn.lemonit.galaxy.ui.files.FileBrowserController
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 输入框的内容：文字（含光标）、引用、错误。由页面持有，发送成功后清空。 */
@Stable
class ComposerState(text: String = "", refs: List<ContextRef> = emptyList()) {
    var value by mutableStateOf(TextFieldValue(text, TextRange(text.length)))
    var refs by mutableStateOf(refs)

    /** 新对话创建失败等：显示在输入框上方。 */
    var error by mutableStateOf<String?>(null)

    /** 正在创建对话（发送按钮转圈、不能重复发）。 */
    var busy by mutableStateOf(false)
    private var dismissedAt by mutableStateOf<Int?>(null)

    val canSend: Boolean get() = canSend(value.text, refs) && !busy

    /** 正在输入的 @ 引用（被关掉的不算）。 */
    val mention: MentionQuery?
        get() {
            if (!value.selection.collapsed) return null
            val m = findMention(value.text, value.selection.end) ?: return null
            return if (m.start == dismissedAt) null else m
        }

    /** Esc / 点空白处关闭 @ 候选。 */
    fun dismissMention() {
        dismissedAt = mention?.start
    }

    fun addRefs(more: List<ContextRef>) {
        refs = Refs.addAll(refs, more)
    }

    fun removeRef(ref: ContextRef) {
        refs = refs.filterNot { it == ref }
    }

    /** 选中 @ 候选：删掉 @ 与过滤文字，加一个引用标签。 */
    fun pickMention(m: MentionQuery, ref: ContextRef) {
        val (t, c) = removeMention(value.text, m)
        value = TextFieldValue(t, TextRange(c))
        addRefs(listOf(ref))
    }

    fun clear() {
        value = TextFieldValue("")
        refs = emptyList()
        error = null
    }
}

/** 「+」菜单与 @ 候选的数据来源。 */
class RefSources(
    /** 设备（不含本机与手机）与 SSH 主机。 */
    val targets: List<MentionCandidate> = emptyList(),
    val snippets: List<MentionCandidate> = emptyList(),
    val forwards: List<MentionCandidate> = emptyList(),
    /** 文件、文件夹所在设备或主机的名字。 */
    val placeName: (ContextRef) -> String = { it.targetId },
    /** 浏览某台设备或主机的文件（复用文件页的 SFTP / 设备文件浏览）。 */
    val browser: ((TargetRef) -> FileBrowserController)? = null,
) {
    fun icon(ref: ContextRef): ImageVector = refIcon(ref, targets.firstOrNull { it.ref.kind == ContextRefKind.DEVICE && it.ref.id == ref.id }?.platform)

    /** 长按标签显示的内容：文件 / 文件夹的完整路径与所在设备。 */
    fun detail(ref: ContextRef): String? = when (ref.kind) {
        ContextRefKind.FILE, ContextRefKind.FOLDER -> ref.id + "\n" + placeName(ref)
        else -> null
    }
}

/** 输入框的面板；TRUST 是档位面板里展开了「完全信任时限」。 */
enum class ComposerSheet { NONE, PLUS, MODEL, MODE, TRUST, TARGETS, FILES, SNIPPETS, FORWARDS }

/**
 * 输入框（docs/ai-chat-ui.md 第 2 节）：浮在消息流上方的玻璃输入条。
 * 引用标签一行、多行文本框，底栏「+」、模型、档位与发送 / 停止。[enabled] 为假时（模型不可用）整体置灰。
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Composer(
    state: ComposerState,
    enabled: Boolean,
    running: Boolean,
    models: List<AiModel>,
    model: AiModel?,
    mode: AiMode,
    maxMode: AiMode,
    planFirst: Boolean,
    sources: RefSources,
    /** 已有对话里「先出计划」不能再改（只在新建时生效）。 */
    planFirstEditable: Boolean,
    onSend: () -> Unit,
    onStop: () -> Unit,
    onModel: (AiModel) -> Unit,
    onMode: (AiMode, UInt?) -> Unit,
    onPlanFirst: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    initialSheet: ComposerSheet = ComposerSheet.NONE,
) {
    val c = Galaxy.colors
    var sheet by remember { mutableStateOf(initialSheet) }
    val activityLabel = stringResource(R.string.ai_ref_activity)
    val mention = if (enabled) state.mention else null
    val candidates = mention?.let { filterCandidates(sources.targets, it.query) }.orEmpty()
    val shape = RoundedCornerShape(26.dp)
    Column(modifier.fillMaxWidth()) {
        state.error?.let { err ->
            Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 6.dp), verticalAlignment = Alignment.Top) {
                Icon(Lucide.CircleAlert, null, tint = c.red, modifier = Modifier.padding(top = 1.dp).size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(err, color = c.red, style = Galaxy.type.footnote)
            }
        }
        if (mention != null && candidates.isNotEmpty()) {
            MentionList(candidates) { state.pickMention(mention, it.ref) }
            Spacer(Modifier.size(8.dp))
        }
        Column(
            Modifier
                .fillMaxWidth()
                .glass(shape, GlassWeight.Regular, elevation = 12.dp)
                .alpha(if (enabled) 1f else 0.5f)
                .padding(start = 8.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
        ) {
            if (state.refs.isNotEmpty()) {
                FlowRow(
                    Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    state.refs.forEach { r -> RefChip(r, sources.icon(r), sources.detail(r), onRemove = { state.removeRef(r) }) }
                }
                Spacer(Modifier.size(4.dp))
            }
            IosTextField(
                value = state.value,
                onValueChange = { state.value = it },
                enabled = enabled,
                placeholder = stringResource(R.string.ai_input_hint),
                filled = false,
                // 手机端回车换行、点发送按钮发送；最多长到约 8 行后内部滚动
                maxLines = 8,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp),
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.size(4.dp))
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f), verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .border(1.dp, c.separator, CircleShape)
                            .clickable(enabled = enabled, role = Role.Button) { sheet = ComposerSheet.PLUS },
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(Glyphs.Plus, stringResource(R.string.ai_add_context), tint = c.secondaryLabel, modifier = Modifier.size(15.dp))
                    }
                    Spacer(Modifier.width(4.dp))
                    ToolbarButton(enabled, onClick = { sheet = ComposerSheet.MODEL }, modifier = Modifier.weight(1f, fill = false)) {
                        Text(
                            model?.name ?: stringResource(R.string.ai_model),
                            style = Galaxy.type.footnote.copy(fontWeight = FontWeight.Medium),
                            color = c.secondaryLabel,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Spacer(Modifier.width(3.dp))
                        Icon(Glyphs.ChevronDown, null, tint = c.secondaryLabel, modifier = Modifier.size(10.dp))
                    }
                    // 完全信任用警示色，提醒当前操作不再逐个确认
                    val modeColor = if (mode == AiMode.FULL_TRUST) c.orange else c.secondaryLabel
                    ToolbarButton(enabled, onClick = { sheet = ComposerSheet.MODE }, modifier = Modifier.weight(1f, fill = false)) {
                        Icon(modeIcon(mode), null, tint = modeColor, modifier = Modifier.size(14.dp))
                        Spacer(Modifier.width(4.dp))
                        Text(
                            stringResource(modeLabel(mode)),
                            style = Galaxy.type.footnote.copy(fontWeight = FontWeight.Medium),
                            color = modeColor,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                    }
                }
                Spacer(Modifier.width(4.dp))
                SendButton(
                    running = running,
                    busy = state.busy,
                    enabled = enabled && state.canSend,
                    onSend = onSend,
                    onStop = onStop,
                )
            }
        }
    }
    if (sheet != ComposerSheet.NONE) {
        val close = { sheet = ComposerSheet.NONE }
        val title = when (sheet) {
            ComposerSheet.PLUS -> stringResource(R.string.ai_add_context)
            ComposerSheet.MODEL -> stringResource(R.string.ai_model)
            ComposerSheet.MODE, ComposerSheet.TRUST -> stringResource(R.string.ai_mode)
            ComposerSheet.TARGETS -> stringResource(R.string.ai_ctx_targets)
            ComposerSheet.SNIPPETS -> stringResource(R.string.ai_ctx_snippets)
            ComposerSheet.FORWARDS -> stringResource(R.string.ai_ctx_forwards)
            ComposerSheet.FILES -> stringResource(R.string.ai_ctx_files)
            ComposerSheet.NONE -> null
        }
        IosSheet(onDismissRequest = close, title = title) {
            when (sheet) {
                ComposerSheet.PLUS -> PlusMenu(
                    onTargets = { sheet = ComposerSheet.TARGETS },
                    onFiles = { sheet = ComposerSheet.FILES },
                    onSnippets = { sheet = ComposerSheet.SNIPPETS },
                    onForwards = { sheet = ComposerSheet.FORWARDS },
                    onActivity = {
                        state.addRefs(listOf(Refs.activity(activityLabel)))
                        close()
                    },
                )
                ComposerSheet.MODEL -> ModelMenu(models, model) {
                    onModel(it)
                    close()
                }
                ComposerSheet.MODE, ComposerSheet.TRUST -> ModeMenu(
                    mode, maxMode, planFirst, planFirstEditable,
                    choosingTrust = sheet == ComposerSheet.TRUST,
                    onMode = { m ->
                        if (m == AiMode.FULL_TRUST) {
                            // 时限在同一个面板里展开
                            sheet = ComposerSheet.TRUST
                        } else {
                            onMode(m, null)
                            close()
                        }
                    },
                    onTrust = { minutes ->
                        onMode(AiMode.FULL_TRUST, minutes)
                        close()
                    },
                    onPlanFirst = onPlanFirst,
                )
                ComposerSheet.TARGETS -> MultiPickSheet(sources.targets, state.refs, showStatus = true) {
                    state.addRefs(it)
                    close()
                }
                ComposerSheet.SNIPPETS -> MultiPickSheet(sources.snippets, state.refs) {
                    state.addRefs(it)
                    close()
                }
                ComposerSheet.FORWARDS -> MultiPickSheet(sources.forwards, state.refs) {
                    state.addRefs(it)
                    close()
                }
                ComposerSheet.FILES -> FilePickSheet(sources) {
                    state.addRefs(listOf(it))
                    close()
                }
                ComposerSheet.NONE -> Unit
            }
        }
    }
}

@Composable
private fun ToolbarButton(enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    Row(
        modifier
            .heightIn(min = 32.dp)
            .clip(CircleShape)
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** 右侧圆形按钮：发送（强调色 + 上箭头）/ 停止（深色 + 方块）/ 创建中（转圈）。 */
@Composable
private fun SendButton(running: Boolean, busy: Boolean, enabled: Boolean, onSend: () -> Unit, onStop: () -> Unit) {
    val c = Galaxy.colors
    val size = 34.dp
    when {
        running -> Box(
            Modifier
                .size(size)
                .clip(CircleShape)
                .background(c.label)
                .clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, role = Role.Button, onClick = onStop),
            contentAlignment = Alignment.Center,
        ) { Icon(Glyphs.StopSquare, stringResource(R.string.ai_stop), tint = if (c.isDark) Color.Black else Color.White, modifier = Modifier.size(15.dp)) }
        busy -> Box(Modifier.size(size).clip(CircleShape).background(c.accent), contentAlignment = Alignment.Center) {
            ActivityIndicator(size = 16.dp, color = c.onAccent)
        }
        else -> Box(
            Modifier
                .size(size)
                .clip(CircleShape)
                .background(if (enabled) c.accent else c.fill)
                .clickable(enabled = enabled, role = Role.Button, onClick = onSend),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                Glyphs.ArrowUp, stringResource(R.string.ai_send),
                tint = if (enabled) c.onAccent else c.tertiaryLabel,
                modifier = Modifier.size(17.dp),
            )
        }
    }
}

/** @ 候选：输入框上方的玻璃卡片。 */
@Composable
private fun MentionList(items: List<MentionCandidate>, onPick: (MentionCandidate) -> Unit) {
    LazyColumn(
        Modifier
            .fillMaxWidth()
            .heightIn(max = 240.dp)
            .glass(RoundedCornerShape(22.dp), GlassWeight.Thick, elevation = 10.dp)
            .padding(vertical = 6.dp),
    ) {
        items(items, key = { it.ref.kind.name + it.ref.id }) { c ->
            CandidateRow(c, onClick = { onPick(c) })
        }
    }
}

/** 候选 / 选择列表的一行：图标、名称、副标题、设备在线状态。 */
@Composable
fun CandidateRow(c: MentionCandidate, onClick: () -> Unit, showStatus: Boolean = true, trailing: @Composable () -> Unit = {}) {
    val g = Galaxy.colors
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)).background(g.accent.copy(alpha = if (g.isDark) 0.22f else 0.12f)), contentAlignment = Alignment.Center) {
            Icon(refIcon(c.ref, c.platform), null, tint = g.accent, modifier = Modifier.size(16.dp))
        }
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(c.ref.label, style = Galaxy.type.body, color = g.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (c.subtitle.isNotBlank()) {
                Text(c.subtitle, style = Galaxy.type.footnote, color = g.secondaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        if (showStatus && c.ref.kind == ContextRefKind.DEVICE) {
            Spacer(Modifier.width(8.dp))
            StatusDot(if (c.online) g.online else g.offline, size = 7.dp)
            Spacer(Modifier.width(5.dp))
            Text(
                stringResource(if (c.online) R.string.status_online else R.string.status_offline),
                style = Galaxy.type.caption1,
                color = g.secondaryLabel,
                modifier = Modifier.widthIn(min = 32.dp),
            )
        }
        trailing()
    }
}
