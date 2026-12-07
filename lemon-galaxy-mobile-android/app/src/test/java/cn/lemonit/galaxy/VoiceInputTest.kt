package cn.lemonit.galaxy

import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import cn.lemonit.galaxy.app.voice.VoiceInputController
import cn.lemonit.galaxy.app.voice.VoiceInputController.Phase
import cn.lemonit.galaxy.core.bridge.ClientListener
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.mock.MockCore
import cn.lemonit.galaxy.core.platform.MemorySecureStore
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File

/** 按住说话的流程（模拟识别器）：按下即进入听写、松手出整段文字、上滑取消丢掉。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class VoiceInputTest {
    private fun controller(): VoiceInputController {
        val core = MockCore { name -> File("src/mock/assets/$name").readBytes() }
        val client = core.newGalaxyClient(MemorySecureStore(), object : ClientListener {
            override fun onState(state: ClientState) = Unit
            override fun onDevicesChanged() = Unit
            override fun onVaultChanged() = Unit
            override fun onSessionRevoked() = Unit
        })
        return VoiceInputController(client, ApplicationProvider.getApplicationContext(), mock = true)
    }

    private fun idleMain() = shadowOf(Looper.getMainLooper()).idle()

    @Test
    fun pressImmediatelyListensThenReleaseGivesText() = runBlocking {
        val v = controller()
        v.begin()
        // 按下当场就是听写状态（不等模型加载、不等录音设备）
        assertEquals(Phase.LISTENING, v.phase)
        Thread.sleep(1500)
        idleMain()
        assertTrue("识别中的文字实时更新：${v.text}", v.text.isNotEmpty())
        val text = v.finish()
        idleMain()
        assertTrue(text, text.startsWith("你好，这是"))
        assertEquals(Phase.IDLE, v.phase)
        assertEquals("", v.text)
    }

    @Test
    fun cancelDropsTheSegment() {
        val v = controller()
        v.begin()
        Thread.sleep(600)
        v.cancel()
        assertEquals(Phase.FINISHING, v.phase)
        // 取消完成后回到空闲
        val deadline = System.currentTimeMillis() + 3000
        while (v.phase != Phase.IDLE && System.currentTimeMillis() < deadline) {
            Thread.sleep(50)
            idleMain()
        }
        assertEquals(Phase.IDLE, v.phase)
        // 可以马上再按
        v.begin()
        assertEquals(Phase.LISTENING, v.phase)
        v.cancel()
    }
}
