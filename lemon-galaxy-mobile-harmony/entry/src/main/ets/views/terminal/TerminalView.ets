import { pasteboard } from '@kit.BasicServicesKit';
import { TermStateJs, TermLineJs, TermSpanJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { TerminalSession, SessionState } from '../../model/Sessions';
import { prefs } from '../../model/Prefs';
import { terminalThemeOf, termColor, TerminalTheme } from '../../model/TerminalThemes';
import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { CapsuleButton, ButtonKind } from '../../components/Controls';
import { KeyBar, KeyDef, KeyInput } from '../../components/KeyBar';

const INPUT_ID = 'terminal_key_input';

/** 全角字符（占两列）：CJK、谚文、全角符号等常见范围。 */
function isWide(cp: number): boolean {
  return (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x2E80 && cp <= 0xA4CF) || (cp >= 0xAC00 && cp <= 0xD7A3)
    || (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE30 && cp <= 0xFE4F) || (cp >= 0xFF00 && cp <= 0xFF60)
    || (cp >= 0xFFE0 && cp <= 0xFFE6) || (cp >= 0x1F300 && cp <= 0x1FAFF) || (cp >= 0x20000 && cp <= 0x3FFFD);
}

/**
 * 终端：内核的 vt100 屏幕模型（TerminalScreen）+ Canvas 逐格绘制。有新输出时取快照重画（最多 60 帧）。
 * 点按弹出键盘，上下滑动翻看历史，键盘上方是特殊键条（esc tab ctrl alt 方向 等，与 iOS 键位一致）。
 */
@ComponentV2
export struct TerminalView {
  @Param @Require session: TerminalSession;
  @Event onMinimize: () => void = () => {};
  @Local keyboard: boolean = false;
  @Local mods: string[] = [];
  @Local scroll: number = 0;
  @Local title: string = '';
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
  private lastState: TermStateJs | null = null;

  private fontSize(): number {
    return prefs.terminalFontSize;
  }

  private th(): TerminalTheme {
    return terminalThemeOf(prefs.terminalTheme);
  }

  private measure(): void {
    const fs = this.fontSize();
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
    const cols = Math.max(20, Math.floor((this.w - 8) / this.cellW));
    const rows = Math.max(5, Math.floor((this.h - 4) / this.cellH));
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
    }, 16);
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
    this.lastState = st;
    if (st === null) {
      return;
    }
    if (st.title !== this.title) {
      this.title = st.title;
    }
    const fs = this.fontSize();
    const cw = this.cellW;
    const ch = this.cellH;
    const ox = 4;
    const oy = 2;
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
    // 光标（块状，反色显示光标下的字）
    if (st.cursorVisible && this.session.state === SessionState.OPEN) {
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

  // ---------------- 输入 ----------------

  private send(text: string): void {
    this.scroll = 0;
    this.session.write(text);
  }

  private onText(text: string): void {
    if (this.mods.indexOf('ctrl') >= 0 && text.length === 1) {
      const code = text.toLowerCase().charCodeAt(0);
      if (code >= 97 && code <= 122) {
        this.mods = [];
        this.send(String.fromCharCode(code - 96));
        return;
      }
    }
    const alt = this.mods.indexOf('alt') >= 0;
    this.mods = [];
    this.send(alt ? '\u001b' + text : text);
  }

  private arrow(dir: string): string {
    const app1 = this.lastState?.applicationCursor ?? false;
    return '\u001b' + (app1 ? 'O' : '[') + dir;
  }

  private onKey(id: string): void {
    switch (id) {
      case 'ctrl':
      case 'alt':
        this.mods = this.mods.indexOf(id) >= 0 ? this.mods.filter((m: string) => m !== id) : this.mods.concat([id]);
        return;
      case 'hide':
        this.hideKeyboard();
        return;
      case 'paste':
        this.paste();
        return;
      case 'esc': this.send('\u001b'); break;
      case 'tab': this.send('\t'); break;
      case 'up': this.send(this.arrow('A')); break;
      case 'down': this.send(this.arrow('B')); break;
      case 'right': this.send(this.arrow('C')); break;
      case 'left': this.send(this.arrow('D')); break;
      case 'home': this.send('\u001b[H'); break;
      case 'end': this.send('\u001b[F'); break;
      case 'pgup': this.send('\u001b[5~'); break;
      case 'pgdn': this.send('\u001b[6~'); break;
      case 'del': this.send('\u001b[3~'); break;
      case 'bksp': this.send('\u007f'); break;
      case 'enter': this.send('\r'); break;
      default:
        if (id.length === 1) {
          this.onText(id);
        }
        return;
    }
    this.mods = [];
  }

  /** 物理键盘：特殊键转成终端序列；Ctrl+字母发控制字符。普通字符交给输入框（输入法）。 */
  hardKey(e: KeyEvent): boolean {
    if (e.type !== KeyType.Down) {
      return false;
    }
    const ctrl = e.keyCode >= 2017 && e.keyCode <= 2042 && (e.getModifierKeyState?.(['Ctrl']) ?? false);
    if (ctrl) {
      this.send(String.fromCharCode(e.keyCode - 2017 + 1));
      return true;
    }
    switch (e.keyCode) {
      case 2054: this.send('\r'); return true;
      case 2119: this.send('\r'); return true;
      case 2055: this.send('\u007f'); return true;
      case 2049: this.send('\t'); return true;
      case 2070: this.send('\u001b'); return true;
      case 2012: this.send(this.arrow('A')); return true;
      case 2013: this.send(this.arrow('B')); return true;
      case 2015: this.send(this.arrow('C')); return true;
      case 2014: this.send(this.arrow('D')); return true;
      case 2081: this.send('\u001b[H'); return true;
      case 2082: this.send('\u001b[F'); return true;
      case 2068: this.send('\u001b[5~'); return true;
      case 2069: this.send('\u001b[6~'); return true;
      case 2071: this.send('\u001b[3~'); return true;
      default: return false;
    }
  }

  private paste(): void {
    const pb = pasteboard.getSystemPasteboard();
    pb.getData().then((data: pasteboard.PasteData) => {
      const text = data.getPrimaryText();
      if (text !== undefined && text.length > 0) {
        const bracket = this.lastState?.bracketedPaste ?? false;
        this.send(bracket ? '\u001b[200~' + text + '\u001b[201~' : text);
      }
    }).catch(() => {
      app.showToast(t('rd_clipboard_empty'), true);
    });
  }

  private keyDefs(): KeyDef[] {
    return [
      new KeyDef('hide', '', Lucide.chevronDown),
      new KeyDef('esc', 'esc'),
      new KeyDef('tab', 'tab'),
      new KeyDef('ctrl', 'ctrl', '', true),
      new KeyDef('alt', 'alt', '', true),
      new KeyDef('left', '', Lucide.arrowLeft),
      new KeyDef('up', '', Lucide.arrowUp),
      new KeyDef('down', '', Lucide.arrowDown),
      new KeyDef('right', '', Lucide.arrowRight),
      new KeyDef('enter', '', Lucide.cornerDownLeft),
      new KeyDef('paste', '', Lucide.clipboard),
      new KeyDef('|', '|'),
      new KeyDef('/', '/'),
      new KeyDef('-', '-'),
      new KeyDef('~', '~'),
      new KeyDef('home', 'home'),
      new KeyDef('end', 'end'),
      new KeyDef('pgup', 'pgup'),
      new KeyDef('pgdn', 'pgdn'),
      new KeyDef('del', 'del'),
    ];
  }

  private showKeyboard(): void {
    this.keyboard = true;
    setTimeout(() => this.getUIContext().getFocusController().requestFocus(INPUT_ID), 50);
  }

  private hideKeyboard(): void {
    this.keyboard = false;
    this.mods = [];
    this.getUIContext().getFocusController().clearFocus();
  }

  @Builder
  topBar() {
    Row({ space: 8 }) {
      Stack() {
        Icon({ d: Lucide.chevronDown, iconSize: 20, weight: 2.2, color: '#FFFFFF' })
      }
      .width(40).height(40).borderRadius(20).backgroundColor('#33FFFFFF')
      .onClick(() => this.onMinimize())
      Column({ space: 1 }) {
        Text(this.session.title).fontSize(Type.subheadline).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').maxLines(1)
        Text(this.session.state === SessionState.CONNECTING ? t('terminal_connecting')
          : (this.session.state === SessionState.OPEN ? (this.title.length > 0 ? this.title : t('ssh_connected')) : this.session.message))
          .fontSize(Type.caption1)
          .fontColor('#99FFFFFF')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Stack() {
        Text('A-').fontSize(Type.footnote).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      }
      .width(40).height(40).borderRadius(20).backgroundColor('#33FFFFFF')
      .onClick(() => {
        prefs.setTerminalFontSize(prefs.terminalFontSize - 1);
        this.layout();
      })
      Stack() {
        Text('A+').fontSize(Type.footnote).fontWeight(FontWeight.Bold).fontColor('#FFFFFF')
      }
      .width(40).height(40).borderRadius(20).backgroundColor('#33FFFFFF')
      .onClick(() => {
        prefs.setTerminalFontSize(prefs.terminalFontSize + 1);
        this.layout();
      })
      Stack() {
        Icon({ d: Lucide.x, iconSize: 18, weight: 2.2, color: '#FF4245' })
      }
      .width(40).height(40).borderRadius(20).backgroundColor('#33FFFFFF')
      .onClick(() => app.sessions.close(this.session.id))
    }
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .width('100%')
  }

  build() {
    Column() {
      this.topBar()
      Stack() {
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
              PanGesture({ direction: PanDirection.Vertical, distance: 6 })
                .onActionStart(() => { this.panStartScroll = this.scroll; })
                .onActionUpdate((e: GestureEvent) => {
                  const max = this.lastState?.scrollbackLen ?? 0;
                  const lines = Math.round(e.offsetY / this.cellH);
                  const next = Math.min(max, Math.max(0, this.panStartScroll + lines));
                  if (next !== this.scroll) {
                    this.scroll = next;
                    this.requestDraw();
                  }
                }),
              TapGesture().onAction(() => {
                if (this.keyboard) {
                  this.getUIContext().getFocusController().requestFocus(INPUT_ID);
                } else {
                  this.showKeyboard();
                }
              })
            )
          )
        if (this.session.state === SessionState.FAILED || this.session.state === SessionState.EXITED) {
          Column({ space: 12 }) {
            Text(this.session.message).fontSize(Type.subheadline).fontColor('#CCFFFFFF').textAlign(TextAlign.Center).maxLines(4)
            CapsuleButton({ label: t('terminal_reconnect'), kind: ButtonKind.FILLED, full: false, onTap: () => this.session.reconnect() })
          }
          .padding(20)
          .borderRadius(22)
          .backgroundColor('#CC202022')
        } else if (this.session.state === SessionState.CONNECTING) {
          LoadingProgress().width(36).height(36).color('#FFFFFF')
        }
      }
      .layoutWeight(1)
      .width('100%')
      if (this.keyboard) {
        KeyBar({ keys: this.keyDefs(), active: this.mods, dark: true, onKey: (id: string) => this.onKey(id) })
        KeyInput({
          inputId: INPUT_ID,
          ascii: true,
          onText: (s: string) => this.onText(s),
          onBackspace: () => this.send('\u007f'),
          onEnter: () => this.send('\r'),
          onHardKey: (e: KeyEvent) => this.hardKey(e),
          onFocusChange: (f: boolean) => {
            if (!f) {
              this.keyboard = false;
            }
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.th().background)
    .focusable(true)
    .onKeyEvent((e: KeyEvent) => {
      if (this.hardKey(e)) {
        e.stopPropagation();
      }
    })
  }

  /** 有新输出：在界面线程上立即重画（放进定时器里画，画布不一定马上提交到屏幕）。内核那边每次快照前只通知一次。 */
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
    }
  }
}

/** 主题背景（会话层底色用）。 */
export function terminalBackground(): string {
  return terminalThemeOf(prefs.terminalTheme).background;
}

export function unusedTheme(): string {
  return theme.c.label;
}
