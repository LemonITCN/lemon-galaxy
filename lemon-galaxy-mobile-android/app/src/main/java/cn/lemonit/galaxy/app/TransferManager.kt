package cn.lemonit.galaxy.app

import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import cn.lemonit.galaxy.core.bridge.TransferInterface
import cn.lemonit.galaxy.core.bridge.TransferListener
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.atomic.AtomicLong

enum class TransferDirection { DOWNLOAD, UPLOAD }

sealed class TransferState {
    data object Queued : TransferState()
    data object Running : TransferState()
    data object Paused : TransferState()
    data object Done : TransferState()
    data object Cancelled : TransferState()
    data class Failed(val message: String) : TransferState()

    val finished get() = this is Done || this is Cancelled || this is Failed
}

data class TransferItem(
    val id: Long,
    val direction: TransferDirection,
    val name: String,
    val remotePath: String,
    val targetName: String,
    val state: TransferState,
    val done: Long,
    val total: Long,
    val bytesPerSecond: Long = 0,
    /** 下载完成后本机上的位置（content:// Uri 字符串），用于「分享」；上传为空 */
    val localUri: String? = null,
    /** 下载到本机的文件路径（应用私有目录的 Downloads），用于「另存为」导出；上传为空 */
    val localPath: String? = null,
    /** 已「另存为」成功：应用私有目录里的副本已删掉，不再提供导出 / 分享 */
    val exported: Boolean = false,
) {
    val progress: Float get() = if (total <= 0) 0f else (done.toFloat() / total).coerceIn(0f, 1f)

    /** 已下载完成、本机有文件，可以交给系统分享。 */
    val shareable: Boolean get() = direction == TransferDirection.DOWNLOAD && state == TransferState.Done && localUri != null && !exported

    /** 已下载完成、本机有文件，可以「另存为」到用户选的位置。 */
    val exportable: Boolean get() = direction == TransferDirection.DOWNLOAD && state == TransferState.Done && localPath != null && !exported
}

/**
 * 传输队列。内核的 download/upload 只认本机路径，安卓的存储访问框架给的是 content:// Uri，所以：
 *  - 下载：先下到应用私有目录的 Downloads（同名自动编号，与 iOS 端一致），之后在传输页「另存为」或分享导出；
 *    私有副本只为导出而留：「另存为」成功、或从列表清除后就删掉；列表不持久化，启动时清掉上次残留的。
 *  - 上传：先把 Uri 内容复制到缓存，再交给内核上传。
 * （建议 ffi.md 支持文件描述符或流回调，省掉这次复制，见报告。）
 */
class TransferManager(
    private val context: Context?,
    private val scope: CoroutineScope,
    private val conn: ConnectionManager,
) {
    private val ids = AtomicLong(1)
    private val _items = MutableStateFlow<List<TransferItem>>(emptyList())
    val items: StateFlow<List<TransferItem>> = _items.asStateFlow()
    private val handles = mutableMapOf<Long, TransferInterface>()
    private val retries = mutableMapOf<Long, () -> Unit>()
    /** 每条「下载」在应用私有 Downloads 里的副本（分享用的缓存副本不在这里）。 */
    private val privateFiles = java.util.concurrent.ConcurrentHashMap<Long, File>()

    init {
        // 传输列表只在内存里，上次留在私有 Downloads 的文件重启后已经没有入口，启动时清掉
        if (context != null) {
            scope.launch(Dispatchers.IO) {
                runCatching { purgeStale(downloadsDir()) { path -> privateFiles.values.any { it.path == path } } }
            }
        }
    }

    private fun cacheDir() = File(context?.cacheDir ?: File(System.getProperty("java.io.tmpdir") ?: "/tmp"), "transfers").apply { mkdirs() }

    private fun patch(id: Long, block: (TransferItem) -> TransferItem) {
        _items.update { list -> list.map { if (it.id == id) block(it) else it } }
    }

    private fun listener(id: Long, onSuccess: suspend () -> Unit): TransferListener = object : TransferListener {
        private var lastAt = System.currentTimeMillis()
        private var lastDone = 0L
        override fun onProgress(done: ULong, total: ULong) {
            val now = System.currentTimeMillis()
            val d = done.toLong()
            val dt = now - lastAt
            if (dt >= 500) {
                val speed = (d - lastDone).coerceAtLeast(0) * 1000 / dt
                lastAt = now
                lastDone = d
                patch(id) { it.copy(done = d, total = total.toLong(), bytesPerSecond = speed, state = if (it.state == TransferState.Paused) it.state else TransferState.Running) }
            } else {
                patch(id) { it.copy(done = d, total = total.toLong(), state = if (it.state == TransferState.Paused) it.state else TransferState.Running) }
            }
        }

        override fun onFinished(error: String?) {
            handles.remove(id)
            if (error == null) {
                scope.launch {
                    try {
                        onSuccess()
                        patch(id) { it.copy(state = TransferState.Done, done = it.total, bytesPerSecond = 0) }
                    } catch (e: Exception) {
                        patch(id) { it.copy(state = TransferState.Failed(e.userMessage()), bytesPerSecond = 0) }
                    }
                }
            } else if (error == "cancelled") {
                patch(id) { it.copy(state = TransferState.Cancelled, bytesPerSecond = 0) }
            } else {
                patch(id) { it.copy(state = TransferState.Failed(error), bytesPerSecond = 0) }
            }
        }
    }

    /** 下载目录：应用专属外部存储的 Download/（取不到时退回内部 files/Downloads/），卸载应用时一起删掉。 */
    fun downloadsDir(): File {
        val ext = runCatching { context?.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) }.getOrNull()
        val dir = ext ?: File(context?.filesDir ?: File(System.getProperty("java.io.tmpdir") ?: "/tmp"), "Downloads")
        return dir.apply { mkdirs() }
    }

    /**
     * 下载远端文件到应用私有目录的 Downloads（同名时自动加序号），完成后可在传输页导出。
     * [onReady] 在下载完成后（主线程）带上这条传输的 id 回调，用来接着弹「另存为」。
     */
    fun download(target: TargetRef, targetName: String, remotePath: String, size: Long, onReady: ((Long, String) -> Unit)? = null) {
        val id = ids.getAndIncrement()
        val out = synchronized(this) {
            uniqueFile(downloadsDir(), remotePath.substringAfterLast('/').ifEmpty { "download-$id" }).also { runCatching { it.createNewFile() } }
        }
        privateFiles[id] = out
        _items.update { it + TransferItem(id, TransferDirection.DOWNLOAD, out.name, remotePath, targetName, TransferState.Queued, 0, size) }
        val start = {
            patch(id) { it.copy(state = TransferState.Queued, done = 0) }
            scope.launch {
                try {
                    val files = conn.files(target)
                    handles[id] = files.download(remotePath, out.path, listener(id) {
                        val uri = context?.let { c -> runCatching { FileProvider.getUriForFile(c, c.packageName + ".updates", out) }.getOrNull() }
                        patch(id) { it.copy(localUri = uri?.toString(), localPath = out.path) }
                        if (onReady != null) withContext(Dispatchers.Main) { onReady(id, out.name) }
                    })
                } catch (e: Exception) {
                    patch(id) { it.copy(state = TransferState.Failed(e.userMessage())) }
                }
            }
            Unit
        }
        retries[id] = start
        start()
    }

    /**
     * 「另存为」：把下载好的文件复制到用户在系统文件选择器里选的位置。
     * 写入成功后删掉应用私有 Downloads 里的副本，这条标为已保存（不再导出 / 分享）；分享用的缓存副本照旧保留。
     */
    suspend fun export(id: Long, dest: Uri) {
        val path = _items.value.firstOrNull { it.id == id }?.localPath ?: error("no local file")
        withContext(Dispatchers.IO) {
            val cr = context?.contentResolver ?: error("no context")
            cr.openOutputStream(dest, "w")?.use { out -> File(path).inputStream().use { it.copyTo(out) } } ?: error("cannot open destination")
        }
        val private = privateFiles[id]
        if (private != null && private.path == path) {
            privateFiles.remove(id)
            withContext(Dispatchers.IO) { runCatching { private.delete() } }
            patch(id) { it.copy(exported = true, localPath = null, localUri = null) }
        }
    }

    /**
     * 分享远端文件：先下载到缓存目录的 shared/（FileProvider 可以交给其他应用），完成后回调 [onReady]（主线程）。
     * 也作为一条下载出现在传输列表里，能看到进度、能取消。
     */
    fun shareFile(target: TargetRef, targetName: String, remotePath: String, size: Long, onReady: (File) -> Unit) {
        val id = ids.getAndIncrement()
        val name = remotePath.substringAfterLast('/')
        val dir = File(context?.cacheDir ?: File(System.getProperty("java.io.tmpdir") ?: "/tmp"), "shared/$id").apply { mkdirs() }
        val out = File(dir, name)
        _items.update { it + TransferItem(id, TransferDirection.DOWNLOAD, name, remotePath, targetName, TransferState.Queued, 0, size) }
        val start = {
            patch(id) { it.copy(state = TransferState.Queued, done = 0) }
            scope.launch {
                try {
                    val files = conn.files(target)
                    handles[id] = files.download(remotePath, out.path, listener(id) {
                        val uri = context?.let { c -> runCatching { FileProvider.getUriForFile(c, c.packageName + ".updates", out) }.getOrNull() }
                        patch(id) { it.copy(localUri = uri?.toString(), localPath = out.path) }
                        withContext(Dispatchers.Main) { onReady(out) }
                    })
                } catch (e: Exception) {
                    patch(id) { it.copy(state = TransferState.Failed(e.userMessage())) }
                }
            }
            Unit
        }
        retries[id] = start
        start()
    }

    /** 上传本机 Uri 到远端目录。 */
    fun upload(target: TargetRef, targetName: String, source: Uri, remoteDir: String, onDone: () -> Unit) {
        val id = ids.getAndIncrement()
        val name = displayName(source) ?: "upload-$id"
        val remote = remoteDir.trimEnd('/') + "/" + name
        _items.update { it + TransferItem(id, TransferDirection.UPLOAD, name, remote, targetName, TransferState.Queued, 0, 0) }
        val start = {
            patch(id) { it.copy(state = TransferState.Queued, done = 0) }
            scope.launch {
                try {
                    val tmp = File(cacheDir(), "ul-$id-$name")
                    withContext(Dispatchers.IO) {
                        val cr = context?.contentResolver ?: error("no context")
                        cr.openInputStream(source)?.use { input -> tmp.outputStream().use { input.copyTo(it) } } ?: error("cannot read source")
                    }
                    patch(id) { it.copy(total = tmp.length()) }
                    val files = conn.files(target)
                    handles[id] = files.upload(tmp.path, remote, listener(id) {
                        tmp.delete()
                        onDone()
                    })
                } catch (e: Exception) {
                    patch(id) { it.copy(state = TransferState.Failed(e.userMessage())) }
                }
            }
            Unit
        }
        retries[id] = start
        start()
    }

    private fun displayName(uri: Uri): String? = runCatching {
        context?.contentResolver?.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) c.getString(0) else null
        }
    }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/')

    fun pause(id: Long) {
        handles[id]?.pause()
        patch(id) { it.copy(state = TransferState.Paused, bytesPerSecond = 0) }
    }

    fun resume(id: Long) {
        handles[id]?.resume()
        patch(id) { it.copy(state = TransferState.Running) }
    }

    fun cancel(id: Long) {
        val h = handles[id]
        if (h != null) h.cancel() else patch(id) { it.copy(state = TransferState.Cancelled) }
    }

    fun retry(id: Long) {
        retries[id]?.invoke()
    }

    /** 清除已结束的传输；对应下载在应用私有 Downloads 里的副本（含取消 / 失败留下的半截文件）一起删掉。 */
    fun clearFinished() {
        val removed = _items.value.filter { it.state.finished }.map { it.id }
        _items.update { list -> list.filterNot { it.state.finished } }
        val files = removed.mapNotNull { id ->
            retries.remove(id)
            privateFiles.remove(id)
        }
        if (files.isNotEmpty()) scope.launch(Dispatchers.IO) { files.forEach { runCatching { it.delete() } } }
    }

    companion object {
        /** 删掉 [dir] 里 [keep]（按路径判断）以外的文件，返回删掉的个数。启动时清理上次残留的私有下载用。 */
        fun purgeStale(dir: File, keep: (String) -> Boolean = { false }): Int {
            var n = 0
            dir.listFiles()?.forEach { f ->
                if (!keep(f.path) && (if (f.isDirectory) f.deleteRecursively() else f.delete())) n++
            }
            return n
        }

        /** [dir] 里不重名的文件：已有同名时依次试「名字 2.扩展名」「名字 3.扩展名」…（与 iOS 端一致）。 */
        fun uniqueFile(dir: File, name: String): File {
            val first = File(dir, name)
            if (!first.exists()) return first
            val dot = name.lastIndexOf('.')
            val (base, ext) = if (dot > 0) name.substring(0, dot) to name.substring(dot) else name to ""
            for (i in 2 until 1000) {
                val f = File(dir, "$base $i$ext")
                if (!f.exists()) return f
            }
            return first
        }
    }

    /** 截图测试与预览用。 */
    fun seed(items: List<TransferItem>) {
        _items.value = items
    }
}
