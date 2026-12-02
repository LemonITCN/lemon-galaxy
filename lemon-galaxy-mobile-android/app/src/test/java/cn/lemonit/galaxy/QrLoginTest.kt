package cn.lemonit.galaxy

import cn.lemonit.galaxy.app.QrConfirmState
import cn.lemonit.galaxy.app.QrLink
import cn.lemonit.galaxy.app.QrLoginController
import cn.lemonit.galaxy.app.QrProblem
import cn.lemonit.galaxy.core.bridge.ClientListener
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.CoreConfig
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.GalaxyException
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.mock.MockCore
import cn.lemonit.galaxy.core.platform.MemorySecureStore
import cn.lemonit.galaxy.ui.qr.QrDecoder
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.File
import java.util.concurrent.atomic.AtomicInteger

/** 扫码登录（手机一侧）：认码、解码（含反色）、确认页状态流转、模拟内核。 */
class QrLoginTest {
    private val server = "galaxy.example.com:7443#sha256-q3Vb1oX9mH2c7uY0kN4t"
    private val code = "lemongalaxy://login?v=1&s=galaxy.example.com%3A7443%23sha256-q3Vb1oX9mH2c7uY0kN4t&t=abc-DEF_123&k=BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc"

    // ---------------- 认码 ----------------

    @Test
    fun recognizesLoginCodes() {
        assertEquals(code, QrLink.normalized(code))
        assertEquals(code, QrLink.normalized("  $code\n"))
        // 大写 scheme 也认，交给内核前统一成小写前缀
        assertEquals(code, QrLink.normalized(code.replace("lemongalaxy://", "LemonGalaxy://")))
        assertEquals(server, QrLink.server(code))
        assertEquals("galaxy.example.com:7443", QrLink.hostPort(server))
        // 管理后台的服务器地址码前缀相同，但不是登录二维码
        assertFalse(QrLink.isLoginCode("lemongalaxy://login?server=10.0.0.5:7443%23sha256-x"))
        assertFalse(QrLink.isLoginCode("lemongalaxy://login?v=1&s=a&t=&k=b"))
        assertFalse(QrLink.isLoginCode("https://example.com/login?v=1&s=a&t=b&k=c"))
        assertFalse(QrLink.isLoginCode("lemongalaxy://login?"))
        assertNull(QrLink.link("hello"))
        assertEquals("lemongalaxy://login?server=x", QrLink.link("LEMONGALAXY://login?server=x"))
    }

    // ---------------- 解码 ----------------

    /** 按模块画成亮度图：每模块 [scale] 像素，二维码外 [quiet] 模块的静区，再外面一圈背景 [pad] 像素。 */
    private fun render(text: String, scale: Int, quiet: Int, inverted: Boolean, pad: Int = 40, background: Int = 0xFF, rowPadding: Int = 0): Triple<ByteArray, Int, Int> {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, 0, 0, mapOf(EncodeHintType.MARGIN to 0))
        val n = m.width
        val side = (n + quiet * 2) * scale + pad * 2
        val stride = side + rowPadding
        val out = ByteArray(stride * side) { background.toByte() }
        val dark = if (inverted) 0xF0 else 0x10
        val light = if (inverted) 0x10 else 0xF0
        for (y in 0 until (n + quiet * 2) * scale) {
            for (x in 0 until (n + quiet * 2) * scale) {
                val mx = x / scale - quiet
                val my = y / scale - quiet
                val isDark = mx in 0 until n && my in 0 until n && m.get(mx, my)
                out[(y + pad) * stride + x + pad] = (if (isDark) dark else light).toByte()
            }
        }
        return Triple(out, side, stride)
    }

    @Test
    fun decodesNormalQr() {
        val (data, side, _) = render(code, scale = 4, quiet = 4, inverted = false)
        assertEquals(code, QrDecoder().decode(data, side, side))
    }

    @Test
    fun decodesInvertedQrLikeATerminal() {
        // 浅色终端里画的码：浅色格画成深色字符块、深色格留白，静区只有 2 格，外面是终端的浅色背景
        val (data, side, _) = render(code, scale = 5, quiet = 2, inverted = true, background = 0xF0)
        assertEquals(code, QrDecoder().decode(data, side, side))
        // 深色背景上的反色码
        val (dark, side2, _) = render(code, scale = 4, quiet = 4, inverted = true, background = 0x10)
        assertEquals(code, QrDecoder().decode(dark, side2, side2))
    }

    @Test
    fun decodesWithRowPadding() {
        // 相机 Y 平面每行末尾可能有填充字节
        val (data, side, stride) = render(code, scale = 4, quiet = 4, inverted = false, rowPadding = 64)
        val decoder = QrDecoder()
        assertEquals(code, decoder.decode(data, side, side, stride))
        // 同一个实例接着解别的帧
        assertNull(decoder.decode(ByteArray(side * side) { 0x80.toByte() }, side, side))
        assertEquals(code, decoder.decode(data, side, side, stride))
    }

    // ---------------- 确认页状态 ----------------

    private fun client(): GalaxyClientInterface {
        val core = MockCore { name -> File("src/mock/assets/$name").readBytes() }
        core.coreInit(CoreConfig("/tmp", "/tmp", "debug", Platform.ANDROID, DeviceKind.MOBILE, "0.1.0", "Android 16", "Pixel", "zh-CN"))
        return core.newGalaxyClient(MemorySecureStore(), object : ClientListener {
            override fun onState(state: ClientState) = Unit
            override fun onDevicesChanged() = Unit
            override fun onVaultChanged() = Unit
            override fun onSessionRevoked() = Unit
        })
    }

    /** 记下取消次数的客户端。 */
    private class Counting(private val inner: GalaxyClientInterface) : GalaxyClientInterface by inner {
        val rejects = AtomicInteger()
        val approves = AtomicInteger()
        override suspend fun qrReject() {
            rejects.incrementAndGet()
            inner.qrReject()
        }

        override suspend fun qrApprove() {
            approves.incrementAndGet()
            inner.qrApprove()
        }
    }

    private suspend fun QrLoginController.await(timeoutMs: Long = 5000, until: (QrConfirmState) -> Boolean): QrConfirmState {
        val end = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < end) {
            if (until(state.value)) return state.value
            delay(20)
        }
        fail("状态没有变成预期，实际 ${state.value}")
        error("unreachable")
    }

    private fun withController(block: suspend CoroutineScope.(QrLoginController, Counting) -> Unit) = runBlocking {
        val c = Counting(client())
        c.login(server, "alice", "pw", null)
        block(QrLoginController(c, this), c)
    }

    @Test
    fun scanThenApprove() = withController { qr, c ->
        qr.inspect(code)
        assertEquals(QrConfirmState.Checking, qr.state.value)
        val ready = qr.await { it is QrConfirmState.Ready } as QrConfirmState.Ready
        assertEquals("DESKTOP-7Q2K1", ready.info.deviceName)
        assertEquals("worker", ready.info.deviceKind)
        assertEquals("windows", ready.info.platform)
        assertTrue(ready.info.grantsControl)
        var done = false
        qr.approve { done = true }
        assertTrue(qr.state.value is QrConfirmState.Approving)
        // 确认中离开不打断
        qr.leave()
        qr.await { it == QrConfirmState.Idle }
        assertTrue(done)
        assertEquals(1, c.approves.get())
        assertEquals(0, c.rejects.get())
    }

    @Test
    fun leavingRejects() = withController { qr, c ->
        qr.inspect(code.replace("t=abc", "t=ipad"))
        val ready = qr.await { it is QrConfirmState.Ready } as QrConfirmState.Ready
        assertFalse(ready.info.grantsControl)
        assertEquals("mobile", ready.info.deviceKind)
        qr.leave()
        assertEquals(QrConfirmState.Idle, qr.state.value)
        delay(400)
        assertEquals(1, c.rejects.get())
        // 已取消：再确认是无效操作
        qr.approve { fail("不该确认") }
        assertEquals(0, c.approves.get())
    }

    @Test
    fun leavingWhileCheckingRejectsWhenResultArrives() = withController { qr, c ->
        qr.inspect(code)
        qr.leave()
        assertEquals(QrConfirmState.Idle, qr.state.value)
        delay(900)
        // 查询晚到：界面不变，替用户取消
        assertEquals(QrConfirmState.Idle, qr.state.value)
        assertEquals(1, c.rejects.get())
    }

    @Test
    fun staleTokenDoesNotCancelNewerLookup() = withController { qr, c ->
        val first = qr.inspect(code)
        qr.inspect(code.replace("t=abc", "t=mac"))
        // 扫码页关闭时带着自己那次的标记离开：不影响之后从链接打开的查询
        qr.leave(first)
        val ready = qr.await { it is QrConfirmState.Ready } as QrConfirmState.Ready
        assertEquals("macos", ready.info.platform)
        delay(300)
        assertEquals(0, c.rejects.get())
    }

    @Test
    fun problems() = withController { qr, _ ->
        qr.inspect("lemongalaxy://login?server=x")
        assertEquals(QrProblem.NotLoginCode, (qr.await { it is QrConfirmState.Failed } as QrConfirmState.Failed).problem)
        qr.inspect(code.replace("t=abc", "t=expired"))
        assertEquals(QrProblem.Expired, (qr.await { it is QrConfirmState.Failed } as QrConfirmState.Failed).problem)
        qr.inspect(code.replace("s=galaxy.example.com", "s=other.example.net"))
        assertEquals(
            QrProblem.OtherServer("other.example.net:7443", "galaxy.example.com:7443"),
            (qr.await { it is QrConfirmState.Failed } as QrConfirmState.Failed).problem,
        )
        assertEquals(QrProblem.Other("网络断开"), qr.problemOf(GalaxyException.Network("网络断开"), code))
        assertFalse(qr.problemOf(GalaxyException.Network("网络断开"), code).badCode)
        // 服务器给的别的扫码错误（如已用过）：码本身有问题，扫码页记下不再问
        val used = qr.problemOf(GalaxyException.Auth("qr_used", "这个二维码已经用过了"), code)
        assertEquals(QrProblem.Other("这个二维码已经用过了", badCode = true), used)
        assertTrue(QrProblem.Expired.badCode)
    }

    @Test
    fun pendingLinks() = withController { qr, _ ->
        qr.offerLink("https://example.com")
        assertNull(qr.pendingLink.value)
        qr.offerLink("LemonGalaxy://login?server=x")
        assertEquals("lemongalaxy://login?server=x", qr.takeLink())
        assertNull(qr.takeLink())
        qr.offerLink(code)
        qr.reset()
        assertNull(qr.pendingLink.value)
    }

    // ---------------- 模拟内核 ----------------

    @Test
    fun mockCoreQrFlow() = runBlocking<Unit> {
        val c = client()
        try {
            c.qrScan(code)
            fail("未登录也能扫码")
        } catch (_: GalaxyException) {
        }
        c.login(server, "alice", "pw", null)
        val mac = c.qrScan(code.replace("t=abc", "t=mac"))
        assertEquals("control", mac.deviceKind)
        assertEquals("macos", mac.platform)
        assertTrue(mac.expiresAtMs > System.currentTimeMillis())
        c.qrApprove()
        // 确认过的不能再确认
        try {
            c.qrApprove()
            fail("重复确认")
        } catch (e: GalaxyException.Other) {
            assertTrue(e.message.isNotEmpty())
        }
        try {
            c.qrScan("https://example.com")
            fail("别的码也能扫")
        } catch (e: GalaxyException.Auth) {
            assertEquals("qr_invalid", e.code)
        }
        c.qrScan(code)
        c.qrReject()
        try {
            c.qrApprove()
            fail("取消后还能确认")
        } catch (_: GalaxyException.Other) {
        }
    }
}
