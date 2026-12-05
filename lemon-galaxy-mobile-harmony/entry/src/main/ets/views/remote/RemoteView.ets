import { window } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { vibrator } from '@kit.SensorServiceKit';
import { DisplayInfoJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { RemoteSession, SessionState } from '../../model/Sessions';
import { prefs, QUALITIES, Quality } from '../../model/Prefs';
import { theme, Type, Density } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { CapsuleButton, ButtonKind } from '../../components/Controls';
import { KeyBar, KeyDef, KeyInput } from '../../components/KeyBar';
import { Viewport } from './Viewport';
import { Hid } from './Hid';
import { GestureSink, RemoteGestures } from './Gestures';

const KB_INPUT_ID = 'remote_key_input';

enum RdPanel {
  NONE = 0,
  DISPLAYS = 1,
  SHORTCUTS = 2,
  QUALITY = 3,
  /** 被控是 Mac 时的「更多」：操作方式、快捷键、画质、收起、断开 */
  MORE = 4
}

class Shortcut {
  label: string;
  run: () => void;

  constructor(label: string, run: () => void) {
    this.label = label;
    this.run = run;
  }
}

/** 手势回调转给 RemoteView（ArkTS 的组件不能直接实现接口）。 */
class ViewSink implements GestureSink {
  private v: RemoteView;

  constructor(v: RemoteView) {
    this.v = v;
  }

  tap(x: number, y: number): void { this.v.onTap(x, y); }
  twoFingerTap(): void { this.v.click('right', this.v.cursorX, this.v.cursorY); }
  twoFingerDoubleTap(x: number, y: number): void { this.v.vp = this.v.vp.toggled(x, y); }
  longPress(x: number, y: number): void { this.v.onLongPress(x, y); }
  dragStart(x: number, y: number, after: boolean): void { this.v.dragBegin(x, y, after); }
  dragMove(x: number, y: number, dx: number, dy: number): void { this.v.dragUpdate(x, y, dx, dy); }
  dragEnd(): void { this.v.dragFinish(); }
  scroll(dx: number, dy: number): void { this.v.onScroll(dx, dy); }
  pinch(f: number, fx: number, fy: number, tx: number, ty: number): void { this.v.vp = this.v.vp.pinched(f, fx, fy, tx, ty); }
  pinchEnd(): void {}
  twoFingerPan(dx: number, dy: number): void { this.v.vp = this.v.vp.panned(dx, dy); }
  panWhenZoomed(): boolean { return this.v.vp.isZoomed && !this.v.session.mouseMode; }
}

/**
 * 远程桌面：画面（XComponent 表面，内核硬件解码直接画）、手势（触控 / 鼠标两种操作方式）、
 * 右缘把手 → 竖排玻璃菜单 → 左侧二级面板（显示器、快捷键、画质），键盘与特殊键条。远程浮层永远深色。
 */
@ComponentV2
export struct RemoteView {
  @Param @Require session: RemoteSession;
  @Event onMinimize: () => void = () => {};
  @Local vp: Viewport = new Viewport(1, 1, 1, 1);
  @Local menuOpen: boolean = false;
  @Local panel: RdPanel = RdPanel.NONE;
  @Local keyboard: boolean = false;
  @Local mods: string[] = [];
  @Local cursorX: number = 0;
  @Local cursorY: number = 0;
  private controller: XComponentController = new XComponentController();
  private gestures: RemoteGestures | null = null;
  private dragDown: boolean = false;
  private scrollRestX: number = 0;
  private scrollRestY: number = 0;
  private cw: number = 1;
  /** 本机最后一次发出移动的时刻：此后 0.5 秒内不采用被控端回报的光标（多半是自己发出去又绕回来的旧位置） */
  private lastLocalMove: number = 0;
  private ch: number = 1;

  aboutToAppear(): void {
    const sink = new ViewSink(this);
    this.gestures = new RemoteGestures(sink);
    this.setImmersive(true);
  }

  aboutToDisappear(): void {
    this.setImmersive(false);
  }

  /** 远程画面全屏沉浸：藏起系统栏；手机上转横屏（与安卓一致，平板跟随方向）。 */
  private setImmersive(on: boolean): void {
    const win = app.window;
    if (win === null) {
      return;
    }
    try {
      win.setWindowSystemBarEnable(on ? [] : ['status', 'navigation']);
      win.setWindowKeepScreenOn(on);
      if (!app.wide || !on) {
        win.setPreferredOrientation(on ? window.Orientation.AUTO_ROTATION_LANDSCAPE : window.Orientation.AUTO_ROTATION_RESTRICTED);
      }
    } catch (e) {
      // 窗口已销毁
    }
  }

  private updateViewport(): void {
    const s = this.session;
    if (s.videoW > 0 && s.videoH > 0) {
      const first = this.vp.remoteW <= 1;
      this.vp = this.vp.resized(this.cw, this.ch, s.videoW, s.videoH);
      if (first || this.cursorX >= s.videoW || this.cursorY >= s.videoH) {
        this.cursorX = Math.floor(s.videoW / 2);
        this.cursorY = Math.floor(s.videoH / 2);
      }
    } else {
      this.vp = new Viewport(this.cw, this.ch, 1, 1);
    }
  }

  // ---------------- 输入 ----------------

  private canInput(): boolean {
    return this.session.display !== null && this.session.canControl;
  }

  private move(x: number, y: number): void {
    this.cursorX = x;
    this.cursorY = y;
    this.lastLocalMove = Date.now();
    this.session.display?.mouseMove(x, y);
  }

  click(button: string, x: number, y: number): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    this.cursorX = x;
    this.cursorY = y;
    this.lastLocalMove = Date.now();
    d.mouseMove(x, y);
    d.mouseButton(button, true, x, y);
    d.mouseButton(button, false, x, y);
  }

  onTap(x: number, y: number): void {
    if (this.menuOpen) {
      this.menuOpen = false;
      this.panel = RdPanel.NONE;
      return;
    }
    if (this.session.mouseMode) {
      this.click('left', this.cursorX, this.cursorY);
    } else {
      this.click('left', this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  onLongPress(x: number, y: number): void {
    if (!this.session.mouseMode) {
      try {
        vibrator.startVibration({ type: 'time', duration: 20 }, { id: 0, usage: 'touch' });
      } catch (e) {
        // 没有马达
      }
      this.click('right', this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  dragBegin(x: number, y: number, afterLongPress: boolean): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    if (this.session.mouseMode) {
      if (afterLongPress) {
        d.mouseButton('left', true, this.cursorX, this.cursorY);
        this.dragDown = true;
      }
    } else if (!afterLongPress) {
      const rx = this.vp.toRemoteX(x);
      const ry = this.vp.toRemoteY(y);
      this.move(rx, ry);
      d.mouseButton('left', true, rx, ry);
      this.dragDown = true;
    }
  }

  dragUpdate(x: number, y: number, dx: number, dy: number): void {
    if (!this.canInput()) {
      return;
    }
    if (this.session.mouseMode) {
      // 触控板：相对移动，带一点加速；放大后画面跟着光标走
      const k = this.vp.remotePerView() * 1.6;
      const nx = Math.min(Math.max(0, this.session.videoW - 1), Math.max(0, Math.round(this.cursorX + dx * k)));
      const ny = Math.min(Math.max(0, this.session.videoH - 1), Math.max(0, Math.round(this.cursorY + dy * k)));
      this.move(nx, ny);
      this.vp = this.vp.follow(nx, ny);
    } else if (this.dragDown) {
      this.move(this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  dragFinish(): void {
    if (this.dragDown) {
      this.session.display?.mouseButton('left', false, this.cursorX, this.cursorY);
      this.dragDown = false;
    }
  }

  /** 自然滚动：手指上推 = 内容上移；不足一个被控像素的余量留到下次。 */
  onScroll(dx: number, dy: number): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    const k = this.vp.remotePerView();
    this.scrollRestX += dx * k;
    this.scrollRestY += dy * k;
    const sx = Math.trunc(this.scrollRestX);
    const sy = Math.trunc(this.scrollRestY);
    if (sx === 0 && sy === 0) {
      return;
    }
    this.scrollRestX -= sx;
    this.scrollRestY -= sy;
    d.wheel(sx, sy);
  }

  private tapKey(usage: number): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    const held = this.heldMods();
    for (const m of held) {
      d.key(m, true);
    }
    d.key(usage, true);
    d.key(usage, false);
    for (let i = held.length - 1; i >= 0; i--) {
      d.key(held[i], false);
    }
    this.mods = [];
  }

  private heldMods(): number[] {
    const out: number[] = [];
    if (this.mods.indexOf('ctrl') >= 0) {
      out.push(Hid.CTRL);
    }
    if (this.mods.indexOf('alt') >= 0) {
      out.push(Hid.ALT);
    }
    if (this.mods.indexOf('win') >= 0) {
      out.push(Hid.GUI);
    }
    if (this.mods.indexOf('shift') >= 0) {
      out.push(Hid.SHIFT);
    }
    return out;
  }

  private combo(keys: number[]): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    const main = keys[keys.length - 1];
    const mods = keys.slice(0, keys.length - 1);
    for (const m of mods) {
      d.key(m, true);
    }
    d.key(main, true);
    d.key(main, false);
    for (let i = mods.length - 1; i >= 0; i--) {
      d.key(mods[i], false);
    }
  }

  /** 输入法打出的字：有修饰键锁定时按键码发（修饰键 + 任意 ASCII 自动补 Shift），否则直接发文字。 */
  private onText(text: string): void {
    const d = this.session.display;
    if (d === null || !this.canInput()) {
      return;
    }
    if (this.mods.length > 0 && text.length === 1) {
      const shift: boolean[] = [false];
      const u = Hid.usage(text, shift);
      if (u >= 0) {
        if (shift[0] && this.mods.indexOf('shift') < 0) {
          this.mods = this.mods.concat(['shift']);
        }
        this.tapKey(u);
        return;
      }
    }
    d.text(text);
  }

  private onKeyBar(id: string): void {
    switch (id) {
      case 'ctrl':
      case 'alt':
      case 'win':
      case 'shift':
        this.mods = this.mods.indexOf(id) >= 0 ? this.mods.filter((m: string) => m !== id) : this.mods.concat([id]);
        return;
      case 'hide':
        this.hideKeyboard();
        return;
      case 'esc': this.tapKey(Hid.ESC); return;
      case 'tab': this.tapKey(Hid.TAB); return;
      case 'up': this.tapKey(Hid.UP); return;
      case 'down': this.tapKey(Hid.DOWN); return;
      case 'left': this.tapKey(Hid.LEFT); return;
      case 'right': this.tapKey(Hid.RIGHT); return;
      case 'bksp': this.tapKey(Hid.BACKSPACE); return;
      case 'enter': this.tapKey(Hid.ENTER); return;
      case 'del': this.tapKey(Hid.DELETE); return;
      case 'home': this.tapKey(Hid.HOME); return;
      case 'end': this.tapKey(Hid.END); return;
      case 'pgup': this.tapKey(Hid.PAGE_UP); return;
      case 'pgdn': this.tapKey(Hid.PAGE_DOWN); return;
      default:
        if (id.startsWith('f')) {
          this.tapKey(Hid.f(Number(id.substring(1))));
        }
    }
  }

  private keyDefs(): KeyDef[] {
    const mac = this.session.peer?.info().platform === 'macos';
    const keys: KeyDef[] = [
      new KeyDef('hide', '', Lucide.chevronDown),
      new KeyDef('esc', 'esc'),
      new KeyDef('tab', 'tab'),
      new KeyDef('ctrl', 'ctrl', '', true),
      new KeyDef('alt', mac ? '⌥' : 'alt', '', true),
      new KeyDef('win', mac ? '⌘' : 'win', '', true),
      new KeyDef('shift', '⇧', '', true),
      new KeyDef('left', '', Lucide.arrowLeft),
      new KeyDef('up', '', Lucide.arrowUp),
      new KeyDef('down', '', Lucide.arrowDown),
      new KeyDef('right', '', Lucide.arrowRight),
      new KeyDef('bksp', '', Lucide.delete),
      new KeyDef('enter', '', Lucide.cornerDownLeft),
      new KeyDef('del', 'del'),
      new KeyDef('home', 'home'),
      new KeyDef('end', 'end'),
      new KeyDef('pgup', 'pgup'),
      new KeyDef('pgdn', 'pgdn'),
    ];
    for (let i = 1; i <= 12; i++) {
      keys.push(new KeyDef('f' + i, 'F' + i));
    }
    return keys;
  }

  private showKeyboard(): void {
    this.keyboard = true;
    this.menuOpen = false;
    this.panel = RdPanel.NONE;
    setTimeout(() => {
      this.getUIContext().getFocusController().requestFocus(KB_INPUT_ID);
    }, 50);
  }

  private hideKeyboard(): void {
    this.keyboard = false;
    this.mods = [];
    this.getUIContext().getFocusController().clearFocus();
  }

  /** 外接键盘直通：按下 / 抬起都按 HID 键码发给被控端。 */
  hardKey(e: KeyEvent): boolean {
    const u = Hid.fromKeyCode(e.keyCode);
    const d = this.session.display;
    if (u < 0 || d === null || !this.canInput()) {
      return false;
    }
    d.key(u, e.type === KeyType.Down);
    return true;
  }

  private shortcuts(): Shortcut[] {
    const mac = this.session.peer?.info().platform === 'macos';
    const mod = mac ? Hid.GUI : Hid.CTRL;
    const d = this.session.display;
    const list: Shortcut[] = [
      new Shortcut(t('combo_copy'), () => this.combo([mod, Hid.letter('c')])),
      new Shortcut(t('combo_paste'), () => this.combo([mod, Hid.letter('v')])),
      new Shortcut(t('combo_cut'), () => this.combo([mod, Hid.letter('x')])),
      new Shortcut(t('combo_undo'), () => this.combo([mod, Hid.letter('z')])),
      new Shortcut(t('combo_select_all'), () => this.combo([mod, Hid.letter('a')])),
    ];
    if (mac) {
      list.push(new Shortcut(t('combo_cmd'), () => this.combo([Hid.GUI])));
      list.push(new Shortcut(t('combo_cmd_tab'), () => this.combo([Hid.GUI, Hid.TAB])));
      list.push(new Shortcut(t('combo_spotlight'), () => this.combo([Hid.GUI, Hid.SPACE])));
      list.push(new Shortcut(t('combo_mission_control'), () => this.combo([Hid.CTRL, Hid.UP])));
      list.push(new Shortcut(t('combo_close_window'), () => this.combo([Hid.GUI, Hid.letter('w')])));
      list.push(new Shortcut(t('combo_quit_app'), () => this.combo([Hid.GUI, Hid.letter('q')])));
      list.push(new Shortcut(t('combo_force_quit'), () => this.combo([Hid.GUI, Hid.ALT, Hid.ESC])));
      list.push(new Shortcut(t('combo_lock'), () => d?.combo('lockScreen')));
    } else {
      list.push(new Shortcut(t('combo_ctrl_alt_del'), () => d?.combo('ctrlAltDel')));
      list.push(new Shortcut(t('combo_win'), () => d?.combo('winKey')));
      list.push(new Shortcut(t('combo_alt_tab'), () => d?.combo('altTab')));
      list.push(new Shortcut(t('combo_alt_f4'), () => this.combo([Hid.ALT, Hid.f(4)])));
      list.push(new Shortcut(t('combo_task_manager'), () => d?.combo('taskManager')));
      list.push(new Shortcut(t('combo_show_desktop'), () => d?.combo('showDesktop')));
      list.push(new Shortcut(t('combo_lock'), () => d?.combo('lockScreen')));
    }
    return list;
  }

  // ---------------- 界面 ----------------

  @Builder
  glass() {
  }

  /** 被控是 Mac：菜单换成键盘、显示器、所有窗口（调度中心）、更多，其余收进「更多」（与安卓、iOS 一致，参照 UU 远程） */
  private macMenu(): boolean {
    return this.session.peer?.info().platform === 'macos';
  }

  private toggleMouseMode(): void {
    this.session.mouseMode = !this.session.mouseMode;
    prefs.setRemoteMouseMode(this.session.mouseMode);
    app.showToast(this.session.mouseMode ? t('rd_mode_mouse_hint') : t('rd_mode_touch_hint'));
  }

  @Builder
  menu() {
    Column({ space: 2 }) {
      DockItem({
        icon: Lucide.keyboard, label: t('rd_keyboard'), active: this.keyboard,
        onTap: () => {
          if (this.keyboard) {
            this.hideKeyboard();
          } else {
            this.showKeyboard();
          }
        }
      })
      if (this.macMenu()) {
        this.macItems()
      } else {
        this.standardItems()
      }
    }
    .padding(4)
    .borderRadius(22)
    .backgroundColor('#B8202022')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, { colorMode: ThemeColorMode.DARK })
    .border({ width: 0.5, color: '#33FFFFFF' })
  }

  @Builder
  macItems() {
    if (this.session.displays.length > 1) {
      DockItem({
        icon: Lucide.monitor, label: t('rd_display'), active: this.panel === RdPanel.DISPLAYS,
        onTap: () => { this.panel = this.panel === RdPanel.DISPLAYS ? RdPanel.NONE : RdPanel.DISPLAYS; }
      })
    }
    DockItem({
      icon: Lucide.squareStack, label: t('rd_all_windows'),
      onTap: () => {
        // 调度中心（⌃↑）：显示所有窗口和桌面；收起菜单看得到对方的画面
        this.combo([Hid.CTRL, Hid.UP]);
        this.panel = RdPanel.NONE;
        this.menuOpen = false;
      }
    })
    if (this.vp.isZoomed) {
      DockItem({ icon: Lucide.minimize, label: t('rd_fit'), onTap: () => { this.vp = this.vp.fit(); } })
    }
    DockItem({
      icon: Lucide.ellipsis, label: t('rd_more'),
      active: this.panel === RdPanel.MORE || this.panel === RdPanel.SHORTCUTS || this.panel === RdPanel.QUALITY,
      onTap: () => { this.panel = this.panel === RdPanel.MORE ? RdPanel.NONE : RdPanel.MORE; }
    })
  }

  @Builder
  standardItems() {
    DockItem({
      icon: this.session.mouseMode ? Lucide.mousePointer2 : Lucide.hand,
      label: this.session.mouseMode ? t('rd_mode_mouse') : t('rd_mode_touch'),
      onTap: () => { this.toggleMouseMode(); }
    })
    if (this.session.displays.length > 1) {
      DockItem({
        icon: Lucide.monitor, label: t('rd_display'), active: this.panel === RdPanel.DISPLAYS,
        onTap: () => { this.panel = this.panel === RdPanel.DISPLAYS ? RdPanel.NONE : RdPanel.DISPLAYS; }
      })
    }
    DockItem({
      icon: Lucide.command, label: t('rd_shortcuts'), active: this.panel === RdPanel.SHORTCUTS,
      onTap: () => { this.panel = this.panel === RdPanel.SHORTCUTS ? RdPanel.NONE : RdPanel.SHORTCUTS; }
    })
    DockItem({
      icon: Lucide.zap, label: t('rd_quality'), active: this.panel === RdPanel.QUALITY,
      onTap: () => { this.panel = this.panel === RdPanel.QUALITY ? RdPanel.NONE : RdPanel.QUALITY; }
    })
    if (this.vp.isZoomed) {
      DockItem({ icon: Lucide.minimize, label: t('rd_fit'), onTap: () => { this.vp = this.vp.fit(); } })
    }
    DockItem({
      icon: Lucide.chevronDown, label: t('rd_minimize'),
      onTap: () => {
        this.menuOpen = false;
        this.onMinimize();
      }
    })
    DockItem({
      icon: Lucide.x, label: t('rd_disconnect'), danger: true,
      onTap: () => {
        this.menuOpen = false;
        app.sessions.close(this.session.id);
      }
    })
  }

  @Builder
  panelRow(label: string, value: string, checked: boolean, onTap: () => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label).fontSize(Type.subheadline).fontColor('#FFFFFF').maxLines(1)
        if (value.length > 0) {
          Text(value).fontSize(Type.caption1).fontColor('#99FFFFFF').maxLines(1)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (checked) {
        Icon({ d: Lucide.check, iconSize: 16, weight: 2.6, color: theme.c.accent })
      }
    }
    .padding({ left: 14, right: 12 })
    .height(46)
    .width('100%')
    .borderRadius(14)
    .stateStyles({ pressed: { .backgroundColor('#26FFFFFF') } })
    .onClick(onTap)
  }

  @Builder
  panelView() {
    Scroll() {
      Column({ space: 2 }) {
        if (this.panel === RdPanel.DISPLAYS) {
          ForEach(this.session.displays, (d: DisplayInfoJs, i: number) => {
            this.panelRow(d.name.length > 0 ? d.name : t('rd_display_n', i + 1, this.session.displays.length),
              d.width + '×' + d.height + (d.primary ? ' · ' + t('rd_primary') : '') + (d.isVirtual ? ' · ' + t('rd_virtual') : ''),
              i === this.session.displayIndex, () => {
                this.session.switchDisplay(i);
                this.panel = RdPanel.NONE;
              })
          }, (d: DisplayInfoJs) => String(d.id))
        } else if (this.panel === RdPanel.SHORTCUTS) {
          ForEach(this.shortcuts(), (s: Shortcut) => {
            this.panelRow(s.label, '', false, () => s.run())
          }, (s: Shortcut) => s.label)
        } else if (this.panel === RdPanel.MORE) {
          this.panelRow(this.session.mouseMode ? t('rd_mode_mouse') : t('rd_mode_touch'), '', this.session.mouseMode, () => { this.toggleMouseMode(); })
          this.panelRow(t('rd_shortcuts'), '', false, () => { this.panel = RdPanel.SHORTCUTS; })
          this.panelRow(t('rd_quality'), '', false, () => { this.panel = RdPanel.QUALITY; })
          this.panelRow(t('rd_minimize'), '', false, () => {
            this.panel = RdPanel.NONE;
            this.menuOpen = false;
            this.onMinimize();
          })
          this.panelRow(t('rd_disconnect'), '', false, () => {
            this.panel = RdPanel.NONE;
            this.menuOpen = false;
            app.sessions.close(this.session.id);
          })
        } else if (this.panel === RdPanel.QUALITY) {
          ForEach(QUALITIES, (q: Quality) => {
            this.panelRow(t(q.label), q.kbps > 0 ? (q.kbps / 1000) + ' Mbps · ' + q.fps + ' fps' : q.fps + ' fps',
              this.session.quality === q.key, () => {
                this.session.setQuality(q.key);
                this.panel = RdPanel.NONE;
              })
          }, (q: Quality) => q.key)
        }
      }
      .padding(6)
    }
    .width(240)
    .constraintSize({ maxHeight: '80%' })
    .scrollBar(BarState.Off)
    .borderRadius(22)
    .backgroundColor('#B8202022')
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, { colorMode: ThemeColorMode.DARK })
    .border({ width: 0.5, color: '#33FFFFFF' })
  }

  @Builder
  statusOverlay() {
    if (this.session.state === SessionState.FAILED) {
      Column({ space: 14 }) {
        Icon({ d: Lucide.monitor, iconSize: 48, weight: 1.3, color: '#99FFFFFF' })
        Text(t('rd_failed')).fontSize(Type.headline).fontColor('#FFFFFF')
        Text(this.session.message).fontSize(Type.subheadline).fontColor('#99FFFFFF').textAlign(TextAlign.Center).maxLines(4)
        Row({ space: 10 }) {
          CapsuleButton({ label: t('retry'), kind: ButtonKind.FILLED, full: false, onTap: () => { this.session.retry(); } })
          CapsuleButton({ label: t('rd_disconnect'), kind: ButtonKind.GRAY, full: false, onTap: () => app.sessions.close(this.session.id) })
        }
      }
      .padding(30)
      .constraintSize({ maxWidth: 420 })
    } else if (!this.session.firstFrame) {
      Column({ space: 14 }) {
        LoadingProgress().width(40).height(40).color('#FFFFFF')
        Text(t('rd_connecting')).fontSize(Type.subheadline).fontColor('#CCFFFFFF')
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 画面
      XComponent({ id: 'rd_' + this.session.id, type: XComponentType.SURFACE, controller: this.controller })
        .onLoad(() => {
          this.session.setSurface(this.controller.getXComponentSurfaceId());
        })
        .onDestroy(() => {
          this.session.setSurface('');
        })
        .width(this.vp.remoteW > 1 ? this.vp.contentW : '100%')
        .height(this.vp.remoteW > 1 ? this.vp.contentH : '100%')
        .position({ x: this.vp.remoteW > 1 ? this.vp.left : 0, y: this.vp.remoteW > 1 ? this.vp.top : 0 })
        .hitTestBehavior(HitTestMode.None)

      // 手势层
      Column()
        .width('100%')
        .height('100%')
        .onTouch((e: TouchEvent) => this.gestures?.onTouch(e))

      Stack() {
        this.statusOverlay()
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

      // 本地画的光标（被控端支持 client_cursor 时，鼠标模式下画；热点在箭头尖）
      if (this.session.clientCursor && this.session.mouseMode && this.session.firstFrame && this.vp.remoteW > 1) {
        PointerArrow()
          .position({ x: this.vp.toViewX(this.cursorX) - 1, y: this.vp.toViewY(this.cursorY) - 1 })
          .hitTestBehavior(HitTestMode.None)
      }

      // 右缘把手与菜单：外层整块透传触摸，只有把手、菜单、面板本身接住（不会漏到下面的画面手势）
      Stack({ alignContent: Alignment.End }) {
        Row({ space: 8 }) {
          if (this.menuOpen && this.panel !== RdPanel.NONE) {
            this.panelView()
          }
          if (this.menuOpen) {
            this.menu()
          } else {
            // 细条本身很窄：外面包一块 28×104 的透明点击区
            Stack() {
              Column()
                .width(5)
                .height(64)
                .borderRadius(3)
                .backgroundColor('#99FFFFFF')
                .shadow({ radius: 6, color: '#66000000' })
            }
            .width(28)
            .height(104)
            .align(Alignment.End)
            .padding({ right: 4 })
            .onClick(() => { this.menuOpen = true; })

          }
        }
        .alignItems(VerticalAlign.Center)
        .padding({ right: this.menuOpen ? 8 : 2 })
        // Default：自身与子节点响应、挡住下面的画面手势（Block 会连子节点一起挡掉）
        .hitTestBehavior(HitTestMode.Default)
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

      // 键盘：特殊键条 + 看不见的输入框
      if (this.keyboard) {
        Column() {
          KeyBar({ keys: this.keyDefs(), active: this.mods, dark: true, onKey: (id: string) => this.onKeyBar(id) })
            .backgroundColor('#E6181818')
          KeyInput({
            inputId: KB_INPUT_ID,
            onText: (s: string) => this.onText(s),
            onBackspace: () => this.tapKey(Hid.BACKSPACE),
            onEnter: () => this.tapKey(Hid.ENTER),
            onHardKey: (e: KeyEvent) => this.hardKey(e),
            onFocusChange: (f: boolean) => {
              if (!f) {
                this.keyboard = false;
              }
            }
          })
        }
        .position({ x: 0, y: '100%' })
        .translate({ y: '-100%' })
        .width('100%')
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM, SafeAreaEdge.START, SafeAreaEdge.END])
    .onAreaChange((o: Area, n: Area) => {
      this.cw = Number(n.width);
      this.ch = Number(n.height);
      this.updateViewport();
    })
    .focusable(true)
    .defaultFocus(true)
    .onKeyEvent((e: KeyEvent) => {
      if (this.hardKey(e)) {
        e.stopPropagation();
      }
    })
  }

  @Monitor('session.cursorVersion')
  onCursorReport(): void {
    const d = this.session.display;
    if (d === null) {
      return;
    }
    const c = d.cursor();
    if (Date.now() - this.lastLocalMove > 500 && !this.dragDown) {
      this.cursorX = c.x;
      this.cursorY = c.y;
    }
  }

  @Monitor('session.videoW', 'session.videoH')
  onVideoSize(): void {
    this.updateViewport();
  }
}

/** 本地光标：白色箭头、深色描边（与系统箭头一致的比例），热点在左上角。 */
@ComponentV2
struct PointerArrow {
  private unit(px: number): number {
    return px / Density.value;
  }

  build() {
    Shape() {
      Path().commands('M1 1 L1 17.5 L5.2 13.6 L8 20 L10.6 18.9 L7.9 12.6 L13.6 12.6 Z').width(22).height(22)
    }
    .viewPort({ x: 0, y: 0, width: this.unit(22), height: this.unit(22) })
    .width(22)
    .height(22)
    .fill(Color.White)
    .stroke('#E6000000')
    .strokeWidth(this.unit(1.4))
    .strokeLineJoin(LineJoinStyle.Round)
    .shadow({ radius: 3, color: '#66000000', offsetY: 1 })
  }
}

/** 右缘竖排菜单的一项（永远深色玻璃上：白字，开启态强调色，断开红色）。 */
@ComponentV2
struct DockItem {
  @Param @Require icon: string;
  @Param @Require label: string;
  @Param active: boolean = false;
  @Param danger: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Column({ space: 3 }) {
      Icon({ d: this.icon, iconSize: 21, weight: 1.9, color: this.danger ? '#FF4245' : (this.active ? theme.c.accent : '#FFFFFF') })
      Text(this.label)
        .fontSize(10)
        .fontColor(this.danger ? '#FF4245' : (this.active ? theme.c.accent : '#D9FFFFFF'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .justifyContent(FlexAlign.Center)
    .width(60)
    .height(56)
    .borderRadius(16)
    .backgroundColor(this.active ? '#26FFFFFF' : Color.Transparent)
    .onClick(() => this.onTap())
  }
}
