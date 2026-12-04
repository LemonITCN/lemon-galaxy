package cn.lemonit.galaxy.ui.settings

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.ProgressBar
import cn.lemonit.galaxy.ui.components.formatBytes
import cn.lemonit.galaxy.ui.icons.AppMark
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.theme.Galaxy

interface UpdateActions {
    fun onDownload()
    fun onInstall()
    fun onDismiss()
}

/** 新版本提示：版本号、更新说明、下载进度、交给系统安装器。 */
@Composable
fun UpdateDialog(state: UpdateState, current: String, actions: UpdateActions) {
    val info = when (state) {
        is UpdateState.Available -> state.info
        is UpdateState.Downloading -> state.info
        is UpdateState.Downloaded -> state.info
        is UpdateState.Failed -> state.info
        else -> null
    } ?: return
    val c = Galaxy.colors
    val downloading = state is UpdateState.Downloading
    val buttons = buildList {
        // 下载中也能关掉：下载在后台继续（前台服务 + 通知栏进度）
        add(AlertAction(stringResource(if (downloading) R.string.update_background else R.string.update_later), AlertRole.Cancel, onClick = actions::onDismiss))
        when (state) {
            is UpdateState.Available -> add(AlertAction(stringResource(R.string.update_download), AlertRole.Preferred, onClick = actions::onDownload))
            is UpdateState.Downloaded -> add(AlertAction(stringResource(R.string.update_install), AlertRole.Preferred, onClick = actions::onInstall))
            is UpdateState.Failed -> add(AlertAction(stringResource(R.string.retry), AlertRole.Preferred, onClick = actions::onDownload))
            else -> Unit
        }
    }
    IosAlert(
        onDismissRequest = actions::onDismiss,
        dismissOnOutside = !downloading,
        title = stringResource(R.string.update_title),
        message = stringResource(R.string.update_versions, current, info.version) + " · " + formatBytes(info.size.toLong()),
        icon = { Image(AppMark, null, Modifier.size(48.dp)) },
        actions = buttons,
    ) {
        Text(stringResource(R.string.update_notes), style = Galaxy.type.footnoteEmphasized, color = c.secondaryLabel)
        Spacer(Modifier.height(6.dp))
        Column(
            Modifier
                .fillMaxWidth()
                .heightIn(max = 200.dp)
                .background(c.tertiaryFill, RoundedCornerShape(16.dp))
                .verticalScroll(rememberScrollState())
                .padding(14.dp),
        ) {
            Text(
                info.notes.ifBlank { stringResource(R.string.update_no_notes) },
                style = Galaxy.type.subheadline,
                color = if (info.notes.isBlank()) c.secondaryLabel else c.label,
            )
        }
        Spacer(Modifier.height(12.dp))
        when (state) {
            is UpdateState.Downloading -> {
                ProgressBar(if (state.total <= 0) null else (state.done.toFloat() / state.total).coerceIn(0f, 1f))
                Spacer(Modifier.height(6.dp))
                Text(
                    stringResource(R.string.update_downloading, formatBytes(state.done), formatBytes(state.total)),
                    style = Galaxy.type.footnote,
                    color = c.secondaryLabel,
                )
                Spacer(Modifier.height(4.dp))
                Text(stringResource(R.string.update_background_note), style = Galaxy.type.footnote, color = c.secondaryLabel)
            }
            is UpdateState.Downloaded -> StatusLine(true, c.green, stringResource(R.string.update_downloaded))
            is UpdateState.Failed -> StatusLine(false, c.red, state.message)
            else -> Text(stringResource(R.string.update_verified), style = Galaxy.type.footnote, color = c.secondaryLabel)
        }
    }
}

@Composable
private fun StatusLine(ok: Boolean, color: Color, text: String) {
    Row(verticalAlignment = Alignment.Top) {
        CircleGlyph(if (ok) Glyphs.Checkmark else Glyphs.Exclamation, color, size = 18.dp)
        Spacer(Modifier.width(8.dp))
        Text(text, style = Galaxy.type.footnote, color = color)
    }
}

/** 系统不允许本应用安装应用时：引导去设置里打开「安装未知应用」。 */
@Composable
fun UnknownSourcesDialog(onOpenSettings: () -> Unit, onDismiss: () -> Unit) {
    IosAlert(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.update_unknown_title),
        message = stringResource(R.string.update_unknown_body),
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(stringResource(R.string.update_unknown_settings), AlertRole.Preferred) {
                onDismiss()
                onOpenSettings()
            },
        ),
    )
}
