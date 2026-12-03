package cn.lemonit.galaxy.ui.remote

import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue

/**
 * 远程键盘隐藏输入框里的文字怎么变成发给对方的输入。
 *
 * 输入框里常驻一个占位字符 [SENTINEL]，被删掉就是退格。输入法「组字」时（拼音的拼写、语音识别的中间结果，
 * `composition` 不为空）先留在输入框里不发，等输入法确定了（`composition` 为空）再把确定的文字一次发出去。
 * 以前每次变化都把整段发出去再清空输入框，语音输入说一句「今天天气怎么样」会把「今」「今天」「今天天」……每个中间结果都打到对方那边。
 */
internal object RemoteImeBuffer {
    const val SENTINEL = "​"

    val EMPTY = TextFieldValue(SENTINEL, TextRange(1))

    sealed interface Out {
        data class Text(val text: String) : Out

        data object Backspace : Out
    }

    /** 输入框变了：返回新的输入框内容与要发出去的输入 */
    fun onChange(nv: TextFieldValue): Pair<TextFieldValue, List<Out>> {
        if (nv.composition != null) return nv to emptyList()
        val t = nv.text
        val out = when {
            t.isEmpty() -> listOf(Out.Backspace)
            else -> t.replace(SENTINEL, "").takeIf { it.isNotEmpty() }?.let { listOf(Out.Text(it)) } ?: emptyList()
        }
        return EMPTY to out
    }

    /** 点了工具条上的键（回车、方向键等）或发送：还在组字的文字先按输入的发出去，再发那个键 */
    fun flush(v: TextFieldValue): Pair<TextFieldValue, List<Out>> {
        if (v.composition == null) return v to emptyList()
        val pending = v.text.replace(SENTINEL, "")
        return EMPTY to (if (pending.isEmpty()) emptyList() else listOf(Out.Text(pending)))
    }
}
