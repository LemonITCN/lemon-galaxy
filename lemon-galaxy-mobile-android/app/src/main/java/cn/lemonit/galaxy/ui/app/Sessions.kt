package cn.lemonit.galaxy.ui.app

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.app.TabStatus
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.core.bridge.TerminalSessionInfo
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.ui.components.ConfirmDialog
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IconRowInset
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.components.SwipeActionsRow
import cn.lemonit.galaxy.ui.components.SwipeAction
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.remote.RemoteDesktopController
import cn.lemonit.galaxy.ui.theme.Galaxy
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.WeakHashMap

/** 一个打开中的会话：终端标签或远程桌面（与 iOS 端的 SessionStore 同一含义）。 */
sealed interface SessionKey {
    data class Terminal(val tabId: Long) : SessionKey
    data class Remote(val deviceId: String) : SessionKey
}

/** 打开设备终端前询问是否接续那台设备上保留的会话。 */
data class ResumeRequest(val target: TargetRef.Device, val sessions: List<TerminalSessionInfo>)

/**
 * 会话中枢：远程桌面会话（离开画面不断开，收起后在后台保持连接）、最近用过的会话、接续询问。
 * 终端标签本身在 TerminalController 里。
 */
class SessionHub {
    /** deviceId → 远程桌面控制器（打开顺序即插入顺序）。 */
    val remotes = mutableStateMapOf<String, RemoteDesktopController>()
    val remoteOrder = mutableStateListOf<String>()
    var last by mutableStateOf<SessionKey?>(null)
    var resume by mutableStateOf<ResumeRequest?>(null)

    /** 远程桌面停录像后待弹的保存提示（deviceId → 录像）。 */
    val savedRecordings = mutableStateMapOf<String, cn.lemonit.galaxy.core.bridge.RecordingInfo>()

    /** 当前界面的 Context（取跟随应用内语言的文字、录像目录）；控制器比界面活得久，不直接持有 Activity。 */
    var uiContext: java.lang.ref.WeakReference<android.content.Context>? = null

    /** 取已有的远程桌面会话，没有就新建（[create] 里负责 start）。 */
    fun remote(deviceId: String, create: () -> RemoteDesktopController): RemoteDesktopController =
        remotes[deviceId] ?: create().also {
            remotes[deviceId] = it
            remoteOrder.remove(deviceId)
            remoteOrder.add(deviceId)
        }

    /** 断开并移除远程桌面会话。 */
    fun closeRemote(deviceId: String) {
        remotes.remove(deviceId)?.close()
        remoteOrder.remove(deviceId)
        if (last == SessionKey.Remote(deviceId)) last = null
    }

    fun closeAll() {
        remotes.values.forEach { runCatching { it.close() } }
        remotes.clear()
        remoteOrder.clear()
        savedRecordings.clear()
        last = null
        resume = null
    }
}

private val hubs = WeakHashMap<AppContainer, SessionHub>()

/** 每个 AppContainer 一个会话中枢。 */
val AppContainer.sessions: SessionHub get() = synchronized(hubs) { hubs.getOrPut(this) { SessionHub() } }

/**
 * 打开终端：设备终端在没有本地标签、且设置里开着「询问接续」时，先查那台设备上保留的会话，
 * 有就弹接续面板（与 iOS 端一致），没有（或查询失败、超时）直接新开。
 */
fun openTerminal(container: AppContainer, nav: Navigator, target: TargetRef) {
    val hasLocal = container.terminals.tabs.value.any { it.target == target }
    if (target !is TargetRef.Device || hasLocal || !container.settings.prefs.value.askResumeTerminal) {
        container.terminals.open(target)
        nav.push(Route.Terminal(target))
        return
    }
    container.scope.launch {
        val kept = withTimeoutOrNull(4_000) { runCatching { container.terminals.remoteSessions(target) }.getOrNull() }.orEmpty()
        if (kept.isEmpty()) {
            container.terminals.open(target)
            nav.push(Route.Terminal(target))
        } else {
            container.sessions.resume = ResumeRequest(target, kept)
        }
    }
}

/** 一个会话在胶囊、列表里显示用的信息。 */
private class SessionView(val key: SessionKey, val title: String, val subtitle: String?, val icon: ImageVector, val connected: Boolean)

@Composable
private fun sessionViews(container: AppContainer): List<SessionView> {
    val hub = container.sessions
    val tabs by container.terminals.tabs.collectAsState()
    val data by container.hosts.data.collectAsState()
    val terminals = tabs.map { t ->
        val title by t.title.collectAsState()
        val status by t.status.collectAsState()
        SessionView(SessionKey.Terminal(t.id), title.ifBlank { t.targetName }, t.targetName.takeIf { it != title }, Lucide.SquareTerminal, status is TabStatus.Connected)
    }
    val remotes = hub.remoteOrder.map { id -> SessionView(SessionKey.Remote(id), data.deviceName(id), null, Lucide.Monitor, true) }
    return remotes + terminals
}

/** 终端顶栏标题菜单的会话列表：点一项就地切到那个会话（替换当前终端页，与 iOS 端一致）。 */
@Composable
fun terminalSessionChoices(container: AppContainer, nav: Navigator, currentTabId: Long?): List<cn.lemonit.galaxy.ui.terminal.SessionChoice> =
    sessionViews(container).map { v ->
        cn.lemonit.galaxy.ui.terminal.SessionChoice(v.title, v.icon, v.key == currentTabId?.let { SessionKey.Terminal(it) }) {
            when (val k = v.key) {
                is SessionKey.Terminal -> openSession(container, nav, k)
                is SessionKey.Remote -> {
                    val r = Route.Remote(k.deviceId)
                    if (nav.top is Route.Terminal) nav.replace(r) else nav.push(r)
                }
            }
        }
    }

/** 打开某个会话（压栈进终端或远程桌面）。 */
fun openSession(container: AppContainer, nav: Navigator, key: SessionKey) {
    when (key) {
        is SessionKey.Terminal -> {
            val tab = container.terminals.tabs.value.firstOrNull { it.id == key.tabId } ?: return
            container.terminals.select(tab.id)
            val r = Route.Terminal(tab.target)
            if (nav.top is Route.Terminal) nav.replace(r) else nav.push(r)
        }
        is SessionKey.Remote -> nav.push(Route.Remote(key.deviceId))
    }
}

/** 关闭会话：终端只断开（被控端保留，SSH 直接结束），远程桌面断开。 */
fun closeSession(container: AppContainer, key: SessionKey) {
    when (key) {
        is SessionKey.Terminal -> container.terminals.tabs.value.firstOrNull { it.id == key.tabId }?.let {
            container.terminals.close(it, kill = it.target is TargetRef.Ssh)
        }
        is SessionKey.Remote -> container.sessions.closeRemote(key.deviceId)
    }
}

/**
 * 标签栏上方的「会话」胶囊（iOS 端同款）：强调色胶囊里是当前会话的图标与名称，多个会话时带数量；
 * 只有一个会话时点了直接回去，多个时弹会话列表。
 */
@Composable
fun SessionsCapsule(container: AppContainer, nav: Navigator, modifier: Modifier = Modifier) {
    val views = sessionViews(container)
    if (views.isEmpty()) return
    val hub = container.sessions
    var listOpen by androidx.compose.runtime.remember { mutableStateOf(false) }
    val current = views.firstOrNull { it.key == hub.last } ?: views.first()
    val c = Galaxy.colors
    val source = androidx.compose.runtime.remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    Row(
        modifier
            .widthIn(max = 320.dp)
            .scale(if (pressed) 0.96f else 1f)
            .shadow(12.dp, CircleShape, ambientColor = c.glassShadow, spotColor = c.glassShadow)
            .clip(CircleShape)
            .background(c.accent)
            .clickable(interactionSource = source, indication = null, role = Role.Button) {
                if (views.size == 1) openSession(container, nav, current.key) else listOpen = true
            }
            .padding(start = 16.dp, end = 14.dp, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(current.icon, null, tint = c.onAccent, modifier = Modifier.size(17.dp))
        Spacer(Modifier.width(8.dp))
        Text(current.title, style = Galaxy.type.subheadlineEmphasized, color = c.onAccent, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        if (views.size > 1) {
            Spacer(Modifier.width(8.dp))
            Box(Modifier.clip(CircleShape).background(c.onAccent.copy(alpha = 0.25f)).padding(horizontal = 7.dp, vertical = 1.dp)) {
                Text("${views.size}", style = Galaxy.type.caption1Emphasized, color = c.onAccent)
            }
        }
        Spacer(Modifier.width(8.dp))
        Icon(Glyphs.ChevronUp, null, tint = c.onAccent, modifier = Modifier.size(12.dp))
    }
    if (listOpen) {
        SessionsSheet(container, nav, onDismiss = { listOpen = false })
    }
}

/** 会话列表面板：点一项回到那个会话，右侧关闭。 */
@Composable
fun SessionsSheet(container: AppContainer, nav: Navigator, onDismiss: () -> Unit) {
    val views = sessionViews(container)
    val c = Galaxy.colors
    IosSheet(onDismissRequest = onDismiss, title = stringResource(R.string.session_title)) {
        Column(Modifier.padding(top = 6.dp, bottom = 4.dp)) {
            if (views.isEmpty()) {
                Text(
                    stringResource(R.string.session_none),
                    style = Galaxy.type.subheadline,
                    color = c.secondaryLabel,
                    modifier = Modifier.padding(horizontal = PageMargin + 8.dp, vertical = 24.dp),
                )
            } else {
                GroupedSection {
                    views.forEach { v ->
                        ListRow(
                            v.title,
                            subtitle = v.subtitle,
                            icon = v.icon,
                            iconBackground = if (v.key is SessionKey.Remote) c.indigo else c.green,
                            selected = v.key == container.sessions.last,
                            onClick = {
                                onDismiss()
                                openSession(container, nav, v.key)
                            },
                            trailing = {
                                CircleIconButton(Glyphs.XMark, stringResource(R.string.close), { closeSession(container, v.key) }, size = 28.dp, iconSize = 12.dp)
                            },
                        )
                    }
                }
            }
        }
    }
}

/** 平板侧栏里的「会话」分组。 */
@Composable
fun SidebarSessions(container: AppContainer, nav: Navigator, compact: Boolean) {
    val views = sessionViews(container)
    if (views.isEmpty()) return
    val c = Galaxy.colors
    if (!compact) {
        Text(
            stringResource(R.string.session_title),
            style = Galaxy.type.footnoteEmphasized,
            color = c.secondaryLabel,
            modifier = Modifier.padding(start = 14.dp, top = 16.dp, bottom = 4.dp),
        )
    } else {
        Spacer(Modifier.size(10.dp))
    }
    // 右栏正显示的终端会话是选中态（与 iOS 端一致）；长按弹菜单关闭
    val activeTerminal by container.terminals.active.collectAsState()
    val shownKey: SessionKey? = when (val t = nav.top) {
        is Route.Terminal -> activeTerminal?.let { SessionKey.Terminal(it) }
        is Route.Remote -> SessionKey.Remote(t.deviceId)
        else -> null
    }
    views.forEach { v ->
        var menu by androidx.compose.runtime.remember { mutableStateOf(false) }
        Box {
            cn.lemonit.galaxy.ui.components.SidebarItem(
                label = v.title,
                icon = v.icon,
                selected = v.key == shownKey,
                onClick = { openSession(container, nav, v.key) },
                compact = compact,
                modifier = Modifier,
                onLongClick = { menu = true },
            )
            cn.lemonit.galaxy.ui.components.IosMenu(menu, onDismissRequest = { menu = false }) {
                cn.lemonit.galaxy.ui.components.IosMenuItem(stringResource(R.string.close), {
                    menu = false
                    closeSession(container, v.key)
                }, icon = Glyphs.XMark, destructive = true)
            }
        }
    }
}

/**
 * 接续面板：列出那台设备上保留的终端会话（副标题带创建时间），点一个接续，或新开一个。
 * 组头 i 说明会话保留；左滑结束会话（要确认，结束后从列表去掉，与 iOS 端一致）。
 */
@Composable
fun ResumeSheetHost(container: AppContainer, nav: Navigator) {
    val req = container.sessions.resume ?: return
    val c = Galaxy.colors
    val dismiss = { container.sessions.resume = null }
    var killing by androidx.compose.runtime.remember { mutableStateOf<TerminalSessionInfo?>(null) }
    IosSheet(onDismissRequest = dismiss, title = stringResource(R.string.terminal_resume_title)) {
        Column(Modifier.padding(top = 6.dp, bottom = 8.dp)) {
            GroupedSection(
                header = stringResource(R.string.terminal_remote_sessions, container.hosts.data.value.deviceName(req.target.deviceId)),
                headerTrailing = { InfoButton(stringResource(R.string.terminal_sessions_info), size = 15.dp) },
            ) {
                if (req.sessions.isEmpty()) {
                    ListRow(stringResource(R.string.terminal_no_remote_sessions), titleColor = c.secondaryLabel)
                }
                req.sessions.forEach { s ->
                    androidx.compose.runtime.key(s.id) {
                        SwipeActionsRow(
                            modifier = Modifier.separatorInset(IconRowInset),
                            trailing = listOf(SwipeAction(stringResource(R.string.terminal_kill), Lucide.CircleX, c.red) { killing = s }),
                        ) {
                            ListRow(
                                s.title.ifBlank { s.id.take(8) },
                                subtitle = if (s.attached) stringResource(R.string.terminal_attached_elsewhere) else relativeTime(s.createdAt),
                                icon = Lucide.SquareTerminal, iconBackground = c.green,
                                onClick = {
                                    dismiss()
                                    container.terminals.open(req.target, attachId = s.id)
                                    nav.push(Route.Terminal(req.target))
                                },
                                trailing = { Text(stringResource(R.string.terminal_attach), style = Galaxy.type.body, color = c.accent) },
                            )
                        }
                    }
                }
            }
            IosButton(
                stringResource(R.string.terminal_new_session),
                {
                    dismiss()
                    container.terminals.open(req.target, forceNew = true)
                    nav.push(Route.Terminal(req.target))
                },
                style = ButtonStyle.Tinted,
                icon = Glyphs.Plus,
                modifier = Modifier.padding(horizontal = PageMargin).heightIn(min = 50.dp),
            )
        }
    }
    killing?.let { s ->
        ConfirmDialog(
            title = stringResource(R.string.terminal_kill_title),
            message = stringResource(R.string.terminal_kill_message),
            confirmText = stringResource(R.string.terminal_kill),
            destructive = true,
            onConfirm = {
                container.scope.launch {
                    try {
                        container.terminals.killRemote(req.target, s.id)
                    } catch (e: Exception) {
                        e.userMessage().takeIf { it.isNotEmpty() }?.let(container::toastError)
                    }
                    container.sessions.resume?.let { r -> container.sessions.resume = r.copy(sessions = r.sessions.filter { it.id != s.id }) }
                }
            },
            onDismiss = { killing = null },
        )
    }
}
