package cn.lemonit.galaxy.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.bridge.TotpSetup
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.FieldRow
import cn.lemonit.galaxy.ui.components.FormError
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.icons.Lucide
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

/** 两步验证（表单面板）：未开启时显示密钥（复制、在验证器中打开）并填验证码；已开启时输入验证码关闭。 */
@Composable
fun TwoFactorDialog(
    enabled: Boolean,
    setup: suspend () -> TotpSetup,
    verify: suspend (String) -> Unit,
    disable: suspend (String) -> Unit,
    onDone: (Boolean) -> Unit,
    onDismiss: () -> Unit,
) {
    var info by remember { mutableStateOf<TotpSetup?>(null) }
    var code by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val c = Galaxy.colors
    val copied = stringResource(R.string.copied)
    LaunchedEffect(enabled) {
        if (!enabled) {
            try {
                info = setup()
            } catch (e: Exception) {
                error = e.userMessage()
            }
        }
    }
    IosSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        title = stringResource(if (enabled) R.string.totp_disable_title else R.string.totp_setup_title),
        onConfirm = {
            busy = true
            scope.launch {
                try {
                    if (enabled) disable(code) else verify(code)
                    onDone(!enabled)
                    onDismiss()
                } catch (e: Exception) {
                    error = e.userMessage()
                }
                busy = false
            }
        },
        confirmEnabled = code.length == 6 && (enabled || info != null),
        confirmBusy = busy,
    ) {
        Column(Modifier.padding(top = 8.dp, bottom = 4.dp)) {
            if (!enabled) {
                val i = info
                if (i == null) {
                    if (error == null) {
                        Row(Modifier.fillMaxWidth().padding(24.dp), horizontalArrangement = androidx.compose.foundation.layout.Arrangement.Center) { ActivityIndicator() }
                    }
                } else {
                    GroupedSection(
                        header = stringResource(R.string.totp_secret),
                        headerTrailing = { InfoButton(stringResource(R.string.totp_setup_info), size = 15.dp) },
                    ) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            SelectionContainer(Modifier.weight(1f)) {
                                Text(i.secret.chunked(4).joinToString(" "), style = Galaxy.type.headline.copy(fontFamily = FontFamily.Monospace), color = c.label)
                            }
                        }
                        // 复制的是密钥本身（与界面上显示的一致）
                        ListRow(stringResource(R.string.copy), icon = Lucide.Copy, iconTint = c.accent, titleColor = c.accent, onClick = {
                            (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("totp", i.secret))
                            android.widget.Toast.makeText(context, copied, android.widget.Toast.LENGTH_SHORT).show()
                        })
                        ListRow(stringResource(R.string.totp_open_authenticator), icon = Lucide.ExternalLink, iconTint = c.accent, titleColor = c.accent, onClick = {
                            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(i.otpauthUri))) }
                        })
                    }
                }
            }
            GroupedSection(footer = if (enabled) stringResource(R.string.totp_disable_prompt) else null) {
                FieldRow(
                    code, { v -> code = v.filter(Char::isDigit).take(6) },
                    stringResource(R.string.login_totp_code),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
                    textStyle = Galaxy.type.title3.copy(fontFamily = FontFamily.Monospace),
                )
            }
            error?.let { FormError(it, Modifier.padding(bottom = 12.dp)) }
        }
    }
}

