package cn.lemonit.galaxy.app

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.core.content.ContextCompat

/**
 * 设置 - 系统权限里列出的权限。按 AndroidManifest 与代码审计，只列真正要用户授权的：
 *  - 相机（运行时权限）：扫一扫（扫码登录）、登录页扫服务器地址；
 *  - 安装未知应用（特殊权限，系统设置里开）：检查更新后安装新版本；
 *  - 麦克风（运行时权限）：远程桌面里按住说话（本机识别）。
 * 其余声明的权限（网络、Wi-Fi 状态、组播、生物识别）都是安装时自动授予的普通权限；
 * 录像存相册在 Android 10 起走 MediaStore 不需要权限；AI 输入框的语音输入交给系统识别界面，不用本应用的录音权限。
 */
enum class AppPermission { CAMERA, MICROPHONE, INSTALL_PACKAGES }

enum class PermissionStatus {
    GRANTED,

    /** 没授权，可以直接弹系统权限框 */
    REQUEST,

    /** 没授权，只能去系统设置里开（拒绝过且不再询问，或者是特殊权限） */
    SETTINGS,
}

data class PermissionState(val permission: AppPermission, val status: PermissionStatus)

object AppPermissions {
    fun cameraGranted(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

    /**
     * 当前状态。[cameraAsked]：申请过相机权限（之后仍没授权、系统也不再给理由时，说明用户选了不再询问，只能去设置开）。
     */
    fun micGranted(context: Context): Boolean =
        ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    /** 运行时权限的状态：申请过（[asked]）之后仍没授权、系统也不再给理由，说明用户选了不再询问，只能去设置开。 */
    fun runtimeStatus(granted: Boolean, permission: String, activity: Activity?, asked: Boolean): PermissionStatus = when {
        granted -> PermissionStatus.GRANTED
        !asked || activity?.shouldShowRequestPermissionRationale(permission) == true -> PermissionStatus.REQUEST
        else -> PermissionStatus.SETTINGS
    }

    fun states(context: Context, activity: Activity?, cameraAsked: Boolean, micAsked: Boolean): List<PermissionState> {
        val camera = runtimeStatus(cameraGranted(context), Manifest.permission.CAMERA, activity, cameraAsked)
        val mic = runtimeStatus(micGranted(context), Manifest.permission.RECORD_AUDIO, activity, micAsked)
        val install = if (context.packageManager.canRequestPackageInstalls()) PermissionStatus.GRANTED else PermissionStatus.SETTINGS
        return listOf(
            PermissionState(AppPermission.CAMERA, camera),
            PermissionState(AppPermission.MICROPHONE, mic),
            PermissionState(AppPermission.INSTALL_PACKAGES, install),
        )
    }

    /** 本应用的系统设置页（权限在里面）。 */
    fun openAppSettings(context: Context) {
        runCatching {
            context.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }
    }

    /** 「安装未知应用」的系统设置页。 */
    fun openInstallSettings(context: Context) {
        runCatching {
            context.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        }.onFailure { openAppSettings(context) }
    }
}
