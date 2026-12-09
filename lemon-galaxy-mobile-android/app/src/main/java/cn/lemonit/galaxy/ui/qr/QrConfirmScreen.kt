package cn.lemonit.galaxy.ui.qr

import android.content.res.Resources
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.app.QrConfirmState
import cn.lemonit.galaxy.app.QrProblem
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.QrScanInfo
import cn.lemonit.galaxy.core.bridge.UserInfo
import cn.lemonit.galaxy.ui.components.ComputerIcon
import cn.lemonit.galaxy.ui.components.deviceKindIcon
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 内核给的平台字符串（windows / macos / linux / android / ios / harmonyos）。 */
internal fun qrPlatform(s: String): Platform? = when (s.lowercase()) {
    "windows" -> Platform.WINDOWS
    "macos" -> Platform.MACOS
    "linux" -> Platform.LINUX
    "android" -> Platform.ANDROID
    "ios" -> Platform.IOS
    "harmonyos" -> Platform.HARMONYOS
    else -> null
}

internal fun qrKind(s: String): DeviceKind? = when (s.lowercase()) {
    "control" -> DeviceKind.CONTROL
    "worker" -> DeviceKind.WORKER
    "mobile" -> DeviceKind.MOBILE
    else -> null
}

private fun platformName(p: Platform?, raw: String): String = when (p) {
    Platform.WINDOWS -> "Windows"
    Platform.MACOS -> "macOS"
    Platform.LINUX -> "Linux"
    Platform.ANDROID -> "Android"
    Platform.IOS -> "iOS"
    Platform.HARMONYOS -> "HarmonyOS"
    null -> raw
}

private fun deviceIcon(info: QrScanInfo): ImageVector {
    val platform = qrPlatform(info.platform)
    val kind = qrKind(info.deviceKind)
    return when {
        kind == DeviceKind.MOBILE && platform == Platform.ANDROID -> deviceKindIcon(DeviceKind.WORKER, Platform.ANDROID)
        kind == DeviceKind.MOBILE -> deviceKindIcon(DeviceKind.MOBILE, platform ?: Platform.IOS)
        platform != null -> deviceKindIcon(kind ?: DeviceKind.WORKER, platform)
        else -> ComputerIcon
    }
}

/** 出错原因 → 文字。[res] 用界面的（跟随应用内语言）。 */
fun qrProblemText(res: Resources, p: QrProblem): String = when (p) {
    QrProblem.NotLoginCode -> res.getString(R.string.qr_scan_not_ours)
    QrProblem.Expired -> res.getString(R.string.qr_expired)
    is QrProblem.OtherServer -> res.getString(R.string.qr_other_server, p.qrServer, p.myServer)
    is QrProblem.Other -> p.message
}

@Composable
fun qrProblemText(p: QrProblem): String {
    LocalConfiguration.current
    return qrProblemText(LocalContext.current.resources, p)
}

/**
 * 扫码登录确认页：是哪台设备要登录（设备、系统与版本、应用版本、对方 IP、当前账号），「确认登录」「取消」。
 * 查询中显示进度；出错时显示原因与「重新扫码」。
 */
@Composable
fun QrConfirmScreen(
    state: QrConfirmState,
    account: UserInfo?,
    onApprove: () -> Unit,
    onCancel: () -> Unit,
    onRescan: () -> Unit,
) {
    val c = Galaxy.colors
    InlinePage(stringResource(R.string.qr_confirm_title), onBack = onCancel) { pad ->
        Box(Modifier.padding(top = pad.calculateTopPadding()).fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            when (state) {
                QrConfirmState.Idle -> Unit
                QrConfirmState.Checking -> Column(
                    Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    ActivityIndicator(size = 28.dp)
                    Spacer(Modifier.height(16.dp))
                    Text(stringResource(R.string.qr_checking), style = Galaxy.type.subheadline, color = c.secondaryLabel)
                }
                is QrConfirmState.Ready -> Request(state.info, account, approving = false, onApprove, onCancel)
                is QrConfirmState.Approving -> Request(state.info, account, approving = true, onApprove, onCancel)
                is QrConfirmState.Failed -> Failed(qrProblemText(state.problem), onRescan, onCancel)
            }
        }
    }
}

@Composable
private fun Request(info: QrScanInfo, account: UserInfo?, approving: Boolean, onApprove: () -> Unit, onCancel: () -> Unit) {
    val platform = qrPlatform(info.platform)
    val kindLabel = when (qrKind(info.deviceKind)) {
        DeviceKind.CONTROL -> stringResource(R.string.qr_kind_control)
        DeviceKind.WORKER -> stringResource(R.string.qr_kind_worker)
        DeviceKind.MOBILE -> stringResource(R.string.qr_kind_mobile)
        null -> null
    }
    // 矮屏（手机横放）按钮跟在内容后面一起滚动，保证先看到设备信息与说明；其余情况按钮固定在底部
    BoxWithConstraints(Modifier.widthIn(max = 520.dp).fillMaxSize()) {
        val pinned = maxHeight >= 560.dp
        Column(Modifier.fillMaxSize().then(if (pinned) Modifier else Modifier.verticalScroll(rememberScrollState()))) {
            Column(
                (if (pinned) Modifier.weight(1f).verticalScroll(rememberScrollState()) else Modifier).fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                RequestDetails(info, account, platform, kindLabel)
            }
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 16.dp)) {
                IosButton(
                    stringResource(R.string.qr_approve), onApprove,
                    loading = approving,
                    modifier = Modifier.testTag("qr_approve"),
                )
                Spacer(Modifier.height(10.dp))
                IosButton(stringResource(R.string.cancel), onCancel, enabled = !approving, style = ButtonStyle.Neutral)
            }
        }
    }
}

@Composable
private fun RequestDetails(info: QrScanInfo, account: UserInfo?, platform: Platform?, kindLabel: String?) {
    val c = Galaxy.colors
    Spacer(Modifier.height(20.dp))
    Box(
        Modifier.size(88.dp).clip(RoundedCornerShape(24.dp)).background(c.accent.copy(alpha = if (c.isDark) 0.22f else 0.13f)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(deviceIcon(info), null, Modifier.size(46.dp), tint = c.accent)
    }
    Spacer(Modifier.height(16.dp))
    Text(
        info.deviceName,
        style = Galaxy.type.title2,
        color = c.label,
        textAlign = TextAlign.Center,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier.padding(horizontal = 20.dp),
    )
    Spacer(Modifier.height(4.dp))
    Text(
        listOfNotNull(kindLabel, platformName(platform, info.platform).takeIf { it.isNotBlank() }).joinToString(" · "),
        style = Galaxy.type.subheadline,
        color = c.secondaryLabel,
    )
    Spacer(Modifier.height(24.dp))
    val rows = buildList {
        add(Triple(stringResource(R.string.qr_field_system), info.osVersion, false))
        add(Triple(stringResource(R.string.qr_field_app_version), info.appVersion, true))
        add(Triple(stringResource(R.string.qr_field_ip), info.ip, true))
        if (account != null) add(Triple(stringResource(R.string.qr_field_account), accountText(account), false))
    }.filter { it.second.isNotBlank() }
    GroupedSection {
        rows.forEach { (label, value, mono) -> DetailRow(label, value, mono) }
    }
    Notice(info.grantsControl)
    Spacer(Modifier.height(16.dp))
}

@Composable
private fun accountText(u: UserInfo): String =
    if (u.displayName.isBlank() || u.displayName == u.username) u.username else stringResource(R.string.qr_account_format, u.displayName, u.username)

@Composable
private fun DetailRow(label: String, value: String, mono: Boolean) {
    val c = Galaxy.colors
    Row(Modifier.separatorInset(PageMargin).fillMaxWidth().padding(horizontal = PageMargin, vertical = 13.dp), verticalAlignment = Alignment.Top) {
        Text(label, style = Galaxy.type.body, color = c.label)
        Spacer(Modifier.width(16.dp))
        Text(
            value,
            style = Galaxy.type.body,
            color = c.secondaryLabel,
            fontFamily = if (mono) FontFamily.Monospace else null,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
    }
}

/** 确认后会发生什么：能远程控制时用醒目的颜色。 */
@Composable
private fun Notice(grantsControl: Boolean) {
    val c = Galaxy.colors
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = PageMargin)
            .clip(RoundedCornerShape(20.dp))
            .background(if (grantsControl) c.orange.copy(alpha = if (c.isDark) 0.2f else 0.12f) else c.cell)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(if (grantsControl) Lucide.ShieldUser else Lucide.Info, null, Modifier.size(20.dp), tint = if (grantsControl) c.orange else c.secondaryLabel)
        Spacer(Modifier.width(10.dp))
        Text(
            stringResource(if (grantsControl) R.string.qr_grants_control else R.string.qr_grants_login),
            style = Galaxy.type.subheadline,
            color = c.label,
            modifier = Modifier.weight(1f),
        )
        Spacer(Modifier.width(8.dp))
        InfoButton(stringResource(R.string.qr_confirm_info))
    }
}

@Composable
private fun Failed(message: String, onRescan: () -> Unit, onBack: () -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.widthIn(max = 520.dp).fillMaxSize()) {
        Column(
            Modifier.weight(1f).fillMaxWidth().padding(horizontal = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            CircleGlyph(Glyphs.Exclamation, c.red, size = 56.dp, iconScale = 0.5f)
            Spacer(Modifier.height(18.dp))
            Text(stringResource(R.string.qr_failed_title), style = Galaxy.type.title3, color = c.label)
            if (message.isNotBlank()) {
                Spacer(Modifier.height(8.dp))
                Text(message, style = Galaxy.type.subheadline, color = c.secondaryLabel, textAlign = TextAlign.Center)
            }
        }
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 16.dp)) {
            IosButton(stringResource(R.string.qr_rescan), onRescan)
            Spacer(Modifier.height(10.dp))
            IosButton(stringResource(R.string.back), onBack, style = ButtonStyle.Plain)
        }
    }
}
