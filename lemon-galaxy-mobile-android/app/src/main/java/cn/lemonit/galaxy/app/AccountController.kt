package cn.lemonit.galaxy.app

import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.LoginResult
import cn.lemonit.galaxy.core.bridge.ServerInfo
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.core.bridge.TotpSetup
import cn.lemonit.galaxy.core.bridge.UserInfo
import cn.lemonit.galaxy.data.AppSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** 登录流程的步骤。 */
enum class LoginStep { CREDENTIALS, TOTP, CHANGE_PASSWORD }

/** 设置页「两步验证」一节读到的验证器列表：读取中 / 读到了 / 读失败（显示错误与重试，不整页报错）。 */
sealed interface TotpListState {
    data object Loading : TotpListState
    data class Loaded(val authenticators: List<TotpAuthenticator>) : TotpListState
    data class Failed(val message: String) : TotpListState
}

data class LoginUiState(
    val server: String = "",
    val username: String = "",
    val password: String = "",
    val totp: String = "",
    val newPassword: String = "",
    val confirmPassword: String = "",
    val step: LoginStep = LoginStep.CREDENTIALS,
    val busy: Boolean = false,
    val error: String? = null,
)

/** 账号会话：启动恢复、登录三步、改密码、两步验证、退出。 */
class AccountController(
    private val client: GalaxyClientInterface,
    private val settings: AppSettings,
    private val scope: CoroutineScope,
) {
    private val _clientState = MutableStateFlow(client.state())
    val clientState: StateFlow<ClientState> = _clientState.asStateFlow()

    private val _user = MutableStateFlow<UserInfo?>(null)
    val user: StateFlow<UserInfo?> = _user.asStateFlow()
    private val _server = MutableStateFlow<ServerInfo?>(null)
    val server: StateFlow<ServerInfo?> = _server.asStateFlow()

    /** 已进入主界面（登录成功或恢复成功）。 */
    private val _signedIn = MutableStateFlow(false)
    val signedIn: StateFlow<Boolean> = _signedIn.asStateFlow()

    private val _login = MutableStateFlow(
        LoginUiState(server = settings.prefs.value.lastServer, username = settings.prefs.value.lastUsername),
    )
    val login: StateFlow<LoginUiState> = _login.asStateFlow()

    private val _totpEnabled = MutableStateFlow<Boolean?>(null)
    val totpEnabled: StateFlow<Boolean?> = _totpEnabled.asStateFlow()

    private val _totpList = MutableStateFlow<TotpListState>(TotpListState.Loading)
    val totpList: StateFlow<TotpListState> = _totpList.asStateFlow()

    fun onClientState(state: ClientState) {
        _clientState.value = state
    }

    fun onSessionRevoked() {
        _signedIn.value = false
        _login.update { it.copy(step = LoginStep.CREDENTIALS, password = "", busy = false) }
    }

    /** 启动时用本地保存的会话恢复登录。 */
    fun restore(): Boolean {
        val ok = runCatching { client.restore() }.getOrDefault(false)
        if (ok) enterMain()
        return ok
    }

    private fun enterMain() {
        _user.value = client.currentUser()
        _server.value = client.server()
        _signedIn.value = true
        _totpEnabled.value = client.currentUser()?.totpEnabled
        // 换了账号：不沿用上一个账号的验证器列表
        _totpList.value = TotpListState.Loading
    }

    fun edit(block: (LoginUiState) -> LoginUiState) = _login.update { block(it).copy(error = null) }

    fun submitCredentials() = run {
        val s = _login.value
        when (client.login(s.server.trim(), s.username.trim(), s.password, null)) {
            LoginResult.SUCCESS -> success()
            LoginResult.NEED_TOTP -> _login.update { it.copy(step = LoginStep.TOTP, totp = "") }
            LoginResult.MUST_CHANGE_PASSWORD -> _login.update { it.copy(step = LoginStep.CHANGE_PASSWORD) }
        }
    }

    fun submitTotp() = run {
        val s = _login.value
        when (client.login(s.server.trim(), s.username.trim(), s.password, s.totp.trim())) {
            LoginResult.SUCCESS -> success()
            LoginResult.MUST_CHANGE_PASSWORD -> _login.update { it.copy(step = LoginStep.CHANGE_PASSWORD) }
            LoginResult.NEED_TOTP -> _login.update { it.copy(totp = "") }
        }
    }

    fun submitNewPassword() = run {
        client.completeFirstLogin(_login.value.newPassword)
        success()
    }

    fun backToCredentials() = _login.update { it.copy(step = LoginStep.CREDENTIALS, totp = "", newPassword = "", confirmPassword = "", error = null) }

    private fun success() {
        val s = _login.value
        settings.update { it.copy(lastServer = s.server.trim(), lastUsername = s.username.trim()) }
        _login.update { it.copy(password = "", totp = "", newPassword = "", confirmPassword = "", step = LoginStep.CREDENTIALS) }
        enterMain()
    }

    private fun run(block: suspend () -> Unit) {
        if (_login.value.busy) return
        _login.update { it.copy(busy = true, error = null) }
        scope.launch {
            try {
                block()
                _login.update { it.copy(busy = false) }
            } catch (e: Exception) {
                _login.update { it.copy(busy = false, error = e.userMessage()) }
            }
        }
    }

    fun logout(onDone: () -> Unit = {}) {
        scope.launch {
            runCatching { client.logout() }
            _signedIn.value = false
            _user.value = null
            onDone()
        }
    }

    suspend fun changePassword(old: String, new: String, totp: String?) = client.changePassword(old, new, totp)

    suspend fun totpSetup(): TotpSetup = client.totpSetup()

    /** 打开设置页（或回到这一页）时刷新验证器列表；已有数据时刷新期间保留旧列表，不闪成读取中。 */
    fun refreshTotp() {
        if (_totpList.value !is TotpListState.Loaded) _totpList.value = TotpListState.Loading
        scope.launch { loadTotp() }
    }

    private suspend fun loadTotp() {
        try {
            val list = client.totpList()
            _totpList.value = TotpListState.Loaded(list)
            syncTotpEnabled(list.isNotEmpty())
        } catch (e: Exception) {
            if (_totpList.value !is TotpListState.Loaded) _totpList.value = TotpListState.Failed(e.userMessage())
        }
    }

    private fun syncTotpEnabled(on: Boolean) {
        _totpEnabled.value = on
        _user.value = client.currentUser() ?: _user.value?.copy(totpEnabled = on)
    }

    /** 添加一个验证器（第一次开启时 [currentCode] 为空）。成功后刷新列表与状态。 */
    suspend fun totpAdd(code: String, name: String?, currentCode: String?) {
        client.totpAdd(code, name?.trim()?.takeIf { it.isNotEmpty() }, currentCode?.takeIf { it.isNotEmpty() })
        syncTotpEnabled(true)
        loadTotp()
    }

    /** 删除一个验证器（删掉最后一个就关闭了两步验证）。成功后刷新列表与状态。 */
    suspend fun totpRemove(id: Long, code: String) {
        client.totpRemove(id, code)
        loadTotp()
        if (_totpList.value !is TotpListState.Loaded) syncTotpEnabled(client.currentUser()?.totpEnabled ?: true)
    }

    suspend fun totpDisable(code: String) {
        client.totpDisable(code)
        syncTotpEnabled(false)
        _totpList.value = TotpListState.Loaded(emptyList())
    }

    companion object {
        /** 服务器地址格式：host:port#sha256-指纹（host 可以是域名、IPv4 或 [IPv6]）。 */
        private val SERVER_RE = Regex("^(\\[[0-9A-Fa-f:.]+]|[A-Za-z0-9.-]+):(\\d{1,5})#sha256-[A-Za-z0-9+/_=-]{8,}$")

        fun isValidServer(s: String): Boolean {
            val m = SERVER_RE.matchEntire(s.trim()) ?: return false
            val port = m.groupValues[2].toIntOrNull() ?: return false
            return port in 1..65535
        }

        /** 扫码结果：允许直接是地址，或 lemongalaxy://login?server=<地址> 形式。 */
        fun parseScanned(raw: String): String? {
            val t = raw.trim()
            if (isValidServer(t)) return t
            val q = runCatching { android.net.Uri.parse(t) }.getOrNull() ?: return null
            if (q.scheme == "lemongalaxy") {
                val s = q.getQueryParameter("server") ?: return null
                return s.takeIf { isValidServer(it) }
            }
            return null
        }
    }
}
