package cn.lemonit.galaxy.ui.qr

import android.Manifest
import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.core.view.WindowCompat
import androidx.lifecycle.compose.LifecycleResumeEffect
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.AppPermissions
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.QrConfirmState
import cn.lemonit.galaxy.app.QrLink
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.ui.app.findActivity
import kotlinx.coroutines.delay

/**
 * 扫一扫：打开时申请相机权限（被拒绝显示说明和「去设置开启」，从系统设置回来自动重新检查）。
 * 扫到登录二维码就在相机上转圈读取（qr_scan），读到了进确认页；读取失败（过期、别的服务器、网络）
 * 与别的码（「不是 LemonGalaxy 的登录二维码」）一样在扫码页提示，接着扫。与 iOS 端一致。
 */
@Composable
fun QrScanRoute(container: AppContainer, nav: Navigator) {
    val context = LocalContext.current
    var access by remember { mutableStateOf(if (AppPermissions.cameraGranted(context)) CameraAccess.GRANTED else CameraAccess.PENDING) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        container.settings.update { it.copy(cameraAsked = true) }
        access = if (ok) CameraAccess.GRANTED else CameraAccess.DENIED
    }
    LaunchedEffect(Unit) {
        if (access != CameraAccess.GRANTED) launcher.launch(Manifest.permission.CAMERA)
    }
    // 从系统设置回来（或权限在后台被收回）时重新检查
    LifecycleResumeEffect(Unit) {
        val granted = AppPermissions.cameraGranted(context)
        if (granted) access = CameraAccess.GRANTED else if (access == CameraAccess.GRANTED) access = CameraAccess.DENIED
        onPauseOrDispose { }
    }
    // 黑底页面：状态栏、导航栏图标改成浅色，离开时恢复
    DisposableEffect(Unit) {
        val window = context.findActivity()?.window
        val insets = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        val oldStatus = insets?.isAppearanceLightStatusBars
        val oldNav = insets?.isAppearanceLightNavigationBars
        insets?.isAppearanceLightStatusBars = false
        insets?.isAppearanceLightNavigationBars = false
        onDispose {
            if (oldStatus != null) insets?.isAppearanceLightStatusBars = oldStatus
            if (oldNav != null) insets?.isAppearanceLightNavigationBars = oldNav
        }
    }

    val notOurs = stringResource(R.string.qr_scan_not_ours)
    val cameraFailed = stringResource(R.string.qr_camera_failed)
    var message by remember { mutableStateOf<String?>(null) }
    var cameraError by remember { mutableStateOf(false) }
    // 扫到登录二维码、正在向服务器读取（相机上叠转圈，期间不再处理别的帧）
    var lookingUp by remember { mutableStateOf<String?>(null) }
    val scan = remember { ScanMemory() }
    val view = LocalView.current
    // 提示显示一会儿就收起，期间接着扫（对着同一个码会再次出现）
    LaunchedEffect(message) {
        if (message != null) {
            delay(2500)
            message = null
        }
    }
    // 读取结果：成功进确认页；失败在扫码页提示，接着扫
    val qrState by container.qr.state.collectAsState()
    LaunchedEffect(qrState) {
        val code = lookingUp ?: return@LaunchedEffect
        when (val s = qrState) {
            is QrConfirmState.Ready -> {
                scan.navigated = true
                nav.replace(Route.QrConfirm)
            }
            is QrConfirmState.Failed -> {
                qrHaptic(view, success = false)
                val text = qrProblemText(context.resources, s.problem)
                // 码本身有问题：记下来不再问；网络等问题过一会儿允许再扫同一个码
                if (s.problem.badCode) scan.badCodes[code] = text else scan.retryAt[code] = System.currentTimeMillis() + RETRY_MS
                message = text
                lookingUp = null
                container.qr.leave(scan.token)
            }
            else -> Unit
        }
    }
    // 读取中按了返回：告诉控制器离开（结果晚到时替用户取消，那台设备不会一直停在「已扫码」）
    DisposableEffect(Unit) {
        onDispose { if (!scan.navigated && scan.token != null) container.qr.leave(scan.token) }
    }

    QrScanScreen(
        access = access,
        message = if (cameraError) cameraFailed else message,
        onBack = { nav.pop() },
        onOpenSettings = { AppPermissions.openAppSettings(context) },
        lookingUp = lookingUp != null,
        preview = {
            CameraPreview(
                onDecoded = { text ->
                    if (lookingUp != null || scan.navigated) return@CameraPreview
                    val code = QrLink.normalized(text)
                    when {
                        code == null -> {
                            // 不是登录码：同一个码只震一次（与 iOS 端一致）
                            if (scan.notOurs.add(text)) qrHaptic(view, success = false)
                            if (message == null) message = notOurs
                        }
                        scan.badCodes[code] != null -> if (message == null) message = scan.badCodes[code]
                        (scan.retryAt[code] ?: 0L) > System.currentTimeMillis() -> Unit
                        else -> {
                            qrHaptic(view, success = true)
                            message = null
                            lookingUp = code
                            scan.token = container.qr.inspect(code)
                        }
                    }
                },
                onError = { cameraError = true },
            )
        },
    )
}

/** 扫码页记下的码：不能用的（原因文字）、稍后再试的（时间），以及是否已经进了确认页。 */
private class ScanMemory {
    val badCodes = HashMap<String, String>()
    val notOurs = HashSet<String>()
    val retryAt = HashMap<String, Long>()
    var navigated = false

    /** 最近一次读取的标记（QrLoginController.inspect 的返回值） */
    var token: Int? = null
}

private const val RETRY_MS = 4_000L

/** 扫码成功 / 失败时震一下（与 iOS 端一致）；系统关了触感反馈就不震。 */
private fun qrHaptic(view: View, success: Boolean) {
    val type = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R -> if (success) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.REJECT
        else -> if (success) HapticFeedbackConstants.KEYBOARD_TAP else HapticFeedbackConstants.LONG_PRESS
    }
    view.performHapticFeedback(type)
}

/** 确认页：确认 / 取消后提示并返回；返回键等同取消。 */
@Composable
fun QrConfirmRoute(container: AppContainer, nav: Navigator) {
    val view = LocalView.current
    val state by container.qr.state.collectAsState()
    val user by container.account.user.collectAsState()
    val approved = stringResource(R.string.qr_approved)
    val cancelled = stringResource(R.string.qr_cancelled)
    val cancel = {
        if (state is QrConfirmState.Ready) container.toast(cancelled)
        container.qr.leave()
        if (nav.top == Route.QrConfirm) nav.pop()
    }
    BackHandler { if (state !is QrConfirmState.Approving) cancel() }
    QrConfirmScreen(
        state = state,
        account = user,
        onApprove = {
            container.qr.approve {
                qrHaptic(view, success = true)
                container.toast(approved)
                if (nav.top == Route.QrConfirm) nav.pop()
            }
        },
        onCancel = { if (state !is QrConfirmState.Approving) cancel() },
        onRescan = {
            container.qr.leave()
            nav.replace(Route.QrScan)
        },
    )
}

/**
 * 登录页扫服务器地址码（管理后台显示的二维码）：应用内全屏扫码，与扫一扫同一个界面（与 iOS 端一致）。
 * 扫到合法地址回调 [onScanned]，扫到别的码在取景框下提示、接着扫。
 */
@Composable
fun ServerScanDialog(onScanned: (String) -> Unit, onDismiss: () -> Unit) {
    val context = LocalContext.current
    var access by remember { mutableStateOf(if (AppPermissions.cameraGranted(context)) CameraAccess.GRANTED else CameraAccess.PENDING) }
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        access = if (ok) CameraAccess.GRANTED else CameraAccess.DENIED
    }
    LaunchedEffect(Unit) {
        if (access != CameraAccess.GRANTED) launcher.launch(Manifest.permission.CAMERA)
    }
    LifecycleResumeEffect(Unit) {
        val granted = AppPermissions.cameraGranted(context)
        if (granted) access = CameraAccess.GRANTED else if (access == CameraAccess.GRANTED) access = CameraAccess.DENIED
        onPauseOrDispose { }
    }
    val invalid = stringResource(R.string.login_scan_invalid)
    val cameraFailed = stringResource(R.string.qr_camera_failed)
    var message by remember { mutableStateOf<String?>(null) }
    var done by remember { mutableStateOf(false) }
    LaunchedEffect(message) {
        if (message != null) {
            delay(2500)
            message = null
        }
    }
    androidx.compose.ui.window.Dialog(
        onDismissRequest = onDismiss,
        properties = androidx.compose.ui.window.DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false),
    ) {
        QrScanScreen(
            access = access,
            message = message,
            onBack = onDismiss,
            onOpenSettings = { AppPermissions.openAppSettings(context) },
            title = stringResource(R.string.login_scan),
            hint = stringResource(R.string.login_scan_prompt),
            preview = {
                CameraPreview(
                    onDecoded = { text ->
                        if (done) return@CameraPreview
                        val server = cn.lemonit.galaxy.app.AccountController.parseScanned(text)
                        if (server != null) {
                            done = true
                            onScanned(server)
                        } else if (message == null) {
                            message = invalid
                        }
                    },
                    onError = { message = cameraFailed },
                )
            },
        )
    }
}
