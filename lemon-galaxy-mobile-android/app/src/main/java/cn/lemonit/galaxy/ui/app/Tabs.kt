package cn.lemonit.galaxy.ui.app

import android.content.Context
import android.content.Intent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.content.FileProvider
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.EntryKind
import cn.lemonit.galaxy.app.HostItem
import cn.lemonit.galaxy.app.HostTree
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.app.Tab
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.core.bridge.VaultEntry
import cn.lemonit.galaxy.core.platform.HoldMulticastLock
import cn.lemonit.galaxy.ui.ai.ConversationListScreen
import cn.lemonit.galaxy.ui.components.ConfirmDialog
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.files.TransfersScreen
import cn.lemonit.galaxy.ui.files.TransferActions
import cn.lemonit.galaxy.ui.hosts.AddKind
import cn.lemonit.galaxy.ui.hosts.AssistSheet
import cn.lemonit.galaxy.ui.hosts.AssistState
import cn.lemonit.galaxy.ui.hosts.FolderDialog
import cn.lemonit.galaxy.ui.hosts.VaultKind
import cn.lemonit.galaxy.ui.hosts.VaultScreen
import cn.lemonit.galaxy.ui.hosts.hasDisplay
import cn.lemonit.galaxy.ui.hosts.FolderAction
import cn.lemonit.galaxy.ui.hosts.HostAction
import cn.lemonit.galaxy.ui.hosts.HostActionsContent
import cn.lemonit.galaxy.ui.hosts.HostsActions
import cn.lemonit.galaxy.ui.hosts.HostsFilter
import cn.lemonit.galaxy.ui.hosts.HostsScreen
import cn.lemonit.galaxy.ui.hosts.MoveDialog
import cn.lemonit.galaxy.ui.hosts.reachable
import cn.lemonit.galaxy.ui.hosts.sshViaText
import cn.lemonit.galaxy.ui.hosts.wakeSentMessage
import kotlinx.coroutines.launch
import java.io.File

@Composable
fun TabContent(tab: Tab, container: AppContainer, nav: Navigator, openUrl: (String) -> Unit) {
    when (tab) {
        Tab.HOSTS -> HostsTab(container, nav)
        Tab.AI -> AiTab(container, nav)
        Tab.SETTINGS -> SettingsTab(nav)
    }
}

/** 打开某个条目的某项功能（设备与主机页、文件页、AI 页共用）。 */
fun openHostAction(container: AppContainer, nav: Navigator, item: HostItem, action: HostAction) {
    val target = when (item) {
        is HostItem.Device -> TargetRef.Device(item.device.id)
        is HostItem.Ssh -> TargetRef.Ssh(item.entry.id)
        is HostItem.Rdp -> null
    }
    when (action) {
        HostAction.REMOTE -> when (item) {
            is HostItem.Device -> nav.push(Route.Remote(item.device.id))
            // RDP 主机交给系统里的 Windows App（经设备时内核先开本机端口转发）
            is HostItem.Rdp -> container.rdp.open(item.entry.id)
            is HostItem.Ssh -> Unit
        }
        // 设备终端：按设置先问是否接续那台设备上保留的会话（与 iOS 端一致）
        HostAction.TERMINAL -> target?.let { openTerminal(container, nav, it) }
        HostAction.FILES -> target?.let { nav.push(Route.Files(it)) }
        HostAction.AI -> nav.push(Route.NewConversation(target))
        HostAction.EDIT -> when (item) {
            is HostItem.Device -> nav.push(Route.EditEntry(EntryKind.DEVICE, item.device.id, item.folderId))
            is HostItem.Ssh -> nav.push(Route.EditEntry(EntryKind.SSH, item.entry.id, item.folderId))
            is HostItem.Rdp -> nav.push(Route.EditEntry(EntryKind.RDP, item.entry.id, item.folderId))
        }
        HostAction.FAVORITE -> container.hosts.toggleFavorite(item)
        HostAction.WAKE -> (item as? HostItem.Device)?.let { d -> container.appContext?.resources?.let { wakeDevice(container, d.device.id, it) } }
        // 远程升级被控端：不再确认，直接开始；进度在设备详情与列表里
        HostAction.UPGRADE -> (item as? HostItem.Device)?.let { container.upgrades.upgrade(it.device) }
        HostAction.MOVE, HostAction.DELETE -> Unit
    }
}

/** 远程开机，结果用提示条告知（成功时说明经哪台设备代发）。[res] 用界面的（跟随应用内语言）。 */
fun wakeDevice(container: AppContainer, deviceId: String, res: android.content.res.Resources) {
    container.scope.launch {
        try {
            container.toast(wakeSentMessage(res, container.hosts.wake(deviceId)))
        } catch (e: Exception) {
            val msg = e.userMessage()
            if (msg.isNotEmpty()) container.toastError(res.getString(R.string.wake_failed, msg))
        }
    }
}

@Composable
fun HostsTab(container: AppContainer, nav: Navigator) {
    HoldMulticastLock(discovery = true)
    val context = LocalContext.current
    val data by container.hosts.data.collectAsState()
    val refreshing by container.hosts.refreshing.collectAsState()
    val upgrades by container.upgrades.states.collectAsState()
    val clientState by container.account.clientState.collectAsState()
    val rdpForwards by container.rdp.forwards.collectAsState()
    var filter by remember { mutableStateOf(HostsFilter()) }
    var sheetItem by remember { mutableStateOf<HostItem?>(null) }
    var moveItem by remember { mutableStateOf<HostItem?>(null) }
    var moveFolder by remember { mutableStateOf<VaultEntry?>(null) }
    var deleteItem by remember { mutableStateOf<HostItem?>(null) }
    var deleteFolder by remember { mutableStateOf<VaultEntry?>(null) }
    var deleteEntry by remember { mutableStateOf<VaultEntry?>(null) }
    var folderDialog by remember { mutableStateOf<Pair<VaultEntry?, String?>?>(null) } // (重命名的文件夹, 新建时的父文件夹)
    var assist by remember { mutableStateOf<AssistState?>(null) }
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    val copied = stringResource(R.string.copied)
    val selectedKey = when (val t = nav.top) {
        is Route.Terminal -> when (val tg = t.target) {
            is TargetRef.Device -> "device:${tg.deviceId}"
            is TargetRef.Ssh -> "ssh:${tg.hostId}"
            null -> null
        }
        is Route.Files -> when (val tg = t.target) {
            is TargetRef.Device -> "device:${tg.deviceId}"
            is TargetRef.Ssh -> "ssh:${tg.hostId}"
        }
        is Route.Remote -> "device:${t.deviceId}"
        else -> null
    }
    // 长按菜单、滑动操作、详情面板共用
    val onItemAction: (HostItem, HostAction) -> Unit = { item, a ->
        when (a) {
            HostAction.MOVE -> moveItem = item
            HostAction.DELETE -> deleteItem = item
            HostAction.WAKE -> (item as? HostItem.Device)?.let { wakeDevice(container, it.device.id, context.resources) }
            else -> openHostAction(container, nav, item, a)
        }
    }

    HostsScreen(
        data = data,
        filter = filter,
        refreshing = refreshing,
        selectedKey = selectedKey,
        upgrades = upgrades,
        clientState = clientState,
        rdpForwards = rdpForwards,
        actions = object : HostsActions {
            override fun onFilter(f: HostsFilter) {
                filter = f
            }

            override fun onRefresh() = container.hosts.refresh()

            // 设备弹详情面板；SSH / RDP 一点即连（与 iOS 端一致）
            override fun onItem(item: HostItem) {
                when (item) {
                    is HostItem.Device -> sheetItem = item
                    is HostItem.Ssh -> openHostAction(container, nav, item, HostAction.TERMINAL)
                    is HostItem.Rdp -> openHostAction(container, nav, item, HostAction.REMOTE)
                }
            }

            override fun onItemAction(item: HostItem, action: HostAction) = onItemAction(item, action)

            override fun onFolderToggle(folder: VaultEntry, expanded: Boolean) = container.hosts.setFolderExpanded(folder, expanded)
            override fun onFolderMenu(folder: VaultEntry, action: FolderAction) {
                when (action) {
                    FolderAction.RENAME -> folderDialog = folder to null
                    FolderAction.NEW_SUBFOLDER -> folderDialog = null to folder.id
                    FolderAction.NEW_SSH -> nav.push(Route.EditEntry(EntryKind.SSH, null, folder.id))
                    FolderAction.MOVE -> moveFolder = folder
                    FolderAction.DELETE -> deleteFolder = folder
                }
            }

            override fun onAdd(kind: AddKind) {
                when (kind) {
                    AddKind.FOLDER -> folderDialog = null to null
                    AddKind.SSH -> nav.push(Route.EditEntry(EntryKind.SSH, null, null))
                    AddKind.RDP -> nav.push(Route.EditEntry(EntryKind.RDP, null, null))
                    AddKind.CREDENTIAL -> nav.push(Route.EditEntry(EntryKind.CREDENTIAL, null, null))
                    AddKind.SNIPPET -> nav.push(Route.EditEntry(EntryKind.SNIPPET, null, null))
                    AddKind.ASSIST -> assist = AssistState.Idle
                }
            }

            override fun onCredential(entry: VaultEntry) = nav.push(Route.EditEntry(EntryKind.CREDENTIAL, entry.id, null))
            override fun onSnippet(entry: VaultEntry) = nav.push(Route.EditEntry(EntryKind.SNIPPET, entry.id, null))
            override fun onScan() = nav.push(Route.QrScan)
            override fun onOpenVault(kind: VaultKind) {
                val r = Route.Vault(kind)
                if (nav.top is Route.Vault) nav.replace(r) else nav.push(r)
            }
            override fun onDeleteEntry(entry: VaultEntry) {
                deleteEntry = entry
            }

            override fun onCopy(text: String) {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                cm.setPrimaryClip(android.content.ClipData.newPlainText("snippet", text))
                container.toast(copied)
            }

            override fun onRdpStop(id: String) = container.rdp.close(id)
            override fun onRdpStopAll() = container.rdp.closeAll()
        },
    )

    sheetItem?.let { picked ->
        val liveVia by container.connections.sshVia.collectAsState()
        // 设备按最新列表显示（远程升级时在线状态与版本号会变）
        val item = (picked as? HostItem.Device)?.let { d -> data.device(d.device.id)?.let { HostItem.Device(it, data.metaFor(it.id)) } } ?: picked
        val via = (item as? HostItem.Ssh)?.let { sshViaText(data, it.host, liveVia[it.entry.id]) }
        IosSheet(onDismissRequest = { sheetItem = null }) {
            val canWake = item is HostItem.Device && data.canWake(item.device.id)
            val upgrade = (item as? HostItem.Device)?.let { upgrades[it.device.id] }
            HostActionsContent(item, sshVia = via, sshConnected = item is HostItem.Ssh && item.entry.id in liveVia, canWake = canWake, upgrade = upgrade, onAction = { a ->
                // 升级就地显示进度，面板不关
                if (a != HostAction.UPGRADE) sheetItem = null
                onItemAction(item, a)
            })
        }
    }
    moveItem?.let { item ->
        MoveDialog(data, emptySet(), item.folderId, onPick = {
            container.hosts.move(item, it)
            moveItem = null
        }, onDismiss = { moveItem = null })
    }
    moveFolder?.let { f ->
        MoveDialog(data, HostTree.descendants(data, f.id), f.folderId, onPick = {
            container.hosts.moveFolder(f, it)
            moveFolder = null
        }, onDismiss = { moveFolder = null })
    }
    deleteItem?.let { item ->
        val msg = if (item is HostItem.Device) stringResource(R.string.remove_device_message, item.title)
        else stringResource(R.string.delete_item_message, item.title)
        ConfirmDialog(
            title = stringResource(if (item is HostItem.Device) R.string.action_remove_device else R.string.delete),
            message = msg,
            confirmText = stringResource(if (item is HostItem.Device) R.string.action_remove_device else R.string.delete),
            destructive = true,
            onConfirm = {
                when (item) {
                    is HostItem.Device -> container.hosts.removeDevice(item.device.id)
                    is HostItem.Ssh -> container.hosts.delete(item.entry.id)
                    is HostItem.Rdp -> container.hosts.delete(item.entry.id)
                }
            },
            onDismiss = { deleteItem = null },
        )
    }
    deleteFolder?.let { f ->
        ConfirmDialog(
            title = stringResource(R.string.delete),
            message = stringResource(R.string.folder_delete_message, (f.data as VaultData.Folder).name),
            confirmText = stringResource(R.string.delete),
            destructive = true,
            onConfirm = { container.hosts.delete(f.id) },
            onDismiss = { deleteFolder = null },
        )
    }
    deleteEntry?.let { e ->
        val known = e.data as? VaultData.KnownHost
        val label = when (val d = e.data) {
            is VaultData.Credential -> d.label
            is VaultData.Snippet -> d.label
            is VaultData.KnownHost -> d.host
            else -> ""
        }
        ConfirmDialog(
            title = stringResource(if (known != null) R.string.known_hosts_forget else R.string.delete),
            message = if (known != null) stringResource(R.string.known_hosts_forget_message, label) else stringResource(R.string.delete_item_message, label),
            confirmText = stringResource(if (known != null) R.string.known_hosts_forget else R.string.delete),
            destructive = true,
            onConfirm = { container.hosts.delete(e.id) },
            onDismiss = { deleteEntry = null },
        )
    }
    folderDialog?.let { (renaming, parent) ->
        val old = renaming?.data as? VaultData.Folder
        FolderDialog(
            title = stringResource(if (renaming != null) R.string.folder_rename else R.string.folder_new),
            initialName = old?.name.orEmpty(),
            initialColor = old?.color,
            onConfirm = { name, color ->
                if (renaming != null && old != null) {
                    container.hosts.save(renaming.copy(data = old.copy(name = name, color = color)))
                } else {
                    container.hosts.saveData(null, parent, VaultData.Folder(name, color, true))
                }
            },
            onDismiss = { folderDialog = null },
        )
    }
    assist?.let { state ->
        AssistSheet(
            state = state,
            onConnect = { code, verify ->
                assist = AssistState.Waiting
                scope.launch {
                    assist = try {
                        val session = container.client.connectAssist(code, verify)
                        val id = container.connections.registerAssist(session)
                        val d = data.device(id)
                        AssistState.Connected(id, d?.hostname ?: id, d?.let { HostItem.Device(it, null).hasDisplay() } ?: true)
                    } catch (e: Exception) {
                        val msg = e.userMessage()
                        if (msg.isEmpty()) AssistState.Idle else AssistState.Failed(msg)
                    }
                }
            },
            onOpen = { a ->
                val s = assist as? AssistState.Connected ?: return@AssistSheet
                assist = null
                val target = TargetRef.Device(s.deviceId)
                when (a) {
                    HostAction.REMOTE -> nav.push(Route.Remote(s.deviceId))
                    HostAction.TERMINAL -> {
                        container.terminals.open(target)
                        nav.push(Route.Terminal(target))
                    }
                    HostAction.FILES -> nav.push(Route.Files(target))
                    else -> Unit
                }
            },
            onDismiss = { assist = null },
        )
    }
}

@Composable
fun AiTab(container: AppContainer, nav: Navigator) {
    val items by container.agents.items.collectAsState()
    val modelsState by container.agents.state.collectAsState()
    val user by container.account.user.collectAsState()
    val selected = (nav.top as? Route.Conversation)?.id
    val wide = isWideLayout()
    val aiScope = androidx.compose.runtime.rememberCoroutineScope()
    var refreshing by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        container.agents.loadModels()
        container.agents.refreshList()
    }
    ConversationListScreen(
        items = items,
        onOpen = { id ->
            if (nav.top is Route.Conversation || nav.top is Route.NewConversation) nav.replace(Route.Conversation(id)) else nav.push(Route.Conversation(id))
        },
        // 平板双栏：右侧没有打开的对话时就是新对话
        onNew = { if (wide) nav.selectTab(Tab.AI) else nav.push(Route.NewConversation(null)) },
        onDelete = { id ->
            container.agents.delete(id)
            if (selected == id) nav.pop()
        },
        selectedId = selected,
        // AI 不可用（没开通 / 没模型 / 加载失败）时在列表上方说明，可重试
        availability = cn.lemonit.galaxy.app.aiAvailability(modelsState, user?.aiEnabled),
        loadError = (modelsState as? cn.lemonit.galaxy.app.AiModelsState.Failed)?.message,
        onRetry = { container.agents.loadModels() },
        // 下拉刷新：重新取模型与对话列表
        refreshing = refreshing,
        onRefresh = {
            refreshing = true
            container.agents.loadModels()
            container.agents.refreshList()
            aiScope.launch {
                kotlinx.coroutines.delay(700)
                refreshing = false
            }
        },
    )
}

/** 传输页（文件页右上角「传输」、设置里「传输记录」进） */
@Composable
fun TransfersRoute(container: AppContainer, nav: Navigator, showBack: Boolean) {
    val context = LocalContext.current
    val transfers by container.transfers.items.collectAsState()
    val shareTitle = stringResource(R.string.files_share)
    TransfersScreen(
        transfers = transfers,
        onBack = if (showBack) ({ nav.pop() }) else null,
        actions = object : TransferActions {
            override fun onPause(id: Long) = container.transfers.pause(id)
            override fun onResume(id: Long) = container.transfers.resume(id)
            override fun onCancel(id: Long) = container.transfers.cancel(id)
            override fun onRetry(id: Long) = container.transfers.retry(id)
            override fun onClearFinished() = container.transfers.clearFinished()
            override fun onShare(id: Long) {
                val t = container.transfers.items.value.firstOrNull { it.id == id } ?: return
                val uri = t.localUri ?: return
                runCatching { cn.lemonit.galaxy.ui.files.shareUri(context, android.net.Uri.parse(uri), t.name, shareTitle) }
                    .onFailure { container.toastError(it.userMessage()) }
            }
        },
    )
}

/** 凭据 / 片段 / 已知主机页（设备与主机页右上角「更多」进）：添加、编辑、删除与原来一样 */
@Composable
fun VaultRoute(kind: VaultKind, container: AppContainer, nav: Navigator, showBack: Boolean) {
    val context = LocalContext.current
    val data by container.hosts.data.collectAsState()
    val copied = stringResource(R.string.copied)
    var deleteEntry by remember { mutableStateOf<VaultEntry?>(null) }
    VaultScreen(
        kind = kind,
        data = data,
        onBack = if (showBack) ({ nav.pop() }) else null,
        actions = object : HostsActions {
            override fun onFilter(f: HostsFilter) = Unit
            override fun onRefresh() = container.hosts.refresh()
            override fun onItem(item: HostItem) = Unit
            override fun onFolderToggle(folder: VaultEntry, expanded: Boolean) = Unit
            override fun onFolderMenu(folder: VaultEntry, action: FolderAction) = Unit
            override fun onAdd(kind: AddKind) {
                when (kind) {
                    AddKind.CREDENTIAL -> nav.push(Route.EditEntry(EntryKind.CREDENTIAL, null, null))
                    AddKind.SNIPPET -> nav.push(Route.EditEntry(EntryKind.SNIPPET, null, null))
                    else -> Unit
                }
            }

            override fun onCredential(entry: VaultEntry) = nav.push(Route.EditEntry(EntryKind.CREDENTIAL, entry.id, null))
            override fun onSnippet(entry: VaultEntry) = nav.push(Route.EditEntry(EntryKind.SNIPPET, entry.id, null))
            override fun onDeleteEntry(entry: VaultEntry) {
                deleteEntry = entry
            }

            override fun onCopy(text: String) {
                val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                cm.setPrimaryClip(android.content.ClipData.newPlainText("snippet", text))
                container.toast(copied)
            }
        },
    )
    deleteEntry?.let { e ->
        val known = e.data as? VaultData.KnownHost
        val label = when (val d = e.data) {
            is VaultData.Credential -> d.label
            is VaultData.Snippet -> d.label
            is VaultData.KnownHost -> d.host
            else -> ""
        }
        ConfirmDialog(
            title = stringResource(if (known != null) R.string.known_hosts_forget else R.string.delete),
            message = if (known != null) stringResource(R.string.known_hosts_forget_message, label) else stringResource(R.string.delete_item_message, label),
            confirmText = stringResource(if (known != null) R.string.known_hosts_forget else R.string.delete),
            destructive = true,
            onConfirm = { container.hosts.delete(e.id) },
            onDismiss = { deleteEntry = null },
        )
    }
}

/**
 * 把下载好的 APK 交给系统安装器（FileProvider 授权读取）。
 * 系统还没允许本应用「安装未知应用」时先引导用户去设置里打开。
 */
fun installApk(context: Context, file: File, onNeedPermission: () -> Unit, onError: (String) -> Unit) {
    if (!context.packageManager.canRequestPackageInstalls()) {
        onNeedPermission()
        return
    }
    try {
        val uri = FileProvider.getUriForFile(context, context.packageName + ".updates", file)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        context.startActivity(intent)
    } catch (e: Exception) {
        onError(context.getString(R.string.update_install_failed, e.message ?: e.javaClass.simpleName))
    }
}
