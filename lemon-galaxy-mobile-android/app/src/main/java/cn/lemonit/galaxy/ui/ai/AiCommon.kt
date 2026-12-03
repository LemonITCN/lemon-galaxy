package cn.lemonit.galaxy.ui.ai

import android.graphics.BitmapFactory
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.DateGroup
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.ContextRef
import cn.lemonit.galaxy.core.bridge.ContextRefKind
import cn.lemonit.galaxy.core.bridge.ImageData
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.RiskLevel
import cn.lemonit.galaxy.ui.components.platformIcon
import cn.lemonit.galaxy.ui.components.SshIcon
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy

fun modeLabel(m: AiMode): Int = when (m) {
    AiMode.OFF -> R.string.mode_off
    AiMode.READ_ONLY -> R.string.mode_read_only
    AiMode.CONFIRM_ALL -> R.string.mode_confirm_all
    AiMode.CONFIRM_DANGEROUS -> R.string.mode_confirm_dangerous
    AiMode.FULL_TRUST -> R.string.mode_full_trust
}

fun modeIcon(m: AiMode): ImageVector = when (m) {
    AiMode.OFF, AiMode.READ_ONLY -> Lucide.Eye
    AiMode.CONFIRM_ALL -> Lucide.ListChecks
    AiMode.CONFIRM_DANGEROUS -> Lucide.ShieldCheck
    AiMode.FULL_TRUST -> Lucide.LockOpen
}

@Composable
fun riskColor(r: RiskLevel): Color = when (r) {
    RiskLevel.READ -> Galaxy.colors.riskRead
    RiskLevel.NORMAL -> Galaxy.colors.riskNormal
    RiskLevel.DANGEROUS -> Galaxy.colors.riskDangerous
    RiskLevel.UNKNOWN -> Galaxy.colors.riskUnknown
    RiskLevel.FORBIDDEN -> Galaxy.colors.riskForbidden
}

fun riskLabel(r: RiskLevel): Int = when (r) {
    RiskLevel.READ -> R.string.risk_read
    RiskLevel.NORMAL -> R.string.risk_normal
    RiskLevel.DANGEROUS -> R.string.risk_dangerous
    RiskLevel.UNKNOWN -> R.string.risk_unknown
    RiskLevel.FORBIDDEN -> R.string.risk_forbidden
}

/** 工具的显示名与图标。 */
fun toolInfo(tool: String): Pair<Int?, ImageVector> = when (tool) {
    "run_command" -> R.string.tool_run_command to Lucide.SquareTerminal
    "terminal_open", "terminal_send", "terminal_read", "terminal_close" -> R.string.tool_terminal to Lucide.Terminal
    "read_file" -> R.string.tool_read_file to Lucide.FileText
    "write_file" -> R.string.tool_write_file to Lucide.SquarePen
    "edit_file" -> R.string.tool_edit_file to Lucide.PencilLine
    "list_dir" -> R.string.tool_list_dir to Lucide.FolderOpen
    "search_files" -> R.string.tool_search_files to Lucide.Search
    "upload_file", "download_file" -> R.string.tool_transfer to Lucide.ArrowUpDown
    "screenshot" -> R.string.tool_screenshot to Lucide.Scan
    "ui_tree" -> R.string.tool_ui_tree to Lucide.Workflow
    "mouse" -> R.string.tool_mouse to Lucide.MousePointerClick
    "keyboard" -> R.string.tool_keyboard to Lucide.Keyboard
    "wait" -> R.string.tool_wait to Lucide.Hourglass
    "use_target" -> R.string.tool_use_target to Lucide.Link
    "list_devices" -> R.string.tool_list_devices to Lucide.Server
    "list_snippets" -> R.string.tool_list_snippets to Lucide.Code
    "list_port_forwards" -> R.string.tool_list_port_forwards to Lucide.ArrowLeftRight
    "recent_activity" -> R.string.tool_recent_activity to Lucide.History
    "use_app" -> R.string.tool_use_app to Lucide.AppWindowMac
    "app_list" -> R.string.tool_app_list to Lucide.AppWindowMac
    "app_state" -> R.string.tool_app_state to Lucide.AppWindowMac
    "app_click" -> R.string.tool_app_click to Lucide.AppWindowMac
    "app_set_value" -> R.string.tool_app_set_value to Lucide.AppWindowMac
    "app_type" -> R.string.tool_app_type to Lucide.AppWindowMac
    "app_key" -> R.string.tool_app_key to Lucide.AppWindowMac
    "app_scroll" -> R.string.tool_app_scroll to Lucide.AppWindowMac
    "app_action" -> R.string.tool_app_action to Lucide.AppWindowMac
    "app_open" -> R.string.tool_app_open to Lucide.AppWindowMac
    "web_fetch" -> R.string.tool_web_fetch to Lucide.Globe
    "system_info" -> R.string.tool_system_info to Lucide.Cpu
    "update_plan" -> R.string.tool_update_plan to Lucide.ListChecks
    else -> null to Lucide.Wrench
}

/** 引用标签的图标。[platform] 为设备的平台（查不到时用通用电脑图标）。 */
fun refIcon(ref: ContextRef, platform: Platform?): ImageVector = when (ref.kind) {
    ContextRefKind.DEVICE -> platform?.let(::platformIcon) ?: Lucide.Monitor
    ContextRefKind.SSH_HOST -> SshIcon
    ContextRefKind.FILE -> Lucide.FileText
    ContextRefKind.FOLDER -> Lucide.Folder
    ContextRefKind.SNIPPET -> Lucide.Code
    ContextRefKind.PORT_FORWARD -> Lucide.ArrowLeftRight
    ContextRefKind.ACTIVITY -> Lucide.History
}

fun dateGroupLabel(g: DateGroup): Int = when (g) {
    DateGroup.TODAY -> R.string.ai_group_today
    DateGroup.YESTERDAY -> R.string.ai_group_yesterday
    DateGroup.LAST_7_DAYS -> R.string.ai_group_week
    DateGroup.EARLIER -> R.string.ai_group_earlier
}

@Composable
fun rememberBitmap(img: ImageData?): ImageBitmap? = remember(img) {
    img?.let { runCatching { BitmapFactory.decodeByteArray(it.data, 0, it.data.size)?.asImageBitmap() }.getOrNull() }
}
