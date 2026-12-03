package cn.lemonit.galaxy.ui.files

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.RectangleShape
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.HostItem
import cn.lemonit.galaxy.app.TransferDirection
import cn.lemonit.galaxy.app.TransferItem
import cn.lemonit.galaxy.app.TransferState
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.FileKind
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.BarIcon
import cn.lemonit.galaxy.ui.components.BarTextButton
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CheckCircle
import cn.lemonit.galaxy.ui.components.Chevron
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.EmptyState
import cn.lemonit.galaxy.ui.components.EntryAvatar
import cn.lemonit.galaxy.ui.components.GlassGroup
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosMenu
import cn.lemonit.galaxy.ui.components.IosMenuDivider
import cn.lemonit.galaxy.ui.components.IosMenuHeader
import cn.lemonit.galaxy.ui.components.IosMenuItem
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.LargeTitlePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.ProgressBar
import cn.lemonit.galaxy.ui.components.RefreshBox
import cn.lemonit.galaxy.ui.components.SectionFooterText
import cn.lemonit.galaxy.ui.components.SectionHeaderText
import cn.lemonit.galaxy.ui.components.SectionShape
import cn.lemonit.galaxy.ui.components.SwipeAction
import cn.lemonit.galaxy.ui.components.SwipeActionsRow
import cn.lemonit.galaxy.ui.components.deviceKindIcon
import cn.lemonit.galaxy.ui.components.deviceStatusColor
import cn.lemonit.galaxy.ui.components.formatBytes
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.components.SshIcon
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** 文件条目上的操作（长按菜单、左滑、操作面板共用）。 */
enum class FileAction { EDIT, DOWNLOAD, SHARE, COPY_PATH, RENAME, PERMISSIONS, DELETE }

interface FileBrowserActions {
    fun onBack()

    /** 点按条目：文件夹进入、符号链接跟过去、文本文件进编辑器，其他文件弹操作面板（由调用方决定）。 */
    fun onOpen(entry: FileEntry)

    /** 打开某个条目的操作面板。 */
    fun onMenu(entry: FileEntry)
    fun onUp()
    fun onHome()
    fun onRefresh()
    fun onUpload()
    fun onNewFolder()
    fun onSort(key: SortKey)
    fun onToggleHidden()
    fun onDescending(on: Boolean) = Unit

    /** 点面包屑里的某一段。 */
    fun onOpenPath(path: String) = Unit

    /** 在当前目录下搜索（[content] 为真时搜文件内容）。 */
    fun onSearch(query: String, content: Boolean) = Unit
    fun onClearSearch() = Unit
    fun onUploadPhotos() = Unit
    fun onOpenTerminal() = Unit

    /** 长按菜单、左滑按钮里的操作。 */
    fun onEntryAction(entry: FileEntry, action: FileAction) = Unit
}

private val dateFmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)

/** 列表里一行的形状：在分组里的位置决定上下哪边是圆角。 */
private fun rowShape(index: Int, count: Int): Shape {
    val r = 26.dp
    return when {
        count == 1 -> SectionShape
        index == 0 -> RoundedCornerShape(topStart = r, topEnd = r)
        index == count - 1 -> RoundedCornerShape(bottomStart = r, bottomEnd = r)
        else -> RectangleShape
    }
}

/**
 * 惰性列表里的分组行：每行自己画卡片底色与圆角，非第一行顶部画缩进的分隔线（目录很大时不必一次排出全部行）。
 */
@Composable
private fun Modifier.groupedRow(index: Int, count: Int, inset: Dp): Modifier {
    val c = Galaxy.colors
    return this
        .padding(horizontal = PageMargin)
        .clip(rowShape(index, count))
        .background(c.cell)
        .drawBehind {
            if (index > 0) drawLine(c.separator, Offset(inset.toPx() - PageMargin.toPx(), 0.5f), Offset(size.width, 0.5f), strokeWidth = 1f)
        }
}

@Composable
fun FileBrowserScreen(
    title: String,
    state: FileBrowserState,
    actions: FileBrowserActions,
    showBack: Boolean = true,
) {
    val c = Galaxy.colors
    var query by rememberSaveable { mutableStateOf("") }
    var searchContent by rememberSaveable { mutableStateOf(false) }
    var moreOpen by remember { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    InlinePage(
        title = title,
        onBack = if (showBack) actions::onBack else null,
        // 右侧是三个按钮的按钮组，比导航栏留给按钮的宽度宽：标题再往里收，长名字截断而不是压到按钮上
        titleContent = {
            Text(title, style = Galaxy.type.headline, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = 44.dp))
        },
        actions = {
            GlassGroup {
                BarIcon(Lucide.Upload, stringResource(R.string.files_upload), actions::onUpload)
                BarIcon(Lucide.FolderPlus, stringResource(R.string.files_new_folder), actions::onNewFolder)
                Box {
                    BarIcon(Glyphs.Ellipsis, stringResource(R.string.more), { moreOpen = true })
                    MoreMenu(moreOpen, { moreOpen = false }, state, searchContent, { searchContent = it }, actions)
                }
            }
        },
    ) { pad ->
        RefreshBox(
            refreshing = state.loading && state.entries.isNotEmpty() && state.searchResults == null,
            onRefresh = actions::onRefresh,
            modifier = Modifier.fillMaxSize(),
            topInset = pad.calculateTopPadding(),
        ) {
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = pad.calculateTopPadding() + 4.dp, bottom = pad.calculateBottomPadding() + 32.dp),
            ) {
                item("search") {
                    IosTextField(
                        value = query,
                        onValueChange = {
                            query = it
                            if (it.isEmpty()) actions.onClearSearch()
                        },
                        placeholder = stringResource(R.string.files_search),
                        leadingIcon = Lucide.Search,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search, autoCorrectEnabled = false),
                        keyboardActions = KeyboardActions(onSearch = {
                            focus.clearFocus()
                            actions.onSearch(query, searchContent)
                        }),
                        modifier = Modifier.padding(horizontal = PageMargin).fillMaxWidth().clip(CircleShape),
                        trailing = {
                            if (query.isNotEmpty()) {
                                CircleIconButton(
                                    Glyphs.XMark, stringResource(R.string.clear), {
                                        query = ""
                                        actions.onClearSearch()
                                    },
                                    size = 20.dp, iconSize = 10.dp, tint = c.cell, background = c.tertiaryLabel,
                                )
                            }
                        },
                    )
                }
                item("crumbs") { Breadcrumbs(state, actions) }
                val results = state.searchResults
                when {
                    state.searching -> item("searching") {
                        Row(Modifier.fillMaxWidth().padding(32.dp), horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
                            ActivityIndicator(size = 18.dp)
                            Spacer(Modifier.width(10.dp))
                            Text(stringResource(R.string.files_searching), style = Galaxy.type.subheadline, color = c.secondaryLabel)
                        }
                    }
                    results != null -> {
                        if (results.isEmpty()) {
                            item("results-empty") { EmptyState(Lucide.Search, stringResource(R.string.search_empty)) }
                        } else {
                            item("results-h") { SectionHeaderText(stringResource(R.string.files_search_results)) }
                            entryRows(results, actions, showPath = true)
                            item("results-f") { SectionFooterText(stringResource(R.string.files_items, results.size)) }
                        }
                    }
                    state.loading && state.entries.isEmpty() -> item("loading") {
                        Box(Modifier.fillMaxWidth().height(240.dp), contentAlignment = Alignment.Center) { ActivityIndicator(size = 26.dp) }
                    }
                    state.error != null -> item("error") {
                        EmptyState(Lucide.FolderX, state.error, action = {
                            IosButton(stringResource(R.string.retry), actions::onRefresh, style = ButtonStyle.Gray, size = ButtonSize.Medium, fullWidth = false)
                        })
                    }
                    state.visible.isEmpty() -> item("empty") { EmptyState(Lucide.FolderOpen, stringResource(R.string.files_empty)) }
                    else -> {
                        entryRows(state.visible, actions, showPath = false)
                        item("count") { SectionFooterText(stringResource(R.string.files_items, state.visible.size)) }
                    }
                }
            }
        }
    }
}

private fun LazyListScope.entryRows(entries: List<FileEntry>, actions: FileBrowserActions, showPath: Boolean) {
    itemsIndexed(entries, key = { _, e -> e.path }) { i, e ->
        FileRow(e, i, entries.size, actions, showPath)
    }
}

/** 面包屑：上一级、主目录，然后每一段路径可点；当前目录加粗。切换目录时自动滚到最后。 */
@Composable
private fun Breadcrumbs(state: FileBrowserState, actions: FileBrowserActions) {
    val c = Galaxy.colors
    val scroll = rememberScrollState()
    LaunchedEffect(state.path, scroll.maxValue) { scroll.animateScrollTo(scroll.maxValue) }
    Row(
        Modifier.fillMaxWidth().horizontalScroll(scroll).padding(start = PageMargin, end = PageMargin, top = 10.dp, bottom = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CircleIconButton(Lucide.ArrowUp, stringResource(R.string.files_up), actions::onUp, size = 30.dp, iconSize = 15.dp, tint = c.accent, enabled = state.canGoUp)
        Spacer(Modifier.width(6.dp))
        CircleIconButton(Lucide.House, stringResource(R.string.files_home), actions::onHome, size = 30.dp, iconSize = 15.dp, tint = c.accent, enabled = state.path != state.home && state.home.isNotEmpty())
        Spacer(Modifier.width(10.dp))
        val crumbs = state.crumbs
        crumbs.forEachIndexed { i, crumb ->
            val last = i == crumbs.lastIndex
            if (i > 0) Icon(Glyphs.ChevronRight, null, tint = c.tertiaryLabel, modifier = Modifier.padding(horizontal = 3.dp).size(10.dp))
            Text(
                if (i == 0) stringResource(R.string.files_root) else crumb.name,
                style = if (last) Galaxy.type.subheadlineEmphasized else Galaxy.type.subheadline,
                color = if (last) c.label else c.accent,
                maxLines = 1,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(enabled = !last) { actions.onOpenPath(crumb.path) }
                    .padding(horizontal = 4.dp, vertical = 4.dp),
            )
        }
    }
}

/** ⋯ 菜单：上传、排序、显示隐藏、搜内容、刷新、在此打开终端。 */
@Composable
private fun MoreMenu(
    open: Boolean,
    onDismiss: () -> Unit,
    state: FileBrowserState,
    searchContent: Boolean,
    onSearchContent: (Boolean) -> Unit,
    actions: FileBrowserActions,
) {
    IosMenu(expanded = open, onDismissRequest = onDismiss) {
        IosMenuItem(stringResource(R.string.files_upload_files), icon = Lucide.Upload, onClick = {
            onDismiss()
            actions.onUpload()
        })
        IosMenuItem(stringResource(R.string.files_upload_photos), icon = Lucide.Image, onClick = {
            onDismiss()
            actions.onUploadPhotos()
        })
        IosMenuDivider()
        IosMenuHeader(stringResource(R.string.files_sort))
        listOf(SortKey.NAME to R.string.sort_name, SortKey.SIZE to R.string.sort_size, SortKey.MODIFIED to R.string.sort_modified).forEach { (k, l) ->
            IosMenuItem(stringResource(l), checked = state.sort == k, onClick = { if (state.sort != k) actions.onSort(k) })
        }
        IosMenuItem(stringResource(R.string.sort_descending), checked = state.descending, onClick = { actions.onDescending(!state.descending) })
        IosMenuDivider()
        IosMenuItem(stringResource(R.string.files_show_hidden), checked = state.showHidden, onClick = actions::onToggleHidden)
        IosMenuItem(stringResource(R.string.files_search_content), checked = searchContent, onClick = { onSearchContent(!searchContent) })
        IosMenuDivider()
        IosMenuItem(stringResource(R.string.refresh), icon = Lucide.RotateCw, onClick = {
            onDismiss()
            actions.onRefresh()
        })
        IosMenuItem(stringResource(R.string.files_open_terminal), icon = Lucide.SquareTerminal, onClick = {
            onDismiss()
            actions.onOpenTerminal()
        })
    }
}

/** 文件行：点按打开，长按弹菜单，左滑出「重命名」「删除」。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FileRow(e: FileEntry, index: Int, count: Int, actions: FileBrowserActions, showPath: Boolean) {
    val c = Galaxy.colors
    var menu by remember { mutableStateOf(false) }
    val isDir = e.kind == FileKind.DIR
    Box(Modifier.groupedRow(index, count, inset = PageMargin + 16.dp + 36.dp + 12.dp)) {
        SwipeActionsRow(
            trailing = listOf(
                SwipeAction(stringResource(R.string.rename), Lucide.PencilLine, c.accent) { actions.onEntryAction(e, FileAction.RENAME) },
                SwipeAction(stringResource(R.string.delete), Lucide.Trash2, c.red) { actions.onEntryAction(e, FileAction.DELETE) },
            ),
        ) {
            Row(
                Modifier
                    .fillMaxWidth()
                    .combinedClickable(onClick = { actions.onOpen(e) }, onLongClick = { menu = true })
                    .heightIn(min = 58.dp)
                    .padding(start = 16.dp, end = 14.dp, top = 8.dp, bottom = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                FileIcon(e)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        e.name + (e.linkTarget?.let { " → $it" } ?: ""),
                        style = Galaxy.type.body,
                        color = c.label,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                    )
                    Text(
                        if (showPath) e.path else (if (isDir) "" else formatBytes(e.size.toLong()) + "  ·  ") + dateFmt.format(Date(e.modifiedAt)),
                        style = if (showPath) Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace) else Galaxy.type.footnote,
                        color = c.secondaryLabel,
                        maxLines = 1,
                        overflow = if (showPath) TextOverflow.StartEllipsis else TextOverflow.Ellipsis,
                    )
                }
                if (isDir) {
                    Spacer(Modifier.width(6.dp))
                    Chevron()
                }
            }
        }
        IosMenu(expanded = menu, onDismissRequest = { menu = false }) {
            FileMenuItems(e) { a ->
                menu = false
                actions.onEntryAction(e, a)
            }
        }
    }
}

/** 长按菜单里的各项（按条目类型）。 */
@Composable
private fun FileMenuItems(e: FileEntry, onAction: (FileAction) -> Unit) {
    val file = e.kind == FileKind.FILE
    if (file) {
        IosMenuItem(stringResource(R.string.files_edit), icon = Lucide.Pencil, onClick = { onAction(FileAction.EDIT) })
        IosMenuItem(stringResource(R.string.files_download), icon = Lucide.Download, onClick = { onAction(FileAction.DOWNLOAD) })
        IosMenuItem(stringResource(R.string.files_share), icon = ShareGlyph, onClick = { onAction(FileAction.SHARE) })
    }
    IosMenuItem(stringResource(R.string.files_copy_path), icon = Lucide.Copy, onClick = { onAction(FileAction.COPY_PATH) })
    IosMenuDivider()
    IosMenuItem(stringResource(R.string.rename), icon = Lucide.PencilLine, onClick = { onAction(FileAction.RENAME) })
    IosMenuItem(stringResource(R.string.files_permissions), icon = Lucide.Lock, onClick = { onAction(FileAction.PERMISSIONS) })
    IosMenuDivider()
    IosMenuItem(stringResource(R.string.delete), icon = Lucide.Trash2, destructive = true, onClick = { onAction(FileAction.DELETE) })
}

/** 文件操作面板内容（底部面板）：顶部是名称、权限、属主与大小，下面是操作。 */
@Composable
fun FileMenuContent(e: FileEntry, onAction: (FileAction) -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.fillMaxWidth().padding(bottom = 4.dp)) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 18.dp), verticalAlignment = Alignment.CenterVertically) {
            FileIcon(e, size = 48.dp)
            Spacer(Modifier.width(14.dp))
            Column(Modifier.weight(1f)) {
                Text(e.name, style = Galaxy.type.headline, color = c.label, maxLines = 2, overflow = TextOverflow.MiddleEllipsis)
                Spacer(Modifier.height(2.dp))
                Text(
                    FileBrowserController.permString(e.kind, e.mode) + "  " + e.owner + ":" + e.group +
                        (if (e.kind == FileKind.FILE) "  ·  " + formatBytes(e.size.toLong()) else ""),
                    style = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                    color = c.secondaryLabel,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        val file = e.kind == FileKind.FILE
        if (file) {
            GroupedSection {
                ListRow(stringResource(R.string.files_edit), icon = Lucide.Pencil, onClick = { onAction(FileAction.EDIT) })
                ListRow(stringResource(R.string.files_download), icon = Lucide.Download, onClick = { onAction(FileAction.DOWNLOAD) })
                ListRow(stringResource(R.string.files_share), icon = ShareGlyph, onClick = { onAction(FileAction.SHARE) })
            }
        }
        GroupedSection {
            ListRow(stringResource(R.string.files_copy_path), icon = Lucide.Copy, onClick = { onAction(FileAction.COPY_PATH) })
            ListRow(stringResource(R.string.rename), icon = Lucide.PencilLine, onClick = { onAction(FileAction.RENAME) })
            ListRow(stringResource(R.string.files_permissions), icon = Lucide.Lock, onClick = { onAction(FileAction.PERMISSIONS) })
        }
        GroupedSection {
            ListRow(stringResource(R.string.delete), icon = Lucide.Trash2, iconTint = c.red, titleColor = c.red, onClick = { onAction(FileAction.DELETE) })
        }
    }
}

/**
 * 改权限（底部面板表单，iOS 26 表单头：左上关闭、右上确认勾）：上方是 rwx 与八进制预览，中间三组读写执行，下方可直接填八进制。
 */
@Composable
fun ChmodDialog(entry: FileEntry, onConfirm: (UInt) -> Unit, onDismiss: () -> Unit) {
    var mode by remember { mutableStateOf(entry.mode and 0x1FFu) }
    var octal by remember { mutableStateOf(mode.toString(8).padStart(3, '0')) }
    IosSheet(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.chmod_title),
        onConfirm = {
            onConfirm(mode)
            onDismiss()
        },
        confirmEnabled = octal.toUIntOrNull(8) != null,
    ) {
        ChmodForm(entry.name, entry.kind, mode, octal, onMode = { m, o ->
            mode = m
            octal = o
        })
    }
}

/** 改权限表单本体（面板与截图测试共用）；[onSave] 不为空时底部多一个「保存」按钮（面板里用表单头的确认勾）。 */
@Composable
fun ChmodForm(name: String, kind: FileKind, mode: UInt, octal: String, onMode: (UInt, String) -> Unit, onSave: (() -> Unit)? = null) {
    val c = Galaxy.colors
    Column(Modifier.fillMaxWidth()) {
        GroupedSection(header = stringResource(R.string.chmod_preview)) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) {
                    Text(name, style = Galaxy.type.footnote, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                    Spacer(Modifier.height(4.dp))
                    Text(FileBrowserController.permString(kind, mode), style = Galaxy.type.title3.copy(fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Medium), color = c.label)
                }
                Text(mode.toString(8).padStart(3, '0'), style = Galaxy.type.title2.copy(fontFamily = FontFamily.Monospace), color = c.accent)
            }
        }
        GroupedSection {
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp, top = 10.dp, bottom = 6.dp)) {
                Spacer(Modifier.weight(1.2f))
                listOf(R.string.chmod_read, R.string.chmod_write, R.string.chmod_exec).forEach {
                    Text(stringResource(it), style = Galaxy.type.footnoteEmphasized, color = c.secondaryLabel, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
                }
            }
            listOf(R.string.chmod_owner to 6, R.string.chmod_group to 3, R.string.chmod_others to 0).forEach { (label, shift) ->
                Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(label), style = Galaxy.type.body, color = c.label, modifier = Modifier.weight(1.2f))
                    (2 downTo 0).forEach { b ->
                        val bit = 1u shl (shift + b)
                        val on = mode and bit != 0u
                        Box(
                            Modifier.weight(1f).height(44.dp).clickable {
                                val m = if (on) mode and bit.inv() else mode or bit
                                onMode(m, m.toString(8).padStart(3, '0'))
                            },
                            contentAlignment = Alignment.Center,
                        ) { CheckCircle(on, size = 24.dp) }
                    }
                }
            }
        }
        GroupedSection {
            ListRow(
                stringResource(R.string.chmod_octal),
                trailing = {
                    IosTextField(
                        value = octal,
                        onValueChange = { v ->
                            val t = v.filter { it in '0'..'7' }.take(4)
                            onMode(t.toUIntOrNull(8)?.let { it and 0xFFFu } ?: mode, t)
                        },
                        filled = false,
                        textAlign = TextAlign.End,
                        textStyle = Galaxy.type.body.copy(fontFamily = FontFamily.Monospace),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                        modifier = Modifier.widthIn(min = 80.dp, max = 120.dp),
                    )
                },
            )
        }
        if (onSave != null) {
            IosButton(stringResource(R.string.save), onSave, modifier = Modifier.padding(start = PageMargin, end = PageMargin, bottom = 16.dp))
        }
    }
}

/** 文本文件查看与编辑：整页，导航栏下方显示路径；有未保存的修改时拦住返回（含系统返回手势）。 */
@Composable
fun FileEditorScreen(
    name: String,
    path: String,
    text: String?,
    error: String?,
    saving: Boolean,
    onChange: (String) -> Unit,
    dirty: Boolean,
    onSave: () -> Unit,
    onBack: () -> Unit,
) {
    val c = Galaxy.colors
    var confirmDiscard by remember { mutableStateOf(false) }
    BackHandler(enabled = dirty) { confirmDiscard = true }
    InlinePage(
        title = name,
        onBack = { if (dirty) confirmDiscard = true else onBack() },
        background = c.codeBackground,
        titleContent = {
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(name, style = Galaxy.type.headline, color = c.label, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
                Text(path, style = Galaxy.type.caption1.copy(fontFamily = FontFamily.Monospace), color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.StartEllipsis)
            }
        },
        actions = {
            BarTextButton(stringResource(R.string.save), onSave, enabled = dirty && text != null, prominent = true, loading = saving)
        },
    ) { pad ->
        Box(Modifier.fillMaxSize().padding(top = pad.calculateTopPadding()).imePadding()) {
            when {
                error != null -> EmptyState(Lucide.FileText, error)
                text == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { ActivityIndicator(size = 26.dp) }
                else -> BasicTextField(
                    value = text,
                    onValueChange = onChange,
                    textStyle = Galaxy.type.subheadline.copy(fontFamily = FontFamily.Monospace, color = c.label, letterSpacing = androidx.compose.ui.unit.TextUnit.Unspecified),
                    cursorBrush = SolidColor(c.accent),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false),
                    modifier = Modifier.fillMaxSize().padding(start = 16.dp, end = 16.dp, top = 8.dp, bottom = pad.calculateBottomPadding() + 16.dp),
                )
            }
        }
    }
    if (confirmDiscard) {
        IosAlert(
            onDismissRequest = { confirmDiscard = false },
            title = stringResource(R.string.editor_discard_title),
            message = stringResource(R.string.editor_unsaved_message),
            actions = listOf(
                AlertAction(stringResource(R.string.editor_keep_editing), AlertRole.Cancel) { confirmDiscard = false },
                AlertAction(stringResource(R.string.editor_discard), AlertRole.Destructive) {
                    confirmDiscard = false
                    onBack()
                },
            ),
        )
    }
}

interface TransferActions {
    fun onPause(id: Long)
    fun onResume(id: Long)
    fun onCancel(id: Long)
    fun onRetry(id: Long)
    fun onClearFinished()

    /** 已下载完成的文件交给系统分享。 */
    fun onShare(id: Long) = Unit
}

/** 一条传输：方向图标、名称、状态与进度，右侧是暂停 / 继续 / 取消 / 重试 / 分享。 */
@Composable
fun TransferRow(t: TransferItem, actions: TransferActions) {
    val c = Galaxy.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 58.dp).padding(start = 16.dp, end = 12.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        val (icon, tint) = when (t.direction) {
            TransferDirection.DOWNLOAD -> Lucide.Download to c.accent
            TransferDirection.UPLOAD -> Lucide.Upload to c.green
        }
        EntryAvatar(icon, tint = tint, size = 36.dp)
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(t.name, style = Galaxy.type.body, color = c.label, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
            val status = when (val s = t.state) {
                TransferState.Queued -> stringResource(R.string.transfer_queued)
                TransferState.Running -> formatBytes(t.done) + " / " + formatBytes(t.total) + (if (t.bytesPerSecond > 0) "  ·  " + formatBytes(t.bytesPerSecond) + "/s" else "")
                TransferState.Paused -> stringResource(R.string.transfer_paused) + "  ·  " + formatBytes(t.done) + " / " + formatBytes(t.total)
                TransferState.Done -> stringResource(R.string.transfer_done) + "  ·  " + formatBytes(t.total)
                TransferState.Cancelled -> stringResource(R.string.transfer_cancelled)
                is TransferState.Failed -> stringResource(R.string.transfer_failed, s.message)
            }
            val dir = stringResource(if (t.direction == TransferDirection.DOWNLOAD) R.string.transfer_from else R.string.transfer_to, t.targetName)
            Text(
                "$status  ·  $dir",
                style = Galaxy.type.footnote,
                color = if (t.state is TransferState.Failed) c.red else c.secondaryLabel,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!t.state.finished) {
                Spacer(Modifier.height(7.dp))
                ProgressBar(t.progress, color = if (t.state == TransferState.Paused) c.gray else c.accent)
            }
        }
        Spacer(Modifier.width(10.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            when (t.state) {
                TransferState.Running, TransferState.Queued -> {
                    CircleIconButton(Lucide.PauseFill, stringResource(R.string.transfer_pause), { actions.onPause(t.id) }, size = 30.dp, iconSize = 13.dp, tint = c.label)
                    CircleIconButton(Glyphs.XMark, stringResource(R.string.transfer_cancel), { actions.onCancel(t.id) }, size = 30.dp, iconSize = 12.dp, tint = c.label)
                }
                TransferState.Paused -> {
                    CircleIconButton(Lucide.PlayFill, stringResource(R.string.transfer_resume), { actions.onResume(t.id) }, size = 30.dp, iconSize = 13.dp, tint = c.accent)
                    CircleIconButton(Glyphs.XMark, stringResource(R.string.transfer_cancel), { actions.onCancel(t.id) }, size = 30.dp, iconSize = 12.dp, tint = c.label)
                }
                is TransferState.Failed, TransferState.Cancelled ->
                    CircleIconButton(Lucide.RotateCw, stringResource(R.string.transfer_retry), { actions.onRetry(t.id) }, size = 30.dp, iconSize = 15.dp, tint = c.accent)
                TransferState.Done -> if (t.shareable) {
                    CircleIconButton(ShareGlyph, stringResource(R.string.files_share), { actions.onShare(t.id) }, size = 30.dp, iconSize = 16.dp, tint = c.accent)
                } else {
                    CircleGlyph(Glyphs.Checkmark, c.green, size = 22.dp)
                }
            }
        }
    }
}

/** 「文件」标签页的一行目标：设备或 SSH 主机；离线设备置灰、不能点。 */
@Composable
private fun TargetRow(item: HostItem, selected: Boolean, onBrowse: (HostItem) -> Unit) {
    val c = Galaxy.colors
    when (item) {
        is HostItem.Device -> {
            val d = item.device
            val reachable = d.online || d.lanSeen
            val status = when {
                d.online -> stringResource(R.string.status_online)
                d.lanSeen -> stringResource(R.string.status_lan)
                else -> stringResource(R.string.status_last_seen, relativeTime(d.lastSeenAt))
            }
            ListRow(
                title = item.title,
                subtitle = "$status  ·  ${d.osVersion}",
                leading = { EntryAvatar(deviceKindIcon(d.kind, d.platform), tint = if (reachable) c.accent else c.offline, status = deviceStatusColor(d), size = 36.dp) },
                leadingWidth = 36.dp,
                chevron = reachable,
                selected = selected,
                modifier = Modifier.alpha(if (reachable) 1f else 0.5f),
                onClick = if (reachable) ({ onBrowse(item) }) else null,
            )
        }
        is HostItem.Ssh -> ListRow(
            title = item.title,
            subtitle = item.address,
            subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
            leading = { EntryAvatar(SshIcon, tint = c.green, size = 36.dp) },
            leadingWidth = 36.dp,
            chevron = true,
            selected = selected,
            onClick = { onBrowse(item) },
        )
        is HostItem.Rdp -> Unit
    }
}

/**
 * 「文件」标签页：有传输任务时排在最上面；下面按设备、SSH 主机分两组列出可浏览的目标（离线设备置灰）。
 * 没有传输任务时传输组放在最下面。可下拉刷新设备列表。
 */
@Composable
fun FilesHomeScreen(
    targets: List<HostItem>,
    transfers: List<TransferItem>,
    onBrowse: (HostItem) -> Unit,
    actions: TransferActions,
    selectedKey: String? = null,
    refreshing: Boolean = false,
    onRefresh: (() -> Unit)? = null,
) {
    val c = Galaxy.colors
    val devices = targets.filterIsInstance<HostItem.Device>()
    val ssh = targets.filterIsInstance<HostItem.Ssh>()
    val transfersSection: LazyListScope.() -> Unit = {
        item("transfers") {
            GroupedSection(
                header = stringResource(R.string.files_transfers),
                headerTrailing = if (transfers.any { it.state.finished }) {
                    {
                        Text(
                            stringResource(R.string.transfer_clear_finished),
                            style = Galaxy.type.footnote,
                            color = c.accent,
                            modifier = Modifier.clip(RoundedCornerShape(6.dp)).clickable(onClick = actions::onClearFinished).padding(horizontal = 4.dp),
                        )
                    }
                } else {
                    null
                },
            ) {
                if (transfers.isEmpty()) {
                    ListRow(stringResource(R.string.transfers_empty), titleColor = c.secondaryLabel)
                } else {
                    transfers.reversed().forEach { TransferRow(it, actions) }
                }
            }
        }
    }
    LargeTitlePage(stringResource(R.string.files_tab_title), refreshing = refreshing, onRefresh = onRefresh) {
        // 有传输任务时放在最上面（手机上一眼看到进度），没有时放在最下面
        if (transfers.isNotEmpty()) transfersSection()
        if (devices.isEmpty() && ssh.isEmpty()) {
            item("t-empty") { EmptyState(Lucide.FolderX, stringResource(R.string.files_targets_empty)) }
        }
        if (devices.isNotEmpty()) {
            item("devices") {
                GroupedSection(header = stringResource(R.string.files_group_devices)) {
                    devices.forEach { TargetRow(it, it.key == selectedKey, onBrowse) }
                }
            }
        }
        if (ssh.isNotEmpty()) {
            item("ssh") {
                GroupedSection(header = stringResource(R.string.files_group_ssh)) {
                    ssh.forEach { TargetRow(it, it.key == selectedKey, onBrowse) }
                }
            }
        }
        if (transfers.isEmpty()) transfersSection()
    }
}
