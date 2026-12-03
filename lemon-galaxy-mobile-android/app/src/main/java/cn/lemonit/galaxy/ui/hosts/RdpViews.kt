package cn.lemonit.galaxy.ui.hosts

import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.IosAlert

/** 没有能打开 rdp:// 的应用：提示从 Play 商店安装 Windows App。 */
@Composable
fun RdpMissingClientDialog(onInstall: () -> Unit, onDismiss: () -> Unit) {
    IosAlert(
        onDismissRequest = onDismiss,
        title = stringResource(R.string.rdp_noclient_title),
        message = stringResource(R.string.rdp_noclient_body),
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onDismiss),
            AlertAction(stringResource(R.string.rdp_noclient_store), AlertRole.Preferred) {
                onDismiss()
                onInstall()
            },
        ),
    )
}
