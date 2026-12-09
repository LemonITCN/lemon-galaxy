package cn.lemonit.galaxy

import cn.lemonit.galaxy.app.TransferManager
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.FileKind
import cn.lemonit.galaxy.ui.files.FileBrowserState
import cn.lemonit.galaxy.ui.files.naturalCompare
import cn.lemonit.galaxy.ui.files.PathCrumb
import cn.lemonit.galaxy.ui.files.SortKey
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 文件浏览器的面包屑与排序键（记进设置的字符串）。 */
class FilesLogicTest {
    @Test
    fun crumbsSplitPath() {
        val s = FileBrowserState(path = "/home/demo/projects")
        assertEquals(
            listOf(PathCrumb("/", "/"), PathCrumb("home", "/home"), PathCrumb("demo", "/home/demo"), PathCrumb("projects", "/home/demo/projects")),
            s.crumbs,
        )
        assertTrue(s.canGoUp)
    }

    @Test
    fun rootHasSingleCrumb() {
        val s = FileBrowserState(path = "/")
        assertEquals(listOf(PathCrumb("/", "/")), s.crumbs)
        assertFalse(s.canGoUp)
        assertEquals(emptyList<PathCrumb>(), FileBrowserState(path = "").crumbs)
    }

    @Test
    fun windowsStylePathsStillSplit() {
        // Windows 被控端给的是 /C:/Users/demo 这种形式
        val s = FileBrowserState(path = "/C:/Users/demo/")
        assertEquals(listOf("/", "C:", "Users", "demo"), s.crumbs.map { it.name })
        assertEquals("/C:/Users", s.crumbs[2].path)
    }

    @Test
    fun sortKeyRoundTrip() {
        SortKey.entries.forEach { assertEquals(it, SortKey.of(it.key)) }
        assertEquals(SortKey.NAME, SortKey.of(null))
        assertEquals(SortKey.NAME, SortKey.of("bogus"))
    }

    private fun f(name: String, size: Long = 0, at: Long = 0, dir: Boolean = false) =
        FileEntry(name, "/x/$name", if (dir) FileKind.DIR else FileKind.FILE, size.toULong(), 420u, at, "u", "g", null)

    @Test
    fun nameSortIsNatural() {
        val s = FileBrowserState(entries = listOf(f("file10.txt"), f("File2.txt"), f("file1.txt"), f("b", dir = true), f("a10", dir = true), f("a9", dir = true)))
        assertEquals(listOf("a9", "a10", "b", "file1.txt", "File2.txt", "file10.txt"), s.visible.map { it.name })
        assertTrue(naturalCompare("img007", "img7") != 0)
        assertTrue(naturalCompare("v2.10", "v2.9") > 0)
    }

    @Test
    fun sizeAndTimeTiesFallBackToName() {
        val list = listOf(f("c", 5, 1), f("a10", 5, 1), f("a2", 5, 1), f("z", 1, 9))
        assertEquals(listOf("z", "a2", "a10", "c"), FileBrowserState(entries = list, sort = SortKey.SIZE).visible.map { it.name })
        assertEquals(listOf("a2", "a10", "c", "z"), FileBrowserState(entries = list, sort = SortKey.MODIFIED).visible.map { it.name })
        // 倒序时整体反过来（与 iOS 端一致）
        assertEquals(listOf("z", "c", "a10", "a2"), FileBrowserState(entries = list, sort = SortKey.MODIFIED, descending = true).visible.map { it.name })
    }

    @Test
    fun downloadNameClashGetsNumber() {
        val dir = java.nio.file.Files.createTempDirectory("dl").toFile()
        try {
            assertEquals("a.tar.gz", TransferManager.uniqueFile(dir, "a.tar.gz").name)
            java.io.File(dir, "a.tar.gz").createNewFile()
            assertEquals("a.tar 2.gz", TransferManager.uniqueFile(dir, "a.tar.gz").name)
            java.io.File(dir, "a.tar 2.gz").createNewFile()
            assertEquals("a.tar 3.gz", TransferManager.uniqueFile(dir, "a.tar.gz").name)
            java.io.File(dir, "README").createNewFile()
            assertEquals("README 2", TransferManager.uniqueFile(dir, "README").name)
            java.io.File(dir, ".bashrc").createNewFile()
            assertEquals(".bashrc 2", TransferManager.uniqueFile(dir, ".bashrc").name)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun startupPurgeRemovesLeftoverDownloads() {
        val dir = java.nio.file.Files.createTempDirectory("dl").toFile()
        try {
            val keep = java.io.File(dir, "running.bin").apply { createNewFile() }
            java.io.File(dir, "old.zip").createNewFile()
            java.io.File(dir, "sub").mkdirs()
            java.io.File(dir, "sub/x.txt").createNewFile()
            assertEquals(2, TransferManager.purgeStale(dir) { it == keep.path })
            assertEquals(listOf("running.bin"), dir.list()!!.toList())
            assertEquals(1, TransferManager.purgeStale(dir))
            assertTrue(dir.list()!!.isEmpty())
        } finally {
            dir.deleteRecursively()
        }
    }
}
