package cn.lemonit.galaxy.ui.settings

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.ui.components.FieldRow
import cn.lemonit.galaxy.ui.components.FormError
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.theme.Galaxy
import kotlinx.coroutines.launch

/** 修改密码（表单面板，与 iOS 端一致）：当前密码、新密码、确认，开了两步验证时再填验证码。 */
@Composable
fun ChangePasswordDialog(
    submit: suspend (String, String, String?) -> Unit,
    requireTotp: Boolean,
    onDone: () -> Unit,
    onDismiss: () -> Unit,
) {
    var old by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var new by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val ok = old.isNotEmpty() && new.length >= 8 && new == confirm && (!requireTotp || code.length == 6)
    val hint = when {
        new.isNotEmpty() && new.length < 8 -> stringResource(R.string.password_too_short)
        confirm.isNotEmpty() && confirm != new -> stringResource(R.string.password_mismatch)
        else -> null
    }
    IosSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        title = stringResource(R.string.settings_change_password),
        onConfirm = {
            busy = true
            scope.launch {
                try {
                    submit(old, new, code.takeIf { requireTotp })
                    onDone()
                    onDismiss()
                } catch (e: Exception) {
                    error = e.userMessage()
                }
                busy = false
            }
        },
        confirmEnabled = ok,
        confirmBusy = busy,
    ) {
        Column(Modifier.padding(top = 8.dp, bottom = 4.dp)) {
            GroupedSection {
                FieldRow(old, { old = it }, stringResource(R.string.cp_current), secure = true)
            }
            GroupedSection(footer = hint) {
                FieldRow(new, { new = it }, stringResource(R.string.cp_new), secure = true)
                FieldRow(confirm, { confirm = it }, stringResource(R.string.cp_confirm), secure = true)
            }
            if (requireTotp) {
                GroupedSection {
                    FieldRow(
                        code, { v -> code = v.filter(Char::isDigit).take(6) },
                        stringResource(R.string.login_totp_code),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                        textStyle = Galaxy.type.body.copy(fontFamily = FontFamily.Monospace),
                    )
                }
            }
            error?.let { FormError(it, Modifier.padding(bottom = 12.dp)) }
        }
    }
}
