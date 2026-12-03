package cn.lemonit.galaxy.ui.ai

import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AiAvailability
import cn.lemonit.galaxy.app.CONTINUE_TEXT
import cn.lemonit.galaxy.app.ChatItem
import cn.lemonit.galaxy.app.continueOfferKey
import cn.lemonit.galaxy.app.isSimpleApproval
import cn.lemonit.galaxy.app.latestPlanKeys
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.AiModel
import cn.lemonit.galaxy.core.bridge.ApprovalDecision
import cn.lemonit.galaxy.core.bridge.ImageData
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.BarIcon
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.GlassGroup
import cn.lemonit.galaxy.ui.components.GlassIconButton
import cn.lemonit.galaxy.ui.components.GlassWeight
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosMenu
import cn.lemonit.galaxy.ui.components.IosMenuItem
import cn.lemonit.galaxy.ui.components.LocalGlassState
import cn.lemonit.galaxy.ui.components.glass
import cn.lemonit.galaxy.ui.components.glassSource
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.rememberHazeState
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

interface ChatActions {
    fun onBack()
    fun onNewChat()
    fun onDelete()

    /** 重新调用 ai_models()。 */
    fun onRetry()
    fun onSend()

    /** 不经输入框直接发一条消息（错误行上的「继续」）。 */
    fun onQuickReply(text: String)
    fun onStop()
    fun onModel(model: AiModel)
    fun onMode(mode: AiMode, trustMinutes: UInt?)
    fun onPlanFirst(on: Boolean)
    fun onDecide(callId: String, decision: ApprovalDecision)
    fun onAnswer(questionId: String, answer: String)
    fun onSecret(requestId: String, secret: CharArray)
}

/** 输入框上方要显示的内容（模型、档位、先出计划）。 */
data class ChatSettings(
    val models: List<AiModel>,
    val model: AiModel?,
    val mode: AiMode,
    val maxMode: AiMode,
    val planFirst: Boolean,
)

/** 消息流的最大宽度（平板上居中）。 */
internal val ChatMaxWidth = 760.dp

/**
 * 对话页（docs/ai-chat-ui.md 第 1–5 节）：顶部玻璃导航栏，白底消息流，底部浮动的玻璃输入条。
 * 新对话（还没有消息）时问候语居中、输入框在问候语下方；有消息后输入框浮在底部。
 * [conversationId] 为空表示还没发消息的新对话。
 */
@Composable
fun ChatScreen(
    conversationId: String?,
    title: String,
    availability: AiAvailability,
    loadError: String?,
    settings: ChatSettings,
    items: List<ChatItem>,
    running: Boolean,
    composer: ComposerState,
    sources: RefSources,
    actions: ChatActions,
    showBack: Boolean = true,
    initialSheet: ComposerSheet = ComposerSheet.NONE,
) {
    var viewer by remember { mutableStateOf<ImageData?>(null) }
    var denyFor by remember { mutableStateOf<String?>(null) }
    var editFor by remember { mutableStateOf<ChatItem.Tool?>(null) }
    val ready = availability == AiAvailability.READY
    val c = Galaxy.colors
    val composerView = @Composable { modifier: Modifier ->
        Composer(
            state = composer,
            enabled = ready,
            running = running,
            models = settings.models,
            model = settings.model,
            mode = settings.mode,
            maxMode = settings.maxMode,
            planFirst = settings.planFirst,
            sources = sources,
            planFirstEditable = conversationId == null,
            onSend = actions::onSend,
            onStop = actions::onStop,
            onModel = actions::onModel,
            onMode = actions::onMode,
            onPlanFirst = actions::onPlanFirst,
            modifier = modifier,
            initialSheet = initialSheet,
        )
    }
    InlinePage(
        title = title.ifBlank { stringResource(R.string.ai_new) },
        onBack = if (showBack) actions::onBack else null,
        background = c.background,
        actions = {
            if (conversationId != null) {
                GlassGroup {
                    BarIcon(Lucide.SquarePen, stringResource(R.string.ai_new), actions::onNewChat)
                    MoreMenu(actions::onDelete)
                }
            }
        },
    ) { pad ->
        Box(Modifier.fillMaxSize().imePadding()) {
            if (items.isEmpty()) {
                // 新对话：问候语居中、输入框在下方；不可用时居中显示原因，输入框置灰放在底部
                if (ready) {
                    // 输入框后面没有内容：玻璃退化为实底
                    CompositionLocalProvider(LocalGlassState provides null) {
                    Box(
                        Modifier
                            .fillMaxSize()
                            .pointerInput(Unit) { detectTapGestures { composer.dismissMention() } }
                            .padding(top = pad.calculateTopPadding())
                            .padding(horizontal = 16.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Column(Modifier.widthIn(max = ChatMaxWidth).fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                            Icon(Lucide.Sparkles, null, tint = c.accent, modifier = Modifier.size(34.dp))
                            Spacer(Modifier.height(12.dp))
                            Text(stringResource(R.string.ai_greeting), style = Galaxy.type.title2, color = c.label, textAlign = TextAlign.Center)
                            Spacer(Modifier.height(24.dp))
                            composerView(Modifier)
                        }
                    }
                    }
                } else {
                    Box(Modifier.fillMaxSize().padding(top = pad.calculateTopPadding(), bottom = 140.dp), contentAlignment = Alignment.Center) {
                        AvailabilityState(availability, loadError, actions::onRetry)
                    }
                    CompositionLocalProvider(LocalGlassState provides null) {
                        BottomComposer(Modifier.align(Alignment.BottomCenter), onHeight = {}) { composerView(it) }
                    }
                }
            } else {
                var composerH by remember { mutableIntStateOf(0) }
                // 消息流单独做玻璃来源，浮在上面的输入条与「回到底部」按钮对它模糊（兄弟关系，不能套在来源里面）
                val chatGlass = rememberHazeState()
                val density = LocalDensity.current
                val bottom = with(density) { composerH.toDp() } + 12.dp
                MessageList(
                    items, running, sources, composer,
                    contentTop = pad.calculateTopPadding() + 8.dp,
                    contentBottom = bottom,
                    glass = chatGlass,
                    onImage = { viewer = it },
                    onDecide = actions::onDecide,
                    onDeny = { denyFor = it },
                    onEdit = { editFor = it },
                    onAnswer = actions::onAnswer,
                    onSecret = actions::onSecret,
                    onQuickReply = actions::onQuickReply,
                )
                CompositionLocalProvider(LocalGlassState provides chatGlass) {
                    Column(Modifier.align(Alignment.BottomCenter).onSizeChanged { composerH = it.height }) {
                        if (!ready) AvailabilityLine(availability, loadError, actions::onRetry)
                        BottomComposer(Modifier, onHeight = {}) { composerView(it) }
                    }
                }
            }
        }
    }
    viewer?.let { ImageViewer(it) { viewer = null } }
    denyFor?.let { id -> DenyDialog({ reason -> actions.onDecide(id, ApprovalDecision.Deny(reason.ifBlank { null })) }) { denyFor = null } }
    editFor?.let { t -> EditCommandDialog(t.call.detail.ifBlank { t.call.summary }, { cmd -> actions.onDecide(t.key, ApprovalDecision.EditAndRun(cmd)) }) { editFor = null } }
}

@Composable
private fun BottomComposer(modifier: Modifier, onHeight: (Int) -> Unit, content: @Composable (Modifier) -> Unit) {
    Box(
        modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(start = 12.dp, end = 12.dp, top = 4.dp, bottom = 10.dp)
            .onSizeChanged { onHeight(it.height) },
        contentAlignment = Alignment.Center,
    ) {
        content(Modifier.widthIn(max = ChatMaxWidth))
    }
}

@Composable
private fun MessageList(
    items: List<ChatItem>,
    running: Boolean,
    sources: RefSources,
    composer: ComposerState,
    contentTop: Dp,
    contentBottom: Dp,
    glass: HazeState,
    onImage: (ImageData) -> Unit,
    onDecide: (String, ApprovalDecision) -> Unit,
    onDeny: (String) -> Unit,
    onEdit: (ChatItem.Tool) -> Unit,
    onAnswer: (String, String) -> Unit,
    onSecret: (String, CharArray) -> Unit,
    onQuickReply: (String) -> Unit,
) {
    val listState = rememberLazyListState()
    val latestPlans = remember(items) { latestPlanKeys(items) }
    val continueKey = continueOfferKey(items, running)
    // 用户往上翻看时不自动滚动；回到底部后恢复跟随
    var follow by remember { mutableStateOf(true) }
    val dragged by listState.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged) { if (dragged && listState.canScrollForward) follow = false }
    LaunchedEffect(listState) {
        snapshotFlow { listState.canScrollForward }.collect { canForward -> if (!canForward) follow = true else if (dragged) follow = false }
    }
    val pending = running && items.lastOrNull() is ChatItem.User
    val total = items.size + (if (pending) 1 else 0) + 1
    val last = items.lastOrNull()
    val contentVersion = Triple(items.size, (last as? ChatItem.Assistant)?.text?.length ?: 0, (last as? ChatItem.Tool)?.let { it.output.length + it.phase.ordinal } ?: 0)
    LaunchedEffect(contentVersion, pending) {
        if (follow) listState.scrollToItem(total - 1)
    }
    val showJump by remember { derivedStateOf { !follow && listState.canScrollForward } }
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { composer.dismissMention() } }) {
        LazyColumn(
            state = listState,
            modifier = Modifier.fillMaxSize().glassSource(glass),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = contentTop, bottom = contentBottom),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            items(items, key = { it.key }) { item ->
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
                    Box(Modifier.widthIn(max = ChatMaxWidth).fillMaxWidth()) {
                        when (item) {
                            is ChatItem.User -> UserMessage(item, sources::icon, sources::detail)
                            is ChatItem.Assistant -> AssistantMessage(item)
                            is ChatItem.Tool -> ToolEntry(
                                item,
                                latestPlan = item.key in latestPlans,
                                onImage = onImage,
                                onAllowOnce = { onDecide(item.key, ApprovalDecision.AllowOnce) },
                                onAllowSimilar = { onDecide(item.key, ApprovalDecision.AllowSimilar) },
                                // use_target / use_app 的拒绝不问理由
                                onDeny = { if (isSimpleApproval(item.call.tool)) onDecide(item.key, ApprovalDecision.Deny(null)) else onDeny(item.key) },
                                onEdit = { onEdit(item) },
                            )
                            is ChatItem.Ask -> AskCard(item) { onAnswer(item.key, it) }
                            is ChatItem.Secret -> SecretCard(item) { onSecret(item.key, it) }
                            is ChatItem.Error -> ErrorLine(item.message, if (item.key == continueKey) ({ onQuickReply(CONTINUE_TEXT) }) else null)
                        }
                    }
                }
            }
            if (pending) {
                item("pending") {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
                        Box(Modifier.widthIn(max = ChatMaxWidth).fillMaxWidth()) { TypingIndicator() }
                    }
                }
            }
            item("end") { Spacer(Modifier.height(4.dp)) }
        }
        if (showJump) {
            GlassIconButton(
                Glyphs.ChevronDown,
                stringResource(R.string.ai_jump_bottom),
                onClick = { follow = true },
                size = 40.dp,
                iconSize = 16.dp,
                weight = GlassWeight.Thick,
                state = glass,
                modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = contentBottom + 6.dp),
            )
        }
    }
    LaunchedEffect(follow) { if (follow) listState.scrollToItem(total - 1) }
}

@Composable
private fun MoreMenu(onDelete: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        BarIcon(Glyphs.Ellipsis, stringResource(R.string.more), { open = true })
        IosMenu(open, { open = false }) {
            IosMenuItem(stringResource(R.string.ai_delete), icon = Lucide.Trash2, destructive = true, onClick = {
                open = false
                onDelete()
            })
        }
    }
}

/** 不可用时消息流位置的提示（第 5 节）。 */
@Composable
fun AvailabilityState(availability: AiAvailability, loadError: String?, onRetry: () -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.widthIn(max = 420.dp).padding(horizontal = 32.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        when (availability) {
            AiAvailability.READY -> Unit
            AiAvailability.LOADING -> ActivityIndicator(size = 26.dp)
            else -> {
                Icon(
                    if (availability == AiAvailability.FAILED) Lucide.TriangleAlert else Lucide.Sparkles,
                    null,
                    tint = if (availability == AiAvailability.FAILED) c.orange else c.tertiaryLabel,
                    modifier = Modifier.size(40.dp),
                )
                Spacer(Modifier.height(14.dp))
                Text(
                    availabilityText(availability, loadError),
                    style = Galaxy.type.body,
                    color = c.secondaryLabel,
                    textAlign = TextAlign.Center,
                )
                if (availability != AiAvailability.DISABLED) {
                    Spacer(Modifier.height(18.dp))
                    IosButton(stringResource(R.string.retry), onRetry, style = ButtonStyle.Gray, size = ButtonSize.Medium, fullWidth = false)
                }
            }
        }
    }
}

/** 已有消息的历史对话：输入框上方一行紧凑提示（玻璃胶囊）。 */
@Composable
private fun AvailabilityLine(availability: AiAvailability, loadError: String?, onRetry: () -> Unit) {
    val c = Galaxy.colors
    Box(Modifier.fillMaxWidth().padding(horizontal = 16.dp), contentAlignment = Alignment.Center) {
        Row(
            Modifier
                .widthIn(max = ChatMaxWidth)
                .fillMaxWidth()
                .glass(RoundedCornerShape(18.dp), GlassWeight.Thick)
                .padding(start = 14.dp, end = 8.dp, top = 8.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (availability == AiAvailability.LOADING) {
                ActivityIndicator(size = 15.dp)
                return@Row
            }
            Icon(Lucide.CircleAlert, null, tint = c.secondaryLabel, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                availabilityText(availability, loadError),
                style = Galaxy.type.footnote,
                color = c.secondaryLabel,
                maxLines = 2,
                modifier = Modifier.weight(1f),
            )
            if (availability != AiAvailability.DISABLED) {
                Spacer(Modifier.width(8.dp))
                IosButton(stringResource(R.string.retry), onRetry, style = ButtonStyle.Plain, size = ButtonSize.Small, fullWidth = false)
            }
        }
    }
}

@Composable
internal fun availabilityText(a: AiAvailability, loadError: String?): String = when (a) {
    AiAvailability.DISABLED -> stringResource(R.string.ai_disabled)
    AiAvailability.NO_MODELS -> stringResource(R.string.ai_no_models)
    AiAvailability.FAILED -> loadError?.takeIf { it.isNotBlank() } ?: stringResource(R.string.ai_models_failed)
    else -> ""
}
