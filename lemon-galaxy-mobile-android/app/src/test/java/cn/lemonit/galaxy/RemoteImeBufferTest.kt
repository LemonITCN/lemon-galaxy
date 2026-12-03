package cn.lemonit.galaxy

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import cn.lemonit.galaxy.ui.remote.RemoteImeBuffer
import cn.lemonit.galaxy.ui.remote.RemoteImeBuffer.Out
import org.junit.Assert.assertEquals
import org.junit.Test

/** 远程键盘：输入法组字（语音识别的中间结果、拼音）不发，确定了才发；退格；工具条键先把组字中的文字发出去。 */
class RemoteImeBufferTest {
    private val s = RemoteImeBuffer.SENTINEL

    /** 输入法组字中：占位字符后面那段是组字区 */
    private fun composing(t: String) = TextFieldValue(s + t, TextRange(1 + t.length), composition = TextRange(1, 1 + t.length))

    private fun committed(t: String) = TextFieldValue(s + t, TextRange(1 + t.length))

    /** 按输入法的一连串变化喂进去，收集发出的输入 */
    private fun feed(vararg steps: TextFieldValue): List<Out> {
        var v = RemoteImeBuffer.EMPTY
        val out = mutableListOf<Out>()
        for (st in steps) {
            val (nv, o) = RemoteImeBuffer.onChange(st)
            v = nv
            out += o
        }
        assertEquals(if (steps.last().composition == null) RemoteImeBuffer.EMPTY else steps.last(), v)
        return out
    }

    @Test
    fun voiceInputSendsOnlyTheFinalSentence() {
        // 微信输入法语音：一边说一边把识别结果放在组字区，说完再确定
        val partials = listOf("今", "今天", "今天天", "今天天气", "今天天气怎", "今天天气怎么", "今天天气怎么样", "今天天气怎么样？")
        val out = feed(*partials.map(::composing).toTypedArray(), committed("今天天气怎么样？"))
        assertEquals(listOf(Out.Text("今天天气怎么样？")), out)
    }

    @Test
    fun recognitionRevisionsAreNotSent() {
        // 识别中途改了前面的字，只发最后确定的
        val out = feed(composing("今天"), composing("今天天"), composing("今天的天"), composing("今天的天气"), committed("今天的天气"))
        assertEquals(listOf(Out.Text("今天的天气")), out)
    }

    @Test
    fun pinyinSpellingIsNotSent() {
        val out = feed(composing("n"), composing("ni"), composing("ni h"), composing("ni hao"), committed("你好"))
        assertEquals(listOf(Out.Text("你好")), out)
    }

    @Test
    fun directCommitAndBackspace() {
        assertEquals(listOf(Out.Text("a")), feed(committed("a")))
        // 占位字符被删掉：退格
        assertEquals(listOf(Out.Backspace), feed(TextFieldValue("", TextRange(0))))
        // 组字中删光了再确定：什么都不发
        assertEquals(emptyList<Out>(), feed(composing("n"), committed("")))
    }

    @Test
    fun toolbarKeyFlushesComposingText() {
        val (v, out) = RemoteImeBuffer.flush(composing("yes"))
        assertEquals(RemoteImeBuffer.EMPTY, v)
        assertEquals(listOf(Out.Text("yes")), out)
        // 没在组字：什么都不发
        assertEquals(RemoteImeBuffer.EMPTY to emptyList<Out>(), RemoteImeBuffer.flush(RemoteImeBuffer.EMPTY))
    }
}
