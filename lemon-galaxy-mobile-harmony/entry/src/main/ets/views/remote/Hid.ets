// USB HID 用法码（Keyboard/Keypad Page 0x07）：远程键盘、快捷键（与安卓 Hid.kt 一致）。

export class Hid {
  static readonly ENTER: number = 0x28;
  static readonly ESC: number = 0x29;
  static readonly BACKSPACE: number = 0x2A;
  static readonly TAB: number = 0x2B;
  static readonly SPACE: number = 0x2C;
  static readonly INSERT: number = 0x49;
  static readonly HOME: number = 0x4A;
  static readonly PAGE_UP: number = 0x4B;
  static readonly DELETE: number = 0x4C;
  static readonly END: number = 0x4D;
  static readonly PAGE_DOWN: number = 0x4E;
  static readonly RIGHT: number = 0x4F;
  static readonly LEFT: number = 0x50;
  static readonly DOWN: number = 0x51;
  static readonly UP: number = 0x52;
  static readonly CTRL: number = 0xE0;
  static readonly SHIFT: number = 0xE1;
  static readonly ALT: number = 0xE2;
  static readonly GUI: number = 0xE3;

  static f(n: number): number {
    return 0x3A + n - 1;
  }

  static letter(c: string): number {
    return 0x04 + c.toLowerCase().charCodeAt(0) - 97;
  }

  /** 可见 ASCII 字符 → 用法码（美式布局）；needShift 写进 shift[0]。不认识返回 -1。 */
  static usage(ch: string, shift: boolean[]): number {
    shift[0] = false;
    const c = ch.charCodeAt(0);
    if (c >= 97 && c <= 122) {
      return 0x04 + c - 97;
    }
    if (c >= 65 && c <= 90) {
      shift[0] = true;
      return 0x04 + c - 65;
    }
    if (c >= 49 && c <= 57) {
      return 0x1E + c - 49;
    }
    if (ch === '0') {
      return 0x27;
    }
    const shifted = '!@#$%^&*()';
    const si = shifted.indexOf(ch);
    if (si >= 0) {
      shift[0] = true;
      return si === 9 ? 0x27 : 0x1E + si;
    }
    const plain = ' \n\t-=[]\;\'`,./';
    const plainCodes = [Hid.SPACE, Hid.ENTER, Hid.TAB, 0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38];
    const pi = plain.indexOf(ch);
    if (pi >= 0) {
      return plainCodes[pi];
    }
    const up = '_+{}|:"~<>?';
    const upCodes = [0x2D, 0x2E, 0x2F, 0x30, 0x31, 0x33, 0x34, 0x35, 0x36, 0x37, 0x38];
    const ui = up.indexOf(ch);
    if (ui >= 0) {
      shift[0] = true;
      return upCodes[ui];
    }
    return -1;
  }

  /** 鸿蒙物理键盘的键码（KeyCode.KEYCODE_*）→ 用法码；不认识的返回 -1。 */
  static fromKeyCode(code: number): number {
    if (code >= 2017 && code <= 2042) {
      return 0x04 + code - 2017; // A–Z
    }
    if (code >= 2001 && code <= 2009) {
      return 0x1E + code - 2001; // 1–9
    }
    if (code >= 2090 && code <= 2101) {
      return 0x3A + code - 2090; // F1–F12
    }
    if (code >= 2104 && code <= 2112) {
      return 0x59 + code - 2104; // 小键盘 1–9
    }
    switch (code) {
      case 2000: return 0x27;
      case 2054: return Hid.ENTER;
      case 2070: return Hid.ESC;
      case 2055: return Hid.BACKSPACE;
      case 2049: return Hid.TAB;
      case 2050: return Hid.SPACE;
      case 2057: return 0x2D;
      case 2058: return 0x2E;
      case 2059: return 0x2F;
      case 2060: return 0x30;
      case 2061: return 0x31;
      case 2062: return 0x33;
      case 2063: return 0x34;
      case 2056: return 0x35;
      case 2043: return 0x36;
      case 2044: return 0x37;
      case 2064: return 0x38;
      case 2074: return 0x39;
      case 2079: return 0x46;
      case 2075: return 0x47;
      case 2080: return 0x48;
      case 2083: return Hid.INSERT;
      case 2081: return Hid.HOME;
      case 2068: return Hid.PAGE_UP;
      case 2071: return Hid.DELETE;
      case 2082: return Hid.END;
      case 2069: return Hid.PAGE_DOWN;
      case 2015: return Hid.RIGHT;
      case 2014: return Hid.LEFT;
      case 2013: return Hid.DOWN;
      case 2012: return Hid.UP;
      case 2102: return 0x53;
      case 2113: return 0x54;
      case 2114: return 0x55;
      case 2115: return 0x56;
      case 2116: return 0x57;
      case 2119: return 0x58;
      case 2103: return 0x62;
      case 2117: return 0x63;
      case 2067: return 0x65;
      case 2072: return Hid.CTRL;
      case 2047: return Hid.SHIFT;
      case 2045: return Hid.ALT;
      case 2076: return Hid.GUI;
      case 2073: return 0xE4;
      case 2048: return 0xE5;
      case 2046: return 0xE6;
      case 2077: return 0xE7;
      default: return -1;
    }
  }
}
