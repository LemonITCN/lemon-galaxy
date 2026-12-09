import { pasteboard } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { TermStateJs, TermLineJs, TermSpanJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { TerminalSession, SessionState } from '../../model/Sessions';
import { prefs } from '../../model/Prefs';
import { terminalThemeOf, termColor, TerminalTheme } from '../../model/TerminalThemes';
import { theme, Type } from '../../theme/Theme';
import { t } from '../../core/I18n';
import { KeyInput } from '../../components/KeyBar';

export const TERMINAL_INPUT_ID = 'terminal_key_input';

/** 全角字符（占两列）：CJK、谚文、全角符号等常见范围。 */
function isWide(cp: number): boolean {
  return (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3)
    || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60)
    || (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x20000 && cp <= 0x3FFFD);
}

/** 响铃时轻震一下（iOS TerminalSession.bell） */
function bellHaptic(): void {
  try {
    vibrator.startVibration({ type: 'time', duration: 15 }, { id: 0, usage: 'touch' });
  } catch (e) {
    // 没有马达
  }
}

/** 链接里能出现的字符（到空白、引号、尖括号为止） */
const URL_CHAR: RegExp = new RegExp('[A-Za-z0-9\\-._~:/?#\\[\\]@!$&*+,;=%()\']');

/** 某行第 col 格所在的 http / https 链接（没有返回 ''；iOS 点链接用浏览器打开）。 */
function urlAt(cells: string[], col: number): string {
  if (col < 0 || col >= cells.length || !URL_CHAR.test(cells[col] ?? '')) {
    return '';
  }
  let start = col;
  while (start > 0 && URL_CHAR.test(cells[start - 1] ?? '')) {
    start--;
  }
  let end = col;
  while (end < cells.length - 1 && URL_CHAR.test(cells[end + 1] ?? '')) {
    end++;
  }
  const word = cells.slice(start, end + 1).join('');
  const m = new RegExp('https?://[^\\s]+', 'i').exec(word);
  if (m === null) {
    return '';
  }
  // 点到的位置要落在链接里；去掉句末标点与不成对的右括号
  const from = start + m.index;
  let url = m[0].replace(new RegExp('[.,;:!?\'"]+$'), '');
  if (url.endsWith(')') && url.indexOf('(') < 0) {
    url = url.substring(0, url.length - 1);
  }
  return col >= from && col < from + url.length ? url : '';
}

/** 一行按格子展开成字符（全角字占一格、后一格为空串）。 */
function lineCells(line: TermLineJs, cols: number): string[] {
  const cells: string[] = [];
  for (const sp of line.spans) {
    if (sp.text.length === sp.cells) {
      for (const ch of sp.text) {
        cells.push(ch);
      }
      continue;
    }
    for (const ch of sp.text) {
      cells.push(ch);
      if (isWide(ch.codePointAt(0) ?? 32)) {
        cells.push('');
      }
    }
  }
  while (cells.length < cols) {
    cells.push(' ');
  }
  return cells;
}

/** F1–F12 的序列（xterm）。 */
const F_KEYS: string[] = ['OP', 'OQ', 'OR', 'OS', '[15~', '[17~', '[18~', '[19~', '[20~', '[21~', '[23~', '[24~'];

/**
 * 终端输入（键条、输入框、片段、粘贴共用）：Ctrl / Alt 是一次性修饰键（安卓 ModifierKeys + TerminalViewRef）。
 * 终端视图把当前会话、最新快照（光标键模式、括号粘贴模式）和弹键盘的办法登记进来。
 */
@ObservedV2
export class TermInput {
  @Trace ctrl: boolean = false;
  @Trace alt: boolean = false;
  session: TerminalSession | null = null;
  state: TermStateJs | null = null;
  /** 发了输入：回到最底部 */
  onSent: () => void = () => {};
  /** 弹出系统键盘（聚焦隐藏输入框） */
  showKeyboard: () => void = () => {};

  private send(text: string): void {
    this.onSent();
    this.session?.write(text);
  }

  private consumeMods(): number {
    const m = 1 + (this.alt ? 2 : 0) + (this.ctrl ? 4 : 0);
    this.ctrl = false;
    this.alt = false;
    return m;
  }

  /** 普通字符（键盘、键条符号）：Ctrl 时发控制字符，Alt 时前面加 ESC。 */
  sendChar(text: string): void {
    const ctrl = this.ctrl;
    const alt = this.alt;
    this.ctrl = false;
    this.alt = false;
    let out = text;
    if (ctrl && text.length === 1) {
      const c = text.charCodeAt(0);
      const lower = text.toLowerCase().charCodeAt(0);
      if (lower >= 97 && lower <= 122) {
        out = String.fromCharCode(lower - 96);
      } else if (c === 0x40 || c === 0x20) {
        out = '\u0000';
      } else if (c >= 0x5B && c <= 0x5F) {
        out = String.fromCharCode(c - 0x40);
      } else if (c === 0x3F) {
        out = '\u007f';
      }
    }
    this.send(alt ? '\u001b' + out : out);
  }

  /** 特殊键（键条、物理键盘）。 */
  sendKey(id: string): void {
    const appCursor = this.state?.applicationCursor ?? false;
    const m = this.consumeMods();
    const csi = (final: string): string => m > 1 ? '\u001b[1;' + m + final : '\u001b' + (appCursor ? 'O' : '[') + final;
    const tilde = (n: number): string => m > 1 ? '\u001b[' + n + ';' + m + '~' : '\u001b[' + n + '~';
    const altPrefix = (m & 2) !== 0 ? '\u001b' : '';
    switch (id) {
      case 'esc': this.send(altPrefix + '\u001b'); return;
      case 'tab': this.send(altPrefix + '\t'); return;
      case 'enter': this.send(altPrefix + '\r'); return;
      case 'bksp': this.send(altPrefix + '\u007f'); return;
      case 'up': this.send(csi('A')); return;
      case 'down': this.send(csi('B')); return;
      case 'right': this.send(csi('C')); return;
      case 'left': this.send(csi('D')); return;
      case 'home': this.send(m > 1 ? '\u001b[1;' + m + 'H' : '\u001b[H'); return;
      case 'end': this.send(m > 1 ? '\u001b[1;' + m + 'F' : '\u001b[F'); return;
      case 'pgup': this.send(tilde(5)); return;
      case 'pgdn': this.send(tilde(6)); return;
      case 'del': this.send(tilde(3)); return;
      default:
        break;
    }
    if (id.startsWith('f')) {
      const n = parseInt(id.substring(1));
      if (n >= 1 && n <= 12) {
        const seq = F_KEYS[n - 1];
        if (m > 1) {
          this.send(n <= 4 ? '\u001b[1;' + m + seq.substring(1) : '\u001b' + seq.replace('~', ';' + m + '~'));
        } else {
          this.send('\u001b' + seq);
        }
      }
    }
  }

  /** 整段文字（片段、输入框、语音）。 */
  sendText(text: string): void {
    this.send(text);
  }

  /** 剪贴板内容粘贴进终端（远端开了括号粘贴模式时加上标记）。 */
  paste(): void {
    const pb = pasteboard.getSystemPasteboard();
    pb.getData().then((data: pasteboard.PasteData) => {
      const text = data.getPrimaryText();
      if (text !== undefined && text !== null && text.length > 0) {
        const bracket = this.state?.bracketedPaste ?? false;
        this.send(bracket ? '\u001b[200~' + text + '\u001b[201~' : text);
      }
    }).catch(() => {
      app.showToast(t('rd_clipboard_empty'), true);
    });
  }
}

/**
 * 终端视图（安卓 TerminalViewHost / Termux TerminalView）：内核的 vt100 屏幕模型 + Canvas 逐格绘制，有新输出时取快照重画。
 * 点按弹出键盘；上下拖动翻看历史；双指捏合改字号；长按选中（拖动扩展）后可复制。
 */
@ComponentV2
export struct TerminalView {
  @Param @Require session: TerminalSession;
  @Param @Require input: TermInput;
  @Param themeId: string = '';
  @Param fontSize: number = 14;
  /** 打开 / 连上时自动弹键盘（输入框模式时不弹，由输入框接管） */
  @Param autoKeyboard: boolean = true;
  @Event onFontSize: (size: number) => void = (size: number) => {};
  @Local scroll: number = 0;
  /** 选中范围（可见屏幕的行列，含两端）；selecting 为假时没有选中 */
  @Local selecting: boolean = false;
  @Local selStartRow: number = 0;
  @Local selStartCol: number = 0;
  @Local selEndRow: number = 0;
  @Local selEndCol: number = 0;
  /** 每画一帧加一（绑到画布属性上，确保这一帧被提交） */
  @Local frame: number = 0;
  private settings: RenderingContextSettings = new RenderingContextSettings(true);
  private ctx: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.settings);
  private ready: boolean = false;
  private w: number = 0;
  private h: number = 0;
  private cellW: number = 8;
  private cellH: number = 17;
  private drawPending: boolean = false;
  private panStartScroll: number = 0;
  private pinchBase: number = 14;
  private selAnchorX: number = 0;
  private selAnchorY: number = 0;
  private lastState: TermStateJs | null = null;
  /** 上次快照的响铃计数（与会话 id 一起记，切标签不误震） */
  private lastBell: number = 0;
  private bellSession: string = '';
  private static readonly OX: number = 4;
  private static readonly OY: number = 2;

  aboutToAppear(): void {
    this.bindInput();
    if (this.autoKeyboard) {
      setTimeout(() => this.focusKeyboard(), 350);
    }
  }

  private bindInput(): void {
    this.input.session = this.session;
    this.input.onSent = () => {
      if (this.scroll !== 0) {
        this.scroll = 0;
        this.requestDraw();
      }
      this.selecting = false;
    };
    this.input.showKeyboard = () => this.focusKeyboard();
  }

  private focusKeyboard(): void {
    try {
      this.getUIContext().getFocusController().requestFocus(TERMINAL_INPUT_ID);
    } catch (e) {
      // 页面已经不在了
    }
  }

  private th(): TerminalTheme {
    return terminalThemeOf(this.themeId.length > 0 ? this.themeId : prefs.terminalTheme);
  }

  private measure(): void {
    const fs = this.fontSize;
    this.ctx.font = fs + 'vp monospace';
    const m = this.ctx.measureText('MMMMMMMMMM');
    this.cellW = Math.max(4, m.width / 10);
    this.cellH = Math.ceil(fs * 1.25);
  }

  /** 视图尺寸或字号变了：重算行列并通知被控端。 */
  private layout(): void {
    if (!this.ready || this.w <= 0 || this.h <= 0) {
      return;
    }
    this.measure();
    const cols = Math.max(20, Math.floor((this.w - TerminalView.OX * 2) / this.cellW));
    const rows = Math.max(5, Math.floor((this.h - TerminalView.OY * 2) / this.cellH));
    this.session.resize(cols, rows);
    this.requestDraw();
  }

  private requestDraw(): void {
    if (this.drawPending) {
      return;
    }
    this.drawPending = true;
    setTimeout(() => {
      this.drawPending = false;
      this.draw();
      this.frame++;
    }, 16);
  }

  private inSelection(r: number, c: number): boolean {
    if (!this.selecting) {
      return false;
    }
    let sr = this.selStartRow;
    let sc = this.selStartCol;
    let er = this.selEndRow;
    let ec = this.selEndCol;
    if (sr > er || (sr === er && sc > ec)) {
      sr = this.selEndRow;
      sc = this.selEndCol;
      er = this.selStartRow;
      ec = this.selStartCol;
    }
    if (r < sr || r > er) {
      return false;
    }
    if (r === sr && c < sc) {
      return false;
    }
    if (r === er && c > ec) {
      return false;
    }
    return true;
  }

  private draw(): void {
    if (!this.ready) {
      return;
    }
    const th = this.th();
    const c = this.ctx;
    c.fillStyle = th.background;
    c.fillRect(0, 0, this.w, this.h);
    const st = this.session.snapshot(this.scroll);
    // 响铃计数变多：轻震（同一会话里比较，切标签时重记）
    if (st !== null) {
      if (this.bellSession === this.session.id && st.bellCount > this.lastBell) {
        bellHaptic();
      }
      this.bellSession = this.session.id;
      this.lastBell = st.bellCount;
    }
    this.lastState = st;
    this.input.state = st;
    if (st === null) {
      return;
    }
    this.session.setScreenTitle(st.title);
    const fs = this.fontSize;
    const cw = this.cellW;
    const ch = this.cellH;
    const ox = TerminalView.OX;
    const oy = TerminalView.OY;
    c.textBaseline = 'middle';
    for (let r = 0; r < st.lines.length; r++) {
      const line: TermLineJs = st.lines[r];
      const y = oy + r * ch;
      let col = 0;
      for (const sp of line.spans) {
        let fg = termColor(sp.fg, th, th.foreground);
        let bg = termColor(sp.bg, th, '');
        if ((sp.flags & 8) !== 0) {
          const f = fg;
          fg = bg.length > 0 ? bg : th.background;
          bg = f;
        }
        if (bg.length > 0) {
          c.fillStyle = bg;
          c.fillRect(ox + col * cw, y, sp.cells * cw, ch);
        }
        c.fillStyle = fg;
        c.font = ((sp.flags & 1) !== 0 ? 'bold ' : '') + ((sp.flags & 2) !== 0 ? 'italic ' : '') + fs + 'vp monospace';
        this.drawSpan(sp, ox + col * cw, y + ch / 2);
        if ((sp.flags & 4) !== 0) {
          c.fillRect(ox + col * cw, y + ch - 2, sp.cells * cw, 1);
        }
        col += sp.cells;
      }
    }
    // 选中范围：强调色半透明盖上
    if (this.selecting) {
      c.fillStyle = theme.c.accent;
      c.globalAlpha = 0.35;
      for (let r = 0; r < st.rows; r++) {
        for (let cc = 0; cc < st.cols; cc++) {
          if (this.inSelection(r, cc)) {
            c.fillRect(ox + cc * cw, oy + r * ch, cw, ch);
          }
        }
      }
      c.globalAlpha = 1;
    }
    // 光标（块状，半透明）
    if (st.cursorVisible && this.scroll === 0 && this.session.state === SessionState.OPEN) {
      const x = ox + st.cursorCol * cw;
      const y = oy + st.cursorRow * ch;
      c.fillStyle = th.cursor;
      c.globalAlpha = 0.85;
      c.fillRect(x, y, cw, ch);
      c.globalAlpha = 1;
    }
  }

  /** 一段同样式的字：全是半角时整段画，否则逐字按格子放（全角占两格）。 */
  private drawSpan(sp: TermSpanJs, x: number, y: number): void {
    const text = sp.text;
    if (text.length === sp.cells) {
      this.ctx.fillText(text, x, y);
      return;
    }
    let col = 0;
    for (const chr of text) {
      const cp = chr.codePointAt(0) ?? 32;
      if (chr !== ' ') {
        this.ctx.fillText(chr, x + col * this.cellW, y);
      }
      col += isWide(cp) ? 2 : 1;
    }
  }

  /** 点到 http / https 链接就用浏览器打开，返回是否打开了。 */
  private openLinkAt(x: number, y: number): boolean {
    const st = this.lastState;
    if (st === null) {
      return false;
    }
    const rc = this.cellAt(x, y);
    if (rc[0] >= st.lines.length) {
      return false;
    }
    const url = urlAt(lineCells(st.lines[rc[0]], st.cols), rc[1]);
    const ctx = app.context;
    if (url.length === 0 || ctx === null) {
      return false;
    }
    ctx.openLink(url).catch(() => {});
    return true;
  }

  // ---------------- 选中与复制 ----------------

  private cellAt(x: number, y: number): number[] {
    const st = this.lastState;
    const rows = st?.rows ?? 1;
    const cols = st?.cols ?? 1;
    const r = Math.min(rows - 1, Math.max(0, Math.floor((y - TerminalView.OY) / this.cellH)));
    const c = Math.min(cols - 1, Math.max(0, Math.floor((x - TerminalView.OX) / this.cellW)));
    return [r, c];
  }

  /** 长按：选中按住的那个词（Termux 同样做法），之后拖动扩展。 */
  private startSelection(x: number, y: number): void {
    const st = this.lastState;
    if (st === null) {
      return;
    }
    const rc = this.cellAt(x, y);
    const r = rc[0];
    let start = rc[1];
    let end = rc[1];
    if (r < st.lines.length) {
      const cells = lineCells(st.lines[r], st.cols);
      const isWord = (s: string): boolean => s !== ' ';
      if (isWord(cells[start] ?? ' ')) {
        while (start > 0 && isWord(cells[start - 1] ?? ' ')) {
          start--;
        }
        while (end < st.cols - 1 && isWord(cells[end + 1] ?? ' ')) {
          end++;
        }
      }
    }
    this.selAnchorX = x;
    this.selAnchorY = y;
    this.selStartRow = r;
    this.selStartCol = start;
    this.selEndRow = r;
    this.selEndCol = end;
    this.selecting = true;
    this.requestDraw();
  }

  private extendSelection(dx: number, dy: number): void {
    const rc = this.cellAt(this.selAnchorX + dx, this.selAnchorY + dy);
    this.selEndRow = rc[0];
    this.selEndCol = rc[1];
    this.requestDraw();
  }

  private selectedText(): string {
    const st = this.lastState;
    if (st === null || !this.selecting) {
      return '';
    }
    let sr = this.selStartRow;
    let sc = this.selStartCol;
    let er = this.selEndRow;
    let ec = this.selEndCol;
    if (sr > er || (sr === er && sc > ec)) {
      sr = this.selEndRow;
      sc = this.selEndCol;
      er = this.selStartRow;
      ec = this.selStartCol;
    }
    let out = '';
    for (let r = sr; r <= er && r < st.lines.length; r++) {
      const cells = lineCells(st.lines[r], st.cols);
      const from = r === sr ? sc : 0;
      const to = r === er ? ec : st.cols - 1;
      let text = cells.slice(from, to + 1).join('');
      const wrapped = st.lines[r].wrapped && r < er;
      if (!wrapped) {
        text = text.replace(/\s+$/, '');
      }
      out += text;
      if (r < er && !wrapped) {
        out += '\n';
      }
    }
    return out;
  }

  private copySelection(): void {
    const text = this.selectedText();
    this.selecting = false;
    this.requestDraw();
    if (text.length === 0) {
      return;
    }
    const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text);
    pasteboard.getSystemPasteboard().setData(data).then(() => {
      app.showToast(t('copied'), false);
    }).catch(() => {});
  }

  // ---------------- 物理键盘 ----------------

  /** 物理键盘：特殊键转成终端序列；Ctrl+字母发控制字符。普通字符交给输入框（输入法）。 */
  hardKey(e: KeyEvent): boolean {
    if (e.type !== KeyType.Down) {
      return false;
    }
    const ctrl = e.keyCode >= 2017 && e.keyCode <= 2042 && (e.getModifierKeyState?.(['Ctrl']) ?? false);
    if (ctrl) {
      this.input.sendText(String.fromCharCode(e.keyCode - 2017 + 1));
      return true;
    }
    if (e.keyCode >= 2090 && e.keyCode <= 2101) {
      this.input.sendKey('f' + (e.keyCode - 2089));
      return true;
    }
    switch (e.keyCode) {
      case 2054: this.input.sendKey('enter'); return true;
      case 2119: this.input.sendKey('enter'); return true;
      case 2055: this.input.sendKey('bksp'); return true;
      case 2049: this.input.sendKey('tab'); return true;
      case 2070: this.input.sendKey('esc'); return true;
      case 2012: this.input.sendKey('up'); return true;
      case 2013: this.input.sendKey('down'); return true;
      case 2015: this.input.sendKey('right'); return true;
      case 2014: this.input.sendKey('left'); return true;
      case 2081: this.input.sendKey('home'); return true;
      case 2082: this.input.sendKey('end'); return true;
      case 2068: this.input.sendKey('pgup'); return true;
      case 2069: this.input.sendKey('pgdn'); return true;
      case 2071: this.input.sendKey('del'); return true;
      default: return false;
    }
  }

  @Builder
  selectionBar() {
    Row() {
      Text(t('copy'))
        .fontSize(Type.subheadline)
        .fontWeight(FontWeight.Medium)
        .fontColor(theme.c.label)
        .padding({ left: 16, right: 16 })
        .height(40)
        .onClick(() => this.copySelection())
      Divider().vertical(true).height(18).color(theme.c.separator)
      Text(t('paste'))
        .fontSize(Type.subheadline)
        .fontWeight(FontWeight.Medium)
        .fontColor(theme.c.label)
        .padding({ left: 16, right: 16 })
        .height(40)
        .onClick(() => {
          this.selecting = false;
          this.requestDraw();
          this.input.paste();
        })
    }
    .borderRadius(20)
    .backgroundColor(theme.c.glassThick)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .shadow({ radius: 12, color: theme.c.glassShadow, offsetY: 4 })
    .margin({ top: 8 })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Canvas(this.ctx)
        .width('100%')
        .height('100%')
        .opacity(this.frame >= 0 ? 1 : 0.99)
        .onReady(() => {
          this.ready = true;
          this.layout();
        })
        .onAreaChange((o: Area, n: Area) => {
          this.w = Number(n.width);
          this.h = Number(n.height);
          this.layout();
        })
        .gesture(
          GestureGroup(GestureMode.Exclusive,
            PinchGesture({ fingers: 2 })
              .onActionStart(() => { this.pinchBase = this.fontSize; })
              .onActionUpdate((e: GestureEvent) => {
                const next = Math.round(this.pinchBase * e.scale);
                if (next !== this.fontSize) {
                  this.onFontSize(next);
                }
              }),
            GestureGroup(GestureMode.Sequence,
              LongPressGesture({ duration: 450 })
                .onAction((e: GestureEvent) => {
                  const f = e.fingerList.length > 0 ? e.fingerList[0] : null;
                  if (f !== null) {
                    this.startSelection(f.localX, f.localY);
                  }
                }),
              PanGesture({ direction: PanDirection.All, distance: 1 })
                .onActionUpdate((e: GestureEvent) => this.extendSelection(e.offsetX, e.offsetY))
            ),
            PanGesture({ direction: PanDirection.Vertical, distance: 6 })
              .onActionStart(() => {
                this.panStartScroll = this.scroll;
                this.selecting = false;
              })
              .onActionUpdate((e: GestureEvent) => {
                const max = this.lastState?.scrollbackLen ?? 0;
                const lines = Math.round(e.offsetY / this.cellH);
                const next = Math.min(max, Math.max(0, this.panStartScroll + lines));
                if (next !== this.scroll) {
                  this.scroll = next;
                  this.requestDraw();
                }
              }),
            TapGesture().onAction((e: GestureEvent) => {
              if (this.selecting) {
                this.selecting = false;
                this.requestDraw();
                return;
              }
              const f = e.fingerList.length > 0 ? e.fingerList[0] : null;
              if (f !== null && this.openLinkAt(f.localX, f.localY)) {
                return;
              }
              this.focusKeyboard();
            })
          )
        )
      if (this.selecting) {
        this.selectionBar()
      }
      // 看不见的输入框：接系统键盘
      KeyInput({
        inputId: TERMINAL_INPUT_ID,
        ascii: true,
        onText: (s: string) => {
          if (s.length === 1) {
            this.input.sendChar(s);
          } else {
            this.input.sendText(s);
          }
        },
        onBackspace: () => this.input.sendKey('bksp'),
        onEnter: () => this.input.sendKey('enter'),
        onHardKey: (e: KeyEvent) => this.hardKey(e)
      })
        .position({ x: 0, y: 0 })
    }
    .width('100%')
    .height('100%')
  }

  /** 有新输出：在界面线程上立即重画（放进定时器里画，画布不一定马上提交到屏幕）。 */
  @Monitor('session.version')
  onOutput(): void {
    this.draw();
    this.frame++;
  }

  @Monitor('session.state')
  onState(): void {
    this.requestDraw();
    if (this.session.state === SessionState.OPEN) {
      this.layout();
      // 连上时自动弹键盘（iOS 做法）
      if (this.autoKeyboard) {
        this.focusKeyboard();
      }
    }
  }

  /** 切到别的标签：回到底部、按当前视图尺寸通知新会话、重画。 */
  @Monitor('session')
  onSession(): void {
    this.scroll = 0;
    this.selecting = false;
    this.bindInput();
    this.layout();
  }

  @Monitor('fontSize')
  onFontChanged(): void {
    this.layout();
  }

  @Monitor('themeId')
  onThemeChanged(): void {
    this.requestDraw();
  }
}
