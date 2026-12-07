package cn.lemonit.galaxy.app.voice

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.ContextCompat
import cn.lemonit.galaxy.core.bridge.GalaxyClientInterface
import cn.lemonit.galaxy.core.bridge.TransferListener
import kotlinx.coroutines.CompletableDeferred
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.math.log10
import kotlin.math.sqrt

/**
 * 远程桌面悬浮话筒的语音识别：全部在本机识别（sherpa-onnx 流式中英文模型，自带标点），不经过任何云接口、不收费。
 * 模型约 170 MB，第一次用时下载（先自己的服务器、再官网，Rust 内核逐个文件核对 SHA-256），放在 noBackupFilesDir。
 *
 * 用法与 iOS 的 VoiceInput 一致：按下 [begin]（立刻开始录音；识别器还没加载好时声音先排队，加载完按顺序补上），
 * 松手 [finish] 拿整段文字，上滑 [cancel] 丢掉。界面读 [phase]、[finalized]、[partial]、[level] 等 Compose 状态。
 *
 * 线程：录音一个线程（AudioRecord 读 16 kHz 单声道）→ 队列 → 识别一个线程（加载模型、喂声音、解码）；
 * 状态经主线程 Handler 回写，主线程上不做任何阻塞的事，按下立即有反馈。
 */
class VoiceInputController(
    private val client: GalaxyClientInterface,
    private val context: Context?,
    /** 模拟内核（截图测试、没有真内核的调试包）：不录音，用模拟识别器出几句文字 */
    private val mock: Boolean,
) {
    enum class Phase { IDLE, LISTENING, FINISHING }

    sealed class Failure(msg: String) : Exception(msg) {
        object MicDenied : Failure("mic")
        object ModelMissing : Failure("model")
        class Audio(m: String) : Failure(m)
        class Recognizer(m: String) : Failure(m)
    }

    var phase by mutableStateOf(Phase.IDLE)
        private set
    /** 已经定下来的文字（停顿切出的整句） */
    var finalized by mutableStateOf("")
        private set
    /** 还在变的尾巴 */
    var partial by mutableStateOf("")
        private set
    /** 输入音量 0～1（话筒外框随它放大） */
    var level by mutableFloatStateOf(0f)
        private set
    /** 正在加载模型到内存（第一次按住说话、或刚下载完） */
    var loading by mutableStateOf(false)
        private set
    /** 模型下载进度：null 表示没在下载 */
    var download by mutableStateOf<Pair<Long, Long>?>(null)
        private set

    val text: String get() = VoiceText.join(finalized, partial)

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "voice-recognizer").apply { isDaemon = true } }
    @Volatile private var engine: VoiceEngine? = null
    private var session: Session? = null

    val modelDir: File? by lazy {
        context?.let { File(it.noBackupFilesDir, "voice-models/${client.voiceModelId()}") }
    }

    val modelSize: Long get() = client.voiceModelSize().toLong()

    fun micGranted(): Boolean = mock || context?.let {
        ContextCompat.checkSelfPermission(it, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    } == true

    fun modelReady(): Boolean = mock || modelDir?.let { client.voiceModelReady(it.path) } == true

    // ---------------- 模型 ----------------

    private val downloadWaiters = mutableListOf<(String?) -> Unit>()

    /** 下载模型（已在下就只登记回调）；[onDone] 在主线程上，参数为错误信息，成功为 null。 */
    fun downloadModel(onDone: (String?) -> Unit) {
        if (modelReady()) {
            onDone(null)
            return
        }
        downloadWaiters += onDone
        if (download != null) return
        val dir = modelDir ?: return finishDownload("no storage")
        download = 0L to modelSize
        client.downloadVoiceModel(
            dir.path,
            object : TransferListener {
                override fun onProgress(done: ULong, total: ULong) {
                    main.post { if (download != null) download = done.toLong() to total.toLong() }
                }

                override fun onFinished(error: String?) {
                    main.post { finishDownload(error) }
                }
            },
        )
    }

    private fun finishDownload(error: String?) {
        download = null
        val w = downloadWaiters.toList()
        downloadWaiters.clear()
        w.forEach { it(error) }
        if (error == null) preload()
    }

    /** 悬浮话筒显示时预先把模型加载进内存，第一次按住说话不用等（模型还没下就什么都不做）。 */
    fun preload() {
        if (engine != null || !modelReady()) return
        worker.execute { runCatching { ensureEngine() } }
    }

    /** 在识别线程上调用 */
    private fun ensureEngine(): VoiceEngine {
        engine?.let { return it }
        main.post { loading = true }
        try {
            val e = if (mock) MockEngine() else SherpaEngine.load(modelDir ?: throw Failure.ModelMissing)
            engine = e
            return e
        } finally {
            main.post { loading = false }
        }
    }

    /** 离开远程桌面后释放模型占的内存（约 200 MB），下次再加载 */
    fun release() {
        if (phase != Phase.IDLE) return
        worker.execute {
            engine?.release()
            engine = null
        }
    }

    // ---------------- 按住说话 ----------------

    /** 按下：开始录音、在识别线程上准备识别器。没有权限或模型时抛 [Failure]（调用方先检查、先申请）。 */
    fun begin() {
        if (phase != Phase.IDLE) return
        if (!micGranted()) throw Failure.MicDenied
        if (!modelReady()) throw Failure.ModelMissing
        finalized = ""
        partial = ""
        level = 0f
        val s = Session()
        session = s
        phase = Phase.LISTENING
        s.start()
    }

    /** 松手：停止录音，等识别器把最后一段定下来，返回整段文字（已整理）。 */
    suspend fun finish(): String {
        val s = session ?: return ""
        if (phase != Phase.LISTENING) return ""
        phase = Phase.FINISHING
        s.stop(cancel = false)
        return try {
            s.result.await()
        } finally {
            reset(s)
        }
    }

    /** 上滑取消：丢掉这段 */
    fun cancel() {
        val s = session ?: return
        if (phase == Phase.IDLE) return
        phase = Phase.FINISHING
        s.stop(cancel = true)
        s.result.invokeOnCompletion { main.post { reset(s) } }
    }

    private fun reset(s: Session) {
        if (session !== s) return
        session = null
        phase = Phase.IDLE
        level = 0f
        finalized = ""
        partial = ""
    }

    /** 一次按住说话：录音线程 + 识别线程上的解码循环 */
    private inner class Session {
        val result = CompletableDeferred<String>()
        private val queue = LinkedBlockingQueue<FloatArray>()
        @Volatile private var recording = true
        @Volatile private var cancelled = false
        private val transcript = VoiceTranscript()
        private var recordError: String? = null

        fun start() {
            if (mock) {
                // 模拟：每 100 ms 一块静音，模拟识别器按块出字
                Thread {
                    while (recording) {
                        queue.put(FloatArray(SAMPLE_RATE / 10))
                        main.post { if (session === this) level = (0.2f + Math.random().toFloat() * 0.6f) }
                        Thread.sleep(100)
                    }
                    queue.put(END)
                }.apply { isDaemon = true }.start()
            } else {
                Thread(::record, "voice-record").apply { isDaemon = true }.start()
            }
            worker.execute(::decodeLoop)
        }

        fun stop(cancel: Boolean) {
            cancelled = cancel
            recording = false
        }

        @SuppressLint("MissingPermission") // begin() 已检查
        private fun record() {
            var rec: AudioRecord? = null
            try {
                val min = AudioRecord.getMinBufferSize(SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
                val size = maxOf(min, SAMPLE_RATE / 5 * 2)
                rec = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, SAMPLE_RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, size)
                if (rec.state != AudioRecord.STATE_INITIALIZED) throw IllegalStateException("AudioRecord init failed")
                rec.startRecording()
                val buf = ShortArray(SAMPLE_RATE / 10) // 100 ms 一块
                while (recording) {
                    val n = rec.read(buf, 0, buf.size)
                    if (n < 0) throw IllegalStateException("AudioRecord read $n")
                    if (n == 0) continue
                    val f = FloatArray(n) { buf[it] / 32768f }
                    queue.put(f)
                    val lv = rms(f)
                    main.post { if (session === this) level = lv }
                }
            } catch (e: Exception) {
                Log.w(TAG, "录音失败", e)
                recordError = e.message ?: e.javaClass.simpleName
            } finally {
                runCatching { rec?.stop() }
                runCatching { rec?.release() }
                queue.put(END)
            }
        }

        /** 识别线程：模型没加载就先加载（这期间声音在队列里排着），然后一直解码到录音结束 */
        private fun decodeLoop() {
            var stream: VoiceEngine.Stream? = null
            try {
                val e = ensureEngine()
                val st = e.newStream()
                stream = st
                while (true) {
                    val chunk = queue.poll(200, TimeUnit.MILLISECONDS) ?: if (cancelled) break else continue
                    if (chunk === END) break
                    if (cancelled) continue
                    st.accept(chunk)
                    val (t, endpoint) = st.decode()
                    if (endpoint) {
                        transcript.onEndpoint(t)
                        st.resetAfterEndpoint()
                    } else {
                        transcript.onPartial(t)
                    }
                    publish()
                }
                if (cancelled) {
                    result.complete("")
                    return
                }
                transcript.onEndpoint(st.finish())
                publish()
                recordError?.let { if (transcript.text.isEmpty()) throw Failure.Audio(it) }
                result.complete(transcript.text)
            } catch (e: Throwable) {
                Log.w(TAG, "识别失败", e)
                // 录音线程可能还在：让它停下
                recording = false
                result.completeExceptionally(if (e is Failure) e else Failure.Recognizer(e.message ?: e.javaClass.simpleName))
            } finally {
                runCatching { stream?.release() }
            }
        }

        private fun publish() {
            val f = transcript.finalized
            val p = transcript.partial
            main.post {
                if (session === this) {
                    finalized = f
                    partial = p
                }
            }
        }
    }

    companion object {
        const val SAMPLE_RATE = 16_000
        private const val TAG = "VoiceInput"
        private val END = FloatArray(0)

        fun rms(f: FloatArray): Float {
            if (f.isEmpty()) return 0f
            var sum = 0.0
            for (v in f) sum += v * v
            val db = 20 * log10(maxOf(sqrt(sum / f.size), 1e-6))
            // -50 dB 以下当安静，-10 dB 以上当满（与 iOS 一致）
            return ((db + 50) / 40).toFloat().coerceIn(0f, 1f)
        }
    }
}

/** 识别引擎：sherpa-onnx（真机）或模拟（截图、没有真内核的构建）。都只在识别线程上用。 */
interface VoiceEngine {
    fun newStream(): Stream
    fun release()

    interface Stream {
        /** 16 kHz 单声道 -1～1 */
        fun accept(samples: FloatArray)

        /** 解码已有的声音，返回 (当前这句的文字, 是否到了停顿端点) */
        fun decode(): Pair<String, Boolean>

        /** 端点之后开始新的一句 */
        fun resetAfterEndpoint()

        /** 声音结束：补一段静音把最后几个字吐出来，返回最后这句 */
        fun finish(): String
        fun release()
    }
}

/** 模拟识别器：每秒多出几个字，像真的在识别 */
private class MockEngine : VoiceEngine {
    override fun newStream() = object : VoiceEngine.Stream {
        private val words = listOf("你好，", "这是", "模拟内核的", "语音识别，", "hello ", "world。")
        private var chunks = 0
        override fun accept(samples: FloatArray) {
            chunks++
        }

        override fun decode(): Pair<String, Boolean> = words.take((chunks / 4).coerceAtMost(words.size)).joinToString("") to false
        override fun resetAfterEndpoint() {
            chunks = 0
        }

        override fun finish(): String = decode().first
        override fun release() = Unit
    }

    override fun release() = Unit
}
