package cn.lemonit.galaxy.ui.files

import cn.lemonit.galaxy.app.ConnectionManager
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.FileKind
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class SortKey(val key: String) {
    NAME("name"), SIZE("size"), MODIFIED("modified");

    companion object {
        fun of(key: String?) = entries.firstOrNull { it.key == key } ?: NAME
    }
}

/** 面包屑里的一段：显示名与它的完整路径。 */
data class PathCrumb(val name: String, val path: String)

data class FileBrowserState(
    val path: String = "",
    val home: String = "",
    val entries: List<FileEntry> = emptyList(),
    val loading: Boolean = true,
    val error: String? = null,
    val sort: SortKey = SortKey.NAME,
    val descending: Boolean = false,
    val showHidden: Boolean = false,
    /** 搜索结果（null 表示没在搜索）与搜索中标记 */
    val searchResults: List<FileEntry>? = null,
    val searching: Boolean = false,
) {
    /** 当前路径拆成的面包屑：第一段是根目录「/」。 */
    val crumbs: List<PathCrumb>
        get() {
            if (path.isEmpty()) return emptyList()
            val out = mutableListOf(PathCrumb("/", "/"))
            var acc = ""
            path.trim('/').split('/').filter { it.isNotEmpty() }.forEach { part ->
                acc += "/$part"
                out += PathCrumb(part, acc)
            }
            return out
        }

    val canGoUp: Boolean get() = path.isNotEmpty() && path != "/"

    /** 排序后的可见条目：文件夹在前。 */
    val visible: List<FileEntry>
        get() {
            val list = entries.filter { showHidden || !it.name.startsWith(".") }
            // 名称按自然顺序（file2 在 file10 前），大小或时间相同时再按名称排（与 iOS 端一致）
            val byName = Comparator<FileEntry> { a, b -> naturalCompare(a.name, b.name) }
            val cmp: Comparator<FileEntry> = when (sort) {
                SortKey.NAME -> byName
                SortKey.SIZE -> compareBy<FileEntry> { it.size }.then(byName)
                SortKey.MODIFIED -> compareBy<FileEntry> { it.modifiedAt }.then(byName)
            }
            val ordered = if (descending) cmp.reversed() else cmp
            return list.sortedWith(compareBy<FileEntry> { if (it.kind == FileKind.DIR) 0 else 1 }.then(ordered))
        }
}

/**
 * 自然顺序比较（近似 iOS localizedStandardCompare）：忽略大小写，连续数字按数值比较。
 */
fun naturalCompare(a: String, b: String): Int {
    var i = 0
    var j = 0
    while (i < a.length && j < b.length) {
        val ca = a[i]
        val cb = b[j]
        if (ca.isDigit() && cb.isDigit()) {
            var ie = i
            while (ie < a.length && a[ie].isDigit()) ie++
            var je = j
            while (je < b.length && b[je].isDigit()) je++
            val na = a.substring(i, ie).trimStart('0')
            val nb = b.substring(j, je).trimStart('0')
            if (na.length != nb.length) return na.length - nb.length
            val c = na.compareTo(nb)
            if (c != 0) return c
            i = ie
            j = je
        } else {
            val c = ca.lowercaseChar().compareTo(cb.lowercaseChar())
            if (c != 0) return c
            i++
            j++
        }
    }
    val rest = (a.length - i) - (b.length - j)
    return if (rest != 0) rest else a.compareTo(b)
}

/** 一个远端文件浏览器（设备走 PeerSession.files()，SSH 主机走 SFTP）。 */
class FileBrowserController(
    private val target: TargetRef,
    private val conn: ConnectionManager,
    private val scope: CoroutineScope,
    private val onError: (String) -> Unit,
    initialSort: SortKey = SortKey.NAME,
    initialDescending: Boolean = false,
    initialShowHidden: Boolean = false,
) {
    private val _state = MutableStateFlow(FileBrowserState(sort = initialSort, descending = initialDescending, showHidden = initialShowHidden))
    val state: StateFlow<FileBrowserState> = _state.asStateFlow()

    fun start() {
        scope.launch {
            try {
                val files = conn.files(target)
                val home = files.home()
                _state.update { it.copy(home = home) }
                open(home)
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e.userMessage()) }
            }
        }
    }

    fun open(path: String) {
        _state.update { it.copy(loading = true, error = null, searchResults = null, searching = false) }
        scope.launch {
            try {
                val list = conn.files(target).list(path)
                _state.update { it.copy(path = path, entries = list, loading = false) }
            } catch (e: Exception) {
                _state.update { it.copy(loading = false, error = e.userMessage()) }
            }
        }
    }

    fun refresh() = open(_state.value.path)

    fun up() {
        val p = _state.value.path
        if (p == "/" || p.isEmpty()) return
        open(p.substringBeforeLast('/').ifEmpty { "/" })
    }

    fun setSort(sort: SortKey) = _state.update { if (it.sort == sort) it.copy(descending = !it.descending) else it.copy(sort = sort, descending = sort != SortKey.NAME) }
    fun toggleHidden() = _state.update { it.copy(showHidden = !it.showHidden) }
    fun setDescending(on: Boolean) = _state.update { it.copy(descending = on) }

    /** 在当前目录下按名称（[content] 为真时按内容）搜索；空字符串收起结果。 */
    fun search(pattern: String, content: Boolean) {
        if (pattern.isBlank()) {
            clearSearch()
            return
        }
        val root = _state.value.path
        _state.update { it.copy(searching = true) }
        scope.launch {
            try {
                val found = conn.files(target).search(root, pattern.trim(), content)
                _state.update { it.copy(searchResults = found, searching = false) }
            } catch (e: Exception) {
                _state.update { it.copy(searching = false) }
                e.userMessage().takeIf { it.isNotEmpty() }?.let(onError)
            }
        }
    }

    fun clearSearch() = _state.update { it.copy(searchResults = null, searching = false) }

    private fun op(block: suspend () -> Unit) {
        scope.launch {
            try {
                block()
            } catch (e: Exception) {
                e.userMessage().takeIf { it.isNotEmpty() }?.let(onError)
            }
            refresh()
        }
    }

    private fun child(name: String) = _state.value.path.trimEnd('/') + "/" + name

    fun mkdir(name: String) = op { conn.files(target).mkdir(child(name)) }
    fun rename(e: FileEntry, newName: String) = op { conn.files(target).rename(e.path, e.path.substringBeforeLast('/') + "/" + newName) }
    fun delete(e: FileEntry) = op { conn.files(target).remove(e.path, e.kind == FileKind.DIR) }
    fun chmod(e: FileEntry, mode: UInt) = op { conn.files(target).chmod(e.path, mode) }

    suspend fun readText(path: String): String = conn.files(target).readText(path, MAX_EDIT_BYTES)
    suspend fun writeText(path: String, text: String) = conn.files(target).writeText(path, text)

    companion object {
        const val MAX_EDIT_BYTES: ULong = 2_097_152uL

        fun permString(kind: FileKind, mode: UInt): String {
            val t = when (kind) {
                FileKind.DIR -> "d"
                FileKind.SYMLINK -> "l"
                FileKind.OTHER -> "s"
                FileKind.FILE -> "-"
            }
            val chars = "rwxrwxrwx"
            return t + (0 until 9).joinToString("") { i -> if (mode and (1u shl (8 - i)) != 0u) chars[i].toString() else "-" }
        }

        private val TEXT_EXT = setOf(
            "txt", "md", "log", "conf", "cfg", "ini", "json", "yaml", "yml", "toml", "xml", "html", "css", "js", "ts", "kt", "java",
            "rs", "go", "py", "rb", "sh", "bash", "zsh", "c", "h", "cpp", "hpp", "sql", "env", "properties", "gradle", "csv", "service",
        )

        /** 看扩展名猜是否文本（真正判断交给 readText 的结果）。 */
        fun looksText(e: FileEntry): Boolean {
            if (e.kind != FileKind.FILE) return false
            val ext = e.name.substringAfterLast('.', "").lowercase()
            return ext in TEXT_EXT || (!e.name.contains('.') && e.size < 512uL * 1024uL) || e.name.startsWith(".")
        }
    }
}
