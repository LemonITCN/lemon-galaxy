package cn.lemonit.galaxy.ui.hosts

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.DeviceUpgrade
import cn.lemonit.galaxy.app.RemoteUpgrade
import cn.lemonit.galaxy.app.UpgradeBadgeKind
import cn.lemonit.galaxy.core.bridge.DeviceInfo
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.IconTile
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.Pill
import cn.lemonit.galaxy.ui.components.ProgressBar
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/*
 * 远程升级被控端在设备列表与详情里的样子（与 iOS、Mac 一致）。
 * 显示的状态一律经 RemoteUpgrade.shown：被控端经服务器报的升级状态优先（谁发起的都有），没有时用本机发起后自己跟踪的。
 */

/**
 * 设备列表里标题旁的小标记：升级中（下载中且知道总大小时带百分比）/ 正在重启 / 已升级 / 升级失败 / 可升级；都不是时不画。
 * [upgrade] 是本机跟踪的状态。
 */
@Composable
fun UpgradeBadge(device: DeviceInfo, upgrade: DeviceUpgrade?, modifier: Modifier = Modifier) {
    val c = Galaxy.colors
    val badge = RemoteUpgrade.badge(device, RemoteUpgrade.shown(device, upgrade)) ?: return
    val (text, color) = when (badge) {
        is UpgradeBadgeKind.Busy ->
            (badge.percent?.let { stringResource(R.string.upgrade_badge_percent, it) } ?: stringResource(R.string.upgrade_badge_running)) to c.accent
        UpgradeBadgeKind.Restarting -> stringResource(R.string.upgrade_badge_restarting) to c.accent
        UpgradeBadgeKind.Done -> stringResource(R.string.upgrade_badge_done) to c.green
        UpgradeBadgeKind.Failed -> stringResource(R.string.upgrade_badge_failed) to c.red
        UpgradeBadgeKind.Available -> stringResource(R.string.upgrade_badge) to c.accent
    }
    Pill(text, color, modifier.testTag("upgrade_badge"))
}

/** 详情里要不要显示升级卡片：能被控就显示（[upgrade] 留着给调用方，不再参与判断）。 */
fun showUpgradeCard(device: DeviceInfo, upgrade: DeviceUpgrade?): Boolean =
    // 能被控的设备一直显示（「检查更新」由对方自己去查，不靠服务器镜像到的版本）
    RemoteUpgrade.controllable(device)

/**
 * 设备详情里的升级卡片。上半：版本图标、「新版本 x / 当前版本 y」、右侧「检查更新」（进行中不可点，失败后变「重试」）。
 * 有状态时下半：进行中显示四步（下载 → 安装 → 重启 → 以新版本上线）、一行进度文字（「升级到 x · 正在下载 … · 约剩 9 秒」）
 * 与下载进度条；完成、失败、已是最新、离线各一行带图标的说明。点了直接开始（不再确认），[upgrade] 是本机跟踪的状态。
 */
@Composable
fun UpgradeCard(device: DeviceInfo, upgrade: DeviceUpgrade?, onUpgrade: () -> Unit, modifier: Modifier = Modifier) {
    val state = RemoteUpgrade.shown(device, upgrade)
    val hasUpdate = device.updateVersion.isNotEmpty()
    val running = state?.running == true
    val failed = state is DeviceUpgrade.Failed
    val line = statusLine(device, state)
    val c = Galaxy.colors
    Column(
        modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(c.cell)
            .testTag("upgrade_card"),
    ) {
        Row(
            Modifier.fillMaxWidth().padding(start = 14.dp, end = 12.dp, top = 12.dp, bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val done = state as? DeviceUpgrade.Done
            IconTile(
                if (done != null) Lucide.Check else Lucide.ArrowUp,
                when {
                    done == null -> c.accent
                    done.alreadyLatest -> c.gray
                    else -> c.green
                },
            )
            Spacer(Modifier.width(12.dp))
            Column(Modifier.weight(1f)) {
                Text(
                    if (hasUpdate) stringResource(R.string.upgrade_new_version, device.updateVersion) else stringResource(R.string.update_idle, device.appVersion),
                    style = Galaxy.type.subheadlineEmphasized,
                    color = c.label,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (hasUpdate) {
                    Text(stringResource(R.string.update_idle, device.appVersion), style = Galaxy.type.footnote, color = c.secondaryLabel, maxLines = 1)
                }
            }
            run {
                Spacer(Modifier.width(4.dp))
                InfoButton(stringResource(R.string.upgrade_info))
                Spacer(Modifier.width(4.dp))
                IosButton(
                    stringResource(if (failed) R.string.retry else R.string.upgrade_action),
                    onUpgrade,
                    enabled = RemoteUpgrade.canStart(device, upgrade),
                    style = ButtonStyle.Filled,
                    size = ButtonSize.Small,
                    fullWidth = false,
                    modifier = Modifier.testTag("upgrade_button"),
                )
            }
        }
        if (line != null) {
            Box(Modifier.padding(start = 14.dp).fillMaxWidth().height(0.5.dp).background(c.separator))
            Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 11.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (running) UpgradeSteps(RemoteUpgrade.step(device, state))
                Row(verticalAlignment = Alignment.Top) {
                    Box(Modifier.width(16.dp).height(18.dp), contentAlignment = Alignment.Center) {
                        when {
                            running -> ActivityIndicator(size = 14.dp)
                            line.filledCheck -> CircleGlyph(Glyphs.Checkmark, line.color, size = 15.dp)
                            line.icon != null -> Icon(line.icon, null, tint = line.color, modifier = Modifier.size(15.dp))
                        }
                    }
                    Spacer(Modifier.width(8.dp))
                    Text(
                        line.text,
                        style = Galaxy.type.footnote.copy(fontFeatureSettings = "tnum"),
                        color = line.color,
                        modifier = Modifier.testTag("upgrade_status"),
                    )
                }
                // 下载进度条（服务器报的下载中、知道总大小时）
                val progress = RemoteUpgrade.progress(device)
                if (running && progress != null) ProgressBar(progress, Modifier.testTag("upgrade_progress"))
            }
        }
    }
}

/** 卡片下半那一行：文字、颜色、图标（进行中时图标位置是转圈）。 */
private class StatusLine(val text: String, val color: Color, val icon: ImageVector? = null, val filledCheck: Boolean = false)

@Composable
private fun statusLine(device: DeviceInfo, state: DeviceUpgrade?): StatusLine? {
    val c = Galaxy.colors
    return when (state) {
        is DeviceUpgrade.Requesting, is DeviceUpgrade.Installing -> {
            val version = if (state is DeviceUpgrade.Requesting) state.version else (state as DeviceUpgrade.Installing).version
            val detail = RemoteUpgrade.detail(device, state)
            val text = if (detail != null) {
                // 「升级到 x · 正在下载 3.2 / 8.0 MB（40%，1.2 MB/s） · 约剩 9 秒」
                val parts = buildList {
                    if (version.isNotEmpty()) add(stringResource(R.string.upgrade_installing_to, version))
                    add(detail.text)
                    if (detail.etaSecs > 0) add(stringResource(R.string.upgrade_eta, etaText(detail.etaSecs)))
                }
                parts.joinToString(" · ")
            } else if (state is DeviceUpgrade.Requesting) {
                stringResource(R.string.upgrade_requesting)
            } else if (version.isEmpty()) {
                stringResource(R.string.upgrade_badge_running)
            } else {
                stringResource(R.string.upgrade_installing, version)
            }
            StatusLine(text, c.secondaryLabel)
        }
        is DeviceUpgrade.Restarting -> StatusLine(stringResource(R.string.upgrade_restarting_detail), c.secondaryLabel)
        is DeviceUpgrade.Done -> when {
            state.alreadyLatest -> StatusLine(stringResource(R.string.upgrade_latest), c.secondaryLabel, Lucide.CircleCheck)
            state.version.isEmpty() -> StatusLine(stringResource(R.string.upgrade_done_plain), c.green, filledCheck = true)
            else -> StatusLine(stringResource(R.string.upgrade_done, state.version), c.green, filledCheck = true)
        }
        is DeviceUpgrade.Failed -> StatusLine(stringResource(R.string.upgrade_failed_reason, state.reason), c.red, Lucide.TriangleAlert)
        // 离线时按钮不可用：说明要在线
        null -> if (!device.online) StatusLine(stringResource(R.string.upgrade_need_online), c.secondaryLabel, Lucide.Power) else null
    }
}

/** 剩余时间：不到一分钟按秒，否则按分钟（向上取整）。 */
@Composable
private fun etaText(secs: Long): String {
    val (n, minutes) = RemoteUpgrade.eta(secs)
    return stringResource(if (minutes) R.string.upgrade_eta_minutes else R.string.upgrade_eta_seconds, n)
}

/** 升级的四步：下载 → 安装 → 重启 → 以新版本上线；当前那步高亮，做完的打勾。[current] 见 RemoteUpgrade.step。 */
@Composable
private fun UpgradeSteps(current: Int) {
    val c = Galaxy.colors
    val names = listOf(
        stringResource(R.string.upgrade_step_download),
        stringResource(R.string.upgrade_step_install),
        stringResource(R.string.upgrade_step_restart),
        stringResource(R.string.upgrade_step_online),
    )
    Row(Modifier.fillMaxWidth().testTag("upgrade_steps"), verticalAlignment = Alignment.CenterVertically) {
        names.forEachIndexed { i, name ->
            if (i > 0) {
                Box(
                    Modifier
                        .weight(1f)
                        .padding(horizontal = 6.dp)
                        .height(1.dp)
                        .background(if (i <= current) c.accent else c.separator),
                )
            }
            StepMark(
                when {
                    i < current -> StepState.DONE
                    i == current -> StepState.CURRENT
                    else -> StepState.PENDING
                },
            )
            Spacer(Modifier.width(4.dp))
            Text(
                name,
                style = if (i == current) Galaxy.type.caption1.copy(fontWeight = FontWeight.SemiBold) else Galaxy.type.caption1,
                color = if (i == current) c.label else c.secondaryLabel,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

private enum class StepState { DONE, CURRENT, PENDING }

/** 步骤前的小圆：做完是实心勾，当前是带圆点的圆圈，没到的是细圆圈。 */
@Composable
private fun StepMark(state: StepState) {
    val c = Galaxy.colors
    if (state == StepState.DONE) {
        CircleGlyph(Glyphs.Checkmark, c.accent, size = 14.dp, tint = c.onAccent, iconScale = 0.6f)
        return
    }
    val color = if (state == StepState.CURRENT) c.accent else c.tertiaryLabel
    Canvas(Modifier.size(14.dp)) {
        val stroke = 1.5.dp.toPx()
        drawCircle(color, radius = size.minDimension / 2 - stroke / 2, style = Stroke(stroke))
        if (state == StepState.CURRENT) drawCircle(color, radius = size.minDimension * 0.2f)
    }
}
