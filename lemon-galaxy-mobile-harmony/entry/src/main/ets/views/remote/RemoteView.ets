import { window } from '@kit.ArkUI';
import { ApplicationStateChangeCallback } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { vibrator } from '@kit.SensorServiceKit';
import { CursorShapeJs, DisplayInfoJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, TargetRef } from '../../model/Navigator';
import { theme, Type, Density } from '../../theme/Theme';
import { Glyphs, Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { Icon } from '../../components/Icon';
import { ActivityIndicator } from '../../components/Controls';
import { KeyBar, KeyDef, KeyInput } from '../../components/KeyBar';
import { AlertAction, AlertRole, IosAlert, iosAlertOptions } from '../../components/Dialogs';
import { formatBytes } from '../../components/Common';
import { VoicePad } from '../voice/VoicePad';
import { voiceInput, VoicePhase } from '../../model/voice/VoiceInput';
import { Viewport } from './Viewport';
import { Hid } from './Hid';
import { GestureSink, RemoteGestures } from './Gestures';
import { formatElapsed, RemoteController, remotePrefs, RemoteStatus } from './RemoteController';
import { DockActions, DockPanel, RemoteDock } from './RemoteDock';
import { DockColors } from './DockStyle';
import { MouseKeysBar, MouseKeysLogic, Press } from './MouseKeys';
import { LocalClipboard, Recordings } from './Recordings';

const KB_INPUT_ID = 'remote_key_input';
/** 本机停手多久之后才采用被控端回报的光标位置（安卓 LocalPointer.QUIET_MS） */
const QUIET_MS = 500;
/** 远端隐藏了光标（或形状整张透明）时内置箭头的不透明度 */
const HIDDEN_POINTER_ALPHA = 0.45;
/** 远端形状最小画多大：每个被控端逻辑像素至少 0.4vp */
const MIN_VP_PER_LOGICAL_PX = 0.4;

/** 手势回调转给 RemoteView（ArkTS 的组件不能直接实现接口）。 */
class ViewSink implements GestureSink {
  private v: RemoteView;

  constructor(v: RemoteView) {
    this.v = v;
  }

  tap(x: number, y: number): void { this.v.onTap(x, y); }
  twoFingerTap(): void { this.v.click('right', this.v.ptrX, this.v.ptrY); }
  twoFingerDoubleTap(x: number, y: number): void { this.v.setViewport(this.v.vp.toggled(x, y), true); }
  longPress(x: number, y: number): void { this.v.onLongPress(x, y); }
  dragStart(x: number, y: number, after: boolean): void { this.v.dragBegin(x, y, after); }
  dragMove(x: number, y: number, dx: number, dy: number): void { this.v.dragUpdate(x, y, dx, dy); }
  dragEnd(): void { this.v.dragFinish(); }
  scroll(dx: number, dy: number): void { this.v.onScroll(dx, dy); }
  pinch(f: number, fx: number, fy: number, tx: number, ty: number): void { this.v.setViewport(this.v.vp.pinched(f, fx, fy, tx, ty), true); }
  pinchEnd(): void {}
  twoFingerPan(dx: number, dy: number): void { this.v.setViewport(this.v.vp.panned(dx, dy), false); }
  panWhenZoomed(): boolean { return this.v.vp.isZoomed && !this.v.ctl.mouseMode; }
}

/** 远端光标形状换成 PixelMap（按 id 缓存）；整张透明的记为 null（画半透明箭头）。 */
class ShapeCache {
  private map: Map<string, image.PixelMap | null> = new Map();

  get(s: CursorShapeJs): image.PixelMap | null {
    if (this.map.has(s.id)) {
      return this.map.get(s.id) ?? null;
    }
    let pm: image.PixelMap | null = null;
    let blank = true;
    for (let i = 3; i < s.rgba.length; i += 4) {
      if (s.rgba[i] !== 0) {
        blank = false;
        break;
      }
    }
    if (!blank) {
      try {
        const buf = s.rgba.buffer.slice(s.rgba.byteOffset, s.rgba.byteOffset + s.width * s.height * 4) as ArrayBuffer;
        pm = image.createPixelMapSync(buf, {
          size: { width: s.width, height: s.height },
          srcPixelFormat: image.PixelMapFormat.RGBA_8888,
          pixelFormat: image.PixelMapFormat.RGBA_8888,
          alphaType: image.AlphaType.UNPREMUL,
          editable: false
        });
      } catch (e) {
        pm = null;
      }
    }
    if (this.map.size > 64) {
      this.map.clear();
    }
    this.map.set(s.id, pm);
    return pm;
  }

  isBlank(s: CursorShapeJs): boolean {
    this.get(s);
    return this.map.get(s.id) === null;
  }
}

/**
 * 远程桌面（安卓 RemoteDesktopScreen）：画面（XComponent 表面，内核硬解直接画）+ 手势（触控 / 鼠标两种操作方式）+
 * 本机画的光标（远端形状或内置箭头）+ 右侧贴边菜单（RemoteDock）+ 悬浮鼠标按键 + 悬浮话筒 + 远程键盘 +
 * 录像计时与保存框 + 顶部短暂提示。远程浮层永远深色。
 */
@ComponentV2
export struct RemoteView {
  @Param @Require ctl: RemoteController;
  /** 所在路由（登记返回钩子用） */
  @Param @Require route: Route;
  @Local vp: Viewport = new Viewport(1, 1, 1, 1);
  @Local menuOpen: boolean = false;
  @Local panel: DockPanel = DockPanel.NONE;
  @Local addOpen: boolean = false;
  @Local keyboard: boolean = false;
  @Local mods: string[] = [];
  /** 本机记的光标位置（被控屏幕像素） */
  @Local ptrX: number = 0;
  @Local ptrY: number = 0;
  @Local ptrVisible: boolean = true;
  @Local cw: number = 0;
  @Local ch: number = 0;
  @Local noticeTitle: string = '';
  @Local noticeSub: string = '';
  @Local noticeOn: boolean = false;
  @Local now: number = Date.now();
  @Local portrait: boolean = false;
  private controller: XComponentController = new XComponentController();
  private gestures: RemoteGestures | null = null;
  private keys: MouseKeysLogic = new MouseKeysLogic();
  private shapes: ShapeCache = new ShapeCache();
  private dragDown: boolean = false;
  private scrollRestX: number = 0;
  private scrollRestY: number = 0;
  private lastLocalAt: number = 0;
  private ptrDisplay: number = -2;
  private noticeTimer: number = -1;
  private tickTimer: number = -1;
  private viewOnlyShown: boolean = false;
  private heldKeys: Set<number> = new Set();
  private mouseButtons: number = 0;
  private acts: DockActions = new DockActions();
  private unregisterBack: () => void = () => {};
  private appState: ApplicationStateChangeCallback = {
    onApplicationForeground: () => this.ctl.setForeground(true),
    onApplicationBackground: () => this.ctl.setForeground(false)
  };

  aboutToAppear(): void {
    this.gestures = new RemoteGestures(new ViewSink(this));
    this.setupActions();
    this.setImmersive(true);
    this.ctl.setForeground(true);
    try {
      app.context?.getApplicationContext().on('applicationStateChange', this.appState);
    } catch (e) {
      // 拿不到应用上下文：只按页面显示与否
    }
    this.resetPointer();
    this.onRecordingChanged();
    this.unregisterBack = app.nav.onBack(this.route, () => this.backInMenu());
  }

  /**
   * 返回先收菜单（安卓 RemoteDesktopScreen 的 BackHandler(enabled = menuOpen)）：
   * 加虚拟屏表单开着先收表单，二级面板开着先关面板，再收菜单；菜单收起时不处理（出栈 = 收起画面）。
   */
  private backInMenu(): boolean {
    if (!this.menuOpen) {
      return false;
    }
    if (this.addOpen) {
      this.addOpen = false;
    } else if (this.panel !== DockPanel.NONE) {
      this.acts.panel(DockPanel.NONE);
    } else {
      this.acts.expand(false);
    }
    return true;
  }

  aboutToDisappear(): void {
    this.unregisterBack();
    try {
      app.context?.getApplicationContext().off('applicationStateChange', this.appState);
    } catch (e) {
      // 已注销
    }
    // 按着的键、鼠标按键抬起
    const d = this.ctl.display;
    if (d !== null) {
      this.heldKeys.forEach((u: number) => d.key(u, false));
    }
    this.heldKeys.clear();
    this.sendKeys(this.keys.cancel());
    clearInterval(this.tickTimer);
    clearTimeout(this.noticeTimer);
    // 离开画面：声音、录像停下（会话照常连着）
    this.ctl.setForeground(false);
    this.setImmersive(false);
  }

  /** 远程画面全屏沉浸：藏起系统栏；手机上默认横屏，菜单里可切竖屏（平板跟随方向）。 */
  private setImmersive(on: boolean): void {
    const win = app.window;
    if (win === null) {
      return;
    }
    try {
      win.setWindowSystemBarEnable(on ? [] : ['status', 'navigation']);
      win.setWindowKeepScreenOn(on);
      if (!on) {
        win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_RESTRICTED);
      } else if (!app.wide) {
        win.setPreferredOrientation(window.Orientation.AUTO_ROTATION_LANDSCAPE);
      }
    } catch (e) {
      // 窗口已销毁
    }
  }

  private rotateScreen(): void {
    this.portrait = !(this.ch > this.cw);
    const win = app.window;
    if (win === null) {
      return;
    }
    try {
      win.setPreferredOrientation(this.portrait ? window.Orientation.AUTO_ROTATION_PORTRAIT : window.Orientation.AUTO_ROTATION_LANDSCAPE);
    } catch (e) {
      // 窗口已销毁
    }
  }

  // ---------------- 提示 ----------------

  private notice(title: string, sub: string = ''): void {
    this.noticeTitle = title;
    this.noticeSub = sub;
    this.noticeOn = true;
    clearTimeout(this.noticeTimer);
    this.noticeTimer = setTimeout(() => {
      this.noticeOn = false;
    }, 1600);
  }

  private zoomNotice(): void {
    this.notice(t('rd_zoom_level', Math.round(this.vp.zoom * 100)).replace('%%', '%'));
  }

  private showDisplay(d: DisplayInfoJs): void {
    const list = this.ctl.displays;
    const i = list.findIndex((x: DisplayInfoJs) => x.id === d.id);
    this.notice(t('rd_display_n', i + 1, list.length), d.name + ` · ${d.width}×${d.height}` + (d.primary ? ' · ' + t('rd_primary') : ''));
  }

  setViewport(v: Viewport, zoomChanged: boolean): void {
    const before = this.vp.zoom;
    this.vp = v;
    if (zoomChanged && Math.abs(before - v.zoom) > 0.001) {
      this.zoomNotice();
    }
  }

  private updateViewport(): void {
    const w = this.ctl.remoteW;
    const h = this.ctl.remoteH;
    if (w > 0 && h > 0 && this.cw > 0) {
      this.vp = this.vp.resized(this.cw, this.ch, w, h);
    } else if (this.cw > 0) {
      this.vp = new Viewport(this.cw, this.ch, 1, 1);
    }
  }

  private resetPointer(): void {
    this.ptrDisplay = this.ctl.displayId;
    this.ptrX = this.ctl.cursorX;
    this.ptrY = this.ctl.cursorY;
    this.ptrVisible = true;
    this.lastLocalAt = 0;
  }

  // ---------------- 输入 ----------------

  private moved(x: number, y: number): void {
    this.ptrX = x;
    this.ptrY = y;
    this.lastLocalAt = Date.now();
  }

  private move(x: number, y: number): void {
    this.moved(x, y);
    if (this.ctl.canInput) {
      this.ctl.display?.mouseMove(x, y);
    }
  }

  click(button: string, x: number, y: number): void {
    const d = this.ctl.display;
    this.moved(x, y);
    if (d === null || !this.ctl.canInput) {
      return;
    }
    d.mouseMove(x, y);
    d.mouseButton(button, true, x, y);
    d.mouseButton(button, false, x, y);
  }

  private sendKeys(presses: Press[]): void {
    if (presses.length === 0) {
      return;
    }
    const d = this.ctl.display;
    if (d !== null && this.ctl.canInput) {
      for (const p of presses) {
        d.mouseButton(p.button, p.down, this.ptrX, this.ptrY);
      }
    }
    this.moved(this.ptrX, this.ptrY);
  }

  onTap(x: number, y: number): void {
    // 鼠标按键按着或锁定时（正在拖拽），画面轻点不再单击
    if (this.ctl.mouseMode && this.keys.busy) {
      return;
    }
    if (this.ctl.mouseMode) {
      this.click('left', this.ptrX, this.ptrY);
    } else {
      this.click('left', this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  onLongPress(x: number, y: number): void {
    if (!this.ctl.mouseMode) {
      try {
        vibrator.startVibration({ type: 'time', duration: 20 }, { id: 0, usage: 'touch' });
      } catch (e) {
        // 没有马达
      }
      this.click('right', this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  dragBegin(x: number, y: number, afterLongPress: boolean): void {
    const d = this.ctl.display;
    if (this.ctl.mouseMode) {
      if (afterLongPress) {
        if (d !== null && this.ctl.canInput) {
          d.mouseButton('left', true, this.ptrX, this.ptrY);
        }
        this.dragDown = true;
      }
    } else if (!afterLongPress) {
      const rx = this.vp.toRemoteX(x);
      const ry = this.vp.toRemoteY(y);
      this.move(rx, ry);
      if (d !== null && this.ctl.canInput) {
        d.mouseButton('left', true, rx, ry);
      }
      this.dragDown = true;
    }
  }

  dragUpdate(x: number, y: number, dx: number, dy: number): void {
    if (this.ctl.mouseMode) {
      // 鼠标按键刚按下还没定性：先按下，拖拽从起点开始
      this.sendKeys(this.keys.beforeMove());
      // 触控板：相对移动，带一点加速；放大后画面跟着光标走
      const k = this.vp.remotePerView() * 1.6;
      const nx = Math.min(Math.max(0, this.ctl.remoteW - 1), Math.max(0, Math.round(this.ptrX + dx * k)));
      const ny = Math.min(Math.max(0, this.ctl.remoteH - 1), Math.max(0, Math.round(this.ptrY + dy * k)));
      this.move(nx, ny);
      this.vp = this.vp.follow(nx, ny);
    } else if (this.dragDown) {
      this.move(this.vp.toRemoteX(x), this.vp.toRemoteY(y));
    }
  }

  dragFinish(): void {
    if (this.dragDown) {
      if (this.ctl.canInput) {
        this.ctl.display?.mouseButton('left', false, this.ptrX, this.ptrY);
      }
      this.dragDown = false;
    }
  }

  /** 自然滚动：手指上推 = 内容上移；不足一个被控像素的余量留到下次。 */
  onScroll(dx: number, dy: number): void {
    const d = this.ctl.display;
    if (d === null || !this.ctl.canInput) {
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

  /** 外接鼠标：悬停移动光标、左中右键。 */
  private onMouseInput(e: MouseEvent): void {
    const d = this.ctl.display;
    if (d === null || !this.ctl.canInput || this.ctl.status !== RemoteStatus.STREAMING) {
      return;
    }
    const x = this.vp.toRemoteX(e.x);
    const y = this.vp.toRemoteY(e.y);
    this.move(x, y);
    const bit = e.button === MouseButton.Left ? 1 : (e.button === MouseButton.Right ? 2 : (e.button === MouseButton.Middle ? 4 : 0));
    const name = bit === 1 ? 'left' : (bit === 2 ? 'right' : 'middle');
    if (bit === 0) {
      return;
    }
    if (e.action === MouseAction.Press && (this.mouseButtons & bit) === 0) {
      this.mouseButtons |= bit;
      d.mouseButton(name, true, x, y);
    } else if (e.action === MouseAction.Release && (this.mouseButtons & bit) !== 0) {
      this.mouseButtons = this.mouseButtons - bit;
      d.mouseButton(name, false, x, y);
    }
  }

  private combo(keys: number[]): void {
    const d = this.ctl.display;
    if (d === null || !this.ctl.canInput || keys.length === 0) {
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

  /** 修饰键点一下是「按一次」：下一个键带上它，之后自动放开。 */
  private takeMods(): number[] {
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
    this.mods = [];
    return out;
  }

  private tapKey(usage: number): void {
    this.combo(this.takeMods().concat([usage]));
  }

  /** 输入法打出的字：有修饰键时按美式键盘换成用法码（需要时自动补 Shift），否则直接发文字。 */
  private onText(text: string): void {
    const d = this.ctl.display;
    if (d === null || !this.ctl.canInput) {
      return;
    }
    if (this.mods.length === 0) {
      d.text(text);
      return;
    }
    const m = this.takeMods();
    for (const ch of text) {
      const shift: boolean[] = [false];
      const u = Hid.usage(ch, shift);
      if (u < 0) {
        continue;
      }
      const keys = shift[0] && m.indexOf(Hid.SHIFT) < 0 ? m.concat([Hid.SHIFT, u]) : m.concat([u]);
      this.combo(keys);
    }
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

  /** 键位与安卓一致：收起 esc tab ctrl alt win/⌘ ⇧ 方向键 del 退格 回车 home end pgup pgdn F1–F12。 */
  private keyDefs(): KeyDef[] {
    const mac = this.ctl.isMac;
    const keys: KeyDef[] = [
      new KeyDef('hide', '', Lucide.chevronDown),
      new KeyDef('esc', 'esc'),
      new KeyDef('tab', 'tab'),
      new KeyDef('ctrl', mac ? '⌃' : 'ctrl', '', true),
      new KeyDef('alt', mac ? '⌥' : 'alt', '', true),
      new KeyDef('win', mac ? '⌘' : 'win', '', true),
      new KeyDef('shift', '⇧', '', true),
      new KeyDef('left', '', Lucide.arrowLeft),
      new KeyDef('up', '', Lucide.arrowUp),
      new KeyDef('down', '', Lucide.arrowDown),
      new KeyDef('right', '', Lucide.arrowRight),
      new KeyDef('del', 'del'),
      new KeyDef('bksp', '', Lucide.delete),
      new KeyDef('enter', '', Lucide.cornerDownLeft),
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

  private toggleKeyboard(): void {
    if (this.keyboard) {
      this.hideKeyboard();
    } else {
      this.keyboard = true;
      setTimeout(() => {
        this.getUIContext().getFocusController().requestFocus(KB_INPUT_ID);
      }, 50);
    }
    this.menuOpen = false;
    this.panel = DockPanel.NONE;
  }

  private hideKeyboard(): void {
    this.keyboard = false;
    this.mods = [];
    this.getUIContext().getFocusController().clearFocus();
  }

  /** 外接键盘直通：按下 / 抬起都按 HID 键码发给被控端（按着的记下，离开时补抬起）。 */
  hardKey(e: KeyEvent): boolean {
    const u = Hid.fromKeyCode(e.keyCode);
    if (u < 0) {
      return false;
    }
    const d = this.ctl.display;
    if (d === null || !this.ctl.canInput || this.ctl.status !== RemoteStatus.STREAMING) {
      return true;
    }
    const down = e.type === KeyType.Down;
    if (down && this.heldKeys.has(u)) {
      // 按住不放的自动重复交给被控端自己做
      return true;
    }
    if (down) {
      this.heldKeys.add(u);
    } else {
      this.heldKeys.delete(u);
    }
    d.key(u, down);
    return true;
  }

  // ---------------- 菜单操作 ----------------

  private setupActions(): void {
    const a = this.acts;
    a.expand = (open: boolean) => {
      this.menuOpen = open;
      if (!open) {
        this.panel = DockPanel.NONE;
        this.addOpen = false;
      }
    };
    a.panel = (p: DockPanel) => {
      this.panel = p;
      this.addOpen = false;
    };
    a.addOpen = (open: boolean) => {
      this.addOpen = open;
    };
    a.switchDisplay = (step: number) => {
      const list = this.ctl.displays;
      // 重连中不切屏（重连按原来那块屏，iOS RemoteScreen.pickDisplay）
      if (list.length > 1 && this.ctl.status !== RemoteStatus.RECONNECTING) {
        const i = this.ctl.displayIndex;
        // 循环切换：两块屏时上滑下滑都能换过去
        const next = list[((i + step) % list.length + list.length) % list.length];
        this.showDisplay(next);
        this.ctl.switchDisplay(next.id);
      }
    };
    a.pickDisplay = (id: number) => {
      if (this.ctl.status === RemoteStatus.RECONNECTING) {
        return;
      }
      const d = this.ctl.displays.find((x: DisplayInfoJs) => x.id === id);
      if (d !== undefined) {
        this.showDisplay(d);
      }
      this.ctl.switchDisplay(id);
    };
    a.keyboard = () => this.toggleKeyboard();
    a.mouseMode = () => {
      const on = !this.ctl.mouseMode;
      this.notice(on ? t('rd_mode_mouse') : t('rd_mode_touch'), on ? t('rd_mode_mouse_hint') : t('rd_mode_touch_hint'));
      this.ctl.setMouseMode(on);
    };
    a.fit = () => {
      this.vp = this.vp.fit();
    };
    a.actualSize = () => {
      const v = this.vp;
      this.vp = v.zoomedTo(v.actualSizeZoom, v.containerW / 2, v.containerH / 2);
    };
    a.rotate = () => this.rotateScreen();
    a.combo = (keys: number[]) => this.combo(keys);
    a.special = (name: string) => {
      if (this.ctl.canInput) {
        this.ctl.display?.combo(name);
      }
    };
    a.disconnect = () => {
      // 点「断开」才是真正结束会话（会话关掉后页面由 Navigator 出栈）
      app.sessions.close(this.ctl.id);
    };
    a.minimize = () => {
      this.menuOpen = false;
      app.nav.pop();
    };
    a.files = () => {
      app.nav.push(Route.files(TargetRef.device(this.ctl.deviceId)));
    };
    a.toast = (s: string) => app.showToast(s);
    a.sound = (on: boolean) => this.ctl.setAudio(on);
    a.privacy = (on: boolean) => {
      this.ctl.setPrivacy(on).then(() => {
        app.showToast(on ? t('rd_privacy_on_toast') : t('rd_privacy_off_toast'));
      }).catch((e: Object) => {
        app.showToast(t('rd_privacy_failed', errorText(e)), true);
      });
    };
    a.record = () => this.ctl.toggleRecording();
    a.mouseKeys = (on: boolean) => remotePrefs.setMouseKeys(on);
    a.voicePad = (on: boolean) => {
      remotePrefs.setVoicePad(on);
      // 关掉悬浮话筒时顺带取消正在进行的识别（iOS ToolsPanel.voicePad）
      if (!on && voiceInput.phase !== VoicePhase.IDLE) {
        voiceInput.cancel();
      }
    };
    a.clipboardSend = () => this.clipboardSend();
    a.clipboardGet = () => this.clipboardGet();
    a.addVirtual = (w: number, h: number, hz: number) => {
      this.ctl.addVirtualDisplay(w, h, hz);
    };
    a.removeVirtual = (id: number) => {
      this.ctl.removeVirtualDisplay(id);
    };
  }

  private async clipboardSend(): Promise<void> {
    let text = '';
    try {
      text = await LocalClipboard.text();
    } catch (e) {
      text = '';
    }
    if (text.length === 0) {
      app.showToast(t('rd_clipboard_empty'));
      return;
    }
    try {
      await this.ctl.clipboardSendText(text);
      app.showToast(t('rd_clipboard_sent'));
    } catch (e) {
      app.showToast(errorText(e), true);
    }
  }

  private async clipboardGet(): Promise<void> {
    try {
      // 文字或图片（图片解码后以图片放进本机剪贴板）
      const d = await this.ctl.clipboardGet();
      if (d === null || !(await LocalClipboard.put(d))) {
        app.showToast(t('rd_clipboard_empty'));
      } else {
        app.showToast(t('rd_clipboard_received'));
      }
    } catch (e) {
      app.showToast(errorText(e), true);
    }
  }

  // ---------------- 界面 ----------------

  private get keysShown(): boolean {
    return this.ctl.mouseMode && remotePrefs.mouseKeys && this.ctl.status === RemoteStatus.STREAMING;
  }

  private get voiceShown(): boolean {
    return remotePrefs.voicePad && this.ctl.status === RemoteStatus.STREAMING && !this.ctl.viewOnly;
  }

  private get elapsed(): string {
    return this.ctl.recordingSince > 0 ? formatElapsed(this.now - this.ctl.recordingSince) : '';
  }

  private shapeScale(): number {
    const ds = this.ctl.currentDisplay?.scale ?? 1;
    return Math.max(this.vp.scale, MIN_VP_PER_LOGICAL_PX / (ds > 0 ? ds : 1));
  }

  @Builder
  pointer() {
    if (this.ctl.cursorShape !== null && this.ptrVisible && !this.shapes.isBlank(this.ctl.cursorShape)) {
      Image(this.shapes.get(this.ctl.cursorShape))
        .width(this.ctl.cursorShape.width * this.shapeScale())
        .height(this.ctl.cursorShape.height * this.shapeScale())
        .interpolation(ImageInterpolation.Low)
        .objectFit(ImageFit.Fill)
        .position({
          x: this.vp.toViewX(this.ptrX) - (this.ctl.cursorShape.hotX + 0.5) * this.shapeScale(),
          y: this.vp.toViewY(this.ptrY) - (this.ctl.cursorShape.hotY + 0.5) * this.shapeScale()
        })
        .hitTestBehavior(HitTestMode.None)
    } else {
      PointerArrow()
        .opacity(!this.ptrVisible || this.ctl.cursorShape !== null ? HIDDEN_POINTER_ALPHA : 1)
        .position({ x: this.vp.toViewX(this.ptrX) - 1, y: this.vp.toViewY(this.ptrY) - 1 })
        .hitTestBehavior(HitTestMode.None)
    }
  }

  @Builder
  statusOverlay() {
    if (this.ctl.status === RemoteStatus.RECONNECTING || this.ctl.status === RemoteStatus.FAILED) {
      // 断线重连 / 失败：最后一帧留着变暗
      Column().width('100%').height('100%').backgroundColor('#8C000000').hitTestBehavior(HitTestMode.None)
    }
    if (this.ctl.status !== RemoteStatus.STREAMING) {
      Column() {
        if (this.ctl.status === RemoteStatus.CONNECTING || this.ctl.status === RemoteStatus.RECONNECTING) {
          ActivityIndicator({ indicatorSize: 28, color: '#FFFFFF' })
          Text(this.ctl.status === RemoteStatus.RECONNECTING ? t('rd_reconnecting') : t('rd_connecting'))
            .fontSize(Type.subheadline)
            .fontColor('#E6FFFFFF')
            .margin({ top: 14 })
        } else {
          // 失败：图标 + 原因 + 实心「重试」与描边「断开」
          Icon({ d: Lucide.monitorX, iconSize: 40, color: '#CCFFFFFF' })
          Text(this.ctl.error.length > 0 ? this.ctl.error : t('rd_failed'))
            .fontSize(Type.subheadline)
            .fontColor('#FFFFFF')
            .textAlign(TextAlign.Center)
            .margin({ top: 14 })
          Row({ space: 12 }) {
            Text(t('retry'))
              .fontSize(Type.headline)
              .fontWeight(FontWeight.Medium)
              .fontColor(theme.c.onAccentOnDark)
              .height(44)
              .padding({ left: 24, right: 24 })
              .borderRadius(22)
              .backgroundColor(theme.c.accentOnDark)
              .onClick(() => this.ctl.retry())
            Text(t('rd_disconnect'))
              .fontSize(Type.headline)
              .fontWeight(FontWeight.Medium)
              .fontColor('#FFFFFF')
              .height(44)
              .padding({ left: 24, right: 24 })
              .borderRadius(22)
              .border({ width: 1, color: '#B3FFFFFF', radius: 22 })
              .onClick(() => this.acts.disconnect())
          }
          .margin({ top: 18 })
        }
      }
      .padding(24)
      .constraintSize({ maxWidth: 340 })
      .alignItems(HorizontalAlign.Center)
    }
  }

  @Builder
  savedDialog() {
    if (this.ctl.savedRecording !== null) {
      IosAlert({
        alertTitle: t('rd_record_saved'),
        message: t('rd_record_summary', formatElapsed(this.ctl.savedRecording.durationMs), formatBytes(this.ctl.savedRecording.bytes)),
        actions: [
          new AlertAction(t('rd_record_share'), AlertRole.PREFERRED, () => this.shareRecording()),
          new AlertAction(t('rd_record_save_gallery'), AlertRole.DEFAULT, () => this.saveRecording()),
          new AlertAction(t('done'), AlertRole.CANCEL, () => { this.ctl.savedRecording = null; })
        ],
        hasContent: true,
        content: () => { this.savedContent(); },
        onDismiss: () => { this.ctl.savedRecording = null; }
      })
    }
  }

  @Builder
  savedContent() {
    Column() {
      if ((this.ctl.savedRecording?.paths.length ?? 0) > 1) {
        Text(t('rd_record_parts', this.ctl.savedRecording?.paths.length ?? 0))
          .fontSize(Type.footnote)
          .fontColor(theme.c.secondaryLabel)
          .width('100%')
          .margin({ bottom: 8 })
      }
      Text((this.ctl.savedRecording?.paths ?? []).map((p: string) => Recordings.displayPath(p)).join('\n'))
        .fontSize(Type.footnote)
        .fontFamily('monospace')
        .fontColor(theme.c.secondaryLabel)
        .width('100%')
        .padding(10)
        .borderRadius(12)
        .backgroundColor(theme.c.tertiaryFill)
    }
    .width('100%')
  }

  private shareRecording(): void {
    const info = this.ctl.savedRecording;
    const ctx = app.context;
    if (info === null || ctx === null) {
      return;
    }
    Recordings.share(ctx, info.paths).catch((e: Object) => app.showToast(errorText(e), true));
  }

  private saveRecording(): void {
    const info = this.ctl.savedRecording;
    const ctx = app.context;
    if (info === null || ctx === null) {
      return;
    }
    Recordings.saveToGallery(ctx, info.paths).then(() => {
      app.showToast(t('rd_record_saved_gallery'));
      this.ctl.savedRecording = null;
    }).catch((e: Object) => {
      app.showToast(t('rd_record_gallery_failed', errorText(e)), true);
    });
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 画面（缓冲区是画面分辨率，放大时只缩放显示）
      XComponent({ id: 'rd_' + this.ctl.id, type: XComponentType.SURFACE, controller: this.controller })
        .onLoad(() => {
          this.ctl.setSurface(this.controller.getXComponentSurfaceId());
        })
        .onDestroy(() => {
          this.ctl.setSurface('');
        })
        .width(this.vp.remoteW > 1 ? this.vp.contentW : '100%')
        .height(this.vp.remoteW > 1 ? this.vp.contentH : '100%')
        .position({ x: this.vp.remoteW > 1 ? this.vp.left : 0, y: this.vp.remoteW > 1 ? this.vp.top : 0 })
        .hitTestBehavior(HitTestMode.None)

      // 本机画的指针（鼠标模式且被控端支持 client_cursor）
      if (this.ctl.localCursor && this.ctl.status === RemoteStatus.STREAMING && this.vp.remoteW > 1) {
        this.pointer()
      }

      // 手势层（外接鼠标走 onMouse，触控手势不再处理鼠标产生的触摸）
      Column()
        .width('100%')
        .height('100%')
        .onTouch((e: TouchEvent) => {
          if (e.source !== SourceType.Mouse) {
            this.gestures?.onTouch(e);
          }
        })
        .onMouse((e: MouseEvent) => this.onMouseInput(e))

      Stack() {
        this.statusOverlay()
      }
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.Transparent)

      // 悬浮鼠标按键（只在鼠标模式下），整块屏幕都能拖，离屏幕边缘留 6
      if (this.keysShown && this.cw > 0) {
        Stack() {
          MouseKeysBar({
            logic: this.keys,
            fx: remotePrefs.mouseKeysX,
            fy: remotePrefs.mouseKeysY,
            areaW: this.cw - 12,
            areaH: this.ch - 12,
            onPress: (p: Press[]) => this.sendKeys(p),
            onMoved: (x: number, y: number) => remotePrefs.setMouseKeysPos(x, y)
          })
        }
        .width(this.cw - 12)
        .height(this.ch - 12)
        .position({ x: 6, y: 6 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // 悬浮话筒：与操作方式无关，只看工具里的开关；只能查看时不显示
      if (this.voiceShown && this.cw > 0) {
        Stack() {
          VoicePad({
            areaW: this.cw - 12,
            areaH: this.ch - 12,
            fx: remotePrefs.voicePadX,
            fy: remotePrefs.voicePadY,
            onMoved: (x: number, y: number) => remotePrefs.setVoicePadPos(x, y),
            onSend: (text: string) => {
              if (this.ctl.canInput) {
                this.ctl.display?.text(text);
              }
            },
            onNotice: (title: string, detail: string) => this.notice(title, detail)
          })
        }
        .width(this.cw - 12)
        .height(this.ch - 12)
        .position({ x: 6, y: 6 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // 录像中：菜单收起时左上角一直显示红点 + 计时
      if (this.elapsed.length > 0 && !this.menuOpen) {
        Row({ space: 7 }) {
          Circle().width(8).height(8).fill(DockColors.RECORD)
          Text(this.elapsed).fontSize(Type.footnote).fontWeight(FontWeight.Medium).fontFamily('monospace').fontColor('#FFFFFF')
        }
        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
        .borderRadius(16)
        .backgroundColor(DockColors.BG)
        .border({ width: 0.8, color: DockColors.RIM, radius: 16 })
        .position({ x: 12, y: 12 })
        .hitTestBehavior(HitTestMode.None)
      }

      // 顶部居中的短暂提示（切换显示器、缩放倍数、操作方式）
      if (this.noticeOn) {
        Column() {
          Column() {
            Text(this.noticeTitle).fontSize(Type.subheadline).fontWeight(FontWeight.Medium).fontColor('#FFFFFF')
            if (this.noticeSub.length > 0) {
              Text(this.noticeSub)
                .fontSize(Type.footnote)
                .fontColor(DockColors.DIM)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .alignItems(HorizontalAlign.Center)
          .padding({ left: 20, right: 20, top: 9, bottom: 9 })
          .borderRadius(22)
          .backgroundColor(DockColors.NOTICE)
          .border({ width: 0.8, color: DockColors.RIM, radius: 22 })
          .constraintSize({ maxWidth: '80%' })
        }
        .width('100%')
        .padding({ top: 16 })
        .alignItems(HorizontalAlign.Center)
        .hitTestBehavior(HitTestMode.None)
        .transition(TransitionEffect.OPACITY.animation({ duration: 200 }))
      }

      // 远程键盘：特殊键条 + 看不见的输入框
      if (this.keyboard) {
        Column() {
          KeyBar({ keys: this.keyDefs(), active: this.mods, dark: true, onKey: (id: string) => this.onKeyBar(id) })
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
        .width('100%')
        .backgroundColor('#1C1C1E')
        .border({ width: { top: 0.5 }, color: DockColors.LINE })
        .position({ x: 0, y: '100%' })
        .translate({ y: '-100%' })
      }

      // 右侧贴边菜单
      RemoteDock({
        ctl: this.ctl,
        acts: this.acts,
        expanded: this.menuOpen,
        panel: this.panel,
        addOpen: this.addOpen,
        elapsed: this.elapsed,
        zoomed: this.vp.isZoomed,
        canActualSize: this.vp.actualSizeZoom > 1.01,
        atActualSize: this.vp.actualSizeZoom > 1.01 && Math.abs(this.vp.zoom - this.vp.actualSizeZoom) < 0.01,
        portrait: this.ch > this.cw,
        keyboardOn: this.keyboard,
        phone: Math.min(app.windowWidth, app.windowHeight) < 600,
        voiceAvailable: true,
        mouseKeysValue: remotePrefs.mouseKeys,
        voicePadValue: remotePrefs.voicePad
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .clip(true)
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
    .bindContentCover(this.ctl.savedRecording !== null, this.savedDialog(), iosAlertOptions(() => {
      this.ctl.savedRecording = null;
    }))
  }

  @Monitor('ctl.cursorSeq')
  onCursorReport(): void {
    // 被控端回报了光标：本机停手 QUIET_MS 之后才采用（刚动过时多半是自己移动的回声）
    this.ptrVisible = this.ctl.cursorVisible;
    if (Date.now() - this.lastLocalAt >= QUIET_MS && !this.dragDown) {
      this.ptrX = this.ctl.cursorX;
      this.ptrY = this.ctl.cursorY;
    }
  }

  @Monitor('ctl.displayId')
  onDisplayChanged(): void {
    // 换屏幕（含第一次打开）：光标放到控制器给的初始位置
    if (this.ptrDisplay !== this.ctl.displayId) {
      this.resetPointer();
    }
  }

  @Monitor('ctl.videoW', 'ctl.videoH', 'ctl.displays', 'ctl.displayId')
  onVideoSize(): void {
    this.updateViewport();
  }

  @Monitor('ctl.recordingSince')
  onRecordingChanged(): void {
    clearInterval(this.tickTimer);
    this.now = Date.now();
    if (this.ctl.recordingSince > 0) {
      this.tickTimer = setInterval(() => {
        this.now = Date.now();
      }, 1000);
    }
  }

  @Monitor('ctl.virtualAddedSeq')
  onVirtualAdded(): void {
    // 加好虚拟屏：表单收起回到屏幕卡片（控制器已切到新屏），轻提示一下
    this.addOpen = false;
    const d = this.ctl.virtualAdded;
    this.notice(t('rd_vd_added', d !== null ? `${d.width}×${d.height}` : ''));
  }

  @Monitor('ctl.virtualRemovedSeq')
  onVirtualRemoved(): void {
    this.notice(t('rd_vd_removed'));
  }

  @Monitor('ctl.viewOnly', 'ctl.status')
  onViewOnly(): void {
    // 没有控制权限：出画面后提示一次「只能查看」
    if (this.ctl.viewOnly && this.ctl.status === RemoteStatus.STREAMING && !this.viewOnlyShown) {
      this.viewOnlyShown = true;
      this.notice(t('rd_view_only'));
    }
    // 按键条收起（断开、重连）：按着的键抬起
    if (this.ctl.status !== RemoteStatus.STREAMING) {
      this.keys.cancel();
    }
  }

  @Monitor('ctl.mouseMode')
  onMouseModeChanged(): void {
    if (!this.ctl.mouseMode) {
      this.sendKeys(this.keys.cancel());
    }
  }
}

/** 内置箭头：白色填充、黑色描边，热点在左上角；大小固定、不随画面缩放。 */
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
