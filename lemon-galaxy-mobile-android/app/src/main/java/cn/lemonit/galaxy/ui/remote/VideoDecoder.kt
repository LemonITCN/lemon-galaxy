package cn.lemonit.galaxy.ui.remote

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.util.Log
import android.view.Surface
import cn.lemonit.galaxy.core.bridge.CursorShapeInfo
import cn.lemonit.galaxy.core.bridge.VideoCodec
import cn.lemonit.galaxy.core.bridge.VideoSink
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * 远程画面硬件解码：内核推来的 Annex B 码流（H.264 / H.265）交给 MediaCodec，直接输出到 SurfaceView 的 Surface。
 *
 * - 解码在专用线程上进行；输入队列满时丢最旧的非关键帧，避免延迟累积。
 * - Surface 未就绪或解码器重建后，等下一个关键帧再开始送数据（并向内核要关键帧）。
 * - 画面尺寸 / 编码变化时（onConfig）重建解码器。
 */
class VideoDecoder(
    private val requestKeyframe: () -> Unit,
    private val onVideoSize: (Int, Int) -> Unit,
    private val onCursorChanged: (Int, Int, Boolean) -> Unit,
    /** 远端光标形状（开了 setCursorShapes 才有；在内核回调线程上） */
    private val onCursorShapeChanged: (CursorShapeInfo) -> Unit = {},
    private val onClosedByRemote: (String) -> Unit = {},
    /** 每路画面（每次 onConfig 之后）真正显示出第一帧时调用一次（在解码线程上） */
    private val onFrameShown: () -> Unit = {},
) : VideoSink {
    private class Frame(val data: ByteArray, val ptsUs: Long, val keyframe: Boolean)

    private val queue = ArrayBlockingQueue<Frame>(32)
    @Volatile private var surface: Surface? = null
    @Volatile private var codecType: VideoCodec? = null
    @Volatile private var width = 0
    @Volatile private var height = 0
    @Volatile private var reconfigure = false
    @Volatile private var running = true
    @Volatile private var awaitingShown = false
    private var codec: MediaCodec? = null
    private var waitingKeyframe = true
    /** 上次取走以来显示出的帧数（帧率统计） */
    private val shownFrames = java.util.concurrent.atomic.AtomicInteger()
    private val thread = Thread(::loop, "galaxy-video-decoder").apply { isDaemon = true; start() }

    fun setSurface(s: Surface?) {
        surface = s
        reconfigure = true
        if (s != null) requestKeyframe()
    }

    fun release() {
        running = false
        thread.interrupt()
    }

    override fun onConfig(codec: VideoCodec, width: UInt, height: UInt) {
        codecType = codec
        this.width = width.toInt()
        this.height = height.toInt()
        reconfigure = true
        awaitingShown = true
        onVideoSize(this.width, this.height)
    }

    /** 一帧送上了 Surface：这一路画面的第一帧通知一次。 */
    internal fun frameShown() {
        if (awaitingShown) {
            awaitingShown = false
            onFrameShown()
        }
    }

    /** 取走并清零上次以来显示出的帧数。 */
    fun takeShownFrames(): Int = shownFrames.getAndSet(0)

    override fun onFrame(data: ByteArray, ptsUs: ULong, keyframe: Boolean) {
        val f = Frame(data, ptsUs.toLong(), keyframe)
        if (!queue.offer(f)) {
            // 积压：清空队列，等关键帧
            queue.clear()
            if (keyframe) queue.offer(f) else requestKeyframe()
        }
    }

    override fun onCursor(x: Int, y: Int, visible: Boolean) = onCursorChanged(x, y, visible)

    override fun onCursorShape(shape: CursorShapeInfo) = onCursorShapeChanged(shape)

    /** 画面流被被控端或内核关闭（权限变化、屏幕拔出、连接断开等）。 */
    override fun onClosed(reason: String) {
        if (running) onClosedByRemote(reason)
    }

    private fun mime(c: VideoCodec) = when (c) {
        VideoCodec.H264 -> MediaFormat.MIMETYPE_VIDEO_AVC
        VideoCodec.H265 -> MediaFormat.MIMETYPE_VIDEO_HEVC
    }

    private fun rebuild() {
        reconfigure = false
        codec?.let { runCatching { it.stop() }; runCatching { it.release() } }
        codec = null
        val s = surface ?: return
        val type = codecType ?: return
        if (width <= 0 || height <= 0) return
        try {
            val format = MediaFormat.createVideoFormat(mime(type), width, height)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) format.setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            format.setInteger(MediaFormat.KEY_PRIORITY, 0)
            val c = MediaCodec.createDecoderByType(mime(type))
            c.configure(format, s, null, 0)
            c.start()
            codec = c
            waitingKeyframe = true
            requestKeyframe()
        } catch (e: Exception) {
            Log.e(TAG, "decoder setup failed", e)
            codec = null
        }
    }

    private fun loop() {
        val info = MediaCodec.BufferInfo()
        while (running) {
            try {
                if (reconfigure) rebuild()
                val c = codec
                val f = queue.poll(10, TimeUnit.MILLISECONDS)
                if (c == null) continue
                if (f != null) {
                    if (waitingKeyframe && !f.keyframe) {
                        // 丢掉关键帧之前的数据
                    } else {
                        waitingKeyframe = false
                        val idx = c.dequeueInputBuffer(10_000)
                        if (idx >= 0) {
                            val buf = c.getInputBuffer(idx)!!
                            buf.clear()
                            buf.put(f.data, 0, minOf(f.data.size, buf.remaining()))
                            c.queueInputBuffer(idx, 0, buf.position(), f.ptsUs, if (f.keyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                        }
                    }
                }
                // 取出所有已解码的帧并立即显示（低延迟：不按时间戳排队）
                while (true) {
                    val out = c.dequeueOutputBuffer(info, 0)
                    if (out >= 0) {
                        c.releaseOutputBuffer(out, true)
                        shownFrames.incrementAndGet()
                        frameShown()
                    } else {
                        break
                    }
                }
            } catch (e: InterruptedException) {
                break
            } catch (e: Exception) {
                Log.w(TAG, "decode error: ${e.message}")
                reconfigure = true
            }
        }
        codec?.let { runCatching { it.stop() }; runCatching { it.release() } }
        codec = null
    }

    companion object {
        private const val TAG = "VideoDecoder"

        /**
         * 本机有硬件（或系统）解码器的编码，按偏好排序（H.265 优先，省带宽）。
         * 没有 HEVC 解码器的手机只报 H.264，避免被控端选了解不了的编码。
         */
        fun supportedCodecs(): List<VideoCodec> {
            val types = runCatching {
                android.media.MediaCodecList(android.media.MediaCodecList.REGULAR_CODECS).codecInfos
                    .filter { !it.isEncoder }
                    .flatMap { it.supportedTypes.map(String::lowercase) }
                    .toSet()
            }.getOrDefault(emptySet())
            val out = buildList {
                if (MediaFormat.MIMETYPE_VIDEO_HEVC in types) add(VideoCodec.H265)
                if (MediaFormat.MIMETYPE_VIDEO_AVC in types) add(VideoCodec.H264)
            }
            return out.ifEmpty { listOf(VideoCodec.H264) }
        }
    }
}
