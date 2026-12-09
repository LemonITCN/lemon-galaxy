package cn.lemonit.galaxy.ui.hosts

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.DeviceUpgrade
import cn.lemonit.galaxy.app.HostItem
import cn.lemonit.galaxy.app.HostTree
import cn.lemonit.galaxy.app.HostsData
import cn.lemonit.galaxy.app.RdpForward
import cn.lemonit.galaxy.app.TreeRow
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.core.bridge.VaultEntry
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.BarIcon
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.EmptyState
import cn.lemonit.galaxy.ui.components.FilterPill
import cn.lemonit.galaxy.ui.components.GlassGroup
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosMenu
import cn.lemonit.galaxy.ui.components.IosMenuDivider
import cn.lemonit.galaxy.ui.components.IosMenuItem
import cn.lemonit.galaxy.ui.components.LargeTitlePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.SearchField
import cn.lemonit.galaxy.ui.components.StatusDot
import cn.lemonit.galaxy.ui.components.SwipeAction
import cn.lemonit.galaxy.ui.components.SwipeActionsRow
import cn.lemonit.galaxy.ui.components.LocalSwipeRowGroup
import cn.lemonit.galaxy.ui.components.closeSwipeRowsOnOutsideTap
import cn.lemonit.galaxy.ui.components.rememberSwipeRowGroup
import cn.lemonit.galaxy.ui.components.deviceKindIcon
import cn.lemonit.galaxy.ui.components.deviceStatusColor
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 设备与主机页右上角「更多」里的三个页面 */
enum class VaultKind(val title: Int) {
    CREDENTIALS(R.string.hosts_section_credentials),
    SNIPPETS(R.string.hosts_section_snippets),
    KNOWN_HOSTS(R.string.hosts_section_known),
}

/** 列表页的本地筛选状态。 */
data class HostsFilter(
    val query: String = "",
    val tag: String? = null,
    val favoritesOnly: Boolean = false,
)

/** 列表页对外的操作。 */
interface HostsActions {
    fun onFilter(f: HostsFilter)
    fun onRefresh()

    /** 点条目：设备弹详情面板，SSH / RDP 一点即连（由调用方决定）。 */
    fun onItem(item: HostItem)
    fun onFolderToggle(folder: VaultEntry, expanded: Boolean)
    fun onFolderMenu(folder: VaultEntry, action: FolderAction)
    fun onAdd(kind: AddKind)
    fun onCredential(entry: VaultEntry)
    fun onSnippet(entry: VaultEntry)

    /** 扫一扫（扫码确认别的设备登录） */
    fun onScan() = Unit

    /** 「更多」里打开凭据 / 片段 / 已知主机 */
    fun onOpenVault(kind: VaultKind) = Unit

    /** 长按菜单 / 滑动操作里的条目操作（连接、编辑、收藏、移动、删除、开机）。 */
    fun onItemAction(item: HostItem, action: HostAction) = Unit

    /** 删除凭据 / 片段 / 已知主机（调用方先确认）。 */
    fun onDeleteEntry(entry: VaultEntry) = Unit

    /** 复制文字（片段命令）。 */
    fun onCopy(text: String) = Unit

    /** RDP 转发：停止一条 / 全部停止。 */
    fun onRdpStop(id: String) = Unit
    fun onRdpReopen(id: String) = Unit
    fun onRdpStopAll() = Unit
}

enum class FolderAction { RENAME, NEW_SUBFOLDER, NEW_SSH, MOVE, DELETE }
enum class AddKind { FOLDER, SSH, RDP, CREDENTIAL, SNIPPET, ASSIST }

/**
 * 设备与主机页（两端同一结构）：大标题 + 搜索框 + 筛选胶囊 + 列表。
 * 导航栏左侧是账号连接状态，右侧是「+」（含扫码登录）和「更多」（凭据、片段、已知主机，不常用，收在这里）；下拉刷新。
 */
@Composable
fun HostsScreen(
    data: HostsData,
    filter: HostsFilter,
    refreshing: Boolean,
    actions: HostsActions,
    modifier: Modifier = Modifier,
    selectedKey: String? = null,
    upgrades: Map<String, DeviceUpgrade> = emptyMap(),
    clientState: ClientState = ClientState.ONLINE,
    rdpForwards: List<RdpForward> = emptyList(),
) {
    // 主机行左滑：同一时间只开一行，列表滚动 / 点别处时收回
    val swipeGroup = rememberSwipeRowGroup()
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    androidx.compose.runtime.LaunchedEffect(listState, swipeGroup) {
        androidx.compose.runtime.snapshotFlow { listState.isScrollInProgress }.collect { if (it) swipeGroup.closeAll() }
    }
    LargeTitlePage(
        title = stringResource(R.string.hosts_title),
        modifier = modifier.closeSwipeRowsOnOutsideTap(swipeGroup),
        state = listState,
        refreshing = refreshing,
        onRefresh = actions::onRefresh,
        titleTrailing = { ConnectionState(clientState) },
        actions = {
            GlassGroup {
                AddMenu(actions::onAdd, actions::onScan)
                VaultMenu(actions::onOpenVault)
            }
        },
    ) {
        item("search") {
            SearchField(
                filter.query,
                { actions.onFilter(filter.copy(query = it)) },
                stringResource(R.string.hosts_search),
                Modifier.padding(horizontal = PageMargin).padding(bottom = 12.dp),
            )
        }
        item("chips") { FilterChips(data, filter, actions) }
        if (rdpForwards.isNotEmpty()) item("rdp") { RdpForwardsSection(rdpForwards, actions) }
        item("tree") {
            androidx.compose.runtime.CompositionLocalProvider(LocalSwipeRowGroup provides swipeGroup) {
                HostsTree(data, filter, actions, selectedKey, upgrades)
            }
        }
    }
}

/** 「更多」：凭据、片段、已知主机（各自一页） */
@Composable
private fun VaultMenu(onOpen: (VaultKind) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        BarIcon(Glyphs.Ellipsis, stringResource(R.string.more), { open = true })
        IosMenu(open, onDismissRequest = { open = false }) {
            fun pick(k: VaultKind) {
                open = false
                onOpen(k)
            }
            IosMenuItem(stringResource(R.string.hosts_section_credentials), { pick(VaultKind.CREDENTIALS) }, icon = Lucide.KeyRound)
            IosMenuItem(stringResource(R.string.hosts_section_snippets), { pick(VaultKind.SNIPPETS) }, icon = Lucide.Code)
            IosMenuItem(stringResource(R.string.hosts_section_known), { pick(VaultKind.KNOWN_HOSTS) }, icon = Lucide.ShieldCheck)
        }
    }
}

/**
 * 凭据 / 片段 / 已知主机页（从设备与主机页「更多」进）：大标题 + 搜索 + 列表；凭据和片段右上角可以添加。
 * 点条目、左滑删除与原来设备与主机页里的分段一样。
 */
@Composable
fun VaultScreen(kind: VaultKind, data: HostsData, actions: HostsActions, onBack: (() -> Unit)?, modifier: Modifier = Modifier, refreshing: Boolean = false) {
    var query by rememberSaveable { mutableStateOf("") }
    LargeTitlePage(
        title = stringResource(kind.title),
        modifier = modifier,
        onBack = onBack,
        // 下拉刷新（与 iOS 端一致）
        refreshing = refreshing,
        onRefresh = actions::onRefresh,
        actions = {
            when (kind) {
                VaultKind.CREDENTIALS -> GlassGroup { BarIcon(Glyphs.Plus, stringResource(R.string.add_credential), { actions.onAdd(AddKind.CREDENTIAL) }) }
                VaultKind.SNIPPETS -> GlassGroup { BarIcon(Glyphs.Plus, stringResource(R.string.add_snippet), { actions.onAdd(AddKind.SNIPPET) }) }
                VaultKind.KNOWN_HOSTS -> Unit
            }
        },
    ) {
        item("search") {
            SearchField(query, { query = it }, stringResource(R.string.search), Modifier.padding(horizontal = PageMargin).padding(bottom = 12.dp))
        }
        when (kind) {
            VaultKind.CREDENTIALS -> item("credentials") { CredentialsList(data, query, actions) }
            VaultKind.SNIPPETS -> item("snippets") { SnippetsList(data, query, actions) }
            VaultKind.KNOWN_HOSTS -> item("known") { KnownHostsList(data, query, actions) }
        }
    }
}

/** 大标题旁的账号连接状态：在线只是一个绿点，其余带文字。 */
@Composable
private fun ConnectionState(state: ClientState) {
    val c = Galaxy.colors
    Row(Modifier.padding(start = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        when (state) {
            ClientState.ONLINE -> StatusDot(c.success, size = 8.dp)
            ClientState.CONNECTING -> ActivityIndicator(size = 14.dp)
            ClientState.OFFLINE -> StatusDot(c.warning, size = 8.dp)
            ClientState.LOGGED_OUT -> StatusDot(c.offline, size = 8.dp)
        }
        if (state != ClientState.ONLINE) {
            Spacer(Modifier.width(6.dp))
            Text(
                stringResource(
                    when (state) {
                        ClientState.CONNECTING -> R.string.state_connecting
                        ClientState.OFFLINE -> R.string.state_offline
                        else -> R.string.state_logged_out
                    },
                ),
                style = Galaxy.type.footnote,
                color = c.secondaryLabel,
            )
        }
    }
}

private fun matches(e: VaultEntry, q: String): Boolean {
    if (q.isBlank()) return true
    val text = when (val d = e.data) {
        is VaultData.Credential -> d.label + " " + d.username
        is VaultData.Snippet -> d.label + " " + d.command + " " + d.tags.joinToString(" ")
        is VaultData.KnownHost -> d.host + " " + d.fingerprint
        else -> ""
    }.lowercase()
    return q.lowercase().split(' ').all { text.contains(it) }
}

@Composable
private fun AddMenu(onAdd: (AddKind) -> Unit, onScan: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        BarIcon(Glyphs.Plus, stringResource(R.string.hosts_add), { open = true })
        IosMenu(open, onDismissRequest = { open = false }) {
            fun pick(k: AddKind) {
                open = false
                onAdd(k)
            }
            IosMenuItem(stringResource(R.string.add_ssh), { pick(AddKind.SSH) }, icon = Lucide.SquareTerminal)
            IosMenuItem(stringResource(R.string.add_rdp), { pick(AddKind.RDP) }, icon = Lucide.Monitor)
            IosMenuItem(stringResource(R.string.add_folder), { pick(AddKind.FOLDER) }, icon = Lucide.FolderPlus)
            IosMenuDivider()
            // 凭据、片段在各自页面（「更多」里）右上角添加（与 iOS 一致）
            IosMenuItem(stringResource(R.string.add_assist), { pick(AddKind.ASSIST) }, icon = Lucide.Link)
            // 扫码确认别的设备登录（原导航栏单独的扫一扫按钮）
            IosMenuItem(stringResource(R.string.add_scan_login), {
                open = false
                onScan()
            }, icon = Lucide.ScanQrCode)
        }
    }
}

/** 筛选胶囊：全部 / 收藏 / #标签。 */
@Composable
private fun FilterChips(data: HostsData, filter: HostsFilter, actions: HostsActions) {
    val tags = HostTree.allTags(data)
    Row(
        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(start = PageMargin, end = PageMargin, bottom = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        FilterPill(
            stringResource(R.string.hosts_filter_all),
            selected = !filter.favoritesOnly && filter.tag == null,
            onClick = { actions.onFilter(filter.copy(favoritesOnly = false, tag = null)) },
        )
        FilterPill(
            stringResource(R.string.hosts_filter_favorites),
            selected = filter.favoritesOnly,
            icon = Lucide.StarFill,
            iconTint = Galaxy.colors.orange,
            onClick = { actions.onFilter(filter.copy(favoritesOnly = !filter.favoritesOnly)) },
        )
        tags.forEach { t ->
            FilterPill("#$t", selected = filter.tag == t, onClick = { actions.onFilter(filter.copy(tag = if (filter.tag == t) null else t)) })
        }
    }
}

/** RDP 转发分组（置顶）：每条一行，右侧「停止」；多条时标题右侧「全部停止」。 */
@Composable
private fun RdpForwardsSection(forwards: List<RdpForward>, actions: HostsActions) {
    val c = Galaxy.colors
    GroupedSection(
        header = stringResource(R.string.rdp_forwards),
        headerTrailing = {
            InfoButton(stringResource(R.string.rdp_bar_info), size = 15.dp)
            if (forwards.size > 1) {
                IosButton(stringResource(R.string.rdp_bar_stop_all), actions::onRdpStopAll, style = ButtonStyle.Plain, size = ButtonSize.Mini, fullWidth = false)
            }
        },
    ) {
        forwards.forEach { f ->
            ListRow(
                f.label,
                subtitle = "127.0.0.1:${f.port}",
                subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                leading = { PlatformBadge(Lucide.ArrowLeftRight, c.blue) },
                trailing = {
                    // 重新打开 Windows App（沿用同一个转发端口，与 iOS 端一致）
                    CircleIconButton(Lucide.ExternalLink, stringResource(R.string.rdp_open_windows_app), { actions.onRdpReopen(f.id) }, size = 32.dp, iconSize = 15.dp, tint = c.accent)
                    Spacer(Modifier.width(8.dp))
                    IosButton(stringResource(R.string.rdp_bar_stop), { actions.onRdpStop(f.id) }, style = ButtonStyle.DestructiveGray, size = ButtonSize.Small, fullWidth = false)
                },
            )
        }
    }
}

@Composable
private fun HostsTree(data: HostsData, filter: HostsFilter, actions: HostsActions, selectedKey: String?, upgrades: Map<String, DeviceUpgrade>) {
    val rows = HostTree.rows(data, filter.query, filter.tag, filter.favoritesOnly)
    if (rows.isEmpty()) {
        val filtered = filter.query.isNotBlank() || filter.tag != null || filter.favoritesOnly
        EmptyState(if (filtered) Lucide.Search else Lucide.Server, stringResource(if (filtered) R.string.search_empty else R.string.hosts_empty))
        return
    }
    GroupedSection {
        rows.forEach { row ->
            androidx.compose.runtime.key(row.key) {
                if (row.folder != null) {
                    FolderRow(row, actions)
                } else {
                    val item = row.item!!
                    HostRowWithMenu(
                        item, row.depth, row.path, data,
                        selected = row.key == selectedKey,
                        upgrade = (item as? HostItem.Device)?.let { upgrades[it.device.id] },
                        actions = actions,
                    )
                }
            }
        }
    }
    Row(Modifier.fillMaxWidth().padding(end = PageMargin + 8.dp).padding(top = 0.dp), horizontalArrangement = Arrangement.End) {
        InfoButton(stringResource(R.string.status_info), size = 15.dp)
    }
}

/** 树里每层缩进。 */
private val DepthIndent = 18.dp

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FolderRow(row: TreeRow, actions: HostsActions) {
    val f = row.folder!!
    val folder = f.data as VaultData.Folder
    val c = Galaxy.colors
    var menu by remember { mutableStateOf(false) }
    val tint = folder.color?.let { runCatching { Color(android.graphics.Color.parseColor(it)) }.getOrNull() } ?: c.accent
    val turn by animateFloatAsState(if (row.expanded) 90f else 0f, label = "folder-chevron")
    Box(Modifier.separatorInset(PageMargin + DepthIndent * row.depth)) {
        Row(
            Modifier
                .fillMaxWidth()
                .combinedClickable(onClick = { actions.onFolderToggle(f, !row.expanded) }, onLongClick = { menu = true })
                .heightIn(min = 46.dp)
                .padding(start = PageMargin + DepthIndent * row.depth, end = PageMargin),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Glyphs.ChevronRight, null, tint = c.tertiaryLabel, modifier = Modifier.size(12.dp).rotate(turn))
            Spacer(Modifier.width(10.dp))
            Icon(if (row.expanded) Lucide.FolderOpenFill else Lucide.FolderFill, null, tint = tint, modifier = Modifier.size(22.dp))
            Spacer(Modifier.width(10.dp))
            Text(folder.name, style = Galaxy.type.headline, color = c.label, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(row.count.toString(), style = Galaxy.type.footnote, color = c.tertiaryLabel)
        }
        IosMenu(menu, onDismissRequest = { menu = false }) {
            fun pick(a: FolderAction) {
                menu = false
                actions.onFolderMenu(f, a)
            }
            IosMenuItem(stringResource(R.string.folder_rename), { pick(FolderAction.RENAME) }, icon = Lucide.Pencil)
            IosMenuItem(stringResource(R.string.folder_new), { pick(FolderAction.NEW_SUBFOLDER) }, icon = Lucide.FolderPlus)
            IosMenuItem(stringResource(R.string.folder_new_ssh_here), { pick(FolderAction.NEW_SSH) }, icon = Lucide.SquareTerminal)
            IosMenuItem(stringResource(R.string.action_move), { pick(FolderAction.MOVE) }, icon = Lucide.FolderInput)
            IosMenuDivider()
            IosMenuItem(stringResource(R.string.delete), { pick(FolderAction.DELETE) }, icon = Lucide.Trash2, destructive = true)
        }
    }
}

/** 主机行 + 长按菜单 + 左滑露出收藏 / 编辑。 */
@Composable
private fun HostRowWithMenu(
    item: HostItem,
    depth: Int,
    path: String?,
    data: HostsData,
    selected: Boolean,
    upgrade: DeviceUpgrade?,
    actions: HostsActions,
) {
    val c = Galaxy.colors
    var menu by remember { mutableStateOf(false) }
    Box(Modifier.separatorInset(PageMargin + DepthIndent * depth + 34.dp + 12.dp)) {
        SwipeActionsRow(
            trailing = listOf(
                SwipeAction(
                    stringResource(if (item.favorite) R.string.action_unfavorite else R.string.action_favorite),
                    if (item.favorite) Lucide.Star else Lucide.StarFill, c.orange,
                ) { actions.onItemAction(item, HostAction.FAVORITE) },
                SwipeAction(stringResource(R.string.edit), Lucide.Pencil, c.accent) { actions.onItemAction(item, HostAction.EDIT) },
            ),
        ) {
            // SSH 行多一行连接路径（直连 / 经设备 X / 经 SSH 主机 Y，与 iOS 端一致）
            val via = (item as? HostItem.Ssh)?.let { sshViaText(data, it.host, null) }
            ItemRow(item, depth, path, selected = selected, upgrade = upgrade, via = via, onLongClick = { menu = true }) { actions.onItem(item) }
        }
        IosMenu(menu, onDismissRequest = { menu = false }) {
            ItemMenuItems(item, data) { a ->
                menu = false
                actions.onItemAction(item, a)
            }
        }
    }
}

/** 条目的长按菜单：连接类操作在上，编辑 / 移动 / 收藏 / 删除在下。 */
@Composable
private fun ItemMenuItems(item: HostItem, data: HostsData, onAction: (HostAction) -> Unit) {
    when (item) {
        is HostItem.Device -> {
            if (item.reachable()) {
                if (item.hasDisplay()) IosMenuItem(stringResource(R.string.action_remote_desktop), { onAction(HostAction.REMOTE) }, icon = Lucide.Monitor)
                IosMenuItem(stringResource(R.string.action_terminal), { onAction(HostAction.TERMINAL) }, icon = Lucide.SquareTerminal)
                IosMenuItem(stringResource(R.string.action_files), { onAction(HostAction.FILES) }, icon = Lucide.Folder)
            } else if (data.canWake(item.device.id)) {
                IosMenuItem(stringResource(R.string.action_wake), { onAction(HostAction.WAKE) }, icon = Lucide.Power)
            }
        }
        is HostItem.Ssh -> {
            IosMenuItem(stringResource(R.string.action_terminal), { onAction(HostAction.TERMINAL) }, icon = Lucide.SquareTerminal)
            IosMenuItem(stringResource(R.string.action_files), { onAction(HostAction.FILES) }, icon = Lucide.Folder)
        }
        is HostItem.Rdp -> IosMenuItem(stringResource(R.string.action_remote_desktop), { onAction(HostAction.REMOTE) }, icon = Lucide.Monitor)
    }
    IosMenuDivider()
    IosMenuItem(stringResource(R.string.edit), { onAction(HostAction.EDIT) }, icon = Lucide.Pencil)
    IosMenuItem(stringResource(R.string.action_move), { onAction(HostAction.MOVE) }, icon = Lucide.FolderInput)
    IosMenuItem(
        stringResource(if (item.favorite) R.string.action_unfavorite else R.string.action_favorite),
        { onAction(HostAction.FAVORITE) },
        icon = if (item.favorite) Lucide.Star else Lucide.StarFill,
    )
    IosMenuDivider()
    IosMenuItem(
        stringResource(if (item is HostItem.Device) R.string.action_remove_device else R.string.delete),
        { onAction(HostAction.DELETE) },
        icon = Lucide.Trash2,
        destructive = true,
    )
}

/** 平台 / 类型图标块：浅色圆角方块 + 同色图标（两端一致）。 */
@Composable
fun PlatformBadge(icon: ImageVector, tint: Color, size: Dp = 34.dp) {
    Box(
        Modifier.size(size).clip(RoundedCornerShape(size * 0.26f)).background(tint.copy(alpha = if (Galaxy.colors.isDark) 0.22f else 0.13f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(size * 0.54f))
    }
}

/** 条目在列表里的图标与颜色：设备在线用强调色、离线灰；SSH 绿；RDP 蓝。 */
@Composable
fun badgeFor(item: HostItem): Pair<ImageVector, Color> {
    val c = Galaxy.colors
    return when (item) {
        is HostItem.Device -> deviceKindIcon(item.device.kind, item.device.platform) to if (item.reachable()) c.accent else c.offline
        is HostItem.Ssh -> Lucide.SquareTerminal to c.green
        is HostItem.Rdp -> Lucide.Monitor to c.blue
    }
}

/**
 * 条目行（设备、SSH、RDP）：图标块 + 标题（收藏星、可升级）+ 状态行 + 所在文件夹（搜索时）+ 右侧标签。
 * 离线设备整行变淡。能被控的设备有新版本时标「可升级」，正在远程升级时标「升级中」。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ItemRow(
    item: HostItem,
    depth: Int,
    path: String?,
    selected: Boolean = false,
    upgrade: DeviceUpgrade? = null,
    via: String? = null,
    onLongClick: (() -> Unit)? = null,
    onClick: () -> Unit,
) {
    val c = Galaxy.colors
    val dimmed = item is HostItem.Device && !item.reachable()
    Row(
        Modifier
            .fillMaxWidth()
            .then(if (selected) Modifier.background(c.accent.copy(alpha = if (c.isDark) 0.22f else 0.12f)) else Modifier)
            .combinedClickable(onClick = onClick, onLongClick = onLongClick ?: onClick)
            .heightIn(min = 60.dp)
            .padding(start = PageMargin + DepthIndent * depth, end = PageMargin, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Row(Modifier.weight(1f).alpha(if (dimmed) 0.55f else 1f), verticalAlignment = Alignment.CenterVertically) {
            val (icon, tint) = badgeFor(item)
            PlatformBadge(icon, tint)
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        item.title,
                        style = Galaxy.type.body.copy(fontWeight = FontWeight.Medium),
                        color = c.label,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (item.favorite) {
                        Spacer(Modifier.width(5.dp))
                        Icon(Lucide.StarFill, null, tint = c.orange, modifier = Modifier.size(12.dp))
                    }
                    if (item is HostItem.Device) UpgradeBadge(item.device, upgrade, Modifier.padding(start = 6.dp))
                }
                Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 2.dp)) {
                    if (item is HostItem.Device) {
                        StatusDot(deviceStatusColor(item.device), size = 6.dp)
                        Spacer(Modifier.width(5.dp))
                    }
                    Text(
                        subtitleFor(item),
                        style = Galaxy.type.footnote,
                        color = c.secondaryLabel,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        fontFamily = if (item is HostItem.Device) null else FontFamily.Monospace,
                    )
                }
                if (via != null) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 1.dp)) {
                        Icon(Lucide.Route, null, tint = c.tertiaryLabel, modifier = Modifier.size(11.dp))
                        Spacer(Modifier.width(4.dp))
                        Text(via, style = Galaxy.type.caption2, color = c.tertiaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                if (path != null) {
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.padding(top = 1.dp)) {
                        Icon(Lucide.Folder, null, tint = c.tertiaryLabel, modifier = Modifier.size(11.dp))
                        Spacer(Modifier.width(4.dp))
                        Text(path, style = Galaxy.type.caption2, color = c.tertiaryLabel, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
        if (item.tags.isNotEmpty()) {
            Spacer(Modifier.width(8.dp))
            Text(
                item.tags.take(2).joinToString(" · "),
                style = Galaxy.type.caption2,
                color = c.tertiaryLabel,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 84.dp),
            )
        }
    }
}

@Composable
fun avatarFor(item: HostItem): Pair<ImageVector, Color?> = when (item) {
    is HostItem.Device -> deviceKindIcon(item.device.kind, item.device.platform) to deviceStatusColor(item.device)
    is HostItem.Ssh -> Lucide.SquareTerminal to null
    is HostItem.Rdp -> Lucide.Monitor to null
}

/** 第二行：设备是「状态 · 系统版本」，SSH / RDP 是地址。 */
@Composable
fun subtitleFor(item: HostItem): String = when (item) {
    is HostItem.Device -> {
        val d = item.device
        val status = when {
            d.online -> stringResource(R.string.status_online)
            d.lanSeen -> stringResource(R.string.status_lan)
            else -> stringResource(R.string.status_last_seen, relativeTime(d.lastSeenAt))
        }
        "$status · ${d.osVersion}"
    }
    is HostItem.Ssh -> item.address
    is HostItem.Rdp -> "RDP · " + item.address
}

// ---------------- 凭据 / 片段 / 已知主机 ----------------

@Composable
private fun SimpleList(
    entries: List<VaultEntry>,
    emptyIcon: ImageVector,
    emptyText: String,
    info: String,
    deleteLabel: String,
    actions: HostsActions,
    row: @Composable (VaultEntry, () -> Unit) -> Unit,
) {
    if (entries.isEmpty()) {
        EmptyState(emptyIcon, emptyText)
        return
    }
    val c = Galaxy.colors
    GroupedSection {
        entries.forEach { e ->
            androidx.compose.runtime.key(e.id) {
                var menu by remember { mutableStateOf(false) }
                Box(Modifier.separatorInset(PageMargin + 34.dp + 12.dp)) {
                    SwipeActionsRow(trailing = listOf(SwipeAction(deleteLabel, Lucide.Trash2, c.red) { actions.onDeleteEntry(e) })) {
                        row(e) { menu = true }
                    }
                    if (e.data is VaultData.Snippet) {
                        IosMenu(menu, onDismissRequest = { menu = false }) {
                            IosMenuItem(stringResource(R.string.copy), {
                                menu = false
                                actions.onCopy((e.data as VaultData.Snippet).command)
                            }, icon = Lucide.Copy)
                            IosMenuItem(stringResource(R.string.edit), {
                                menu = false
                                actions.onSnippet(e)
                            }, icon = Lucide.Pencil)
                        }
                    }
                }
            }
        }
    }
    Row(Modifier.fillMaxWidth().padding(end = PageMargin + 8.dp), horizontalArrangement = Arrangement.End) {
        InfoButton(info, size = 15.dp)
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun CredentialsList(data: HostsData, query: String, actions: HostsActions) {
    val c = Galaxy.colors
    val hasKey = stringResource(R.string.credential_has_key)
    val hasPw = stringResource(R.string.credential_has_password)
    SimpleList(
        data.credentials.filter { matches(it, query) },
        Lucide.KeyRound, stringResource(if (query.isBlank()) R.string.credentials_empty else R.string.search_empty),
        stringResource(R.string.credentials_info), stringResource(R.string.delete), actions,
    ) { e, _ ->
        val d = e.data as VaultData.Credential
        ListRow(
            d.label,
            subtitle = listOfNotNull(d.username.ifEmpty { null }, if (d.privateKey != null) hasKey else null, if (d.password != null) hasPw else null).joinToString(" · "),
            subtitleStyle = Galaxy.type.footnote,
            leading = { PlatformBadge(if (d.privateKey != null) Lucide.KeyRound else Lucide.Lock, c.orange) },
            leadingWidth = 34.dp,
            minHeight = 60.dp,
            onClick = { actions.onCredential(e) },
        )
    }
}

@Composable
private fun SnippetsList(data: HostsData, query: String, actions: HostsActions) {
    val c = Galaxy.colors
    SimpleList(
        data.snippets.filter { matches(it, query) },
        Lucide.Code, stringResource(if (query.isBlank()) R.string.snippets_empty else R.string.search_empty),
        stringResource(R.string.snippets_info), stringResource(R.string.delete), actions,
    ) { e, onLong ->
        val d = e.data as VaultData.Snippet
        ListRow(
            d.label,
            subtitle = d.command,
            subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
            subtitleMaxLines = 3,
            leading = { PlatformBadge(Lucide.Code, c.purple) },
            leadingWidth = 34.dp,
            minHeight = 60.dp,
            trailing = if (d.tags.isNotEmpty()) ({ Text(d.tags.joinToString(" · "), style = Galaxy.type.caption2, color = c.tertiaryLabel, maxLines = 1) }) else null,
            onClick = { actions.onSnippet(e) },
            onLongClick = onLong,
        )
    }
}

@Composable
private fun KnownHostsList(data: HostsData, query: String, actions: HostsActions) {
    val c = Galaxy.colors
    SimpleList(
        data.vault.filter { it.data is VaultData.KnownHost && matches(it, query) },
        Lucide.ShieldCheck, stringResource(if (query.isBlank()) R.string.known_hosts_empty else R.string.search_empty),
        stringResource(R.string.known_hosts_info), stringResource(R.string.known_hosts_forget), actions,
    ) { e, _ ->
        val d = e.data as VaultData.KnownHost
        // 指纹可以选中复制（与 iOS 端一致）
        ListRow(
            if (d.port.toInt() == 22) d.host else "${d.host}:${d.port}",
            subtitle = d.keyType,
            subtitleStyle = Galaxy.type.caption1.copy(fontFamily = FontFamily.Monospace),
            leading = { PlatformBadge(Lucide.ShieldCheck, c.green) },
            leadingWidth = 34.dp,
            minHeight = 60.dp,
            belowSubtitle = {
                androidx.compose.foundation.text.selection.SelectionContainer {
                    Text(d.fingerprint, style = Galaxy.type.caption1.copy(fontFamily = FontFamily.Monospace), color = c.secondaryLabel, maxLines = 3)
                }
            },
        )
    }
}
