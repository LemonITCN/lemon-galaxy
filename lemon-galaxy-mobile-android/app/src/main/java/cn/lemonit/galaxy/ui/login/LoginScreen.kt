package cn.lemonit.galaxy.ui.login

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AccountController
import cn.lemonit.galaxy.app.LoginStep
import cn.lemonit.galaxy.app.LoginUiState
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CircleIconButton
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosTextField
import cn.lemonit.galaxy.ui.components.Pill
import cn.lemonit.galaxy.ui.components.SectionShape
import cn.lemonit.galaxy.ui.icons.AppMark
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.qr.ServerScanDialog
import cn.lemonit.galaxy.ui.theme.Galaxy

/** 带扫码的登录页（连接到 AccountController）。扫服务器地址码用应用内的扫码页（与 iOS 端一致）。 */
@Composable
fun LoginRoute(account: AccountController, isMock: Boolean, onToast: (String) -> Unit) {
    val state by account.login.collectAsState()
    var scanning by remember { mutableStateOf(false) }
    LoginScreen(
        state = state,
        isMock = isMock,
        onEdit = account::edit,
        onSubmitCredentials = account::submitCredentials,
        onSubmitTotp = account::submitTotp,
        onSubmitNewPassword = account::submitNewPassword,
        onBack = account::backToCredentials,
        onScan = { scanning = true },
    )
    if (scanning) {
        ServerScanDialog(
            onScanned = { server ->
                scanning = false
                account.edit { it.copy(server = server) }
            },
            onDismiss = { scanning = false },
        )
    }
}

/**
 * 登录（两端同一版式）：应用标志 + 名称 + 当前步骤，下面一张卡片放输入框与主按钮。
 * 步骤：账号密码 → 需要时两步验证（输满 6 位自动提交）→ 首次登录设置新密码。
 */
@Composable
fun LoginScreen(
    state: LoginUiState,
    isMock: Boolean,
    onEdit: ((LoginUiState) -> LoginUiState) -> Unit,
    onSubmitCredentials: () -> Unit,
    onSubmitTotp: () -> Unit,
    onSubmitNewPassword: () -> Unit,
    onBack: () -> Unit,
    onScan: () -> Unit,
) {
    val c = Galaxy.colors
    Box(
        Modifier.fillMaxSize().background(c.groupedBackground).systemBarsPadding().imePadding().verticalScroll(rememberScrollState()),
        contentAlignment = Alignment.TopCenter,
    ) {
        Column(
            Modifier.widthIn(max = 440.dp).fillMaxWidth().padding(horizontal = 22.dp, vertical = 40.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Image(
                AppMark, null,
                Modifier.size(76.dp).shadow(14.dp, RoundedCornerShape(20.dp), ambientColor = Color.Black.copy(alpha = 0.25f), spotColor = Color.Black.copy(alpha = 0.25f)),
            )
            Spacer(Modifier.height(14.dp))
            Text(stringResource(R.string.app_name), style = Galaxy.type.largeTitle, color = c.label)
            Spacer(Modifier.height(4.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    stringResource(
                        when (state.step) {
                            LoginStep.CREDENTIALS -> R.string.login_title
                            LoginStep.TOTP -> R.string.login_totp_title
                            LoginStep.CHANGE_PASSWORD -> R.string.login_change_title
                        },
                    ),
                    style = Galaxy.type.headline,
                    color = c.secondaryLabel,
                )
                when (state.step) {
                    LoginStep.TOTP -> InfoButton(stringResource(R.string.login_totp_info))
                    LoginStep.CHANGE_PASSWORD -> InfoButton(stringResource(R.string.login_change_info))
                    else -> Unit
                }
            }
            Spacer(Modifier.height(26.dp))
            Column(
                Modifier.fillMaxWidth().clip(SectionShape).background(c.cell).padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                when (state.step) {
                    LoginStep.CREDENTIALS -> CredentialsStep(state, onEdit, onSubmitCredentials, onScan)
                    LoginStep.TOTP -> TotpStep(state, onEdit, onSubmitTotp, onBack)
                    LoginStep.CHANGE_PASSWORD -> ChangePasswordStep(state, onEdit, onSubmitNewPassword, onBack)
                }
                state.error?.takeIf { it.isNotEmpty() }?.let { ErrorLine(it) }
            }
            if (isMock) {
                Spacer(Modifier.height(26.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Pill(stringResource(R.string.login_mock_badge), c.orange)
                    InfoButton(stringResource(R.string.login_mock_info))
                }
            }
        }
    }
}

@Composable
private fun ErrorLine(text: String) {
    val c = Galaxy.colors
    Row(verticalAlignment = Alignment.Top) {
        Icon(Lucide.TriangleAlert, null, tint = c.red, modifier = Modifier.size(17.dp).padding(top = 1.dp))
        Spacer(Modifier.width(8.dp))
        Text(text, style = Galaxy.type.callout, color = c.red)
    }
}

@Composable
private fun SmallError(text: String) {
    Text(text, style = Galaxy.type.caption1, color = Galaxy.colors.red, modifier = Modifier.padding(start = 4.dp))
}

@Composable
private fun CredentialsStep(
    state: LoginUiState,
    onEdit: ((LoginUiState) -> LoginUiState) -> Unit,
    onSubmit: () -> Unit,
    onScan: () -> Unit,
) {
    val c = Galaxy.colors
    val serverInvalid = state.server.isNotBlank() && !AccountController.isValidServer(state.server)
    val canSubmit = AccountController.isValidServer(state.server) && state.username.isNotBlank() && state.password.isNotEmpty()
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        IosTextField(
            value = state.server,
            onValueChange = { v -> onEdit { it.copy(server = v.trim()) } },
            placeholder = stringResource(R.string.login_server_placeholder),
            leadingIcon = Lucide.Server,
            isError = serverInvalid,
            textStyle = Galaxy.type.callout.copy(fontFamily = FontFamily.Monospace),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next, autoCorrectEnabled = false),
            modifier = Modifier.fillMaxWidth(),
            trailing = {
                CircleIconButton(Lucide.ScanQrCode, stringResource(R.string.login_scan), onScan, size = 34.dp, iconSize = 21.dp, tint = c.accent, background = Color.Transparent)
                InfoButton(stringResource(R.string.login_server_info))
            },
        )
        if (serverInvalid) SmallError(stringResource(R.string.login_server_invalid))
    }
    IosTextField(
        value = state.username,
        onValueChange = { v -> onEdit { it.copy(username = v) } },
        placeholder = stringResource(R.string.login_username),
        leadingIcon = Lucide.User,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, imeAction = ImeAction.Next, autoCorrectEnabled = false),
        modifier = Modifier.fillMaxWidth(),
    )
    IosTextField(
        value = state.password,
        onValueChange = { v -> onEdit { it.copy(password = v) } },
        placeholder = stringResource(R.string.login_password),
        leadingIcon = Lucide.Lock,
        secure = true,
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Go),
        keyboardActions = KeyboardActions(onGo = { if (canSubmit) onSubmit() }, onDone = { if (canSubmit) onSubmit() }),
        modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(4.dp))
    IosButton(stringResource(R.string.login_sign_in), onSubmit, enabled = canSubmit, loading = state.busy)
}

@Composable
private fun TotpStep(
    state: LoginUiState,
    onEdit: ((LoginUiState) -> LoginUiState) -> Unit,
    onSubmit: () -> Unit,
    onBack: () -> Unit,
) {
    // 输满 6 位自动提交（与 iOS 端一致）
    LaunchedEffect(state.totp) {
        if (state.totp.length == 6 && !state.busy) onSubmit()
    }
    IosTextField(
        value = state.totp,
        onValueChange = { v -> onEdit { it.copy(totp = v.filter(Char::isDigit).take(6)) } },
        placeholder = stringResource(R.string.login_totp_code),
        leadingIcon = Lucide.ShieldCheck,
        textStyle = Galaxy.type.title2.copy(fontFamily = FontFamily.Monospace, letterSpacing = 6.sp),
        textAlign = TextAlign.Center,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword, imeAction = ImeAction.Done),
        keyboardActions = KeyboardActions(onDone = { if (state.totp.length == 6) onSubmit() }),
        modifier = Modifier.fillMaxWidth(),
    )
    Spacer(Modifier.height(4.dp))
    IosButton(stringResource(R.string.login_totp_verify), onSubmit, enabled = state.totp.length == 6, loading = state.busy)
    BackLink(onBack)
}

@Composable
private fun ChangePasswordStep(
    state: LoginUiState,
    onEdit: ((LoginUiState) -> LoginUiState) -> Unit,
    onSubmit: () -> Unit,
    onBack: () -> Unit,
) {
    val tooShort = state.newPassword.isNotEmpty() && state.newPassword.length < 8
    val mismatch = state.confirmPassword.isNotEmpty() && state.confirmPassword != state.newPassword
    val ok = state.newPassword.length >= 8 && state.newPassword == state.confirmPassword
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        IosTextField(
            value = state.newPassword,
            onValueChange = { v -> onEdit { it.copy(newPassword = v) } },
            placeholder = stringResource(R.string.login_change_new),
            leadingIcon = Lucide.Lock,
            secure = true,
            isError = tooShort,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Next),
            modifier = Modifier.fillMaxWidth(),
        )
        if (tooShort) SmallError(stringResource(R.string.password_too_short))
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        IosTextField(
            value = state.confirmPassword,
            onValueChange = { v -> onEdit { it.copy(confirmPassword = v) } },
            placeholder = stringResource(R.string.login_change_confirm),
            leadingIcon = Lucide.Lock,
            secure = true,
            isError = mismatch,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { if (ok) onSubmit() }),
            modifier = Modifier.fillMaxWidth(),
        )
        if (mismatch) SmallError(stringResource(R.string.password_mismatch))
    }
    Spacer(Modifier.height(4.dp))
    IosButton(stringResource(R.string.login_change_submit), onSubmit, enabled = ok, loading = state.busy)
    BackLink(onBack)
}

@Composable
private fun BackLink(onBack: () -> Unit) {
    IosButton(stringResource(R.string.back), onBack, style = ButtonStyle.Plain, icon = Glyphs.ChevronLeft, fullWidth = true)
}
