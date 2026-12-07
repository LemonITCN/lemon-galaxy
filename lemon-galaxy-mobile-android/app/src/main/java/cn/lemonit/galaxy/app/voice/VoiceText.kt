package cn.lemonit.galaxy.app.voice

/**
 * 语音输入里与界面、引擎无关的纯逻辑（JVM 单元测试覆盖）：
 * 识别结果分段拼接、确认卡片追加、上滑取消的判定。
 */
object VoiceText {
    /** 上滑超过这么多 dp 后松手算取消（与 iOS 的 50pt 一致） */
    const val CANCEL_SLIDE_DP = 50f

    /** 手指从按下处往上移了 [dyPx]（向上为负）时是否进入「松开取消」 */
    fun cancelArmed(dyPx: Float, density: Float): Boolean = dyPx < -CANCEL_SLIDE_DP * density

    /** 一段识别结果整理一下：去掉首尾空白，连续空白合成一个，全角标点、汉字两侧的空白去掉（模型在「，」后面带空格） */
    fun clean(raw: String): String = raw.trim()
        .replace(Regex("\\s+"), " ")
        .replace(Regex("(?<=[，。？！、；：）」』])\\s+"), "")
        .replace(Regex("\\s+(?=[，。？！、；：（「『])"), "")

    /** 两段接起来：两边紧挨着的都是拉丁字母或数字（英文单词）时中间补一个空格，中文、标点不补 */
    fun join(a: String, b: String): String {
        val x = a.trimEnd()
        val y = b.trimStart()
        if (x.isEmpty()) return y
        if (y.isEmpty()) return x
        val l = x.last()
        val r = y.first()
        val space = (isLatin(l) || l in ",.!?;:") && isLatin(r)
        return if (space) "$x $y" else x + y
    }

    /** 确认卡片开着时再说一段：接在后面 */
    fun appendDraft(draft: String?, text: String): String = join(draft ?: "", text)

    private fun isLatin(c: Char) = c in 'a'..'z' || c in 'A'..'Z' || c in '0'..'9'
}

/**
 * 一次按住说话期间的文字：已经定下来的（端点检测切出的整句）+ 还在变的尾巴。
 * 引擎线程写、界面读，调用方负责同步。
 */
class VoiceTranscript {
    var finalized = ""
        private set
    var partial = ""
        private set

    val text: String get() = VoiceText.join(finalized, partial)

    /** 当前这句的识别中结果（每次解码后整句覆盖） */
    fun onPartial(t: String) {
        partial = VoiceText.clean(t)
    }

    /** 端点（停顿）：这一句定下来，接到前面 */
    fun onEndpoint(t: String) {
        finalized = VoiceText.join(finalized, VoiceText.clean(t))
        partial = ""
    }

    fun reset() {
        finalized = ""
        partial = ""
    }
}
