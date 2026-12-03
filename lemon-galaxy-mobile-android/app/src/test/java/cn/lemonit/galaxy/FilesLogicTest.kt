package cn.lemonit.galaxy

import cn.lemonit.galaxy.ui.files.FileBrowserState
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
}
