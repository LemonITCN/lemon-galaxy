package cn.lemonit.galaxy.app

import android.content.Context
import cn.lemonit.galaxy.core.CoreProvider
import cn.lemonit.galaxy.core.bridge.ClientListener
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.GalaxyCore
import cn.lemonit.galaxy.core.bridge.SecureStore
import cn.lemonit.galaxy.core.platform.AndroidSecureStore
import cn.lemonit.galaxy.data.AppSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch

/**
 * 应用级依赖：内核、账号、各功能的控制器。界面只从这里拿东西，不直接接触具体内核实现。
 */
class AppContainer(
    val appContext: Context?,
    val core: GalaxyCore,
    store: SecureStore,
    val settings: AppSettings,
) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _messages = MutableSharedFlow<ToastMessage>(extraBufferCapacity = 8)
    /** 一次性提示（顶部提示条；[ToastMessage.error] 为真时显示红色叹号、停留更久）。 */
    val messages: SharedFlow<ToastMessage> = _messages.asSharedFlow()
    fun toast(text: String, error: Boolean = false) {
        if (text.isNotEmpty()) _messages.tryEmit(ToastMessage(text, error))
    }

    /** 出错提示（与 iOS 端 showError 一致）。 */
    fun toastError(text: String) = toast(text, error = true)

    val prompts = SecretPromptBroker()

    private val listener = object : ClientListener {
        override fun onState(state: ClientState) {
            scope.launch { account.onClientState(state) }
        }

        override fun onDevicesChanged() {
            scope.launch { hosts.reload() }
        }

        override fun onVaultChanged() {
            scope.launch { hosts.reload() }
        }

        override fun onSessionRevoked() {
            scope.launch {
                rdp.closeAll()
                connections.disconnectAll()
                terminals.closeAll()
                upgrades.clear()
                qr.reset()
                account.onSessionRevoked()
                appContext?.getString(cn.lemonit.galaxy.R.string.session_revoked)?.let(::toastError)
            }
        }
    }

    val client: GalaxyClientInterface = core.newGalaxyClient(store, listener)
    val account = AccountController(client, settings, scope)
    val hosts = HostsController(client, scope, ::toastError)
    /** 远程升级被控端：完成后刷新设备列表（新版本号、可升级标记）。 */
    val upgrades = DeviceUpgradeController(client, scope, afterFinish = { hosts.refresh() })
    val connections = ConnectionManager(client, prompts)
    val terminals = TerminalController(scope, connections, appContext) { hosts.data.value.targetName(it) }
    val transfers = TransferManager(appContext, scope, connections)
    val rdp = RdpController(client, scope, appContext, ::toastError)
    /** 远程桌面悬浮话筒的本机语音识别（模型第一次用时下载） */
    val voice = cn.lemonit.galaxy.app.voice.VoiceInputController(client, appContext, mock = core is cn.lemonit.galaxy.core.mock.MockCore)
    val updates = UpdateController(client, scope, appContext, currentVersion = {
        appContext?.let { c -> runCatching { c.packageManager.getPackageInfo(c.packageName, 0).versionName }.getOrNull() } ?: "0.0.0"
    }, toast = ::toast, toastError = ::toastError)
    val agents = AgentController(client, scope, defaultMode = { settings.prefs.value.defaultAiMode })
    /** 扫码登录：手机确认别的设备登录。 */
    val qr = QrLoginController(client, scope)

    init {
        cn.lemonit.galaxy.core.platform.LanDiscovery.onDiscoveryChanged = { active -> runCatching { client.setLanDiscovery(active) } }
    }

    /** 界面语言变化时同步给内核（影响内核返回的错误文字）。 */
    fun setCoreLocale(zh: Boolean) {
        runCatching { core.coreSetLocale(if (zh) "zh-CN" else "en") }
    }

    fun onSignedIn() {
        hosts.reload()
        hosts.refresh()
        agents.loadModels()
        agents.refreshList()
    }

    fun signOut() {
        rdp.closeAll()
        terminals.closeAll()
        connections.disconnectAll()
        upgrades.clear()
        qr.reset()
        account.logout()
    }

    companion object {
        fun create(context: Context): AppContainer {
            val app = context.applicationContext
            return AppContainer(app, CoreProvider.get(app), AndroidSecureStore(app), AppSettings.create(app))
        }
    }
}

/** 顶部提示条的一条消息。 */
data class ToastMessage(val text: String, val error: Boolean = false)
