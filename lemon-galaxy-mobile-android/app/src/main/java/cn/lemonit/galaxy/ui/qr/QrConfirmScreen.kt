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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.rounded.AdminPanelSettings
import androidx.compose.material.icons.rounded.ErrorOutline
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import cn.lemonit.galaxy.app.QrConfirmState
import cn.lemonit.galaxy.app.QrProblem
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.QrScanInfo
import cn.lemonit.galaxy.core.bridge.UserInfo
import cn.lemonit.galaxy.ui.components.ComputerIcon
import cn.lemonit.galaxy.ui.components.GalaxyTopBar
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
    Scaffold(topBar = { GalaxyTopBar(stringResource(R.string.qr_confirm_title), onBack = onCancel) }) { pad ->
        Box(Modifier.padding(pad).fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            when (state) {
                QrConfirmState.Idle -> Unit
                QrConfirmState.Checking -> Column(
                    Modifier.fillMaxSize(),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    CircularProgressIndicator()
                    Spacer(Modifier.height(16.dp))
                    Text(stringResource(R.string.qr_checking), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
                (if (pinned) Modifier.weight(1f).verticalScroll(rememberScrollState()) else Modifier).fillMaxWidth().padding(horizontal = 20.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                RequestDetails(info, account, platform, kindLabel)
            }
            Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 16.dp)) {
                Button(onClick = onApprove, enabled = !approving, modifier = Modifier.fillMaxWidth().height(50.dp).testTag("qr_approve")) {
                    if (approving) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp, color = LocalContentColor.current)
                    } else {
                        Text(stringResource(R.string.qr_approve), fontSize = 16.sp)
                    }
                }
                Spacer(Modifier.height(8.dp))
                OutlinedButton(onClick = onCancel, enabled = !approving, modifier = Modifier.fillMaxWidth().height(50.dp)) {
                    Text(stringResource(R.string.cancel), fontSize = 16.sp)
                }
            }
        }
    }
}

@Composable
private fun RequestDetails(info: QrScanInfo, account: UserInfo?, platform: Platform?, kindLabel: String?) {
    Spacer(Modifier.height(28.dp))
    Box(
        Modifier.size(84.dp).clip(RoundedCornerShape(22.dp)).background(MaterialTheme.colorScheme.primaryContainer),
        contentAlignment = Alignment.Center,
    ) {
        Icon(deviceIcon(info), null, Modifier.size(42.dp), tint = MaterialTheme.colorScheme.onPrimaryContainer)
    }
    Spacer(Modifier.height(16.dp))
    Text(
        info.deviceName,
        style = MaterialTheme.typography.headlineSmall,
        fontWeight = FontWeight.SemiBold,
        textAlign = TextAlign.Center,
        maxLines = 2,
        overflow = TextOverflow.Ellipsis,
    )
    Spacer(Modifier.height(4.dp))
    Text(
        listOfNotNull(kindLabel, platformName(platform, info.platform).takeIf { it.isNotBlank() }).joinToString(" · "),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
    Spacer(Modifier.height(24.dp))
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(MaterialTheme.colorScheme.surfaceContainerLow)
            .border(1.dp, MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f), RoundedCornerShape(16.dp)),
    ) {
        val rows = buildList {
            add(Triple(stringResource(R.string.qr_field_system), info.osVersion, false))
            add(Triple(stringResource(R.string.qr_field_app_version), info.appVersion, true))
            add(Triple(stringResource(R.string.qr_field_ip), info.ip, true))
            if (account != null) add(Triple(stringResource(R.string.qr_field_account), accountText(account), false))
        }.filter { it.second.isNotBlank() }
        rows.forEachIndexed { i, (label, value, mono) ->
            if (i > 0) HorizontalDivider(Modifier.padding(start = 16.dp), color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            DetailRow(label, value, mono)
        }
    }
    Spacer(Modifier.height(16.dp))
    Notice(info.grantsControl)
    Spacer(Modifier.height(16.dp))
}

@Composable
private fun accountText(u: UserInfo): String =
    if (u.displayName.isBlank() || u.displayName == u.username) u.username else stringResource(R.string.qr_account_format, u.displayName, u.username)

@Composable
private fun DetailRow(label: String, value: String, mono: Boolean) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 13.dp), verticalAlignment = Alignment.Top) {
        Text(label, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Spacer(Modifier.width(16.dp))
        Text(
            value,
            style = MaterialTheme.typography.bodyMedium,
            fontFamily = if (mono) FontFamily.Monospace else null,
            textAlign = TextAlign.End,
            modifier = Modifier.weight(1f),
        )
    }
}

/** 确认后会发生什么：能远程控制时用醒目的颜色。 */
@Composable
private fun Notice(grantsControl: Boolean) {
    val color = if (grantsControl) Galaxy.colors.warning else MaterialTheme.colorScheme.onSurfaceVariant
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(if (grantsControl) Galaxy.colors.warning.copy(alpha = 0.12f) else MaterialTheme.colorScheme.surfaceContainer)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(if (grantsControl) Icons.Rounded.AdminPanelSettings else Icons.Outlined.Info, null, Modifier.size(20.dp), tint = color)
        Spacer(Modifier.width(10.dp))
        Text(
            stringResource(if (grantsControl) R.string.qr_grants_control else R.string.qr_grants_login),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
        )
    }
}

@Composable
private fun Failed(message: String, onRescan: () -> Unit, onBack: () -> Unit) {
    Column(Modifier.widthIn(max = 520.dp).fillMaxSize()) {
        Column(
            Modifier.weight(1f).fillMaxWidth().padding(horizontal = 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Rounded.ErrorOutline, null, Modifier.size(48.dp), tint = MaterialTheme.colorScheme.error)
            Spacer(Modifier.height(16.dp))
            Text(stringResource(R.string.qr_failed_title), style = MaterialTheme.typography.titleMedium)
            if (message.isNotBlank()) {
                Spacer(Modifier.height(8.dp))
                Text(message, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        }
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 8.dp, bottom = 16.dp)) {
            Button(onClick = onRescan, modifier = Modifier.fillMaxWidth().height(50.dp)) { Text(stringResource(R.string.qr_rescan), fontSize = 16.sp) }
            Spacer(Modifier.height(8.dp))
            TextButton(onClick = onBack, modifier = Modifier.fillMaxWidth().height(50.dp)) { Text(stringResource(R.string.back), fontSize = 16.sp) }
        }
    }
}
