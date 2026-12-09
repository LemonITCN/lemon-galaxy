package cn.lemonit.galaxy

import cn.lemonit.galaxy.app.DeviceUpgrade
import cn.lemonit.galaxy.app.RemoteUpgrade
import cn.lemonit.galaxy.app.UpgradeBadgeKind
import cn.lemonit.galaxy.app.UpgradeDetail
import cn.lemonit.galaxy.core.bridge.DeviceInfo
import cn.lemonit.galaxy.core.bridge.DeviceUpdateStage
import cn.lemonit.galaxy.core.mock.MockData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * 远程升级「显示的升级状态」规则（app/DeviceUpgrades.kt 的 RemoteUpgrade，与 Mac / iOS 同一套）：
 * 被控端经服务器报的状态优先，本机跟踪的兜底；列表标记、四步、进度文字、进度条、按钮可不可点。
 */
class UpgradeDisplayTest {
    private val v = MockData.UPGRADE_TO
    private val web: DeviceInfo = MockData.devices().first { it.id == MockData.DEV_WEB_01 }

    private fun server(stage: DeviceUpdateStage, zh: Boolean = true) = web.copy(updateState = MockData.updateState(stage, zh))

    @Test
    fun serverStateComesFirst() {
        // 本机没跟踪（别的主控端或被控端自己发起的）也显示
        assertEquals(DeviceUpgrade.Installing(v), RemoteUpgrade.shown(server(DeviceUpdateStage.CHECKING), null))
        assertEquals(DeviceUpgrade.Installing(v), RemoteUpgrade.shown(server(DeviceUpdateStage.DOWNLOADING), null))
        assertEquals(DeviceUpgrade.Installing(v), RemoteUpgrade.shown(server(DeviceUpdateStage.INSTALLING), null))
        assertEquals(DeviceUpgrade.Restarting(v), RemoteUpgrade.shown(server(DeviceUpdateStage.RESTARTING), null))
        assertEquals(DeviceUpgrade.Done(v, alreadyLatest = false), RemoteUpgrade.shown(server(DeviceUpdateStage.DONE).copy(updateVersion = ""), null))
        assertEquals(DeviceUpgrade.Failed("下载更新包停住了"), RemoteUpgrade.shown(server(DeviceUpdateStage.FAILED), null))
        // 失败原因为空时用那行文字
        val noReason = web.copy(updateState = MockData.updateState(DeviceUpdateStage.FAILED, true).copy(error = "", text = "没装上"))
        assertEquals(DeviceUpgrade.Failed("没装上"), RemoteUpgrade.shown(noReason, null))
        // 服务器在进行中时盖过本机的旧结果
        assertEquals(DeviceUpgrade.Installing(v), RemoteUpgrade.shown(server(DeviceUpdateStage.DOWNLOADING), DeviceUpgrade.Failed("x")))
        assertEquals(DeviceUpgrade.Restarting(v), RemoteUpgrade.shown(server(DeviceUpdateStage.RESTARTING), DeviceUpgrade.Requesting(v)))
    }

    @Test
    fun localRoundInProgressWinsOverFinishedServerState() {
        // 服务器那条已完成 / 失败是上一轮的结果：本机这一轮还在进行中时照本机的
        val requesting = DeviceUpgrade.Requesting(v)
        assertEquals(requesting, RemoteUpgrade.shown(server(DeviceUpdateStage.DONE), requesting))
        val installing = DeviceUpgrade.Installing(v, "正在下载")
        assertEquals(installing, RemoteUpgrade.shown(server(DeviceUpdateStage.FAILED), installing))
        // 本机这一轮已结束：照服务器的
        assertEquals(DeviceUpgrade.Failed("下载更新包停住了"), RemoteUpgrade.shown(server(DeviceUpdateStage.FAILED), DeviceUpgrade.Done(v, false)))
    }

    @Test
    fun withoutServerStateLocalTrackingIsUsed() {
        assertNull(RemoteUpgrade.shown(web, null))
        assertEquals(DeviceUpgrade.Restarting(v), RemoteUpgrade.shown(web, DeviceUpgrade.Restarting(v)))
        // 升级完成后服务器又报了更新的版本：按「有新版本」显示
        assertNull(RemoteUpgrade.shown(web.copy(updateVersion = "0.1.2"), DeviceUpgrade.Done(v, false)))
        assertNull(RemoteUpgrade.shown(server(DeviceUpdateStage.DONE).copy(updateVersion = "0.1.2"), null))
    }

    @Test
    fun listBadge() {
        fun badge(d: DeviceInfo, local: DeviceUpgrade? = null) = RemoteUpgrade.badge(d, RemoteUpgrade.shown(d, local))
        assertEquals(UpgradeBadgeKind.Busy(40), badge(server(DeviceUpdateStage.DOWNLOADING)))
        assertEquals(UpgradeBadgeKind.Busy(null), badge(server(DeviceUpdateStage.CHECKING)))
        assertEquals(UpgradeBadgeKind.Busy(null), badge(server(DeviceUpdateStage.INSTALLING)))
        // 不知道总大小：不带百分比
        val unknownSize = web.copy(updateState = MockData.updateState(DeviceUpdateStage.DOWNLOADING, true).copy(total = 0u))
        assertEquals(UpgradeBadgeKind.Busy(null), badge(unknownSize))
        assertEquals(UpgradeBadgeKind.Restarting, badge(server(DeviceUpdateStage.RESTARTING)))
        assertEquals(UpgradeBadgeKind.Done, badge(server(DeviceUpdateStage.DONE).copy(updateVersion = "")))
        assertEquals(UpgradeBadgeKind.Failed, badge(server(DeviceUpdateStage.FAILED)))
        // 本机跟踪的
        assertEquals(UpgradeBadgeKind.Busy(null), badge(web, DeviceUpgrade.Requesting(v)))
        assertEquals(UpgradeBadgeKind.Restarting, badge(web, DeviceUpgrade.Restarting(v)))
        assertEquals(UpgradeBadgeKind.Failed, badge(web, DeviceUpgrade.Failed("x")))
        // 没有升级状态：有新版本「可升级」，本来就最新的不算「已升级」
        assertEquals(UpgradeBadgeKind.Available, badge(web))
        assertEquals(UpgradeBadgeKind.Available, badge(web, DeviceUpgrade.Done("0.1.0", alreadyLatest = true)))
        assertNull(badge(web.copy(updateVersion = "")))
        // 不能被控的设备（Windows 主控端）不标「可升级」
        assertNull(badge(MockData.devices().first { it.id == MockData.DEV_OFFICE_PC }))
    }

    @Test
    fun startButtonDisabledWhileAnyoneIsUpgrading() {
        assertTrue(RemoteUpgrade.canStart(web, null))
        assertFalse(RemoteUpgrade.canStart(server(DeviceUpdateStage.CHECKING), null))
        assertFalse(RemoteUpgrade.canStart(server(DeviceUpdateStage.DOWNLOADING), null))
        assertFalse(RemoteUpgrade.canStart(server(DeviceUpdateStage.INSTALLING), null))
        assertFalse(RemoteUpgrade.canStart(server(DeviceUpdateStage.RESTARTING), null))
        // 结束了可以再点（失败后重试）
        assertTrue(RemoteUpgrade.canStart(server(DeviceUpdateStage.FAILED), null))
        assertTrue(RemoteUpgrade.canStart(server(DeviceUpdateStage.FAILED).copy(updateVersion = ""), null))
        // 本机这一轮进行中、服务器是上一轮的结果：不能点
        assertFalse(RemoteUpgrade.canStart(server(DeviceUpdateStage.DONE), DeviceUpgrade.Requesting(v)))
    }

    @Test
    fun steps() {
        fun step(d: DeviceInfo, local: DeviceUpgrade? = null) = RemoteUpgrade.step(d, RemoteUpgrade.shown(d, local))
        assertEquals(0, step(server(DeviceUpdateStage.CHECKING)))
        assertEquals(0, step(server(DeviceUpdateStage.DOWNLOADING)))
        assertEquals(1, step(server(DeviceUpdateStage.INSTALLING)))
        assertEquals(2, step(server(DeviceUpdateStage.RESTARTING)))
        assertEquals(RemoteUpgrade.STEPS, step(server(DeviceUpdateStage.DONE).copy(updateVersion = "")))
        assertEquals(0, step(web, DeviceUpgrade.Requesting(v)))
        assertEquals(0, step(web, DeviceUpgrade.Installing(v)))
        assertEquals(2, step(web, DeviceUpgrade.Restarting(v)))
        // 显示的是本机这一轮（服务器是上一轮的完成）：从头算
        assertEquals(0, step(server(DeviceUpdateStage.DONE), DeviceUpgrade.Requesting(v)))
    }

    @Test
    fun progressLineAndBar() {
        val down = server(DeviceUpdateStage.DOWNLOADING)
        assertEquals(UpgradeDetail("正在下载 13.0 / 32.0 MB（40%，2.3 MB/s）", 9), RemoteUpgrade.detail(down, RemoteUpgrade.shown(down, null)))
        assertEquals("Downloading 13.0 / 32.0 MB (40%, 2.3 MB/s)", RemoteUpgrade.detail(server(DeviceUpdateStage.DOWNLOADING, zh = false), null)?.text)
        assertEquals(13f / 32f, RemoteUpgrade.progress(down)!!, 1e-6f)
        assertEquals(40, RemoteUpgrade.percent(down))
        // 安装中：有文字没有进度条
        val installing = server(DeviceUpdateStage.INSTALLING)
        assertEquals(UpgradeDetail("正在安装", 0), RemoteUpgrade.detail(installing, null))
        assertNull(RemoteUpgrade.progress(installing))
        // 重启、完成、失败不走进度文字
        assertNull(RemoteUpgrade.detail(server(DeviceUpdateStage.RESTARTING), null))
        assertNull(RemoteUpgrade.detail(server(DeviceUpdateStage.FAILED), null))
        // 没有服务器状态：用本机跟踪时对方报的
        assertEquals(UpgradeDetail("正在下载 3.4 / 8.0 MB"), RemoteUpgrade.detail(web, DeviceUpgrade.Installing(v, "正在下载 3.4 / 8.0 MB")))
        assertNull(RemoteUpgrade.detail(web, DeviceUpgrade.Installing(v)))
        assertNull(RemoteUpgrade.progress(web))
    }

    @Test
    fun localDoneExpiresAfterSixtySeconds() {
        val done = DeviceUpgrade.Done(v, alreadyLatest = false)
        val t = 1_000_000L
        assertEquals(60_000L, RemoteUpgrade.DONE_SHOWN_MS)
        assertFalse(RemoteUpgrade.localExpired(done, t, t))
        assertFalse(RemoteUpgrade.localExpired(done, t, t + 59_999))
        assertTrue(RemoteUpgrade.localExpired(done, t, t + 60_000))
        assertTrue(RemoteUpgrade.localExpired(DeviceUpgrade.Done("0.1.0", alreadyLatest = true), t, t + 120_000))
        // 没记完成时刻的不算到期
        assertFalse(RemoteUpgrade.localExpired(done, null, t + 120_000))
        // 失败、进行中不过期
        assertFalse(RemoteUpgrade.localExpired(DeviceUpgrade.Failed("x"), t, t + 3_600_000))
        assertFalse(RemoteUpgrade.localExpired(DeviceUpgrade.Restarting(v), t, t + 3_600_000))
        assertFalse(RemoteUpgrade.localExpired(null, t, t + 3_600_000))
        // 本机的「已升级」清掉后，服务器状态也为空（内核 60 秒后不再给完成状态）：退回「可升级」/ 无标记
        assertEquals(UpgradeBadgeKind.Available, RemoteUpgrade.badge(web, RemoteUpgrade.shown(web, null)))
        assertNull(RemoteUpgrade.badge(web.copy(updateVersion = ""), RemoteUpgrade.shown(web.copy(updateVersion = ""), null)))
    }

    @Test
    fun etaUnits() {
        assertEquals(9L to false, RemoteUpgrade.eta(9))
        assertEquals(59L to false, RemoteUpgrade.eta(59))
        assertEquals(1L to true, RemoteUpgrade.eta(60))
        assertEquals(2L to true, RemoteUpgrade.eta(61))
        assertEquals(10L to true, RemoteUpgrade.eta(600))
    }
}
