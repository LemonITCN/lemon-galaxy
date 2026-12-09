package cn.lemonit.galaxy.ui.app

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.SystemClock
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.biometric.BiometricManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.core.content.FileProvider
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.withResumed
import cn.lemonit.galaxy.BuildConfig
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.AppPermission
import cn.lemonit.galaxy.app.AppPermissions
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.PermissionState
import cn.lemonit.galaxy.app.PermissionStatus
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.app.SettingsPage
import cn.lemonit.galaxy.app.TotpListState
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.CoreProvider
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.data.AppLanguage
import cn.lemonit.galaxy.data.Prefs
import cn.lemonit.galaxy.ui.components.ConfirmDialog
import cn.lemonit.galaxy.ui.settings.AboutInfo
import cn.lemonit.galaxy.ui.settings.ChangePasswordDialog
import cn.lemonit.galaxy.ui.settings.SettingsActions
import cn.lemonit.galaxy.ui.settings.SettingsHomeScreen
import cn.lemonit.galaxy.ui.settings.SettingsModel
import cn.lemonit.galaxy.ui.settings.SettingsPageScreen
import cn.lemonit.galaxy.ui.settings.TotpAddSheet
import cn.lemonit.galaxy.ui.settings.TotpCodeAlert
import cn.lemonit.galaxy.ui.settings.TotpRemoveAlert
import cn.lemonit.galaxy.ui.settings.UnknownSourcesDialog
import cn.lemonit.galaxy.ui.settings.UpdateActions
import cn.lemonit.galaxy.ui.settings.UpdateDialog
import cn.lemonit.galaxy.ui.theme.TerminalThemes
import java.io.File

/*
 * 「设置」标签的宿主：原来 SettingsTab 里的状态、操作与各种弹框搬到这里，主界面在设置标签下只建一份。
 * 设置首页（手机标签页 / 平板中栏）与各二级页（手机压栈 / 平板右栏）都从 [LocalSettingsHost] 取数据和操作，
 * 修改密码、两步验证、退出登录、更新、未知来源这些面板与确认框在这里统一弹出，哪一页打开都一样。
 */

/** 设置各页共用的数据与操作；[refreshTotp] 刷新两步验证的验证器列表（首页与「账号与安全」打开时调）。 */
class SettingsHost(val model: SettingsModel, val actions: SettingsActions, val refreshTotp: () -> Unit)

/** 当前的设置宿主；不在设置标签时为空。 */
val LocalSettingsHost = compositionLocalOf<SettingsHost?> { null }

/** 设置里各个面板与确认框的开关。 */
@Stable
private class SettingsDialogState {
    var changePassword by mutableStateOf(false)
    var totpAdd by mutableStateOf(false)
    var totpRemove by mutableStateOf<TotpAuthenticator?>(null)
    var totpDisable by mutableStateOf(false)
    var logout by mutableStateOf(false)
    var unknownSources by mutableStateOf(false)
}

private class ActiveSettings(val host: SettingsHost, val dialogs: SettingsDialogState)

/**
 * 包住主界面内容：[active]（当前是设置标签）时建好宿主放进 [LocalSettingsHost] 并负责弹框；
 * 不在设置标签时什么都不做。[content] 始终在同一位置，切标签不会让主界面重建。
 */
@Composable
fun SettingsHostProvider(container: AppContainer, nav: Navigator, openUrl: (String) -> Unit, active: Boolean, content: @Composable () -> Unit) {
    val settings = if (active) rememberActiveSettings(container, nav, openUrl) else null
    CompositionLocalProvider(LocalSettingsHost provides settings?.host, content = content)
    if (settings != null) SettingsDialogs(settings, container, nav)
}

@Composable
private fun rememberActiveSettings(container: AppContainer, nav: Navigator, openUrl: (String) -> Unit): ActiveSettings {
    val context = LocalContext.current
    val prefs by container.settings.prefs.collectAsState()
    val user by container.account.user.collectAsState()
    val server by container.account.server.collectAsState()
    val clientState by container.account.clientState.collectAsState()
    val totp by container.account.totpEnabled.collectAsState()
    val totpList by container.account.totpList.collectAsState()
    val updateState by container.updates.state.collectAsState()
    val transfers by container.transfers.items.collectAsState()
    var language by remember { mutableStateOf(container.settings.language()) }
    val dialogs = remember { SettingsDialogState() }
    val wide = isWideLayout()
    val biometric = remember {
        BiometricManager.from(context).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL) ==
            BiometricManager.BIOMETRIC_SUCCESS
    }
    val lockVerifyTitle = stringResource(R.string.app_lock_verify)
    val about = remember {
        AboutInfo(
            appVersion = appVersionName(context),
            coreVersion = container.core.coreVersion(),
            mockCore = BuildConfig.USE_MOCK_CORE || CoreProvider.isMock,
        )
    }
    val themes = remember { TerminalThemes.all(context) }
    val canExportLog = remember { container.core.logPath()?.let { File(it).isFile } == true }
    // 系统权限：回到前台、申请完、申请记录变了都重新读
    val activity = context.findActivity()
    var permissions by remember { mutableStateOf(AppPermissions.states(context, activity, prefs.cameraAsked, prefs.micAsked)) }
    var biometricStatus by remember { mutableStateOf(AppPermissions.biometricStatus(context)) }
    val refreshPermissions = {
        val p = container.settings.prefs.value
        permissions = AppPermissions.states(context, activity, p.cameraAsked, p.micAsked)
        biometricStatus = AppPermissions.biometricStatus(context)
    }
    LifecycleResumeEffect(Unit) {
        refreshPermissions()
        onPauseOrDispose { }
    }
    LaunchedEffect(prefs.cameraAsked, prefs.micAsked) { refreshPermissions() }
    val cameraRequest = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        container.settings.update { p -> p.copy(cameraAsked = true) }
        refreshPermissions()
    }
    val micRequest = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        container.settings.update { p -> p.copy(micAsked = true) }
        refreshPermissions()
    }
    // 打开设置首页或「账号与安全」（或切回来）时刷新验证器列表；平板上两页同时出现，短时间内只刷一次
    val lastTotpRefresh = remember { longArrayOf(Long.MIN_VALUE / 2) }
    val refreshTotp = {
        val now = SystemClock.elapsedRealtime()
        if (now - lastTotpRefresh[0] > 1500) {
            lastTotpRefresh[0] = now
            container.account.refreshTotp()
        }
    }

    val actions = object : SettingsActions {
        override fun onPrefs(block: (Prefs) -> Prefs) = container.settings.update(block)
        override fun onLanguage(lang: AppLanguage) {
            language = lang
            container.settings.setLanguage(lang)
        }

        override fun onOpenTransfers() {
            if (!wide) {
                nav.push(Route.Transfers)
            } else if (nav.stack.size != 1 || nav.top != Route.Transfers) {
                nav.stack.clear()
                nav.push(Route.Transfers)
            }
        }

        // 手机上压栈；平板右栏换成这一页（不叠在别的页面上）
        override fun onOpen(page: SettingsPage) {
            val r = Route.Settings(page)
            if (!wide) {
                nav.push(r)
            } else if (nav.stack.size != 1 || nav.top != r) {
                nav.stack.clear()
                nav.push(r)
            }
        }

        override fun onChangePassword() {
            dialogs.changePassword = true
        }

        override fun onTotpAdd() {
            dialogs.totpAdd = true
        }

        override fun onTotpRemove(auth: TotpAuthenticator) {
            dialogs.totpRemove = auth
        }

        override fun onTotpDisable() {
            dialogs.totpDisable = true
        }

        override fun onTotpRetry() = container.account.refreshTotp()

        override fun onLogout() {
            dialogs.logout = true
        }

        // 打开应用锁前先验证一次身份（与 iOS 端一致），防止把自己锁在外面
        override fun onAppLock(enabled: Boolean) {
            if (!enabled) {
                container.settings.update { it.copy(appLock = false) }
                return
            }
            val fa = activity as? androidx.fragment.app.FragmentActivity
            if (fa == null) {
                container.settings.update { it.copy(appLock = true) }
                return
            }
            androidx.biometric.BiometricPrompt(
                fa,
                androidx.core.content.ContextCompat.getMainExecutor(fa),
                object : androidx.biometric.BiometricPrompt.AuthenticationCallback() {
                    override fun onAuthenticationSucceeded(result: androidx.biometric.BiometricPrompt.AuthenticationResult) {
                        container.settings.update { it.copy(appLock = true) }
                    }
                },
            ).authenticate(
                androidx.biometric.BiometricPrompt.PromptInfo.Builder()
                    .setTitle(lockVerifyTitle)
                    .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_WEAK or BiometricManager.Authenticators.DEVICE_CREDENTIAL)
                    .build(),
            )
        }

        override fun onExportLog() {
            val path = container.core.logPath() ?: return
            runCatching {
                val uri = FileProvider.getUriForFile(context, context.packageName + ".updates", File(path))
                val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                context.startActivity(Intent.createChooser(send, null))
            }.onFailure { e -> container.toastError(e.userMessage()) }
        }

        override fun onLicenses() = nav.push(Route.Licenses)
        override fun onSource() = openUrl("https://github.com/LemonITCN/lemon-galaxy")
        override fun onCheckUpdate() {
            when (container.updates.state.value) {
                is UpdateState.Available, is UpdateState.Downloading, is UpdateState.Downloaded -> container.updates.openDialog()
                else -> container.updates.check()
            }
        }

        override fun onScanLogin() = nav.push(Route.QrScan)

        override fun onPermission(permission: PermissionState) {
            when (permission.permission) {
                AppPermission.CAMERA -> when (permission.status) {
                    PermissionStatus.REQUEST -> cameraRequest.launch(Manifest.permission.CAMERA)
                    PermissionStatus.SETTINGS -> AppPermissions.openAppSettings(context)
                    PermissionStatus.GRANTED -> Unit
                }
                AppPermission.MICROPHONE -> when (permission.status) {
                    PermissionStatus.REQUEST -> micRequest.launch(Manifest.permission.RECORD_AUDIO)
                    PermissionStatus.SETTINGS -> AppPermissions.openAppSettings(context)
                    PermissionStatus.GRANTED -> Unit
                }
                AppPermission.INSTALL_PACKAGES -> if (permission.status != PermissionStatus.GRANTED) AppPermissions.openInstallSettings(context)
            }
        }

        override fun onBiometricSettings() = AppPermissions.openBiometricEnroll(context)
    }
    val model = SettingsModel(
        prefs = prefs,
        language = language,
        user = user,
        server = server,
        totpEnabled = totp,
        themes = themes,
        about = about,
        biometricAvailable = biometric,
        clientState = clientState,
        update = updateState,
        permissions = permissions,
        biometricStatus = biometricStatus,
        canExportLog = canExportLog,
        totpList = totpList,
        activeTransfers = transfers.count { !it.state.finished },
    )
    return ActiveSettings(SettingsHost(model, actions, refreshTotp), dialogs)
}

private fun appVersionName(context: android.content.Context): String =
    runCatching { context.packageManager.getPackageInfo(context.packageName, 0).versionName }.getOrNull() ?: "?"

/** 设置里的面板与确认框（行为与原来的设置页相同）。 */
@Composable
private fun SettingsDialogs(settings: ActiveSettings, container: AppContainer, nav: Navigator) {
    val context = LocalContext.current
    val d = settings.dialogs
    val model = settings.host.model
    val updateState = model.update
    val totp = model.totpEnabled
    val totpList = model.totpList
    val updateDialog by container.updates.dialog.collectAsState()
    val pwDone = stringResource(R.string.cp_done)
    val tfOn = stringResource(R.string.totp_enabled_toast)
    val tfOff = stringResource(R.string.totp_disabled_toast)
    val tfAdded = stringResource(R.string.totp_added_toast)
    val tfRemoved = stringResource(R.string.totp_removed_toast)
    val notifyPermission = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.RequestPermission()) { }
    if (updateDialog) {
        UpdateDialog(
            updateState,
            current = model.about.appVersion,
            actions = object : UpdateActions {
                override fun onDownload() {
                    // Android 13 起要通知权限才能在通知栏显示下载进度（没给也照样后台下载）
                    if (android.os.Build.VERSION.SDK_INT >= 33 &&
                        androidx.core.content.ContextCompat.checkSelfPermission(context, android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED
                    ) {
                        notifyPermission.launch(android.Manifest.permission.POST_NOTIFICATIONS)
                    }
                    container.updates.download()
                }
                override fun onInstall() {
                    (updateState as? UpdateState.Downloaded)?.let { installApk(context, it.file, onNeedPermission = { d.unknownSources = true }, onError = container::toast) }
                }

                override fun onDismiss() = container.updates.dismissDialog()
            },
        )
    }
    // 下载完成后直接交给系统安装器（每个安装包只自动弹一次，之后点「安装」）。
    // 在后台下完的等回到前台再弹：后台打开安装器会被系统拦下，而且这次自动弹就白白用掉了
    val lifecycle = androidx.lifecycle.compose.LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(updateState) {
        val s = updateState
        if (s is UpdateState.Downloaded) {
            lifecycle.withResumed {
                if (container.updates.takeAutoInstall(s.file)) installApk(context, s.file, onNeedPermission = { d.unknownSources = true }, onError = container::toast)
            }
        }
    }
    if (d.unknownSources) {
        UnknownSourcesDialog(
            onOpenSettings = {
                runCatching {
                    context.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
                }
            },
            onDismiss = { d.unknownSources = false },
        )
    }
    if (d.changePassword) {
        ChangePasswordDialog(container.account::changePassword, requireTotp = totp == true, onDone = { container.toast(pwDone) }, onDismiss = { d.changePassword = false })
    }
    if (d.totpAdd && totp != null) {
        val wasOn = totp == true
        TotpAddSheet(
            enabled = wasOn,
            setup = container.account::totpSetup,
            add = container.account::totpAdd,
            onDone = { container.toast(if (wasOn) tfAdded else tfOn) },
            onDismiss = { d.totpAdd = false },
        )
    }
    d.totpRemove?.let { a ->
        val count = (totpList as? TotpListState.Loaded)?.authenticators?.size ?: 1
        TotpRemoveAlert(
            auth = a,
            isLast = count <= 1,
            remove = container.account::totpRemove,
            onDone = { container.toast(if (count <= 1) tfOff else tfRemoved) },
            onDismiss = { d.totpRemove = null },
        )
    }
    if (d.totpDisable) {
        TotpCodeAlert(
            title = stringResource(R.string.totp_disable_title),
            message = stringResource(R.string.totp_disable_message),
            confirmText = stringResource(R.string.totp_disable),
            run = container.account::totpDisable,
            onDone = { container.toast(tfOff) },
            onDismiss = { d.totpDisable = false },
        )
    }
    if (d.logout) {
        ConfirmDialog(
            title = stringResource(R.string.settings_logout),
            message = stringResource(R.string.logout_message),
            confirmText = stringResource(R.string.settings_logout),
            destructive = true,
            onConfirm = {
                nav.reset()
                container.sessions.closeAll()
                container.signOut()
            },
            onDismiss = { d.logout = false },
        )
    }
}

/** 设置首页（手机标签页、平板中栏）。平板上高亮右栏正在显示的二级页（没选时是默认的「账号与安全」）。 */
@Composable
fun SettingsTab(nav: Navigator) {
    val host = LocalSettingsHost.current ?: return
    // 首页的两步验证卡要验证器个数：打开（或切回）首页时刷新
    LaunchedEffect(Unit) { host.refreshTotp() }
    val selected = if (!isWideLayout()) {
        null
    } else {
        (nav.stack.lastOrNull { it is Route.Settings } as? Route.Settings)?.page ?: SettingsPage.ACCOUNT.takeIf { nav.stack.isEmpty() }
    }
    SettingsHomeScreen(host.model, host.actions, selected)
}

/** 设置的二级页：手机压栈打开（带返回），平板显示在右栏。 */
@Composable
fun SettingsPageRoute(page: SettingsPage, nav: Navigator, showBack: Boolean) {
    val host = LocalSettingsHost.current ?: return
    if (page == SettingsPage.ACCOUNT) LaunchedEffect(Unit) { host.refreshTotp() }
    SettingsPageScreen(page, host.model, host.actions, onBack = if (showBack) ({ nav.pop() }) else null)
}
