package cn.lemonit.galaxy.app.voice

import com.k2fsa.sherpa.onnx.EndpointConfig
import com.k2fsa.sherpa.onnx.EndpointRule
import com.k2fsa.sherpa.onnx.FeatureConfig
import com.k2fsa.sherpa.onnx.OnlineModelConfig
import com.k2fsa.sherpa.onnx.OnlineRecognizer
import com.k2fsa.sherpa.onnx.OnlineRecognizerConfig
import com.k2fsa.sherpa.onnx.OnlineStream
import com.k2fsa.sherpa.onnx.OnlineTransducerModelConfig
import java.io.File

/**
 * sherpa-onnx 流式 transducer（模型 X-ASR 中英文 480 ms int8，自带标点；文件清单与 SHA-256 在 galaxy-proto 的 voice 模块）。
 * 加载约 1～2 秒、占内存约 200 MB；识别线程上用。
 */
internal class SherpaEngine private constructor(private val recognizer: OnlineRecognizer) : VoiceEngine {
    override fun newStream(): VoiceEngine.Stream = SherpaStream(recognizer, recognizer.createStream(""))

    override fun release() = recognizer.release()

    companion object {
        /** 模型文件名（与 galaxy-proto 的 XASR_FILES 一致） */
        const val ENCODER = "encoder.int8.onnx"
        const val DECODER = "decoder.onnx"
        const val JOINER = "joiner.int8.onnx"
        const val TOKENS = "tokens.txt"

        fun load(dir: File): SherpaEngine {
            val config = OnlineRecognizerConfig(
                featConfig = FeatureConfig(sampleRate = VoiceInputController.SAMPLE_RATE, featureDim = 80),
                modelConfig = OnlineModelConfig(
                    transducer = OnlineTransducerModelConfig(
                        encoder = File(dir, ENCODER).path,
                        decoder = File(dir, DECODER).path,
                        joiner = File(dir, JOINER).path,
                    ),
                    tokens = File(dir, TOKENS).path,
                    // 手机大核两个够用（Mac 上实时率约 0.05），留核给视频解码
                    numThreads = 2,
                    provider = "cpu",
                ),
                // 停顿切句：说了话之后停 1.2 秒算一句；一句最长 20 秒
                endpointConfig = EndpointConfig(
                    rule1 = EndpointRule(false, 2.4f, 0f),
                    rule2 = EndpointRule(true, 1.2f, 0f),
                    rule3 = EndpointRule(false, 0f, 20f),
                ),
                enableEndpoint = true,
                decodingMethod = "greedy_search",
            )
            // assetManager 传 null：按文件路径加载（模型是下载来的，不在 APK 里）
            return SherpaEngine(OnlineRecognizer(null, config))
        }
    }
}

private class SherpaStream(private val r: OnlineRecognizer, private val s: OnlineStream) : VoiceEngine.Stream {
    override fun accept(samples: FloatArray) = s.acceptWaveform(samples, VoiceInputController.SAMPLE_RATE)

    override fun decode(): Pair<String, Boolean> {
        while (r.isReady(s)) r.decode(s)
        return r.getResult(s).text to r.isEndpoint(s)
    }

    override fun resetAfterEndpoint() = r.reset(s)

    override fun finish(): String {
        // 补 0.8 秒静音再结束输入，最后几个字才吐得出来（480 ms 分块）
        s.acceptWaveform(FloatArray(VoiceInputController.SAMPLE_RATE * 8 / 10), VoiceInputController.SAMPLE_RATE)
        s.inputFinished()
        while (r.isReady(s)) r.decode(s)
        return r.getResult(s).text
    }

    override fun release() = s.release()
}
