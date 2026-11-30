package cn.lemonit.galaxy

import cn.lemonit.galaxy.app.ConnectionManager
import cn.lemonit.galaxy.app.SecretPromptBroker
import cn.lemonit.galaxy.core.bridge.ClientListener
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.CoreConfig
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.DisplayChannelInterface
import cn.lemonit.galaxy.core.bridge.DisplayOptions
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.InputEvent
import cn.lemonit.galaxy.core.bridge.PeerInfo
import cn.lemonit.galaxy.core.bridge.PeerSessionInterface
import cn.lemonit.galaxy.core.bridge.Platform
import cn.lemonit.galaxy.core.bridge.VideoSink
import cn.lemonit.galaxy.core.mock.MockCore
import cn.lemonit.galaxy.core.mock.MockCursors
import cn.lemonit.galaxy.core.mock.MockData
import cn.lemonit.galaxy.core.platform.MemorySecureStore
import cn.lemonit.galaxy.data.VideoQuality
import cn.lemonit.galaxy.ui.remote.RemoteDesktopController
import cn.lemonit.galaxy.ui.remote.RemoteStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/**
 * 鼠标模式按远端光标形状画指针：画面通道上开关了什么（client_cursor / cursor_shapes 跟着模式走，老被控端不发形状），
 * 形状随远端光标所在区域变化、按 id 复用，触控模式不要形状。被控端用模拟内核（Windows，屏幕缩放 1.25）。
 */
class RemoteCursorShapeTest {
    private val executor = Executors.newSingleThreadExecutor()
    private val main = executor.asCoroutineDispatcher()
    private val scope = CoroutineScope(SupervisorJob() + main)

    @After
    fun tearDown() {
        scope.cancel()
        executor.shutdownNow()
    }

    /** 改写对端能力（模拟老被控端），并记下画面通道上与光标有关的调用。 */
    private class RecordingClient(
        private val inner: GalaxyClientInterface,
        private val caps: (List<String>) -> List<String>,
    ) : GalaxyClientInterface by inner {
        val calls = CopyOnWriteArrayList<String>()

        override suspend fun connect(deviceId: String): PeerSessionInterface {
            val s = inner.connect(deviceId)
            return object : PeerSessionInterface by s {
                override fun info(): PeerInfo = s.info().let { it.copy(capabilities = caps(it.capabilities)) }

                override suspend fun openDisplay(options: DisplayOptions, sink: VideoSink): DisplayChannelInterface {
                    val ch = s.openDisplay(options, sink)
                    return object : DisplayChannelInterface by ch {
                        override fun setClientCursor(on: Boolean) {
                            calls += "client_cursor=$on"
                            ch.setClientCursor(on)
                        }

                        override fun setCursorShapes(on: Boolean) {
                            calls += "cursor_shapes=$on"
                            ch.setCursorShapes(on)
                        }
                    }
                }
            }
        }
    }

    private lateinit var client: RecordingClient

    private fun controller(mouseMode: Boolean, caps: (List<String>) -> List<String> = { it }) = runBlocking {
        val core = MockCore { name -> File("src/mock/assets/$name").readBytes() }
        core.coreInit(CoreConfig("/tmp", "/tmp", "debug", Platform.ANDROID, DeviceKind.MOBILE, "0.1.0", "Android 16", "Pixel", "zh-CN"))
        val inner = core.newGalaxyClient(MemorySecureStore(), object : ClientListener {
            override fun onState(state: ClientState) = Unit
            override fun onDevicesChanged() = Unit
            override fun onVaultChanged() = Unit
            override fun onSessionRevoked() = Unit
        })
        inner.login("galaxy.example.com:7443#sha256-q3Vb1oX9mH2c7uY0kN4t", "alice", "pw", null)
        client = RecordingClient(inner, caps)
        val conn = ConnectionManager(client, SecretPromptBroker())
        withContext(main) {
            RemoteDesktopController(MockData.DEV_OFFICE_PC, "OFFICE-PC", Platform.WINDOWS, conn, scope, VideoQuality.AUTO, mouseMode)
        }
    }

    private fun onMain(block: () -> Unit) = runBlocking { withContext(main) { block() } }

    private fun waitFor(what: String, timeoutMs: Long = 5_000, cond: () -> Boolean) {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (cond()) return
            Thread.sleep(10)
        }
        throw AssertionError("$timeoutMs ms 内没有$what")
    }

    /** 打开画面并等出画面；画面通道上的开关在打开后立即发，可能比第一帧晚一点，等到有 [calls] 个调用。 */
    private fun streaming(c: RemoteDesktopController, calls: Int) {
        onMain { c.start() }
        waitFor("出画面") { c.ui.value.status == RemoteStatus.STREAMING }
        waitFor("画面通道上的开关") { client.calls.size >= calls }
        // 没有调用的情况：多等一会儿确认确实没发
        if (calls == 0) Thread.sleep(300)
    }

    /** 模拟桌面上各区域的形状（主屏 1920×1080，缩放 1.25） */
    private fun id(kind: MockCursors.Kind) = MockCursors.shape(kind, 1.25f).id

    @Test
    fun mouseModeDrawsRemoteShapesAndTouchModeStops() {
        val c = controller(mouseMode = true)
        streaming(c, calls = 2)
        assertTrue(c.ui.value.clientCursor && c.ui.value.cursorShapes)
        // 打开时先要本地画光标、再要形状；被控端先报一次当前形状（光标在屏幕中心的终端文字上：I 形）
        assertEquals(listOf("client_cursor=true", "cursor_shapes=true"), client.calls)
        waitFor("收到当前形状") { c.ui.value.cursorShape != null }
        val ibeam = c.ui.value.cursorShape!!
        assertEquals(id(MockCursors.Kind.IBEAM), ibeam.id)
        assertEquals(40 to 40, ibeam.width to ibeam.height)
        assertEquals(20 to 20, ibeam.hotX to ibeam.hotY)

        // 移到 Dock 上：手形；移到菜单栏：箭头
        onMain { c.send(InputEvent.MouseMove(960, 1010)) }
        waitFor("换成手形") { c.ui.value.cursorShape?.id == id(MockCursors.Kind.HAND) }
        onMain { c.send(InputEvent.MouseMove(300, 10)) }
        waitFor("换成箭头") { c.ui.value.cursorShape?.id == id(MockCursors.Kind.ARROW) }
        assertEquals(1 to 1, c.ui.value.cursorShape!!.hotX to c.ui.value.cursorShape!!.hotY)
        // 回到文字上：同一个 id 用缓存里的同一份（位图不重新生成）
        onMain { c.send(InputEvent.MouseMove(960, 540)) }
        waitFor("换回 I 形") { c.ui.value.cursorShape?.id == id(MockCursors.Kind.IBEAM) }
        assertSame(ibeam, c.ui.value.cursorShape)

        // 切到触控模式：先不要形状、再画回画面里，手上的形状清掉
        client.calls.clear()
        onMain { c.setMouseMode(false) }
        assertEquals(listOf("cursor_shapes=false", "client_cursor=false"), client.calls)
        assertNull(c.ui.value.cursorShape)
        assertFalse(c.ui.value.localCursor)
        onMain { c.send(InputEvent.MouseMove(960, 1010)) }
        Thread.sleep(100)
        assertNull(c.ui.value.cursorShape)

        // 切回鼠标模式：重新要，被控端先报一次当前形状（光标现在在 Dock 上）
        client.calls.clear()
        onMain { c.setMouseMode(true) }
        assertEquals(listOf("client_cursor=true", "cursor_shapes=true"), client.calls)
        waitFor("切回后收到当前形状") { c.ui.value.cursorShape?.id == id(MockCursors.Kind.HAND) }
        onMain { c.stop() }
    }

    @Test
    fun touchModeNeverAsksForShapes() {
        val c = controller(mouseMode = false)
        streaming(c, calls = 2)
        // 触控模式：画面里画光标，不要形状
        assertEquals(listOf("cursor_shapes=false", "client_cursor=false"), client.calls)
        onMain { c.send(InputEvent.MouseMove(960, 1010)) }
        Thread.sleep(100)
        assertNull(c.ui.value.cursorShape)
        onMain { c.stop() }
    }

    @Test
    fun oldHostWithoutShapesKeepsBuiltInArrow() {
        // 只有 client_cursor 的老被控端：照旧本地画内置箭头，从不发形状请求
        val c = controller(mouseMode = true) { caps -> caps - "cursor_shape" }
        streaming(c, calls = 1)
        assertTrue(c.ui.value.clientCursor)
        assertFalse(c.ui.value.cursorShapes)
        assertEquals(listOf("client_cursor=true"), client.calls)
        onMain { c.setMouseMode(false) }
        onMain { c.setMouseMode(true) }
        assertEquals(listOf("client_cursor=true", "client_cursor=false", "client_cursor=true"), client.calls)
        assertNull(c.ui.value.cursorShape)
        onMain { c.stop() }
    }

    @Test
    fun shapeWithoutClientCursorIsIgnored() {
        // 能力只有 cursor_shape、没有 client_cursor（不合约定）：两个都不发，光标留在画面里
        val c = controller(mouseMode = true) { caps -> caps - "client_cursor" }
        streaming(c, calls = 0)
        assertFalse(c.ui.value.clientCursor || c.ui.value.cursorShapes)
        onMain { c.setMouseMode(false) }
        onMain { c.setMouseMode(true) }
        assertTrue(client.calls.isEmpty())
        onMain { c.stop() }
    }
}
