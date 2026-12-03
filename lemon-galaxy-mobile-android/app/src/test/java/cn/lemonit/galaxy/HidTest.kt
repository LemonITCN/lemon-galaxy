package cn.lemonit.galaxy

import cn.lemonit.galaxy.ui.remote.Hid
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** 远程键盘的 HID 映射：带修饰键输入的可见字符、外接键盘的物理键码（与 iOS Hid.usage(for:) 一致）。 */
class HidTest {
    @Test
    fun asciiNeedsShiftWhereUsKeyboardDoes() {
        assertEquals(0x04u to false, Hid.usage('a'))
        assertEquals(0x04u to true, Hid.usage('A'))
        assertEquals(0x1Eu to false, Hid.usage('1'))
        assertEquals(0x1Eu to true, Hid.usage('!'))
        assertEquals(0x27u to false, Hid.usage('0'))
        assertEquals(0x27u to true, Hid.usage(')'))
        assertEquals(0x38u to true, Hid.usage('?'))
        assertEquals(0x31u to false, Hid.usage('\\'))
        assertEquals(0x34u to true, Hid.usage('"'))
        assertEquals(Hid.SPACE to false, Hid.usage(' '))
        assertNull(Hid.usage('中'))
    }

    @Test
    fun androidKeyCodes() {
        assertEquals(0x04u, Hid.fromKeyCode(29)) // A
        assertEquals(0x1Du, Hid.fromKeyCode(54)) // Z
        assertEquals(0x27u, Hid.fromKeyCode(7)) // 0
        assertEquals(0x1Eu, Hid.fromKeyCode(8)) // 1
        assertEquals(Hid.f(12), Hid.fromKeyCode(142))
        assertEquals(Hid.ENTER, Hid.fromKeyCode(66))
        assertEquals(Hid.BACKSPACE, Hid.fromKeyCode(67))
        assertEquals(Hid.DELETE, Hid.fromKeyCode(112))
        assertEquals(Hid.PAGE_DOWN, Hid.fromKeyCode(93))
        assertEquals(Hid.GUI, Hid.fromKeyCode(117))
        assertEquals(Hid.CTRL_R, Hid.fromKeyCode(114))
        // 返回键、音量键不接管
        assertNull(Hid.fromKeyCode(4))
        assertNull(Hid.fromKeyCode(24))
        assertTrue(Hid.isModifier(Hid.SHIFT_R))
        assertFalse(Hid.isModifier(Hid.ENTER))
    }
}
