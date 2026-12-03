package cn.lemonit.galaxy.ui.remote

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.core.content.FileProvider
import cn.lemonit.galaxy.core.bridge.ClipboardData
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

/**
 * 「获取剪贴板」拿到的被控端内容放进本机剪贴板：文字直接放；图片（与 iOS 一致）先写进缓存目录的 shared/
 * （FileProvider 已开放这个目录），再以 content:// 放进剪贴板，粘贴的应用读取时由系统授权。
 */
object RemoteClipboard {
    /** 放好返回 true；不认识的类型或写文件失败返回 false。 */
    suspend fun put(context: Context, data: ClipboardData): Boolean {
        val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        return when (data) {
            is ClipboardData.Text -> {
                if (data.text.isEmpty()) return false
                cm.setPrimaryClip(ClipData.newPlainText("remote", data.text))
                true
            }
            is ClipboardData.Image -> {
                val img = data.image
                if (img.data.isEmpty()) return false
                val ext = when (img.mime.lowercase()) {
                    "image/jpeg", "image/jpg" -> "jpg"
                    "image/gif" -> "gif"
                    "image/webp" -> "webp"
                    else -> "png"
                }
                val file = withContext(Dispatchers.IO) {
                    runCatching {
                        val dir = File(context.cacheDir, "shared").apply { mkdirs() }
                        // 只留最近一张，旧的删掉
                        dir.listFiles { f -> f.name.startsWith("remote-clipboard.") }?.forEach { it.delete() }
                        File(dir, "remote-clipboard.$ext").apply { writeBytes(img.data) }
                    }.getOrNull()
                } ?: return false
                val uri = runCatching { FileProvider.getUriForFile(context, context.packageName + ".updates", file) }.getOrNull() ?: return false
                cm.setPrimaryClip(ClipData.newUri(context.contentResolver, "remote", uri))
                true
            }
            else -> false
        }
    }
}
