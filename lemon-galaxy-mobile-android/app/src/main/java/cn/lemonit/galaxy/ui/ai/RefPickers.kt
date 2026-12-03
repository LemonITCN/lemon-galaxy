package cn.lemonit.galaxy.ui.ai

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.MentionCandidate
import cn.lemonit.galaxy.app.Refs
import cn.lemonit.galaxy.app.SELECTABLE_MODES
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.app.filterCandidates
import cn.lemonit.galaxy.app.groupModels
import cn.lemonit.galaxy.app.modeAllowed
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.AiModel
import cn.lemonit.galaxy.core.bridge.ContextRef
import cn.lemonit.galaxy.core.bridge.ContextRefKind
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.FileKind
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CheckCircle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.Pill
import cn.lemonit.galaxy.ui.components.SearchField
import cn.lemonit.galaxy.ui.components.SectionShape
import cn.lemonit.galaxy.ui.components.ToggleRow
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 圆角卡片里的可滚动列表（SectionCard 不能放 LazyColumn），行之间画缩进的细分隔线。 */
@Composable
private fun <T> CardList(items: List<T>, key: (T) -> Any, modifier: Modifier = Modifier, inset: androidx.compose.ui.unit.Dp = 58.dp, row: @Composable (T) -> Unit) {
    val c = Galaxy.colors
    Box(modifier.clip(SectionShape).background(c.cell)) {
        LazyColumn {
            itemsIndexed(items, key = { _, it -> key(it) }) { i, it ->
                Column {
                    if (i > 0) Box(Modifier.padding(start = inset).fillMaxWidth().height(0.5.dp).background(c.separator))
                    row(it)
                }
            }
        }
    }
}

/** 行尾的勾（选中项）。 */
@Composable
private fun CheckMark() {
    Icon(Glyphs.Checkmark, null, tint = Galaxy.colors.accent, modifier = Modifier.size(17.dp))
}

/** 「+」菜单：设备或主机 / 文件或文件夹 / 命令片段 / 端口映射 / 连接记录。 */
@Composable
fun PlusMenu(onTargets: () -> Unit, onFiles: () -> Unit, onSnippets: () -> Unit, onForwards: () -> Unit, onActivity: () -> Unit) {
    val c = Galaxy.colors
    GroupedSection(Modifier.padding(top = 4.dp)) {
        ListRow(stringResource(R.string.ai_ctx_targets), icon = Lucide.Server, iconBackground = c.blue, chevron = true, onClick = onTargets)
        ListRow(stringResource(R.string.ai_ctx_files), icon = Lucide.Folder, iconBackground = c.cyan, chevron = true, onClick = onFiles)
        ListRow(stringResource(R.string.ai_ctx_snippets), icon = Lucide.Code, iconBackground = c.indigo, chevron = true, onClick = onSnippets)
        ListRow(stringResource(R.string.ai_ctx_forwards), icon = Lucide.ArrowLeftRight, iconBackground = c.orange, chevron = true, onClick = onForwards)
        ListRow(stringResource(R.string.ai_ctx_activity), icon = Lucide.History, iconBackground = c.gray, onClick = onActivity)
    }
}

/** 模型菜单：按供应商分组，能看图的带「看图」标记。 */
@Composable
fun ModelMenu(models: List<AiModel>, selected: AiModel?, onPick: (AiModel) -> Unit) {
    val c = Galaxy.colors
    LazyColumn(Modifier.heightIn(max = 560.dp).padding(top = 4.dp)) {
        groupModels(models).forEach { (provider, list) ->
            item("p-$provider") {
                GroupedSection(header = provider) {
                    list.forEach { m ->
                        val on = selected?.providerId == m.providerId && selected.id == m.id
                        ListRow(
                            m.name,
                            onClick = { onPick(m) },
                            titleAccessory = {
                                if (m.vision) {
                                    Spacer(Modifier.width(8.dp))
                                    Pill(stringResource(R.string.ai_vision), c.green)
                                }
                            },
                            trailing = { if (on) CheckMark() },
                        )
                    }
                }
            }
        }
    }
}

/**
 * 档位面板：四项（高于管理员上限的置灰），选「完全信任」时在同一面板里展开时限；底部「先出计划」开关。
 */
@Composable
fun ModeMenu(
    mode: AiMode,
    maxMode: AiMode,
    planFirst: Boolean,
    planFirstEditable: Boolean,
    choosingTrust: Boolean,
    onMode: (AiMode) -> Unit,
    onTrust: (UInt?) -> Unit,
    onPlanFirst: (Boolean) -> Unit,
) {
    val c = Galaxy.colors
    Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 4.dp)) {
        GroupedSection(headerTrailing = null) {
            SELECTABLE_MODES.forEach { m ->
                ListRow(
                    stringResource(modeLabel(m)),
                    icon = modeIcon(m),
                    iconTint = if (m == AiMode.FULL_TRUST) c.orange else c.accent,
                    enabled = modeAllowed(m, maxMode),
                    onClick = { onMode(m) },
                    trailing = { if (m == mode && !choosingTrust) CheckMark() },
                )
            }
        }
        if (choosingTrust) {
            GroupedSection(header = stringResource(R.string.ai_trust_for)) {
                listOf<Pair<UInt?, Int>>(15u to R.string.trust_15, 60u to R.string.trust_60, null to R.string.trust_conversation).forEach { (t, label) ->
                    ListRow(stringResource(label), onClick = { onTrust(t) })
                }
            }
        }
        GroupedSection {
            ToggleRow(
                stringResource(R.string.ai_plan_first),
                checked = planFirst,
                onCheckedChange = onPlanFirst,
                enabled = planFirstEditable,
                titleAccessory = { InfoButton(stringResource(if (planFirstEditable) R.string.ai_plan_first_info else R.string.ai_plan_first_locked_info)) },
            )
        }
        Row(Modifier.fillMaxWidth().padding(start = PageMargin + 4.dp, end = PageMargin, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(stringResource(R.string.ai_mode), style = Galaxy.type.footnote, color = c.secondaryLabel)
            InfoButton(stringResource(R.string.ai_mode_info), size = 15.dp)
        }
    }
}

/** 列表多选（设备或主机、命令片段、端口映射）：搜索框常驻，已经引用的预先勾上。 */
@Composable
fun MultiPickSheet(items: List<MentionCandidate>, existing: List<ContextRef>, showStatus: Boolean = false, onAdd: (List<ContextRef>) -> Unit) {
    val c = Galaxy.colors
    var query by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf(items.filter { x -> existing.any { it.kind == x.ref.kind && it.id == x.ref.id } }.map { it.ref }.toSet()) }
    val shown = filterCandidates(items, query)
    Column(Modifier.padding(bottom = 12.dp)) {
        SearchField(query, { query = it }, stringResource(R.string.search), Modifier.padding(start = PageMargin, end = PageMargin, top = 2.dp, bottom = 12.dp))
        if (items.isEmpty() || shown.isEmpty()) {
            Text(
                stringResource(if (items.isEmpty()) R.string.ai_pick_empty else R.string.search_empty),
                style = Galaxy.type.subheadline,
                color = c.secondaryLabel,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(24.dp),
            )
        } else {
            CardList(shown, { it.ref.kind.name + it.ref.id }, Modifier.padding(horizontal = PageMargin).fillMaxWidth().heightIn(max = 420.dp)) { x ->
                val on = x.ref in picked
                CandidateRow(x, onClick = { picked = if (on) picked - x.ref else picked + x.ref }, showStatus = showStatus) {
                    Spacer(Modifier.width(10.dp))
                    CheckCircle(on)
                }
            }
        }
        IosButton(
            stringResource(R.string.ai_pick_add) + if (picked.isNotEmpty()) " (${picked.size})" else "",
            { onAdd(items.map { it.ref }.filter { it in picked }) },
            enabled = picked.isNotEmpty(),
            modifier = Modifier.padding(start = PageMargin, end = PageMargin, top = 14.dp),
        )
    }
}

/** 文件或文件夹：先选设备或主机，再浏览目录，选这个文件或当前文件夹。 */
@Composable
fun FilePickSheet(sources: RefSources, onPick: (ContextRef) -> Unit) {
    var target by remember { mutableStateOf<MentionCandidate?>(null) }
    val t = target
    Column(Modifier.fillMaxWidth().fillMaxHeight(0.82f)) {
        if (t == null || sources.browser == null) {
            Text(
                stringResource(R.string.ai_pick_place), style = Galaxy.type.footnote, color = Galaxy.colors.secondaryLabel,
                modifier = Modifier.padding(start = PageMargin + 16.dp, bottom = 7.dp, top = 4.dp),
            )
            CardList(sources.targets, { it.ref.kind.name + it.ref.id }, Modifier.padding(horizontal = PageMargin).fillMaxWidth().weight(1f, fill = false)) { x ->
                Box(Modifier.alpha(if (x.online) 1f else 0.4f)) {
                    CandidateRow(x, onClick = { if (x.online) target = x })
                }
            }
        } else {
            val tr = if (t.ref.kind == ContextRefKind.DEVICE) TargetRef.Device(t.ref.id) else TargetRef.Ssh(t.ref.id)
            FileBrowserPane(sources, tr, t.ref.label, onBack = { target = null }, onPick = onPick)
        }
    }
}

@Composable
private fun ColumnScope.FileBrowserPane(sources: RefSources, target: TargetRef, placeName: String, onBack: () -> Unit, onPick: (ContextRef) -> Unit) {
    val c = Galaxy.colors
    val browser = remember(target) { sources.browser!!(target).also { it.start() } }
    val st by browser.state.collectAsState()
    var chosen by remember(st.path) { mutableStateOf<FileEntry?>(null) }
    Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        CircleIconButton(Glyphs.ChevronLeft, stringResource(R.string.back), onBack, size = 34.dp, iconSize = 15.dp, tint = c.label)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(placeName, style = Galaxy.type.subheadlineEmphasized, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(st.path, style = Galaxy.type.caption1, color = c.secondaryLabel, maxLines = 1, overflow = TextOverflow.MiddleEllipsis)
        }
        Spacer(Modifier.width(10.dp))
        CircleIconButton(
            Lucide.ArrowUp, stringResource(R.string.files_up), { browser.up() },
            size = 34.dp, iconSize = 16.dp, tint = c.label,
            enabled = st.path.isNotEmpty() && st.path != "/",
        )
    }
    Spacer(Modifier.height(8.dp))
    Box(Modifier.fillMaxWidth().weight(1f)) {
        when {
            st.loading -> ActivityIndicator(Modifier.align(Alignment.Center), size = 24.dp)
            st.error != null -> Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(st.error!!, color = c.red, style = Galaxy.type.subheadline, textAlign = TextAlign.Center)
                Spacer(Modifier.height(10.dp))
                IosButton(stringResource(R.string.retry), { browser.refresh() }, style = ButtonStyle.Gray, size = ButtonSize.Small, fullWidth = false)
            }
            else -> CardList(st.visible, { it.path }, Modifier.padding(horizontal = PageMargin).fillMaxWidth(), inset = PageMargin + 30.dp + 14.dp) { e ->
                val dir = e.kind == FileKind.DIR
                val sel = chosen?.path == e.path
                ListRow(
                    e.name,
                    leading = {
                        Icon(
                            if (dir) Lucide.FolderFill else Lucide.FileText, null,
                            tint = if (dir) c.cyan else c.secondaryLabel,
                            modifier = Modifier.size(22.dp),
                        )
                    },
                    selected = sel,
                    onClick = { if (dir) browser.open(e.path) else chosen = e },
                    trailing = { if (sel) CheckMark() },
                    chevron = dir,
                )
            }
        }
    }
    Row(Modifier.fillMaxWidth().padding(start = PageMargin, end = PageMargin, top = 12.dp, bottom = 6.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        IosButton(
            stringResource(R.string.ai_pick_folder),
            { onPick(Refs.path(target, st.path, folder = true)) },
            enabled = st.path.isNotEmpty() && !st.loading,
            style = ButtonStyle.Gray,
            modifier = Modifier.weight(1f),
        )
        IosButton(
            stringResource(R.string.ai_pick_file),
            { chosen?.let { onPick(Refs.path(target, it.path, folder = false)) } },
            enabled = chosen != null,
            modifier = Modifier.weight(1f),
        )
    }
    Spacer(Modifier.height(8.dp))
}
