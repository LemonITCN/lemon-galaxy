package cn.lemonit.galaxy.ui.remote

import cn.lemonit.galaxy.core.bridge.InputEvent

/** USB HID 用法码（Keyboard/Keypad Page 0x07），远程键盘与快捷组合键用。 */
object Hid {
    const val ENTER = 0x28u
    const val ESC = 0x29u
    const val BACKSPACE = 0x2Au
    const val TAB = 0x2Bu
    const val SPACE = 0x2Cu
    const val F1 = 0x3Au
    const val F4 = 0x3Du
    const val INSERT = 0x49u
    const val HOME = 0x4Au
    const val PAGE_UP = 0x4Bu
    const val DELETE = 0x4Cu
    const val END = 0x4Du
    const val PAGE_DOWN = 0x4Eu
    const val RIGHT = 0x4Fu
    const val LEFT = 0x50u
    const val DOWN = 0x51u
    const val UP = 0x52u
    const val CTRL = 0xE0u
    const val SHIFT = 0xE1u
    const val ALT = 0xE2u
    const val GUI = 0xE3u
    const val CTRL_R = 0xE4u
    const val SHIFT_R = 0xE5u
    const val ALT_R = 0xE6u
    const val GUI_R = 0xE7u

    /** 修饰键（左右）。 */
    fun isModifier(usage: UInt): Boolean = usage in 0xE0u..0xE7u

    /**
     * 可见 ASCII 字符 → (用法码, 是否要按 Shift)，按美式键盘布局；不认识的返回 null。
     * 修饰键 + 输入法打出的字时用（与 iOS 的 Hid.usage(for:) 一致）。
     */
    fun usage(c: Char): Pair<UInt, Boolean>? {
        if (c in 'a'..'z') return letter(c) to false
        if (c in 'A'..'Z') return letter(c) to true
        if (c in '1'..'9') return (0x1E + (c - '1')).toUInt() to false
        if (c == '0') return 0x27u to false
        val shifted = "!@#$%^&*()"
        shifted.indexOf(c).takeIf { it >= 0 }?.let { return (if (it == 9) 0x27 else 0x1E + it).toUInt() to true }
        return when (c) {
            ' ' -> SPACE to false
            '\n' -> ENTER to false
            '\t' -> TAB to false
            '-' -> 0x2Du to false
            '_' -> 0x2Du to true
            '=' -> 0x2Eu to false
            '+' -> 0x2Eu to true
            '[' -> 0x2Fu to false
            '{' -> 0x2Fu to true
            ']' -> 0x30u to false
            '}' -> 0x30u to true
            '\\' -> 0x31u to false
            '|' -> 0x31u to true
            ';' -> 0x33u to false
            ':' -> 0x33u to true
            '\'' -> 0x34u to false
            '"' -> 0x34u to true
            '`' -> 0x35u to false
            '~' -> 0x35u to true
            ',' -> 0x36u to false
            '<' -> 0x36u to true
            '.' -> 0x37u to false
            '>' -> 0x37u to true
            '/' -> 0x38u to false
            '?' -> 0x38u to true
            else -> null
        }
    }

    /** 安卓物理键盘的键码（KeyEvent.KEYCODE_*）→ 用法码；不认识的（返回键、音量键等）返回 null。 */
    fun fromKeyCode(code: Int): UInt? {
        if (code in 29..54) return (0x04 + (code - 29)).toUInt() // A–Z
        if (code in 8..16) return (0x1E + (code - 8)).toUInt() // 1–9
        if (code in 131..142) return (0x3A + (code - 131)).toUInt() // F1–F12
        if (code in 145..153) return (0x59 + (code - 145)).toUInt() // 小键盘 1–9
        return when (code) {
            7 -> 0x27u // 0
            66 -> ENTER
            111 -> ESC
            67 -> BACKSPACE
            61 -> TAB
            62 -> SPACE
            69 -> 0x2Du
            70 -> 0x2Eu
            71 -> 0x2Fu
            72 -> 0x30u
            73 -> 0x31u
            74 -> 0x33u
            75 -> 0x34u
            68 -> 0x35u
            55 -> 0x36u
            56 -> 0x37u
            76 -> 0x38u
            115 -> 0x39u // Caps Lock
            120 -> 0x46u // Print Screen
            116 -> 0x47u // Scroll Lock
            121 -> 0x48u // Pause
            124 -> INSERT
            122 -> HOME
            92 -> PAGE_UP
            112 -> DELETE
            123 -> END
            93 -> PAGE_DOWN
            22 -> RIGHT
            21 -> LEFT
            20 -> DOWN
            19 -> UP
            143 -> 0x53u // Num Lock
            154 -> 0x54u
            155 -> 0x55u
            156 -> 0x56u
            157 -> 0x57u
            160 -> 0x58u
            144 -> 0x62u
            158 -> 0x63u
            82 -> 0x65u // 菜单键
            113 -> CTRL
            59 -> SHIFT
            57 -> ALT
            117 -> GUI
            114 -> CTRL_R
            60 -> SHIFT_R
            58 -> ALT_R
            118 -> GUI_R
            else -> null
        }
    }

    /** 字母 a–z → 0x04–0x1D。 */
    fun letter(c: Char): UInt = (0x04 + (c.lowercaseChar() - 'a')).toUInt()

    fun f(n: Int): UInt = (0x3A + (n - 1)).toUInt()

    /** 按下全部修饰键 → 按下并抬起主键 → 逆序抬起修饰键。 */
    fun combo(vararg keys: UInt): List<InputEvent> {
        if (keys.isEmpty()) return emptyList()
        val mods = keys.dropLast(1)
        val main = keys.last()
        return mods.map { InputEvent.Key(it, true) } +
            InputEvent.Key(main, true) + InputEvent.Key(main, false) +
            mods.reversed().map { InputEvent.Key(it, false) }
    }

    fun tap(key: UInt): List<InputEvent> = listOf(InputEvent.Key(key, true), InputEvent.Key(key, false))
}
