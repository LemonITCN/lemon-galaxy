package cn.lemonit.galaxy.app

import cn.lemonit.galaxy.core.bridge.DeviceInfo
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.DeviceUpdateInfo
import cn.lemonit.galaxy.core.bridge.DeviceUpdateStage
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.UpgradeListener
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** 一台被控端的远程升级进度（设备详情里就地显示，列表里标「升级中」）。 */
sealed class DeviceUpgrade {
    /** 已点「升级被控端」，内核正在连对方发请求；[version] 是服务器报的新版本（可能为空）。 */
    data class Requesting(val version: String) : DeviceUpgrade()

    /** 对方开始升级到 [version]（下载、核对、安装）；[detail] 是对方报的进度（「正在下载 3.2 / 8.0 MB（40%，85 KB/s）」）。 */
    data class Installing(val version: String, val detail: String? = null) : DeviceUpgrade()

    /** 对方已断开，正在替换、重启。 */
    data class Restarting(val version: String) : DeviceUpgrade()

    /** 对方以 [version] 重新上线；[alreadyLatest] 为真表示对方本来就是最新，没有升级。 */
    data class Done(val version: String, val alreadyLatest: Boolean) : DeviceUpgrade()

    /** 失败，[reason] 是内核给的原因（已本地化）。 */
    data class Failed(val reason: String) : DeviceUpgrade()

    val running: Boolean get() = this is Requesting || this is Installing || this is Restarting

    /** 详情里显示的进度：升级完成后服务器又报了更新的版本时，按「有新版本」显示，不再停在上次的结果上。 */
    fun shownFor(d: DeviceInfo): DeviceUpgrade? =
        if (this is Done && !alreadyLatest && d.updateVersion.isNotEmpty() && d.updateVersion != version) null else this
}

/** 设备列表里标题旁的小标记（[RemoteUpgrade.badge]）。 */
sealed class UpgradeBadgeKind {
    /** 升级中；下载中且知道总大小时带百分比（「升级中 40%」） */
    data class Busy(val percent: Int?) : UpgradeBadgeKind()
    data object Restarting : UpgradeBadgeKind()
    data object Done : UpgradeBadgeKind()
    data object Failed : UpgradeBadgeKind()

    /** 有新版本（「可升级」） */
    data object Available : UpgradeBadgeKind()
}

/** 升级进度那一行的补充文字（[RemoteUpgrade.detail]）：[etaSecs] 不为 0 时界面再接「约剩 x」。 */
data class UpgradeDetail(val text: String, val etaSecs: Long = 0)

/** 哪些设备能远程升级，以及界面上显示的升级状态。 */
object RemoteUpgrade {
    /** 升级的几步：下载 → 安装 → 重启 → 以新版本上线（[step] 为 4 时全部做完）。 */
    const val STEPS = 4

    /** 「已升级」只显示这么久（与内核对服务器报的完成状态一致：60 秒后不再给界面）。 */
    const val DONE_SHOWN_MS = 60_000L

    /**
     * 本机跟踪的结果到期了没有：完成（[DeviceUpgrade.Done]）在 [finishedAtMs] 之后 [shownMs] 就不再显示；
     * 失败与进行中不过期。
     */
    fun localExpired(s: DeviceUpgrade?, finishedAtMs: Long?, nowMs: Long, shownMs: Long = DONE_SHOWN_MS): Boolean =
        s is DeviceUpgrade.Done && finishedAtMs != null && nowMs - finishedAtMs >= shownMs

    /** 服务器状态里还在下载、安装的几个阶段（不含重启：那时只显示「正在重启」）。 */
    private val DeviceUpdateInfo.active: Boolean
        get() = stage == DeviceUpdateStage.CHECKING || stage == DeviceUpdateStage.DOWNLOADING || stage == DeviceUpdateStage.INSTALLING

    /**
     * 给界面看的升级状态：被控端经服务器报的 [DeviceInfo.updateState]（谁发起的都有，关掉页面、重开程序都还在）优先，
     * 没有时用本机发起后自己跟踪的 [local]（老服务器 / 老被控端没有服务器状态时就靠它）。
     * 服务器报的是已完成 / 失败、本机这一轮还在进行中时照本机的（服务器那条是上一轮的结果）。
     * 升级完成后服务器又报了更新的版本时按「有新版本」显示（[DeviceUpgrade.shownFor]）。
     */
    fun shown(d: DeviceInfo, local: DeviceUpgrade?): DeviceUpgrade? {
        val s = d.updateState ?: return local?.shownFor(d)
        val merged = when (s.stage) {
            DeviceUpdateStage.CHECKING, DeviceUpdateStage.DOWNLOADING, DeviceUpdateStage.INSTALLING -> DeviceUpgrade.Installing(s.version)
            DeviceUpdateStage.RESTARTING -> DeviceUpgrade.Restarting(s.version)
            DeviceUpdateStage.DONE, DeviceUpdateStage.FAILED -> when {
                local?.running == true -> local
                s.stage == DeviceUpdateStage.DONE -> DeviceUpgrade.Done(s.version, alreadyLatest = false)
                else -> DeviceUpgrade.Failed(s.error.ifEmpty { s.text })
            }
        }
        return merged.shownFor(d)
    }

    /**
     * 列表上的小标记：下载中且知道总大小「升级中 40%」，其他进行中「升级中」，重启中「正在重启」，
     * 完成「已升级」，失败「升级失败」，否则有新版本「可升级」；都不是时为空。[shown] 是 [shown] 的结果。
     */
    fun badge(d: DeviceInfo, shown: DeviceUpgrade?): UpgradeBadgeKind? = when {
        shown is DeviceUpgrade.Requesting || shown is DeviceUpgrade.Installing -> UpgradeBadgeKind.Busy(percent(d))
        shown is DeviceUpgrade.Restarting -> UpgradeBadgeKind.Restarting
        shown is DeviceUpgrade.Done && !shown.alreadyLatest -> UpgradeBadgeKind.Done
        shown is DeviceUpgrade.Failed -> UpgradeBadgeKind.Failed
        available(d) -> UpgradeBadgeKind.Available
        else -> null
    }

    /** 下载进度百分比（服务器报的下载中且知道总大小时），否则为空。 */
    fun percent(d: DeviceInfo): Int? = progress(d)?.let { (it * 100).toInt().coerceIn(0, 100) }

    /** 下载进度 0~1（服务器报的下载中且知道总大小时，详情里画进度条），否则为空。 */
    fun progress(d: DeviceInfo): Float? {
        val s = d.updateState ?: return null
        if (s.stage != DeviceUpdateStage.DOWNLOADING || s.total == 0uL) return null
        return (minOf(s.done, s.total).toDouble() / s.total.toDouble()).toFloat()
    }

    /**
     * 四步里当前到第几步（0 起：0 下载、1 安装、2 重启、3 以新版本上线；4 全部做完）。
     * 服务器状态在进行中时按它（检查、下载 = 第 1 步，安装 = 第 2 步，重启 = 第 3 步），否则按 [shown]。
     */
    fun step(d: DeviceInfo, shown: DeviceUpgrade?): Int {
        val s = d.updateState
        if (s != null && (s.active || s.stage == DeviceUpdateStage.RESTARTING)) {
            return when (s.stage) {
                DeviceUpdateStage.INSTALLING -> 1
                DeviceUpdateStage.RESTARTING -> 2
                else -> 0
            }
        }
        return when (shown) {
            is DeviceUpgrade.Restarting -> 2
            is DeviceUpgrade.Done -> STEPS
            else -> 0
        }
    }

    /**
     * 进度那一行的补充（下载多少、速度、剩余时间）：服务器状态在下载、安装时用它给的一行文字与剩余秒数，
     * 否则用本机跟踪时对方报的（[DeviceUpgrade.Installing.detail]）。
     */
    fun detail(d: DeviceInfo, shown: DeviceUpgrade?): UpgradeDetail? {
        val s = d.updateState
        if (s != null && s.active) return s.text.takeIf { it.isNotEmpty() }?.let { UpgradeDetail(it, s.etaSecs.toLong()) }
        return (shown as? DeviceUpgrade.Installing)?.detail?.takeIf { it.isNotEmpty() }?.let { UpgradeDetail(it) }
    }

    /** 剩余时间按分钟还是秒显示：不到一分钟按秒，否则按分钟向上取整。返回（数值, 是否按分钟）。 */
    fun eta(secs: Long): Pair<Long, Boolean> = if (secs < 60) secs to false else (secs + 59) / 60 to true

    /**
     * 能被控的设备：纯被控端（Windows / macOS / Linux 的 worker），或带「本机被控」的 macOS 客户端。
     * 本机、手机、Windows 客户端（不被控）都不算。
     */
    fun controllable(d: DeviceInfo): Boolean =
        !d.isSelf && (d.kind == DeviceKind.WORKER || (d.kind == DeviceKind.CONTROL && d.platform == Platform.MACOS))

    /** 列表里标「可升级」：能被控且服务器上有新版本。 */
    fun available(d: DeviceInfo): Boolean = controllable(d) && d.updateVersion.isNotEmpty()

    /**
     * 详情里的「检查更新」能不能点：能被控、设备在线、不在进行中（不管谁发起的：本机跟踪的 [local] 或服务器报的状态）。
     * 不看服务器有没有镜像到新版本：对方自己会同时问服务器与官网。
     */
    fun canStart(d: DeviceInfo, local: DeviceUpgrade?): Boolean {
        val state = shown(d, local)
        return controllable(d) && d.online && state?.running != true
    }
}

/**
 * 远程升级被控端（ffi.md 5.0 upgradeDevice）。点了直接交给内核，不再确认；进度按设备记在这里，
 * 关掉详情再打开仍能看到。内核回调在内核线程，这里切回 [scope]（主线程）再改状态；结束后 [afterFinish] 刷新设备列表。
 * 完成（[DeviceUpgrade.Done]）记下完成时刻，[doneShownMs] 后清掉（[states] 随之更新，界面不再标「已升级」）；失败一直留着。
 */
class DeviceUpgradeController(
    private val client: GalaxyClientInterface,
    private val scope: CoroutineScope,
    private val doneShownMs: Long = RemoteUpgrade.DONE_SHOWN_MS,
    private val now: () -> Long = System::currentTimeMillis,
    private val afterFinish: () -> Unit,
) {
    private val _states = MutableStateFlow<Map<String, DeviceUpgrade>>(emptyMap())
    val states: StateFlow<Map<String, DeviceUpgrade>> = _states.asStateFlow()

    /** 每台设备当前这一轮升级的编号：退出登录或重新开始后，上一轮迟到的回调不再改界面。 */
    private val rounds = HashMap<String, Long>()
    private var nextRound = 0L

    /** 本机跟踪到完成的时刻（设备 id → 毫秒）。 */
    private val doneAt = HashMap<String, Long>()

    fun state(deviceId: String): DeviceUpgrade? = _states.value[deviceId]

    /** 点「升级被控端」。同一台正在升级时（本机发起的，或服务器报着别处发起的还在进行）忽略。 */
    fun upgrade(device: DeviceInfo) {
        val id = device.id
        if (state(id)?.running == true || RemoteUpgrade.shown(device, state(id))?.running == true) return
        val round = synchronized(rounds) { (++nextRound).also { rounds[id] = it } }
        set(id, DeviceUpgrade.Requesting(device.updateVersion))
        val listener = object : UpgradeListener {
            override fun onStarted(version: String) = post(id, round) { set(id, DeviceUpgrade.Installing(version)) }

            override fun onProgress(text: String) = post(id, round) {
                (state(id) as? DeviceUpgrade.Installing)?.let { set(id, it.copy(detail = text)) }
            }

            override fun onOffline() = post(id, round) {
                set(id, DeviceUpgrade.Restarting(targetOf(state(id)) ?: device.updateVersion))
            }

            override fun onFinished(version: String?, error: String?) = post(id, round) {
                val prev = state(id)
                val started = prev is DeviceUpgrade.Installing || prev is DeviceUpgrade.Restarting
                set(id, if (error != null) DeviceUpgrade.Failed(error) else DeviceUpgrade.Done(version ?: targetOf(prev).orEmpty(), alreadyLatest = !started))
                if (error == null) expireDone(id, round)
                afterFinish()
            }
        }
        try {
            client.upgradeDevice(id, listener)
        } catch (e: Exception) {
            set(id, DeviceUpgrade.Failed(e.userMessage()))
        }
    }

    /** 退出登录：清掉所有进度，之后到达的回调忽略。 */
    fun clear() {
        synchronized(rounds) {
            rounds.clear()
            doneAt.clear()
        }
        _states.value = emptyMap()
    }

    /** 记下完成时刻，到时清掉这台的「已升级」（期间又开始了新一轮就不管）。 */
    private fun expireDone(id: String, round: Long) {
        synchronized(rounds) { doneAt[id] = now() }
        scope.launch {
            delay(doneShownMs)
            val expired = synchronized(rounds) {
                rounds[id] == round && RemoteUpgrade.localExpired(state(id), doneAt[id], now(), doneShownMs)
            }
            if (expired) {
                synchronized(rounds) { doneAt.remove(id) }
                _states.update { it - id }
            }
        }
    }

    private fun targetOf(s: DeviceUpgrade?): String? = when (s) {
        is DeviceUpgrade.Requesting -> s.version.ifEmpty { null }
        is DeviceUpgrade.Installing -> s.version
        is DeviceUpgrade.Restarting -> s.version
        else -> null
    }

    private fun set(id: String, s: DeviceUpgrade) = _states.update { it + (id to s) }

    private fun post(id: String, round: Long, block: () -> Unit) {
        scope.launch {
            if (synchronized(rounds) { rounds[id] } == round) block()
        }
    }
}
