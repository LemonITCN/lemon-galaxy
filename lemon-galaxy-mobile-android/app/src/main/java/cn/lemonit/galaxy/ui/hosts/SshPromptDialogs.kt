package cn.lemonit.galaxy.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.FieldRow
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/**
 * SSH 连接时内核要的输入：密码、私钥口令、键盘交互问题（半屏面板，与 iOS 端一致）。
 * 左上取消、右上确认，键盘上的「完成」也能提交；打开即弹键盘。[echo] 为 false 时遮挡输入。
 * [key] 每个新问题不同，输入框随之清空。
 */
@Composable
fun SecretAskDialog(key: Long, title: String?, prompt: String, echo: Boolean, onSubmit: (String) -> Unit, onCancel: () -> Unit) {
    var value by remember(key) { mutableStateOf("") }
    val focus = remember(key) { FocusRequester() }
    IosSheet(
        onDismissRequest = onCancel,
        title = stringResource(R.string.secret_prompt_title),
        onConfirm = { onSubmit(value) },
    ) {
        Column(Modifier.padding(top = 8.dp, bottom = 4.dp)) {
            GroupedSection(header = title?.takeIf { it.isNotBlank() }) {
                Text(
                    prompt.trim(),
                    style = Galaxy.type.callout,
                    color = Galaxy.colors.label,
                    modifier = Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 12.dp),
                )
                FieldRow(
                    value, { value = it },
                    stringResource(if (echo) R.string.secret_answer else R.string.secret_password_hint),
                    secure = !echo,
                    keyboardOptions = KeyboardOptions(keyboardType = if (echo) KeyboardType.Ascii else KeyboardType.Password, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { onSubmit(value) }),
                    fieldModifier = Modifier.focusRequester(focus),
                )
            }
            InfoRow(stringResource(R.string.ssh_secret_info))
        }
    }
    LaunchedEffect(key) { runCatching { focus.requestFocus() } }
}

/**
 * 主机密钥确认（半屏面板，与 iOS 端一致）：主机、密钥类型、SHA256 指纹（可选中复制），说明在 i 里。
 * 首次连接是普通确认；[changed] 为 true（与加密库记录不一致）时醒目警告，信任降为红色的次要按钮，
 * 左上关闭、下拉或返回键都按不信任处理。
 */
@Composable
fun HostKeyDialog(
    host: String,
    port: Int,
    keyType: String,
    fingerprint: String,
    changed: Boolean,
    onTrust: () -> Unit,
    onReject: () -> Unit,
) {
    val c = Galaxy.colors
    val address = if (port == 22) host else "$host:$port"
    IosSheet(
        onDismissRequest = onReject,
        title = stringResource(if (changed) R.string.host_key_changed_title else R.string.host_key_new_title),
    ) {
        Column(Modifier.padding(top = 8.dp, bottom = 8.dp)) {
            if (changed) {
                Row(Modifier.padding(horizontal = PageMargin + 4.dp).padding(bottom = 12.dp), verticalAlignment = Alignment.Top) {
                    Icon(Lucide.TriangleAlert, null, tint = c.red, modifier = Modifier.size(18.dp).padding(top = 1.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(stringResource(R.string.host_key_changed_message, address), style = Galaxy.type.callout, color = c.red)
                }
            }
            val shape = RoundedCornerShape(16.dp)
            Column(
                Modifier
                    .padding(horizontal = PageMargin)
                    .fillMaxWidth()
                    .background(c.cell, shape)
                    .then(if (changed) Modifier.border(1.dp, c.red.copy(alpha = 0.6f), shape) else Modifier)
                    .padding(14.dp),
            ) {
                FieldLine(stringResource(R.string.host_key_host), address)
                Spacer(Modifier.height(10.dp))
                FieldLine(stringResource(R.string.host_key_type), keyType)
                Spacer(Modifier.height(10.dp))
                FieldLine(stringResource(R.string.host_key_fingerprint), fingerprint.removePrefix("SHA256:"))
            }
            InfoRow(if (changed) stringResource(R.string.host_key_changed_hint) else stringResource(R.string.host_key_new_message, address))
            Column(Modifier.padding(horizontal = PageMargin), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (changed) {
                    // 密钥变了：默认动作是不信任（主按钮是取消），信任降为红色的次要按钮
                    IosButton(stringResource(R.string.cancel), onReject, Modifier.heightIn(min = 50.dp), style = ButtonStyle.Filled)
                    IosButton(stringResource(R.string.host_key_trust_anyway), onTrust, Modifier.heightIn(min = 50.dp), style = ButtonStyle.DestructiveGray)
                } else {
                    IosButton(stringResource(R.string.host_key_trust), onTrust, Modifier.heightIn(min = 50.dp), style = ButtonStyle.Filled)
                }
            }
        }
    }
}

/** 分组下方靠右的说明 i。 */
@Composable
private fun InfoRow(text: String) {
    Row(Modifier.fillMaxWidth().padding(end = PageMargin + 4.dp, top = 2.dp, bottom = 10.dp), horizontalArrangement = Arrangement.End) {
        InfoButton(text, size = 15.dp)
    }
}

@Composable
private fun FieldLine(label: String, value: String) {
    Column {
        Text(label, style = Galaxy.type.caption1, color = Galaxy.colors.secondaryLabel)
        SelectionContainer {
            Text(value, style = Galaxy.type.subheadline, fontFamily = FontFamily.Monospace, color = Galaxy.colors.label)
        }
    }
}
