package cn.lemonit.galaxy.ui.hosts

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.core.bridge.RdpTarget
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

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

/**
 * 经设备转发的 RDP：本机端口已经开好，先弹这个面板（与 iOS 端一致）：本机地址、用户名，
 * 打开 Windows App 或停止转发。
 */
@Composable
fun RdpLaunchSheet(target: RdpTarget, onOpen: () -> Unit, onStop: () -> Unit, onDismiss: () -> Unit) {
    val c = Galaxy.colors
    IosSheet(onDismissRequest = onDismiss, title = target.label) {
        Column(Modifier.padding(top = 6.dp, bottom = 8.dp)) {
            GroupedSection {
                ListRow(
                    stringResource(R.string.rdp_local_address),
                    trailing = {
                        SelectionContainer {
                            Text("127.0.0.1:${target.port}", style = Galaxy.type.body.copy(fontFamily = FontFamily.Monospace), color = c.secondaryLabel)
                        }
                    },
                )
                if (target.username.isNotEmpty()) {
                    ListRow(
                        stringResource(R.string.field_username),
                        value = (target.domain?.takeIf { it.isNotEmpty() }?.let { "$it\\" } ?: "") + target.username,
                    )
                }
            }
            Row(Modifier.fillMaxWidth().padding(end = PageMargin + 8.dp).padding(top = 0.dp, bottom = 8.dp), horizontalArrangement = Arrangement.End) {
                InfoButton(stringResource(R.string.rdp_forward_info), size = 15.dp)
            }
            GroupedSection {
                ListRow(stringResource(R.string.rdp_open_windows_app), icon = Lucide.ExternalLink, titleColor = c.accent, onClick = onOpen)
                ListRow(stringResource(R.string.rdp_stop_forward), icon = Lucide.CircleStop, iconTint = c.red, titleColor = c.red, onClick = onStop)
            }
        }
    }
}
