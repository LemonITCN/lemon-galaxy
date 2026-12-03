package cn.lemonit.galaxy.ui.ai

import android.text.format.DateUtils
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AiAvailability
import cn.lemonit.galaxy.app.ConversationListItem
import cn.lemonit.galaxy.app.DateGroup
import cn.lemonit.galaxy.app.dateGroup
import cn.lemonit.galaxy.app.filterConversations
import cn.lemonit.galaxy.app.groupByDate
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.Clock
import cn.lemonit.galaxy.ui.components.ConfirmDialog
import cn.lemonit.galaxy.ui.components.EmptyState
import cn.lemonit.galaxy.ui.components.GlassIconButton
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.LargeTitlePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.SearchField
import cn.lemonit.galaxy.ui.components.SectionCard
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/**
 * AI 入口：对话列表（大标题、右上新对话、搜索、按今天 / 昨天 / 最近 7 天 / 更早分组，长按删除，下拉刷新）。
 * [availability] 不是 READY 时在列表上方说明原因（没开通、没有模型、加载失败可重试）。
 */
@Composable
fun ConversationListScreen(
    items: List<ConversationListItem>,
    onOpen: (String) -> Unit,
    onNew: () -> Unit,
    onDelete: (String) -> Unit,
    selectedId: String? = null,
    initialQuery: String = "",
    availability: AiAvailability = AiAvailability.READY,
    loadError: String? = null,
    onRetry: () -> Unit = {},
    refreshing: Boolean = false,
    onRefresh: (() -> Unit)? = null,
) {
    var query by rememberSaveable { mutableStateOf(initialQuery) }
    var deleting by remember { mutableStateOf<ConversationListItem?>(null) }
    val now = Clock.now()
    val groups = groupByDate(filterConversations(items, query), { it.updatedAt }, now)
    val c = Galaxy.colors
    LargeTitlePage(
        title = stringResource(R.string.ai_title),
        actions = { GlassIconButton(Lucide.SquarePen, stringResource(R.string.ai_new), onNew) },
        titleTrailing = { InfoButton(stringResource(R.string.ai_background_info), size = 20.dp) },
        refreshing = refreshing,
        onRefresh = onRefresh,
    ) {
        item("search") {
            SearchField(query, { query = it }, stringResource(R.string.search), Modifier.padding(start = PageMargin, end = PageMargin, bottom = 20.dp))
        }
        if (availability != AiAvailability.READY) {
            item("availability") {
                AvailabilityCard(availability, loadError, onRetry)
            }
        }
        when {
            items.isEmpty() -> if (availability == AiAvailability.READY) {
                item("empty") {
                    EmptyState(
                        Lucide.MessageCircle, stringResource(R.string.ai_empty),
                        action = { IosButton(stringResource(R.string.ai_new), onNew, size = ButtonSize.Medium, fullWidth = false) },
                    )
                }
            }
            groups.isEmpty() -> item("no-match") { EmptyState(Lucide.Search, stringResource(R.string.search_empty)) }
            else -> groups.forEach { (g, list) ->
                item("g-${g.name}") {
                    GroupedSection(header = stringResource(dateGroupLabel(g))) {
                        list.forEach { item ->
                            ListRow(
                                title = item.title.ifBlank { stringResource(R.string.ai_new) },
                                selected = item.id == selectedId,
                                onClick = { onOpen(item.id) },
                                onLongClick = { deleting = item },
                                trailing = {
                                    Row(verticalAlignment = Alignment.CenterVertically) {
                                        when {
                                            item.waiting -> {
                                                Icon(Lucide.Hand, stringResource(R.string.ai_waiting), tint = c.orange, modifier = Modifier.size(16.dp))
                                                Spacer(Modifier.width(8.dp))
                                            }
                                            item.running -> {
                                                ActivityIndicator(size = 15.dp)
                                                Spacer(Modifier.width(8.dp))
                                            }
                                        }
                                        Text(rowTime(item.updatedAt, now), style = Galaxy.type.subheadline, color = c.secondaryLabel)
                                    }
                                },
                                chevron = true,
                            )
                        }
                    }
                }
            }
        }
    }
    deleting?.let { item ->
        ConfirmDialog(
            title = stringResource(R.string.ai_delete),
            message = stringResource(R.string.ai_delete_message),
            confirmText = stringResource(R.string.delete),
            destructive = true,
            onConfirm = { onDelete(item.id) },
            onDismiss = { deleting = null },
        )
    }
}

/** 列表上方的不可用说明：图标 + 原因，可重试时带「重试」。 */
@Composable
private fun AvailabilityCard(availability: AiAvailability, loadError: String?, onRetry: () -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.padding(bottom = 28.dp)) {
        SectionCard(Modifier.padding(horizontal = PageMargin).fillMaxWidth()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                if (availability == AiAvailability.LOADING) {
                    ActivityIndicator(size = 18.dp)
                    Spacer(Modifier.width(12.dp))
                    Text(stringResource(R.string.loading), style = Galaxy.type.subheadline, color = c.secondaryLabel, modifier = Modifier.weight(1f))
                } else {
                    Icon(
                        if (availability == AiAvailability.FAILED) Lucide.TriangleAlert else Lucide.Sparkles,
                        null,
                        tint = if (availability == AiAvailability.FAILED) c.orange else c.secondaryLabel,
                        modifier = Modifier.size(20.dp),
                    )
                    Spacer(Modifier.width(12.dp))
                    Text(availabilityText(availability, loadError), style = Galaxy.type.subheadline, color = c.label, modifier = Modifier.weight(1f))
                    if (availability != AiAvailability.DISABLED) {
                        Spacer(Modifier.width(10.dp))
                        IosButton(stringResource(R.string.retry), onRetry, style = ButtonStyle.Gray, size = ButtonSize.Small, fullWidth = false)
                    }
                }
            }
        }
    }
}

/** 行尾时间：今天、昨天显示时刻，更早显示日期。 */
@Composable
private fun rowTime(at: Long, now: Long): String {
    val context = LocalContext.current
    return when (dateGroup(at, now)) {
        DateGroup.TODAY, DateGroup.YESTERDAY -> DateUtils.formatDateTime(context, at, DateUtils.FORMAT_SHOW_TIME)
        else -> DateUtils.formatDateTime(context, at, DateUtils.FORMAT_SHOW_DATE or DateUtils.FORMAT_ABBREV_MONTH or DateUtils.FORMAT_NO_YEAR)
    }
}
