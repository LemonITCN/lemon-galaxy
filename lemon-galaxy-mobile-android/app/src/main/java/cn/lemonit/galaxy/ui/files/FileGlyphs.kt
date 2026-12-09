package cn.lemonit.galaxy.ui.files

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.webkit.MimeTypeMap
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.content.FileProvider
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.FileKind
import cn.lemonit.galaxy.ui.icons.GlyphBuilder
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.icons.P
import cn.lemonit.galaxy.ui.theme.Galaxy
import java.io.File

/** iOS 的分享图标（方框 + 向上箭头，对应 SF Symbols square.and.arrow.up）。 */
internal val ShareGlyph: ImageVector by lazy {
    GlyphBuilder.build(
        "square.and.arrow.up",
        P("M12 3v11"),
        P("M8 6.5L12 3l4 3.5"),
        P("M8.5 9.5H7a2 2 0 0 0 -2 2V19a2 2 0 0 0 2 2h10a2 2 0 0 0 2 -2v-7.5a2 2 0 0 0 -2 -2h-1.5"),
    )
}

/** PDF 文件（Lucide file-type），与 iOS 端单独一类图标对应 */
internal val FilePdfGlyph: ImageVector by lazy {
    GlyphBuilder.build(
        "file-type",
        P("M6 22a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h8a2.4 2.4 0 0 1 1.704.706l3.588 3.588A2.4 2.4 0 0 1 20 8v12a2 2 0 0 1-2 2z"),
        P("M14 2v5a1 1 0 0 0 1 1h5"),
        P("M11 18h2"),
        P("M12 12v6"),
        P("M9 13v-1h6v1"),
    )
}

/** 文件类型 → 图标（分类与 iOS 端一致：多出 PDF、纯文本两类，其余文件是空白文档）。 */
fun fileIcon(e: FileEntry): ImageVector = when (e.kind) {
    FileKind.DIR -> Lucide.FolderFill
    FileKind.SYMLINK -> Lucide.FileSymlink
    FileKind.OTHER -> Lucide.File
    FileKind.FILE -> when (e.name.substringAfterLast('.', "").lowercase()) {
        "jpg", "jpeg", "png", "gif", "webp", "heic", "svg", "bmp" -> Lucide.FileImage
        "mp4", "mov", "mkv", "avi", "webm" -> Lucide.FileVideo
        "mp3", "wav", "flac", "aac", "m4a", "ogg" -> Lucide.FileAudio
        "zip", "gz", "tgz", "xz", "bz2", "7z", "rar", "iso", "tar", "dmg", "zst" -> Lucide.FileArchive
        "sh", "bash", "zsh", "ps1", "bat", "py", "rb", "js", "ts", "go", "rs", "kt", "java", "c", "h", "cpp", "swift", "json", "yaml", "yml", "toml", "xml", "html", "css" -> Lucide.FileCode
        "pdf" -> FilePdfGlyph
        "log", "txt", "md", "conf", "ini", "cfg", "env" -> Lucide.FileText
        else -> Lucide.File
    }
}

/** 文件夹的浅蓝色（iOS「文件」App 那种）。 */
@Composable
fun folderTint(): Color = if (Galaxy.colors.isDark) Color(0xFF5EB3F6) else Color(0xFF3D9BEF)

@Composable
private fun fileTint(e: FileEntry): Color {
    val c = Galaxy.colors
    return when (e.kind) {
        FileKind.DIR -> folderTint()
        FileKind.SYMLINK -> c.indigo
        FileKind.OTHER -> c.gray
        FileKind.FILE -> when (fileIcon(e)) {
            Lucide.FileImage -> c.orange
            Lucide.FileVideo -> c.pink
            Lucide.FileAudio -> c.purple
            Lucide.FileArchive -> c.brown
            Lucide.FileCode -> c.green
            FilePdfGlyph -> c.red
            else -> c.gray
        }
    }
}

/** 列表左侧的文件图标：文件夹是实心浅蓝文件夹，文件是浅色圆角块里的类型图标。 */
@Composable
fun FileIcon(e: FileEntry, size: Dp = 36.dp) {
    val tint = fileTint(e)
    if (e.kind == FileKind.DIR) {
        Box(Modifier.size(size), contentAlignment = Alignment.Center) {
            Icon(Lucide.FolderFill, null, tint = tint, modifier = Modifier.size(size * 0.92f))
        }
    } else {
        Box(
            Modifier.size(size).clip(RoundedCornerShape(size * 0.26f)).background(tint.copy(alpha = if (Galaxy.colors.isDark) 0.22f else 0.13f)),
            contentAlignment = Alignment.Center,
        ) {
            Icon(fileIcon(e), null, tint = tint, modifier = Modifier.size(size * 0.56f))
        }
    }
}

/** 按扩展名猜 MIME，猜不到给通配。 */
private fun mimeOf(name: String): String =
    MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase()) ?: "*/*"

/** 把缓存目录里的文件交给系统分享（经 FileProvider 授权读取）。 */
fun shareLocalFile(context: Context, file: File, title: String) {
    val uri = FileProvider.getUriForFile(context, context.packageName + ".updates", file)
    shareUri(context, uri, file.name, title)
}

/** 分享一个 content:// Uri（下载时用户选的保存位置，或 FileProvider 给的地址）。 */
fun shareUri(context: Context, uri: Uri, name: String, title: String) {
    val intent = Intent(Intent.ACTION_SEND)
        .setType(mimeOf(name))
        .putExtra(Intent.EXTRA_STREAM, uri)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    intent.clipData = ClipData.newUri(context.contentResolver, name, uri)
    val chooser = Intent.createChooser(intent, title)
    if (context !is android.app.Activity) chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    context.startActivity(chooser)
}
