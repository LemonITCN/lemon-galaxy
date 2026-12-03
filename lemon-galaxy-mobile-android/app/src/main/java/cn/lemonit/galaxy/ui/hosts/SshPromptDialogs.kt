package cn.lemonit.galaxy.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.IconTile
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

/**
 * SSH 连接时内核要的输入：密码、私钥口令、键盘交互问题。[echo] 为 false 时遮挡输入。
 * [key] 每个新问题不同，输入框随之清空。
 */
@Composable
fun SecretAskDialog(key: Long, title: String?, prompt: String, echo: Boolean, onSubmit: (String) -> Unit, onCancel: () -> Unit) {
    var value by remember(key) { mutableStateOf("") }
    IosAlert(
        onDismissRequest = onCancel,
        title = title ?: stringResource(R.string.secret_prompt_title),
        message = prompt.trim(),
        icon = { IconTile(Lucide.KeyRound, Galaxy.colors.accent, size = 40.dp) },
        actions = listOf(
            AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onCancel),
            AlertAction(stringResource(R.string.ok), AlertRole.Preferred) { onSubmit(value) },
        ),
    ) {
        IosTextField(
            value, { value = it },
            secure = !echo,
            keyboardOptions = KeyboardOptions(keyboardType = if (echo) KeyboardType.Ascii else KeyboardType.Password),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

/**
 * 主机密钥确认：显示密钥类型与 SHA256 指纹。
 * 首次连接是普通确认；[changed] 为 true（与加密库记录不一致）时用警告样式，默认动作是不信任，
 * 点空白处或返回键也按不信任处理。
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
    IosAlert(
        onDismissRequest = onReject,
        dismissOnOutside = !changed,
        title = stringResource(if (changed) R.string.host_key_changed_title else R.string.host_key_new_title),
        message = stringResource(if (changed) R.string.host_key_changed_message else R.string.host_key_new_message, address),
        icon = { IconTile(if (changed) Lucide.TriangleAlert else Lucide.KeyRound, if (changed) c.red else c.accent, size = 40.dp) },
        // 变化时「取消」是主按钮，信任降为红字的次要按钮
        actions = if (changed) {
            listOf(
                AlertAction(stringResource(R.string.host_key_trust_anyway), AlertRole.Destructive, onClick = onTrust),
                AlertAction(stringResource(R.string.cancel), AlertRole.Preferred, onClick = onReject),
            )
        } else {
            listOf(
                AlertAction(stringResource(R.string.cancel), AlertRole.Cancel, onClick = onReject),
                AlertAction(stringResource(R.string.host_key_trust), AlertRole.Preferred, onClick = onTrust),
            )
        },
    ) {
        val shape = RoundedCornerShape(16.dp)
        Column(
            Modifier
                .fillMaxWidth()
                .background(c.tertiaryFill, shape)
                .then(if (changed) Modifier.border(1.dp, c.red.copy(alpha = 0.6f), shape) else Modifier)
                .padding(14.dp),
        ) {
            FieldLine(stringResource(R.string.host_key_host), address)
            Spacer(Modifier.height(10.dp))
            FieldLine(stringResource(R.string.host_key_type), keyType)
            Spacer(Modifier.height(10.dp))
            FieldLine(stringResource(R.string.host_key_fingerprint), fingerprint.removePrefix("SHA256:"))
        }
        if (changed) {
            Spacer(Modifier.height(12.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(Lucide.TriangleAlert, null, tint = c.red, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(6.dp))
                Text(stringResource(R.string.host_key_changed_hint), style = Galaxy.type.footnote, color = c.red)
            }
        }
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
