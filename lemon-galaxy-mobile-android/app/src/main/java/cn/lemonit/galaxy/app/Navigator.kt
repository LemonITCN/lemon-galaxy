package cn.lemonit.galaxy.app

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue

enum class Tab { HOSTS, AI, SETTINGS }

/** 设置的二级页（与 iOS 端同一组、同一顺序）。 */
enum class SettingsPage { ACCOUNT, APPEARANCE, TERMINAL, LANGUAGE, REMOTE, AI, PRIVACY, ABOUT }

/** 主界面上压栈打开的页面。手机上全屏覆盖，平板横屏时显示在右侧详情栏（远程桌面始终全屏）。 */
sealed class Route {
    data class Terminal(val target: TargetRef?) : Route()
    data class Files(val target: TargetRef) : Route()
    data class FileEditor(val target: TargetRef, val path: String) : Route()
    data class Remote(val deviceId: String) : Route()
    data class Conversation(val id: String) : Route()
    data class NewConversation(val target: TargetRef?) : Route()
    data class EditEntry(val kind: EntryKind, val id: String?, val folderId: String?) : Route()

    /** 凭据 / 片段 / 已知主机（设备与主机页右上角「更多」里进） */
    data class Vault(val kind: cn.lemonit.galaxy.ui.hosts.VaultKind) : Route()

    /** 全部上传下载（文件页右上角「传输」、设置里「传输记录」进） */
    data object Transfers : Route()
    data object Licenses : Route()

    /** 设置的二级页：手机上压栈打开，平板横屏时显示在右栏。 */
    data class Settings(val page: SettingsPage) : Route()

    /** 扫一扫（相机全屏） */
    data object QrScan : Route()

    /** 扫码登录确认页（内容在 AppContainer.qr） */
    data object QrConfirm : Route()

    val fullscreen: Boolean get() = this is Remote || this is QrScan
}

enum class EntryKind { SSH, RDP, CREDENTIAL, SNIPPET, DEVICE }

class Navigator(initialTab: Tab = Tab.HOSTS) {
    var tab by mutableStateOf(initialTab)
    val stack = mutableStateListOf<Route>()
    val top: Route? get() = stack.lastOrNull()

    fun push(route: Route) {
        // 同一个页面不重复压栈
        if (stack.lastOrNull() == route) return
        stack.add(route)
    }

    fun pop(): Boolean {
        if (stack.isEmpty()) return false
        stack.removeAt(stack.lastIndex)
        return true
    }

    fun replace(route: Route) {
        if (stack.isNotEmpty()) stack.removeAt(stack.lastIndex)
        stack.add(route)
    }

    fun selectTab(t: Tab) {
        tab = t
        stack.clear()
    }

    fun reset() {
        stack.clear()
        tab = Tab.HOSTS
    }
}
