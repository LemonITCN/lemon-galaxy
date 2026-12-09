package cn.lemonit.galaxy.ui.terminal

import android.view.KeyEvent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.TabStatus
import cn.lemonit.galaxy.core.bridge.PathInfo
import cn.lemonit.galaxy.core.bridge.PathKind
import cn.lemonit.galaxy.core.bridge.TerminalSessionInfo
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.BackButton
import cn.lemonit.galaxy.ui.components.BarIcon
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.ConfirmDialog
import cn.lemonit.galaxy.ui.components.EmptyState
import cn.lemonit.galaxy.ui.components.GlassGroup
import cn.lemonit.galaxy.ui.components.GlassWeight
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosMenu
import cn.lemonit.galaxy.ui.components.IosMenuDivider
import cn.lemonit.galaxy.ui.components.IosMenuItem
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.components.SwipeActionsRow
import cn.lemonit.galaxy.ui.components.SwipeAction
import cn.lemonit.galaxy.ui.components.StatusDot
import cn.lemonit.galaxy.ui.components.glass
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.LocalGalaxyColors
import cn.lemonit.galaxy.ui.theme.Palette
import cn.lemonit.galaxy.ui.theme.TerminalTheme
import cn.lemonit.galaxy.ui.theme.galaxyColors
import com.termux.terminal.TerminalSession
import com.termux.view.TerminalView

/** 一个终端标签在界面上的快照。 */
data class TerminalTabUi(
    val id: Long,
    val title: String,
    val targetName: String,
    val status: TabStatus,
    val session: TerminalSession,
    val isSsh: Boolean,
    /** SSH 标签的连接路径（直连 / 经设备 / 经 SSH 主机）。 */
    val sshVia: String? = null,
)

interface TerminalActions {
    fun onBack()
    fun onSelect(id: Long)
    fun onCloseTab(id: Long, kill: Boolean)
    fun onNewSession()
    fun onShowSessions()
    fun onReconnect(id: Long)
    fun onToggleInputBox()
    fun onSendLine(text: String)

    /** 执行片段（发命令并回车）。 */
    fun onSnippet(snippet: VaultData.Snippet)
    fun onFontScale(bigger: Boolean)
    fun onVoice()
    fun onViewBound(id: Long, view: TerminalView?)

    /** 把剪贴板内容粘贴进终端。 */
    fun onPaste() = Unit

    /** 只把片段放进命令行、不回车（改完再执行）。 */
    fun onSnippetInsert(snippet: VaultData.Snippet) = Unit

    /** 跳到这台设备 / 主机的文件。 */
    fun onOpenFiles() = Unit
}

/**
 * 终端页：顶栏（返回、标题与连接路径、会话、⋯）、多会话时的标签条、终端、底部常驻的特殊键条（可选输入框）。
 * 顶栏与键条的颜色跟终端配色的深浅走，和终端连成一体。
 */
@Composable
fun TerminalScreen(
    tabs: List<TerminalTabUi>,
    activeId: Long?,
    path: PathInfo?,
    theme: TerminalTheme,
    fontSizeSp: Int,
    inputBox: Boolean,
    snippets: List<VaultData.Snippet>,
    voiceAvailable: Boolean,
    actions: TerminalActions,
    mods: ModifierKeys = remember { ModifierKeys() },
    viewRef: TerminalViewRef = remember { TerminalViewRef() },
    showBack: Boolean = true,
    sessionChoices: List<SessionChoice> = emptyList(),
) {
    val active = tabs.firstOrNull { it.id == activeId } ?: tabs.firstOrNull()
    val base = Galaxy.colors
    val darkTerminal = theme.backgroundColor.luminance() < 0.4f
    // 终端深色时顶栏、键条、菜单都用深色系统色（强调色不变）
    val chrome = remember(base.accent, darkTerminal) { galaxyColors(Palette.GALAXY, dark = darkTerminal, dynamicAccent = base.accent) }
    var snippetsOpen by remember { mutableStateOf(false) }
    var killing by remember { mutableStateOf<TerminalTabUi?>(null) }
    // 打开或连上时自动弹键盘（三端统一）：当前标签变了、或它刚连上时
    val activeConnected = active?.status == TabStatus.Connected
    LaunchedEffect(active?.id, activeConnected) {
        if (!activeConnected) return@LaunchedEffect
        // 等终端控件挂上窗口再要焦点，否则软键盘不弹
        repeat(20) {
            val v = viewRef.view
            if (v != null && v.isAttachedToWindow && v.currentSession === active?.session) {
                v.post { viewRef.showKeyboard() }
                return@LaunchedEffect
            }
            kotlinx.coroutines.delay(50)
        }
    }
    CompositionLocalProvider(LocalGalaxyColors provides chrome) {
        val c = Galaxy.colors
        Column(Modifier.fillMaxSize().background(theme.backgroundColor).imePadding()) {
            TerminalTopBar(
                active = active,
                path = path,
                inputBox = inputBox,
                showBack = showBack,
                actions = actions,
                onSnippets = { snippetsOpen = true },
                onKill = { killing = it },
                sessionChoices = sessionChoices,
            )
            if (tabs.size > 1) TabStrip(tabs, active?.id, actions)
            Box(Modifier.weight(1f).fillMaxWidth()) {
                if (active != null) {
                    TerminalViewHost(
                        session = active.session,
                        theme = theme,
                        fontSizeSp = fontSizeSp,
                        mods = mods,
                        ref = viewRef,
                        onFontScale = actions::onFontScale,
                        onViewBound = { actions.onViewBound(active.id, it) },
                        modifier = Modifier.fillMaxSize().padding(start = 4.dp, end = 2.dp, top = 2.dp),
                    )
                    StatusOverlay(active, actions)
                }
            }
            Column(Modifier.fillMaxWidth().background(c.secondaryBackground).navigationBarsPadding()) {
                Box(Modifier.fillMaxWidth().height(0.5.dp).background(c.separator))
                if (inputBox) InputBoxRow(actions, voiceAvailable)
                ExtraKeysBar(mods, viewRef, onSnippets = { snippetsOpen = true }, onPaste = actions::onPaste)
            }
        }
    }
    if (snippetsOpen) {
        SnippetsSheet(
            snippets = snippets,
            onInsert = {
                snippetsOpen = false
                actions.onSnippetInsert(it)
            },
            onRun = {
                snippetsOpen = false
                actions.onSnippet(it)
            },
            onDismiss = { snippetsOpen = false },
        )
    }
    killing?.let { t ->
        ConfirmDialog(
            title = stringResource(R.string.terminal_kill_title),
            message = stringResource(R.string.terminal_kill_message),
            confirmText = stringResource(R.string.terminal_kill),
            destructive = true,
            onConfirm = { actions.onCloseTab(t.id, true) },
            onDismiss = { killing = null },
        )
    }
}

/** 终端顶栏标题菜单里的一项会话（终端或远程桌面）。 */
class SessionChoice(val title: String, val icon: ImageVector, val current: Boolean, val onSelect: () -> Unit)

/** 顶栏：玻璃返回按钮、标题 + 连接路径、会话与 ⋯ 按钮组。 */
@Composable
private fun TerminalTopBar(
    active: TerminalTabUi?,
    path: PathInfo?,
    inputBox: Boolean,
    showBack: Boolean,
    actions: TerminalActions,
    onSnippets: () -> Unit,
    onKill: (TerminalTabUi) -> Unit,
    sessionChoices: List<SessionChoice> = emptyList(),
) {
    val c = Galaxy.colors
    var menu by remember { mutableStateOf(false) }
    var titleMenu by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().statusBarsPadding().height(56.dp).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (showBack) {
            BackButton(actions::onBack)
            Spacer(Modifier.width(10.dp))
        }
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            // 打开了多个会话（终端 + 远程桌面）时标题可点，弹菜单切换（与 iOS 端一致）
            val switchable = sessionChoices.size > 1
            Box {
                Row(
                    if (switchable) Modifier.clip(RoundedCornerShape(8.dp)).clickable(role = Role.Button) { titleMenu = true } else Modifier,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        active?.title ?: stringResource(R.string.terminal_title),
                        style = Galaxy.type.headline,
                        color = c.label,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (switchable) {
                        Spacer(Modifier.width(4.dp))
                        Icon(Glyphs.ChevronDown, null, tint = c.secondaryLabel, modifier = Modifier.size(10.dp))
                    }
                }
                if (switchable) {
                    IosMenu(expanded = titleMenu, onDismissRequest = { titleMenu = false }) {
                        sessionChoices.forEach { ch ->
                            IosMenuItem(ch.title, icon = ch.icon, checked = ch.current, onClick = { titleMenu = false; ch.onSelect() })
                        }
                    }
                }
            }
            PathLine(path, active)
        }
        Spacer(Modifier.width(10.dp))
        GlassGroup {
            BarIcon(Lucide.List, stringResource(R.string.terminal_sessions), actions::onShowSessions)
            Box {
                BarIcon(Glyphs.Ellipsis, stringResource(R.string.more), { menu = true })
                IosMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    val close = { menu = false }
                    IosMenuItem(stringResource(R.string.paste), icon = Lucide.Clipboard, onClick = { close(); actions.onPaste() })
                    IosMenuItem(stringResource(R.string.terminal_snippets), icon = Lucide.Code, onClick = { close(); onSnippets() })
                    IosMenuItem(stringResource(R.string.terminal_font_bigger), icon = Lucide.ZoomIn, onClick = { actions.onFontScale(true) })
                    IosMenuItem(stringResource(R.string.terminal_font_smaller), icon = Lucide.ZoomOut, onClick = { actions.onFontScale(false) })
                    IosMenuItem(stringResource(R.string.terminal_input_box), checked = inputBox, onClick = { close(); actions.onToggleInputBox() })
                    IosMenuDivider()
                    IosMenuItem(stringResource(R.string.action_files), icon = Lucide.Folder, onClick = { close(); actions.onOpenFiles() })
                    IosMenuDivider()
                    IosMenuItem(stringResource(R.string.terminal_new_session), icon = Glyphs.Plus, onClick = { close(); actions.onNewSession() })
                    if (active != null) {
                        IosMenuItem(
                            stringResource(R.string.terminal_reconnect), icon = Lucide.RotateCw,
                            enabled = active.status != TabStatus.Connecting,
                            onClick = { close(); actions.onReconnect(active.id) },
                        )
                        if (!active.isSsh) {
                            IosMenuItem(stringResource(R.string.terminal_detach), icon = Lucide.Unlink, onClick = { close(); actions.onCloseTab(active.id, false) })
                        }
                        IosMenuItem(stringResource(R.string.terminal_kill), icon = Lucide.Power, destructive = true, onClick = { close(); onKill(active) })
                    }
                }
            }
        }
    }
}

/** 标题下的连接路径：状态点 + 局域网 / 直连 / 中转（或 SSH 经由）+ 往返延迟，i 里说明。 */
@Composable
private fun PathLine(path: PathInfo?, tab: TerminalTabUi?) {
    val c = Galaxy.colors
    Row(verticalAlignment = Alignment.CenterVertically) {
        val (label, color) = when {
            tab?.isSsh == true -> stringResource(R.string.path_ssh) + (tab.sshVia?.let { "  ·  $it" } ?: "") to c.online
            path == null -> "—" to c.offline
            path.kind == PathKind.LAN -> stringResource(R.string.path_lan) to c.online
            path.kind == PathKind.DIRECT -> stringResource(R.string.path_direct) to c.online
            path.kind == PathKind.RELAY_UDP -> stringResource(R.string.path_relay_udp) to c.warning
            else -> stringResource(R.string.path_relay_tcp) to c.warning
        }
        StatusDot(color, size = 6.dp)
        Spacer(Modifier.width(5.dp))
        val rtt = path?.takeIf { tab?.isSsh != true && it.kind != PathKind.CONNECTING && it.kind != PathKind.CLOSED }
            ?.let { "  ·  " + stringResource(R.string.path_rtt, it.rttMs.toInt()) } ?: ""
        val target = if (tab != null && tab.targetName != tab.title) "  ·  " + tab.targetName else ""
        Text(
            label + rtt + target,
            style = Galaxy.type.caption1,
            color = c.secondaryLabel,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        InfoButton(stringResource(R.string.path_info), size = 13.dp)
    }
}

/** 多会话时的标签条：胶囊标签（状态点 + 标题 + 关闭）与「新建」。 */
@Composable
private fun TabStrip(tabs: List<TerminalTabUi>, activeId: Long?, actions: TerminalActions) {
    val c = Galaxy.colors
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = 12.dp, end = 12.dp, bottom = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        tabs.forEach { t ->
            val selected = t.id == activeId
            Row(
                Modifier
                    .height(32.dp)
                    .clip(CircleShape)
                    .background(if (selected) c.fill else c.quaternaryFill)
                    .clickable { actions.onSelect(t.id) }
                    .padding(start = 12.dp, end = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                StatusDot(statusColor(t.status), size = 6.dp)
                Spacer(Modifier.width(6.dp))
                Text(
                    t.title,
                    style = if (selected) Galaxy.type.footnoteEmphasized else Galaxy.type.footnote,
                    color = if (selected) c.label else c.secondaryLabel,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = 160.dp),
                )
                Spacer(Modifier.width(2.dp))
                CircleIconButton(
                    Glyphs.XMark, stringResource(R.string.close), { actions.onCloseTab(t.id, false) },
                    size = 24.dp, iconSize = 9.dp, tint = c.secondaryLabel, background = Color.Transparent,
                )
            }
        }
        CircleIconButton(Glyphs.Plus, stringResource(R.string.terminal_new_session), actions::onNewSession, size = 32.dp, iconSize = 14.dp, tint = c.label)
    }
}

@Composable
private fun statusColor(s: TabStatus): Color = when (s) {
    TabStatus.Connected -> Galaxy.colors.online
    TabStatus.Connecting -> Galaxy.colors.warning
    else -> Galaxy.colors.offline
}

/** 连接中 / 断开 / 已结束时浮在终端下方的玻璃胶囊。 */
@Composable
private fun StatusOverlay(tab: TerminalTabUi, actions: TerminalActions) {
    val s = tab.status
    if (s == TabStatus.Connected) return
    val c = Galaxy.colors
    Box(Modifier.fillMaxSize().padding(16.dp), contentAlignment = Alignment.BottomCenter) {
        Row(
            Modifier
                .glass(RoundedCornerShape(26.dp), GlassWeight.Thick, state = null, elevation = 12.dp)
                .padding(start = 18.dp, end = 8.dp, top = 8.dp, bottom = 8.dp)
                .heightIn(min = 36.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            when (s) {
                TabStatus.Connecting -> {
                    ActivityIndicator(size = 18.dp)
                    Spacer(Modifier.width(10.dp))
                    Text(stringResource(R.string.terminal_connecting), style = Galaxy.type.subheadline, color = c.label, modifier = Modifier.padding(end = 10.dp))
                }
                is TabStatus.Failed, TabStatus.Detached, is TabStatus.Exited -> {
                    val text = when (s) {
                        is TabStatus.Failed -> s.message.ifEmpty { stringResource(R.string.terminal_disconnected) }
                        is TabStatus.Exited -> s.code?.let { stringResource(R.string.terminal_exited_code, it) } ?: stringResource(R.string.terminal_exited)
                        else -> stringResource(R.string.terminal_disconnected)
                    }
                    Text(text, style = Galaxy.type.subheadline, color = c.label, modifier = Modifier.widthIn(max = 220.dp), maxLines = 2, overflow = TextOverflow.Ellipsis)
                    Spacer(Modifier.width(12.dp))
                    if (s is TabStatus.Exited) {
                        IosButton(stringResource(R.string.terminal_new_session), actions::onNewSession, style = ButtonStyle.Gray, size = ButtonSize.Small, fullWidth = false)
                    } else {
                        IosButton(stringResource(R.string.terminal_reconnect), { actions.onReconnect(tab.id) }, style = ButtonStyle.Filled, size = ButtonSize.Small, fullWidth = false)
                    }
                }
                else -> Unit
            }
        }
    }
}

/** 输入框模式：整行编辑后再发送（适合中文、长命令）。 */
@Composable
private fun InputBoxRow(actions: TerminalActions, voiceAvailable: Boolean) {
    val c = Galaxy.colors
    var text by remember { mutableStateOf("") }
    val send = {
        actions.onSendLine(text)
        text = ""
    }
    Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 10.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        IosTextField(
            value = text,
            onValueChange = { text = it },
            placeholder = stringResource(R.string.terminal_input_hint),
            singleLine = false,
            maxLines = 4,
            textStyle = Galaxy.type.subheadline.copy(fontFamily = FontFamily.Monospace),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send, autoCorrectEnabled = false),
            keyboardActions = KeyboardActions(onSend = { send() }),
            modifier = Modifier.weight(1f),
        )
        if (voiceAvailable) {
            Spacer(Modifier.width(8.dp))
            CircleIconButton(Lucide.Mic, stringResource(R.string.terminal_voice), actions::onVoice, size = 36.dp, iconSize = 18.dp, tint = c.label)
        }
        Spacer(Modifier.width(8.dp))
        CircleIconButton(Glyphs.ArrowUp, stringResource(R.string.terminal_send), send, size = 36.dp, iconSize = 17.dp, tint = c.onAccent, background = c.accent)
    }
}

private sealed class XKey(val label: String) {
    class Code(label: String, val keyCode: Int, val icon: ImageVector? = null) : XKey(label)
    class Char(label: String, val text: String = label) : XKey(label)
    class Mod(label: String, val ctrl: Boolean) : XKey(label)
    class Action(label: String, val icon: ImageVector, val id: String) : XKey(label)
    data object Separator : XKey("")
}

/** 特殊键：与 iOS 键条同一组（esc tab ctrl alt 方向 片段 粘贴 | 符号 | home end pgup pgdn del F1–F12）。 */
private val EXTRA_KEYS: List<XKey> = buildList {
    add(XKey.Code("esc", KeyEvent.KEYCODE_ESCAPE))
    add(XKey.Code("tab", KeyEvent.KEYCODE_TAB))
    add(XKey.Mod("ctrl", ctrl = true))
    add(XKey.Mod("alt", ctrl = false))
    add(XKey.Code("←", KeyEvent.KEYCODE_DPAD_LEFT, Lucide.ArrowLeft))
    add(XKey.Code("↑", KeyEvent.KEYCODE_DPAD_UP, Lucide.ArrowUp))
    add(XKey.Code("↓", KeyEvent.KEYCODE_DPAD_DOWN, Lucide.ArrowDown))
    add(XKey.Code("→", KeyEvent.KEYCODE_DPAD_RIGHT, Lucide.ArrowRight))
    add(XKey.Action("snippets", Lucide.Code, "snippets"))
    add(XKey.Action("paste", Lucide.Clipboard, "paste"))
    add(XKey.Separator)
    listOf("|", "/", "-", "~", ":", "_", "*", "&", "$", ">", "<", "\\", "'", "\"", "`", "!", "#", "=", ";").forEach { add(XKey.Char(it)) }
    add(XKey.Separator)
    add(XKey.Code("home", KeyEvent.KEYCODE_MOVE_HOME))
    add(XKey.Code("end", KeyEvent.KEYCODE_MOVE_END))
    add(XKey.Code("pgup", KeyEvent.KEYCODE_PAGE_UP))
    add(XKey.Code("pgdn", KeyEvent.KEYCODE_PAGE_DOWN))
    add(XKey.Code("del", KeyEvent.KEYCODE_FORWARD_DEL))
    val fKeys = listOf(
        KeyEvent.KEYCODE_F1, KeyEvent.KEYCODE_F2, KeyEvent.KEYCODE_F3, KeyEvent.KEYCODE_F4, KeyEvent.KEYCODE_F5, KeyEvent.KEYCODE_F6,
        KeyEvent.KEYCODE_F7, KeyEvent.KEYCODE_F8, KeyEvent.KEYCODE_F9, KeyEvent.KEYCODE_F10, KeyEvent.KEYCODE_F11, KeyEvent.KEYCODE_F12,
    )
    fKeys.forEachIndexed { i, code -> add(XKey.Code("F${i + 1}", code)) }
}

/** 底部特殊键条：常驻、横向滚动；Ctrl / Alt 是一次性修饰键（按下高亮）。最左是弹出 / 收起键盘。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun ExtraKeysBar(mods: ModifierKeys, ref: TerminalViewRef, onSnippets: () -> Unit = {}, onPaste: () -> Unit = {}) {
    val c = Galaxy.colors
    Row(
        Modifier.fillMaxWidth().height(50.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.padding(start = 6.dp)) {
            // 键盘弹着时这颗键变成「收起键盘」（与 iOS 端一致）
            val imeShown = WindowInsets.isImeVisible
            if (imeShown) {
                CircleIconButton(Glyphs.ChevronDown, stringResource(R.string.terminal_keyboard_hide), ref::hideKeyboard, size = 38.dp, iconSize = 18.dp, tint = c.label, background = Color.Transparent)
            } else {
                CircleIconButton(Lucide.Keyboard, stringResource(R.string.terminal_keyboard), ref::showKeyboard, size = 38.dp, iconSize = 20.dp, tint = c.label, background = Color.Transparent)
            }
        }
        Row(
            Modifier.weight(1f).horizontalScroll(rememberScrollState()).padding(start = 2.dp, end = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            EXTRA_KEYS.forEach { k ->
                when (k) {
                    XKey.Separator -> Box(Modifier.padding(horizontal = 2.dp).width(1.dp).height(22.dp).background(c.separator))
                    else -> {
                        val active = k is XKey.Mod && (if (k.ctrl) mods.ctrl.value else mods.alt.value)
                        val onClick: () -> Unit = when (k) {
                            is XKey.Code -> ({ ref.sendKey(k.keyCode, mods) })
                            is XKey.Char -> ({ ref.sendChar(k.text, mods) })
                            is XKey.Mod -> ({ if (k.ctrl) mods.ctrl.value = !mods.ctrl.value else mods.alt.value = !mods.alt.value })
                            is XKey.Action -> ({ if (k.id == "snippets") onSnippets() else onPaste() })
                            XKey.Separator -> ({})
                        }
                        KeyCap(k, active, onClick)
                    }
                }
            }
        }
    }
}

@Composable
private fun KeyCap(k: XKey, active: Boolean, onClick: () -> Unit) {
    val c = Galaxy.colors
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val bg = when {
        active -> c.accent
        pressed -> c.fill
        else -> c.tertiaryFill
    }
    val fg = if (active) c.onAccent else c.label
    Box(
        Modifier
            .height(36.dp)
            .widthIn(min = 38.dp)
            .clip(RoundedCornerShape(9.dp))
            .background(bg)
            .clickable(interactionSource = source, indication = null, onClick = onClick)
            .padding(horizontal = 10.dp),
        contentAlignment = Alignment.Center,
    ) {
        val icon = (k as? XKey.Code)?.icon ?: (k as? XKey.Action)?.icon
        if (icon != null) {
            Icon(icon, if (k is XKey.Action) stringResource(if (k.id == "snippets") R.string.terminal_snippets else R.string.paste) else k.label, tint = fg, modifier = Modifier.size(17.dp))
        } else {
            Text(
                k.label,
                color = fg,
                fontFamily = FontFamily.Monospace,
                fontWeight = FontWeight.Medium,
                fontSize = if (k.label.length > 2) 13.sp else 15.sp,
            )
        }
    }
}

/** 片段面板：可搜索；每项可「插入」（只放进命令行）或「执行」（回车）。 */
@Composable
fun SnippetsSheet(snippets: List<VaultData.Snippet>, onInsert: (VaultData.Snippet) -> Unit, onRun: (VaultData.Snippet) -> Unit, onDismiss: () -> Unit) {
    IosSheet(onDismissRequest = onDismiss, title = stringResource(R.string.snippets_title)) {
        SnippetsContent(snippets, onInsert, onRun)
    }
}

@Composable
fun SnippetsContent(snippets: List<VaultData.Snippet>, onInsert: (VaultData.Snippet) -> Unit, onRun: (VaultData.Snippet) -> Unit) {
    val c = Galaxy.colors
    var query by remember { mutableStateOf("") }
    val shown = snippets.filter { s ->
        val q = query.trim().lowercase()
        q.isEmpty() || s.label.lowercase().contains(q) || s.command.lowercase().contains(q) || s.tags.any { it.lowercase().contains(q) }
    }
    Column(Modifier.fillMaxWidth()) {
        IosTextField(
            value = query,
            onValueChange = { query = it },
            placeholder = stringResource(R.string.snippets_search),
            leadingIcon = Lucide.Search,
            modifier = Modifier.padding(horizontal = PageMargin).fillMaxWidth().clip(CircleShape),
        )
        Spacer(Modifier.height(14.dp))
        if (shown.isEmpty()) {
            EmptyState(Lucide.Code, stringResource(if (snippets.isEmpty()) R.string.snippets_empty else R.string.search_empty))
        } else {
            LazyColumn(Modifier.heightIn(max = 440.dp), contentPadding = PaddingValues(bottom = 8.dp)) {
                item {
                    GroupedSection {
                        shown.forEach { s ->
                            ListRow(
                                s.label,
                                subtitle = s.command,
                                subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                                subtitleMaxLines = 2,
                                trailing = {
                                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                                        IosButton(stringResource(R.string.snippets_insert), { onInsert(s) }, style = ButtonStyle.Gray, size = ButtonSize.Mini, fullWidth = false)
                                        CircleIconButton(Lucide.PlayFill, stringResource(R.string.snippets_run), { onRun(s) }, size = 28.dp, iconSize = 12.dp, tint = c.onAccent, background = c.accent)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 会话面板：本机打开的会话 + 被控端上的会话（可接续、结束前确认）+ 新建。 */
@Composable
fun SessionsPanel(
    tabs: List<TerminalTabUi>,
    activeId: Long?,
    remoteTitle: String?,
    remote: List<TerminalSessionInfo>?,
    openRemoteIds: Set<String>,
    onSelect: (Long) -> Unit,
    onAttach: (String) -> Unit,
    onKillRemote: (String) -> Unit,
    onNew: () -> Unit,
) {
    val c = Galaxy.colors
    var killing by remember { mutableStateOf<TerminalSessionInfo?>(null) }
    Column(Modifier.fillMaxWidth().heightIn(max = 560.dp).verticalScroll(rememberScrollState())) {
        GroupedSection(headerTrailing = { InfoButton(stringResource(R.string.terminal_sessions_info), size = 15.dp) }, header = "") {
            tabs.forEach { t ->
                ListRow(
                    t.title,
                    subtitle = t.targetName,
                    leading = { SessionDot(statusColor(t.status)) },
                    leadingWidth = 30.dp,
                    selected = t.id == activeId,
                    trailing = if (t.id == activeId) ({ Icon(Glyphs.Checkmark, null, tint = c.accent, modifier = Modifier.size(16.dp)) }) else null,
                    onClick = { onSelect(t.id) },
                )
            }
        }
        if (remoteTitle != null) {
            GroupedSection(header = remoteTitle) {
                when {
                    remote == null -> Box(Modifier.fillMaxWidth().padding(18.dp), contentAlignment = Alignment.Center) { ActivityIndicator(size = 20.dp) }
                    remote.none { it.id !in openRemoteIds } -> ListRow(stringResource(R.string.terminal_no_remote_sessions), titleColor = c.secondaryLabel)
                    else -> remote.filter { it.id !in openRemoteIds }.forEach { r ->
                        // 左滑也能结束（与 iOS 端一致）；副标题带创建时间
                        SwipeActionsRow(
                            modifier = Modifier.separatorInset(PageMargin + 30.dp + 14.dp),
                            trailing = listOf(SwipeAction(stringResource(R.string.terminal_kill), Lucide.CircleX, c.red) { killing = r }),
                        ) {
                            ListRow(
                                r.title,
                                subtitle = "${r.id}  ·  " + stringResource(if (r.attached) R.string.terminal_attached_elsewhere else R.string.terminal_detached_state) +
                                    "  ·  " + relativeTime(r.createdAt),
                                subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                                leading = { SessionDot(if (r.attached) c.warning else c.offline) },
                                leadingWidth = 30.dp,
                                onClick = { onAttach(r.id) },
                                trailing = {
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                                        CircleIconButton(Glyphs.XMark, stringResource(R.string.terminal_kill), { killing = r }, size = 28.dp, iconSize = 11.dp, tint = c.red)
                                        IosButton(stringResource(R.string.terminal_attach), { onAttach(r.id) }, style = ButtonStyle.Gray, size = ButtonSize.Mini, fullWidth = false)
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
        IosButton(
            stringResource(R.string.terminal_new_session), onNew,
            icon = Glyphs.Plus, style = ButtonStyle.Gray,
            modifier = Modifier.padding(start = PageMargin, end = PageMargin, bottom = 16.dp),
        )
    }
    killing?.let { r ->
        ConfirmDialog(
            title = stringResource(R.string.terminal_kill_title),
            message = stringResource(R.string.terminal_kill_message),
            confirmText = stringResource(R.string.terminal_kill),
            destructive = true,
            onConfirm = { onKillRemote(r.id) },
            onDismiss = { killing = null },
        )
    }
}

@Composable
private fun SessionDot(color: Color) {
    Box(Modifier.size(30.dp).clip(CircleShape).background(Galaxy.colors.tertiaryFill), contentAlignment = Alignment.Center) {
        StatusDot(color, size = 8.dp)
    }
}
