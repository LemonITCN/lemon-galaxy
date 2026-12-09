package cn.lemonit.galaxy.ui.settings

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.TotpListState
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.bridge.GalaxyException
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.core.bridge.TotpSetup
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.AlertAction
import cn.lemonit.galaxy.ui.components.AlertRole
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.FieldRow
import cn.lemonit.galaxy.ui.components.FormError
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosAlert
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSheet
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.IconTileSize
import cn.lemonit.galaxy.ui.components.SwipeAction
import cn.lemonit.galaxy.ui.components.SwipeActionsRow
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date

/*
 * 设置页「两步验证」一节：一个账号可以有多个验证器（每台手机上的验证器 App 各扫一个二维码，登录时任一个的验证码都认）。
 * 与 iOS 端 TwoFactorSection / TotpAddSheet 一致。
 */

/** 设置页「两步验证」一节。[enabled] 是账号上的开关状态，列表读到后以列表为准。 */
@Composable
fun TwoFactorSection(enabled: Boolean, list: TotpListState, actions: SettingsActions) {
    val c = Galaxy.colors
    val auths = (list as? TotpListState.Loaded)?.authenticators
    val on = auths?.isNotEmpty() ?: enabled
    GroupedSection(
        header = stringResource(R.string.settings_two_factor),
        headerTrailing = { InfoButton(stringResource(R.string.totp_section_info), size = 15.dp) },
    ) {
        ListRow(
            stringResource(R.string.totp_status),
            icon = Lucide.ShieldCheck, iconBackground = if (on) c.green else c.gray,
            value = when {
                !on -> stringResource(R.string.tf_off)
                auths != null -> pluralStringResource(R.plurals.totp_status_on, auths.size, auths.size)
                else -> stringResource(R.string.tf_on)
            },
        )
        when (list) {
            is TotpListState.Loading -> if (on) {
                Row(Modifier.fillMaxWidth().padding(vertical = 14.dp), horizontalArrangement = Arrangement.Center) { ActivityIndicator() }
            }
            is TotpListState.Failed -> ListRow(
                list.message,
                icon = Lucide.TriangleAlert, iconTint = c.orange,
                titleColor = c.secondaryLabel, titleStyle = Galaxy.type.subheadline, titleMaxLines = 3,
                trailing = { IosButton(stringResource(R.string.retry), actions::onTotpRetry, style = ButtonStyle.Tinted, size = ButtonSize.Small) },
            )
            is TotpListState.Loaded -> list.authenticators.forEach { a ->
                AuthenticatorRow(a, onRemove = { actions.onTotpRemove(a) })
            }
        }
        if (on) {
            ListRow(stringResource(R.string.totp_add), icon = Lucide.Plus, iconTint = c.accent, titleColor = c.accent, onClick = actions::onTotpAdd)
            ListRow(stringResource(R.string.totp_disable_title), titleColor = c.red, onClick = actions::onTotpDisable)
        } else {
            ListRow(stringResource(R.string.totp_setup_title), icon = Lucide.Plus, iconTint = c.accent, titleColor = c.accent, onClick = actions::onTotpAdd)
        }
    }
}

@Composable
private fun AuthenticatorRow(a: TotpAuthenticator, onRemove: () -> Unit) {
    val c = Galaxy.colors
    // 左滑也能删除（与 iOS 端一致）
    SwipeActionsRow(
        modifier = Modifier.separatorInset(PageMargin + IconTileSize + 14.dp),
        trailing = listOf(SwipeAction(stringResource(R.string.delete), Lucide.Trash2, c.red, onRemove)),
    ) {
    ListRow(
        title = authName(a),
        subtitle = authDetail(a),
        subtitleStyle = Galaxy.type.footnote,
        subtitleMaxLines = 2,
        icon = Lucide.Smartphone, iconBackground = c.blue,
        minHeight = 58.dp,
        trailing = {
            CircleIconButton(Lucide.Trash2, stringResource(R.string.delete), onRemove, size = 32.dp, iconSize = 16.dp, tint = c.red, background = c.red.copy(alpha = 0.12f))
        },
    )
    }
}

@Composable
private fun authName(a: TotpAuthenticator): String = a.name.ifBlank { stringResource(R.string.totp_auth_default_name) }

/** 「添加于 日期 · 最近使用 相对时间」或「… · 还没用来登录过」；旧版服务器（id 0）没有添加时间，只显示后半句。 */
@Composable
private fun authDetail(a: TotpAuthenticator): String {
    val locale = LocalConfiguration.current.locales[0]
    val used = if (a.lastUsedAtMs > 0) stringResource(R.string.totp_auth_last_used, relativeTime(a.lastUsedAtMs)) else stringResource(R.string.totp_auth_never_used)
    if (a.createdAtMs <= 0) return used
    val date = DateFormat.getDateInstance(DateFormat.MEDIUM, locale).format(Date(a.createdAtMs))
    return stringResource(R.string.totp_auth_added, date) + " · " + used
}

/** 两步验证的错误：内核给的文字是中文，按 code 换成当前语言；其余（如太频繁）直接显示内核的文字。 */
fun Throwable.totpMessage(context: Context): String = when ((this as? GalaxyException.Auth)?.code) {
    "totp_invalid" -> context.getString(R.string.totp_err_invalid)
    "totp_current_invalid" -> context.getString(R.string.totp_err_current_invalid)
    "totp_last" -> context.getString(R.string.totp_err_last)
    else -> userMessage()
}

/**
 * 添加验证器（第一次开启也用它）：二维码 + 密钥（可复制、可在本机验证器中打开）+ 名字 + 新验证器的验证码，
 * 已开启时再填一个已有验证器的验证码。验证码不对时只清空对应那一栏。
 */
@Composable
fun TotpAddSheet(
    enabled: Boolean,
    setup: suspend () -> TotpSetup,
    add: suspend (code: String, name: String?, currentCode: String?) -> Unit,
    onDone: () -> Unit,
    onDismiss: () -> Unit,
) {
    var info by remember { mutableStateOf<TotpSetup?>(null) }
    var name by remember { mutableStateOf("") }
    var code by remember { mutableStateOf("") }
    var current by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    LaunchedEffect(Unit) {
        try {
            info = setup()
        } catch (e: Exception) {
            error = e.totpMessage(context)
        }
    }
    IosSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        title = stringResource(if (enabled) R.string.totp_add else R.string.totp_setup_title),
        onConfirm = {
            busy = true
            error = null
            scope.launch {
                try {
                    add(code, name.trim().ifEmpty { null }, current.takeIf { enabled })
                    onDone()
                    onDismiss()
                } catch (e: Exception) {
                    error = e.totpMessage(context)
                    when ((e as? GalaxyException.Auth)?.code) {
                        "totp_current_invalid" -> current = ""
                        "totp_invalid" -> code = ""
                    }
                }
                busy = false
            }
        },
        confirmEnabled = info != null && code.length == 6 && (!enabled || current.length == 6),
        confirmBusy = busy,
    ) {
        TotpAddContent(enabled, info, name, { name = it.take(40) }, code, { code = it }, current, { current = it }, error)
    }
}

/** 添加面板的内容（截图测试直接用它）。 */
@Composable
fun TotpAddContent(
    enabled: Boolean,
    info: TotpSetup?,
    name: String,
    onName: (String) -> Unit,
    code: String,
    onCode: (String) -> Unit,
    current: String,
    onCurrent: (String) -> Unit,
    error: String?,
) {
    val c = Galaxy.colors
    val context = LocalContext.current
    val copied = stringResource(R.string.copied)
    val digits = KeyboardOptions(keyboardType = KeyboardType.NumberPassword)
    // 等宽数字（tnum），占位文字仍是正常字体
    val digitsStyle = Galaxy.type.body.copy(fontFeatureSettings = "tnum")
    Column(Modifier.verticalScroll(rememberScrollState()).padding(top = 8.dp, bottom = 4.dp)) {
        if (info == null) {
            if (error == null) {
                Row(Modifier.fillMaxWidth().padding(32.dp), horizontalArrangement = Arrangement.Center) { ActivityIndicator() }
            }
        } else {
            Box(Modifier.fillMaxWidth().padding(bottom = 20.dp), contentAlignment = Alignment.Center) {
                QrCode(info.otpauthUri, size = 184.dp, contentDescription = stringResource(R.string.totp_qr_desc))
            }
            GroupedSection(
                header = stringResource(R.string.totp_secret),
                headerTrailing = { InfoButton(stringResource(R.string.totp_setup_info), size = 15.dp) },
            ) {
                Row(Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 14.dp)) {
                    SelectionContainer {
                        Text(info.secret.chunked(4).joinToString(" "), style = Galaxy.type.headline.copy(fontFamily = FontFamily.Monospace), color = c.label)
                    }
                }
                ListRow(stringResource(R.string.copy), icon = Lucide.Copy, iconTint = c.accent, titleColor = c.accent, onClick = {
                    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("totp", info.secret))
                    android.widget.Toast.makeText(context, copied, android.widget.Toast.LENGTH_SHORT).show()
                })
                ListRow(stringResource(R.string.totp_open_authenticator), icon = Lucide.ExternalLink, iconTint = c.accent, titleColor = c.accent, onClick = {
                    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(info.otpauthUri))) }
                })
            }
            GroupedSection(header = stringResource(R.string.totp_name)) {
                FieldRow(name, onName, stringResource(R.string.totp_name_placeholder))
            }
            GroupedSection(header = stringResource(R.string.totp_new_code)) {
                FieldRow(code, { v -> onCode(v.filter(Char::isDigit).take(6)) }, stringResource(R.string.totp_six_digits), keyboardOptions = digits, textStyle = digitsStyle)
            }
            if (enabled) {
                GroupedSection(header = stringResource(R.string.totp_current_code)) {
                    FieldRow(current, { v -> onCurrent(v.filter(Char::isDigit).take(6)) }, stringResource(R.string.totp_six_digits), keyboardOptions = digits, textStyle = digitsStyle)
                }
            }
        }
        error?.let { FormError(it, Modifier.padding(bottom = 12.dp)) }
    }
}

/**
 * 输入一个验证码再执行的确认面板（半屏，与 iOS 端一致）：删除一个验证器（[remove] 非空），或关闭两步验证（删掉全部）。
 * 打开即弹键盘；验证码不对时清空重填，面板不关；提交中不能关。
 */
@Composable
fun TotpCodeAlert(
    title: String,
    message: String,
    confirmText: String,
    run: suspend (String) -> Unit,
    onDone: () -> Unit,
    onDismiss: () -> Unit,
    initialError: String? = null,
) {
    var code by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf(initialError) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val focus = remember { FocusRequester() }
    val submit: () -> Unit = submit@{
        if (code.length != 6 || busy) return@submit
        busy = true
        error = null
        scope.launch {
            try {
                run(code)
                onDone()
                onDismiss()
            } catch (e: Exception) {
                error = e.totpMessage(context)
                code = ""
            }
            busy = false
        }
    }
    IosSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        title = title,
        onConfirm = submit,
        confirmEnabled = code.length == 6,
        confirmBusy = busy,
        confirmDestructive = true,
    ) {
        Column(Modifier.padding(top = 8.dp, bottom = 4.dp)) {
            GroupedSection {
                Text(message, style = Galaxy.type.body, color = Galaxy.colors.label, modifier = Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 12.dp))
                FieldRow(
                    code, { v -> code = v.filter(Char::isDigit).take(6) },
                    stringResource(R.string.totp_any_code),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                    textStyle = Galaxy.type.body.copy(fontFeatureSettings = "tnum"),
                    enabled = !busy,
                    fieldModifier = Modifier.focusRequester(focus),
                )
            }
            error?.let { FormError(it, Modifier.padding(bottom = 12.dp)) }
        }
    }
    LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
}

/** 删除一个验证器的确认框（最后一个时文案说明会关闭两步验证）。 */
@Composable
fun TotpRemoveAlert(auth: TotpAuthenticator, isLast: Boolean, remove: suspend (Long, String) -> Unit, onDone: () -> Unit, onDismiss: () -> Unit, initialError: String? = null) {
    TotpCodeAlert(
        title = stringResource(R.string.totp_remove_title, authName(auth)),
        message = stringResource(if (isLast) R.string.totp_remove_last_message else R.string.totp_remove_message),
        confirmText = stringResource(R.string.delete),
        run = { code -> remove(auth.id, code) },
        onDone = onDone,
        onDismiss = onDismiss,
        initialError = initialError,
    )
}

/**
 * 二维码：白底黑块，四周留 4 格白边；每格按整数个像素画，任何尺寸都不糊。
 * 生成失败（内容过长等）时什么也不画。
 */
@Composable
fun QrCode(text: String, size: Dp, modifier: Modifier = Modifier, contentDescription: String? = null) {
    val matrix = remember(text) {
        runCatching {
            QRCodeWriter().encode(
                text, BarcodeFormat.QR_CODE, 0, 0,
                mapOf(EncodeHintType.MARGIN to 0, EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M),
            )
        }.getOrNull()
    } ?: return
    Canvas(
        modifier
            .size(size)
            .clip(RoundedCornerShape(14.dp))
            .background(Color.White)
            .semantics { if (contentDescription != null) this.contentDescription = contentDescription },
    ) {
        val quiet = 4
        val cells = matrix.width + quiet * 2
        val cell = kotlin.math.floor(this.size.minDimension / cells).coerceAtLeast(1f)
        val origin = kotlin.math.floor((this.size.minDimension - cell * matrix.width) / 2)
        for (y in 0 until matrix.height) {
            for (x in 0 until matrix.width) {
                if (matrix[x, y]) drawRect(Color.Black, Offset(origin + x * cell, origin + y * cell), Size(cell, cell))
            }
        }
    }
}
