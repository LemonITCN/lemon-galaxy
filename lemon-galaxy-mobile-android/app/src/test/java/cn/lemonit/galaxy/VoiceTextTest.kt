package cn.lemonit.galaxy

import cn.lemonit.galaxy.app.voice.VoiceText
import cn.lemonit.galaxy.app.voice.VoiceTranscript
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VoiceTextTest {
    @Test
    fun cleanRemovesModelSpacesAroundFullWidthPunctuation() {
        // X-ASR 的原始输出在全角标点后带空格
        assertEquals("昨天是 Monday，today is 礼拜二，the day after tomorrow 是星期三", VoiceText.clean("昨天是 Monday， today is 礼拜二， the day after tomorrow 是星期三"))
        assertEquals("第一句是个什么时态？加了 yes", VoiceText.clean("  第一句是个什么时态？ 加了   yes "))
        assertEquals("", VoiceText.clean("   "))
    }

    @Test
    fun joinAddsSpaceOnlyBetweenLatinWords() {
        assertEquals("你好世界", VoiceText.join("你好", "世界"))
        assertEquals("hello world", VoiceText.join("hello", "world"))
        assertEquals("Hello, world", VoiceText.join("Hello,", "world"))
        assertEquals("第一句。第二句", VoiceText.join("第一句。", "第二句"))
        assertEquals("打开Chrome", VoiceText.join("打开", "Chrome"))
        assertEquals("abc", VoiceText.join("", "abc"))
        assertEquals("abc", VoiceText.join("abc", ""))
    }

    @Test
    fun draftAppends() {
        assertEquals("第一段", VoiceText.appendDraft(null, "第一段"))
        assertEquals("第一段，第二段", VoiceText.appendDraft("第一段，", "第二段"))
        assertEquals("send the file now", VoiceText.appendDraft("send the file", "now"))
    }

    @Test
    fun cancelNeedsFiftyDpUp() {
        val density = 3f
        assertFalse(VoiceText.cancelArmed(-149f, density))
        assertTrue(VoiceText.cancelArmed(-151f, density))
        assertFalse(VoiceText.cancelArmed(400f, density), "往下拖不取消")
    }

    @Test
    fun transcriptKeepsFinalizedSentences() {
        val t = VoiceTranscript()
        t.onPartial("今天")
        assertEquals("今天", t.text)
        t.onPartial("今天天气， ")
        t.onEndpoint("今天天气不错。")
        assertEquals("今天天气不错。", t.finalized)
        assertEquals("", t.partial)
        t.onPartial("let's go")
        assertEquals("今天天气不错。let's go", t.text)
        t.onEndpoint("let's go out")
        t.onPartial("now")
        assertEquals("今天天气不错。let's go out now", t.text)
        t.reset()
        assertEquals("", t.text)
    }

    private fun assertFalse(v: Boolean, msg: String) = org.junit.Assert.assertFalse(msg, v)
}
