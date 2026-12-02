package cn.lemonit.galaxy.app

import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.GalaxyException
import cn.lemonit.galaxy.core.bridge.QrScanInfo
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.getAndUpdate
import kotlinx.coroutines.launch
import java.net.URLDecoder

/**
 * 扫码登录二维码 / 链接：`lemongalaxy://login?v=1&s=<服务器地址>&t=<票据>&k=<一次性密钥>`（真正的校验在内核 qr_scan）。
 * 管理后台的服务器地址码 `lemongalaxy://login?server=<地址>` 前缀相同，但不是登录二维码（见 AccountController.parseScanned）。
 */
object QrLink {
    const val PREFIX = "lemongalaxy://login?"

    /** 以 lemongalaxy://login? 开头（不分大小写）就返回去掉首尾空白、前缀统一成小写的文字，否则 null。 */
    fun link(raw: String): String? {
        val t = raw.trim()
        if (t.length < PREFIX.length || !t.regionMatches(0, PREFIX, 0, PREFIX.length, ignoreCase = true)) return null
        return PREFIX + t.substring(PREFIX.length)
    }

    /** 是登录二维码（s、t、k 都有值）就返回交给内核的文字，否则 null。扫码页只认这种码，别的码提示后接着扫。 */
    fun normalized(raw: String): String? {
        val text = link(raw) ?: return null
        val keys = params(text).filterValues { it.isNotEmpty() }.keys
        return text.takeIf { keys.containsAll(listOf("s", "t", "k")) }
    }

    fun isLoginCode(raw: String): Boolean = normalized(raw) != null

    /** 二维码里的服务器地址（s 参数，host:port#sha256-指纹）。 */
    fun server(text: String): String? {
        val v = params(link(text) ?: return null)["s"] ?: return null
        return runCatching { URLDecoder.decode(v, "UTF-8") }.getOrNull()?.takeIf { it.isNotEmpty() }
    }

    /** 查询参数（不解码）。 */
    private fun params(text: String): Map<String, String> =
        text.substringAfter('?', "").split('&').mapNotNull { kv ->
            val i = kv.indexOf('=')
            if (i <= 0) null else kv.substring(0, i) to kv.substring(i + 1)
        }.toMap()

    /** 服务器地址去掉证书指纹，给人看。 */
    fun hostPort(address: String): String = address.substringBefore('#')
}

/** 扫码登录出错的原因（界面按应用内语言转成文字）。 */
sealed class QrProblem {
    /** 码本身有问题（不是登录码、过期、用过、别的服务器）：扫码页记下它，再对准只重复提示、不再问服务器。 */
    open val badCode: Boolean get() = true

    data object NotLoginCode : QrProblem()
    data object Expired : QrProblem()

    /** 两边都是 host:port（不含证书指纹）。 */
    data class OtherServer(val qrServer: String, val myServer: String) : QrProblem()

    /** 内核 / 服务器给的文字（已按语言）；网络等问题 [badCode] 为假，稍后可以再扫同一个码。 */
    data class Other(val message: String, override val badCode: Boolean = false) : QrProblem()
}

sealed class QrConfirmState {
    data object Idle : QrConfirmState()

    /** 正在向服务器查是哪台设备要登录 */
    data object Checking : QrConfirmState()
    data class Ready(val info: QrScanInfo) : QrConfirmState()
    data class Approving(val info: QrScanInfo) : QrConfirmState()
    data class Failed(val problem: QrProblem) : QrConfirmState()
}

/**
 * 扫码登录，手机一侧：扫到（或系统相机 / 浏览器打开）登录二维码后查是哪台设备要登录，用户确认或取消。
 * 离开确认页没有点确认就当作取消（那台设备显示「已在手机上取消」）。
 */
class QrLoginController(
    private val client: GalaxyClientInterface,
    private val scope: CoroutineScope,
) {
    private val _state = MutableStateFlow<QrConfirmState>(QrConfirmState.Idle)
    val state: StateFlow<QrConfirmState> = _state.asStateFlow()

    /**
     * 系统相机 / 浏览器打开的 lemongalaxy://login? 链接，等界面接手：已登录时登录二维码进确认页；
     * 未登录时登录二维码提示先登录，管理后台的服务器地址码填进登录页。
     */
    private val _pendingLink = MutableStateFlow<String?>(null)
    val pendingLink: StateFlow<String?> = _pendingLink.asStateFlow()

    /** 每次扫码或离开加一：晚到的结果不再改界面。 */
    private var generation = 0

    fun offerLink(text: String) {
        QrLink.link(text)?.let { _pendingLink.value = it }
    }

    fun takeLink(): String? = _pendingLink.getAndUpdate { null }

    /** 查是哪台设备要登录（那台设备随即显示「已扫码」）。返回这次查询的标记（给 [leave] 用）。 */
    fun inspect(text: String): Int {
        val gen = ++generation
        _state.value = QrConfirmState.Checking
        val code = QrLink.normalized(text) ?: text.trim()
        scope.launch {
            val result = runCatching { client.qrScan(code) }
            if (gen != generation) {
                // 查的时候用户已经离开：那台设备已显示「已扫码」，替用户取消（期间没有扫新的码才取消，免得取消掉新的）
                if (result.isSuccess && _state.value == QrConfirmState.Idle) runCatching { client.qrReject() }
                return@launch
            }
            _state.value = result.fold({ QrConfirmState.Ready(it) }, { QrConfirmState.Failed(problemOf(it, text)) })
        }
        return gen
    }

    /** 确认登录；成功后 [onDone]（提示并返回）。 */
    fun approve(onDone: () -> Unit) {
        val s = _state.value as? QrConfirmState.Ready ?: return
        val approving = QrConfirmState.Approving(s.info)
        _state.value = approving
        scope.launch {
            val r = runCatching { client.qrApprove() }
            if (_state.value != approving) return@launch
            r.fold(
                {
                    _state.value = QrConfirmState.Idle
                    onDone()
                },
                { _state.value = QrConfirmState.Failed(problemOf(it, null)) },
            )
        }
    }

    /**
     * 点「取消」或离开确认页：还没确认的请求告诉服务器取消。正在确认时不打断。
     * 带 [token]（[inspect] 的返回值）时只在那次查询仍是当前这次时才离开，免得扫码页关闭时取消掉之后从链接打开的请求。
     */
    fun leave(token: Int? = null) {
        if (token != null && token != generation) return
        val s = _state.value
        if (s is QrConfirmState.Approving) return
        generation++
        _state.value = QrConfirmState.Idle
        if (s is QrConfirmState.Ready) scope.launch { runCatching { client.qrReject() } }
    }

    /** 退出登录 / 会话被撤销时清掉。 */
    fun reset() {
        generation++
        _state.value = QrConfirmState.Idle
        _pendingLink.value = null
    }

    internal fun problemOf(e: Throwable, text: String?): QrProblem {
        val code = (e as? GalaxyException.Auth)?.code
        return when (code) {
            "qr_invalid" -> QrProblem.NotLoginCode
            "qr_expired" -> QrProblem.Expired
            "qr_other_server" -> {
                val qr = text?.let(QrLink::server)?.let(QrLink::hostPort)
                val mine = runCatching { client.server()?.address }.getOrNull()?.let(QrLink::hostPort)
                if (qr != null && mine != null) QrProblem.OtherServer(qr, mine) else QrProblem.Other(e.userMessage())
            }
            else -> QrProblem.Other(e.userMessage(), badCode = code?.startsWith("qr_") == true)
        }
    }
}
