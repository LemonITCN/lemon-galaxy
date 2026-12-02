package cn.lemonit.galaxy.ui.qr

import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.MultiFormatReader
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.ReaderException
import com.google.zxing.common.HybridBinarizer

/**
 * 相机画面里找二维码（ZXing core，纯 Java，不依赖 Google Play 服务）。
 * 只解二维码；打开 ALSO_INVERTED：终端里画的码（浅色终端上）是反色的，正着解不出时再反过来解一次。
 * 不是线程安全的：一个分析线程用一个实例。
 */
class QrDecoder {
    private val reader = MultiFormatReader().apply { setHints(HINTS) }

    /**
     * [luminance] 为亮度平面（YUV_420_888 的 Y 平面，每像素 1 字节），[rowStride] 为每行字节数（可能大于宽度）。
     * 解不出返回 null。
     */
    fun decode(luminance: ByteArray, width: Int, height: Int, rowStride: Int = width): String? {
        if (width <= 0 || height <= 0) return null
        val data = if (rowStride == width) luminance else compact(luminance, width, height, rowStride)
        val source = PlanarYUVLuminanceSource(data, width, height, 0, 0, width, height, false)
        return try {
            reader.decodeWithState(BinaryBitmap(HybridBinarizer(source))).text
        } catch (_: ReaderException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        } finally {
            reader.reset()
        }
    }

    private var buffer = ByteArray(0)

    /** 去掉每行末尾的填充字节。 */
    private fun compact(src: ByteArray, width: Int, height: Int, rowStride: Int): ByteArray {
        if (buffer.size != width * height) buffer = ByteArray(width * height)
        for (y in 0 until height) {
            val from = y * rowStride
            if (from + width > src.size) break
            System.arraycopy(src, from, buffer, y * width, width)
        }
        return buffer
    }

    companion object {
        val HINTS: Map<DecodeHintType, Any> = mapOf(
            DecodeHintType.POSSIBLE_FORMATS to listOf(BarcodeFormat.QR_CODE),
            DecodeHintType.ALSO_INVERTED to true,
            DecodeHintType.CHARACTER_SET to "UTF-8",
        )
    }
}
