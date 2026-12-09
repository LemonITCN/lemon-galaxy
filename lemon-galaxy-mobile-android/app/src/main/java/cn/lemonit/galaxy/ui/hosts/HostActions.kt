package cn.lemonit.galaxy.ui.hosts

import android.content.res.Resources
import androidx.compose.foundation.background
import cn.lemonit.galaxy.ui.components.deviceStatusColor
import cn.lemonit.galaxy.ui.components.StatusDot
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.DeviceUpgrade
import cn.lemonit.galaxy.app.HostItem
import cn.lemonit.galaxy.app.HostsData
import cn.lemonit.galaxy.app.RemoteUpgrade
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.Pill
import cn.lemonit.galaxy.ui.components.Tag
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

enum class HostAction { REMOTE, TERMINAL, FILES, EDIT, FAVORITE, MOVE, DELETE, WAKE, UPGRADE }

/** 远程开机成功的提示：代发名单里空字符串是本机。 */
fun wakeSentMessage(res: Resources, relays: List<String>): String {
    val names = relays.map { it.ifEmpty { res.getString(R.string.wake_this_device) } }.distinct()
    if (relays.isEmpty() || relays.all { it.isEmpty() }) return res.getString(R.string.wake_sent_local)
    return res.getString(R.string.wake_sent_via, names.joinToString(res.getString(R.string.list_separator)))
}

/** 设备有没有图形界面（能远程桌面）。Linux 被控端 2026-11-24 起也能；没有桌面的 Linux 服务器连上后由被控端说明原因。 */
fun HostItem.Device.hasDisplay() = device.platform == Platform.MACOS || device.platform == Platform.WINDOWS || device.platform == Platform.LINUX
fun HostItem.Device.reachable() = device.online || device.lanSeen

/**
 * SSH 主机的连接路径文字：直连 / 经设备 X / 经 SSH 主机 Y。
 * 有直连会话时用内核报告的 [liveVia]（direct、device:<名>、ssh:<名>），否则按条目里配置的跳转推断。
 */
@Composable
fun sshViaText(data: HostsData, host: VaultData.SshHost, liveVia: String?): String {
    val (kind, name) = when {
        liveVia != null -> when {
            liveVia.startsWith("device:") -> "device" to liveVia.removePrefix("device:")
            liveVia.startsWith("ssh:") -> "ssh" to liveVia.removePrefix("ssh:")
            else -> "direct" to ""
        }
        !host.jumpDeviceId.isNullOrEmpty() -> "device" to data.deviceName(host.jumpDeviceId)
        !host.jumpHostId.isNullOrEmpty() -> "ssh" to ((data.entry(host.jumpHostId)?.data as? VaultData.SshHost)?.label ?: host.jumpHostId)
        else -> "direct" to ""
    }
    return when (kind) {
        "device" -> stringResource(R.string.ssh_via_device, name)
        "ssh" -> stringResource(R.string.ssh_via_host, name)
        else -> stringResource(R.string.ssh_via_direct)
    }
}

/**
 * 点设备 / 主机弹出的详情面板内容（底部面板与平板详情栏共用，两端同一结构）：
 * 头部（图标、名称、状态）→ 标签（主机名、架构、版本、#标签）→ SSH 连接路径 → 动作方块（远程桌面 / 终端 / 文件）
 * → 离线时的「远程开机」→ 升级卡片 → 编辑 / 收藏 / 移动 / 删除。
 */
@Composable
fun HostActionsContent(
    item: HostItem,
    onAction: (HostAction) -> Unit,
    modifier: Modifier = Modifier,
    sshVia: String? = null,
    sshConnected: Boolean = false,
    canWake: Boolean = false,
    /** 本机跟踪的这台设备的升级状态（界面显示时与服务器报的合并，见 RemoteUpgrade.shown） */
    upgrade: DeviceUpgrade? = null,
    /** 远程开机进行中（按钮转圈）与结果（成功 / 失败的文字，就地显示在按钮下方） */
    waking: Boolean = false,
    wakeResult: Pair<Boolean, String>? = null,
) {
    val c = Galaxy.colors
    Column(modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 4.dp)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            val (icon, tint) = badgeFor(item)
            Box {
                PlatformBadge(icon, tint, size = 52.dp)
                // 设备的在线状态点叠在图标右下角（与 iOS 端一致）
                if (item is HostItem.Device) {
                    Box(
                        Modifier
                            .align(Alignment.BottomEnd)
                            .offset(3.dp, 3.dp)
                            .size(15.dp)
                            .clip(CircleShape)
                            .background(c.groupedBackground),
                        contentAlignment = Alignment.Center,
                    ) { StatusDot(deviceStatusColor(item.device), size = 11.dp) }
                }
            }
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(item.title, style = Galaxy.type.title3, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(
                    subtitleFor(item),
                    style = Galaxy.type.subheadline,
                    color = c.secondaryLabel,
                    maxLines = 2,
                    fontFamily = if (item is HostItem.Device) null else FontFamily.Monospace,
                )
            }
        }
        val tags = buildList {
            if (item is HostItem.Device) {
                add(item.device.hostname)
                add(item.device.arch)
                add("v" + item.device.appVersion)
            }
            item.tags.forEach { add("#$it") }
        }
        if (tags.isNotEmpty()) {
            Row(
                Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) { tags.forEach { Tag(it) } }
        }
        if (item is HostItem.Ssh && sshVia != null) {
            Row(Modifier.padding(horizontal = 20.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Lucide.Route, null, tint = c.secondaryLabel, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(8.dp))
                Text(
                    stringResource(R.string.ssh_via) + "  " + sshVia,
                    style = Galaxy.type.footnote,
                    color = c.secondaryLabel,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (sshConnected) {
                    Spacer(Modifier.width(8.dp))
                    Pill(stringResource(R.string.ssh_connected), c.green)
                }
            }
        }
        Spacer(Modifier.height(10.dp))
        when (item) {
            is HostItem.Device -> {
                val ok = item.reachable()
                Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    if (item.hasDisplay()) ActionTile(Lucide.Monitor, stringResource(R.string.action_remote_desktop), ok) { onAction(HostAction.REMOTE) }
                    ActionTile(Lucide.SquareTerminal, stringResource(R.string.action_terminal), ok) { onAction(HostAction.TERMINAL) }
                    ActionTile(Lucide.Folder, stringResource(R.string.action_files), ok) { onAction(HostAction.FILES) }
                }
                if (!ok) {
                    Text(
                        stringResource(R.string.device_offline),
                        style = Galaxy.type.footnote,
                        color = c.secondaryLabel,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 10.dp),
                    )
                    // 升级途中对方重启离线是正常的（不管谁发起的），不提供远程开机
                    if (canWake && RemoteUpgrade.shown(item.device, upgrade)?.running != true) DeviceWakeRow(waking, wakeResult) { onAction(HostAction.WAKE) }
                }
                if (showUpgradeCard(item.device, upgrade)) {
                    Spacer(Modifier.height(10.dp))
                    UpgradeCard(item.device, upgrade, onUpgrade = { onAction(HostAction.UPGRADE) })
                }
            }
            is HostItem.Ssh -> Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                ActionTile(Lucide.SquareTerminal, stringResource(R.string.action_terminal), true) { onAction(HostAction.TERMINAL) }
                ActionTile(Lucide.Folder, stringResource(R.string.action_files), true) { onAction(HostAction.FILES) }
            }
            is HostItem.Rdp -> Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin), verticalAlignment = Alignment.CenterVertically) {
                ActionTile(Lucide.Monitor, stringResource(R.string.action_remote_desktop), true) { onAction(HostAction.REMOTE) }
                Spacer(Modifier.width(4.dp))
                InfoButton(stringResource(R.string.rdp_info))
            }
        }
        Spacer(Modifier.height(18.dp))
        GroupedSection {
            SheetRow(Lucide.Pencil, stringResource(R.string.edit)) { onAction(HostAction.EDIT) }
            SheetRow(
                if (item.favorite) Lucide.Star else Lucide.StarFill,
                stringResource(if (item.favorite) R.string.action_unfavorite else R.string.action_favorite),
            ) { onAction(HostAction.FAVORITE) }
            SheetRow(Lucide.FolderInput, stringResource(R.string.action_move)) { onAction(HostAction.MOVE) }
            SheetRow(
                Lucide.Trash2,
                stringResource(if (item is HostItem.Device) R.string.action_remove_device else R.string.delete),
                destructive = true,
            ) { onAction(HostAction.DELETE) }
        }
    }
}

/**
 * 离线设备的「远程开机」：按钮旁的 i 图标说明网络唤醒的前提；发送中按钮转圈，
 * 结果就地显示在按钮下方（与 iOS 端一致）。
 */
@Composable
fun DeviceWakeRow(waking: Boolean, result: Pair<Boolean, String>?, onWake: () -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.fillMaxWidth().padding(horizontal = PageMargin)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            IosButton(stringResource(R.string.action_wake), onWake, Modifier.weight(1f), style = ButtonStyle.Tinted, icon = Lucide.Power, enabled = !waking, loading = waking)
            Spacer(Modifier.width(4.dp))
            InfoButton(stringResource(R.string.wake_info))
        }
        if (result != null) {
            val (ok, text) = result
            Row(Modifier.padding(start = 4.dp, top = 8.dp), verticalAlignment = Alignment.Top) {
                Icon(if (ok) Lucide.CircleCheck else Lucide.TriangleAlert, null, tint = if (ok) c.green else c.red, modifier = Modifier.size(15.dp).padding(top = 1.dp))
                Spacer(Modifier.width(6.dp))
                Text(text, style = Galaxy.type.footnote, color = if (ok) c.green else c.red)
            }
        }
    }
}

/** 动作方块：圆角卡片里强调色图标 + 下方文字。 */
@Composable
private fun RowScope.ActionTile(icon: ImageVector, label: String, enabled: Boolean, onClick: () -> Unit) {
    val c = Galaxy.colors
    Column(
        Modifier
            .weight(1f)
            .clip(RoundedCornerShape(20.dp))
            .background(c.cell)
            .clickable(enabled = enabled, onClick = onClick)
            .alpha(if (enabled) 1f else 0.4f)
            .padding(vertical = 14.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Icon(icon, null, tint = c.accent, modifier = Modifier.size(25.dp))
        Spacer(Modifier.height(7.dp))
        Text(label, style = Galaxy.type.caption1Emphasized, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
    }
}

/** 面板里的一行操作：左侧线描图标（强调色或红色）+ 文字。 */
@Composable
fun SheetRow(icon: ImageVector, text: String, destructive: Boolean = false, onClick: () -> Unit) {
    val c = Galaxy.colors
    ListRow(
        text,
        icon = icon,
        iconTint = if (destructive) c.red else c.accent,
        titleColor = if (destructive) c.red else c.label,
        onClick = onClick,
    )
}

/** 旧调用方式：直接给文字颜色（红色即破坏性操作）。 */
@Composable
fun SheetRow(icon: ImageVector, text: String, color: androidx.compose.ui.graphics.Color, onClick: () -> Unit) {
    SheetRow(icon, text, destructive = color == Galaxy.colors.red || color == androidx.compose.material3.MaterialTheme.colorScheme.error, onClick = onClick)
}

/** 移动到文件夹：列出所有文件夹（缩进表示层级），排除自身与子孙；当前所在的打勾。 */
@Composable
fun MoveDialog(data: HostsData, excluded: Set<String>, current: String?, onPick: (String?) -> Unit, onDismiss: () -> Unit) {
    val rows = remember(data) {
        val out = mutableListOf<Pair<Int, cn.lemonit.galaxy.core.bridge.VaultEntry>>()
        fun walk(parent: String?, depth: Int) {
            data.folders.filter { it.folderId == parent }.sortedBy { it.sort }.forEach {
                out.add(depth to it)
                walk(it.id, depth + 1)
            }
        }
        walk(null, 0)
        out
    }
    IosSheet(onDismissRequest = onDismiss, title = stringResource(R.string.move_title)) {
        Column(Modifier.heightIn(max = 520.dp).verticalScroll(rememberScrollState()).padding(top = 6.dp)) {
            GroupedSection {
                FolderPickRow(0, stringResource(R.string.move_root), current == null, true, root = true) { onPick(null) }
                rows.forEach { (depth, e) ->
                    FolderPickRow(depth + 1, (e.data as VaultData.Folder).name, current == e.id, e.id !in excluded) { onPick(e.id) }
                }
            }
        }
    }
}

@Composable
private fun FolderPickRow(depth: Int, name: String, selected: Boolean, enabled: Boolean, root: Boolean = false, onClick: () -> Unit) {
    val c = Galaxy.colors
    ListRow(
        name,
        modifier = Modifier.padding(start = 18.dp * depth),
        icon = if (root) Lucide.House else Lucide.FolderFill,
        iconTint = c.accent,
        enabled = enabled,
        onClick = if (enabled && !selected) onClick else null,
        trailing = if (selected) ({ Icon(Glyphs.Checkmark, null, tint = c.accent, modifier = Modifier.size(17.dp)) }) else null,
    )
}

/** 协助连接的进度。 */
sealed interface AssistState {
    data object Idle : AssistState
    data object Waiting : AssistState
    data class Failed(val message: String) : AssistState

    /** 连上了：[deviceId] 是放进连接池的合成 id（assist:…），[name] 是对方主机名。 */
    data class Connected(val deviceId: String, val name: String, val hasDisplay: Boolean) : AssistState
}

/**
 * 临时协助（两端同一流程）：输入设备码与验证码 → 等对方本人点允许 → 连上后给出远程桌面 / 终端 / 文件入口。
 */
@Composable
fun AssistSheet(state: AssistState, onConnect: (String, String) -> Unit, onOpen: (HostAction) -> Unit, onDismiss: () -> Unit) {
    var code by remember { mutableStateOf("") }
    var verify by remember { mutableStateOf("") }
    val c = Galaxy.colors
    IosSheet(onDismissRequest = onDismiss, title = stringResource(R.string.assist_title)) {
        Column(Modifier.padding(top = 6.dp, bottom = 8.dp)) {
            when (state) {
                is AssistState.Connected -> {
                    Row(Modifier.padding(horizontal = 24.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        CircleGlyph(Glyphs.Checkmark, c.green, size = 24.dp)
                        Spacer(Modifier.width(10.dp))
                        Text(stringResource(R.string.assist_connected, state.name), style = Galaxy.type.headline, color = c.label)
                    }
                    Spacer(Modifier.height(16.dp))
                    GroupedSection {
                        if (state.hasDisplay) SheetRow(Lucide.Monitor, stringResource(R.string.action_remote_desktop)) { onOpen(HostAction.REMOTE) }
                        SheetRow(Lucide.SquareTerminal, stringResource(R.string.action_terminal)) { onOpen(HostAction.TERMINAL) }
                        SheetRow(Lucide.Folder, stringResource(R.string.action_files)) { onOpen(HostAction.FILES) }
                    }
                }
                else -> {
                    val waiting = state is AssistState.Waiting
                    Column(Modifier.padding(horizontal = 20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        IosTextField(
                            code, { v -> code = v.filter { it.isDigit() || it == ' ' }.take(11) },
                            placeholder = stringResource(R.string.assist_device_code),
                            enabled = !waiting,
                            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                            textStyle = Galaxy.type.title3.copy(fontFamily = FontFamily.Monospace),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        IosTextField(
                            verify, { verify = it.trim() },
                            placeholder = stringResource(R.string.assist_verification),
                            enabled = !waiting,
                            textStyle = Galaxy.type.title3.copy(fontFamily = FontFamily.Monospace),
                            modifier = Modifier.fillMaxWidth(),
                        )
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) { InfoButton(stringResource(R.string.assist_info), size = 15.dp) }
                        if (waiting) {
                            Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(vertical = 4.dp)) {
                                ActivityIndicator(size = 18.dp)
                                Spacer(Modifier.width(10.dp))
                                Text(stringResource(R.string.assist_waiting), style = Galaxy.type.subheadline, color = c.secondaryLabel)
                            }
                        }
                        if (state is AssistState.Failed) {
                            Row(verticalAlignment = Alignment.Top) {
                                Icon(Lucide.TriangleAlert, null, tint = c.red, modifier = Modifier.size(17.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(state.message, style = Galaxy.type.subheadline, color = c.red)
                            }
                        }
                        IosButton(
                            stringResource(R.string.assist_connect),
                            { onConnect(code.filter { it.isDigit() }, verify) },
                            enabled = code.count { it.isDigit() } == 9 && verify.length >= 6 && !waiting,
                            loading = waiting,
                            modifier = Modifier.padding(top = 4.dp),
                        )
                    }
                }
            }
        }
    }
}
