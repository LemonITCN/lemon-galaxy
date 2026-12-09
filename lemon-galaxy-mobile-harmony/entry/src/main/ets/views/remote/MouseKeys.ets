import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { DockColors } from './DockStyle';

/** 一次按键变化（坐标由界面按当前光标补上）。button：left / right */
export class Press {
  readonly button: string;
  readonly down: boolean;

  constructor(button: string, down: boolean) {
    this.button = button;
    this.down = down;
  }
}

enum Phase {
  IDLE = 0,
  PENDING = 1,
  HELD = 2,
  TAPPED = 3,
  LOCKED = 4
}

const HOLD_MS = 200;
const DOUBLE_MS = 260;

/**
 * 悬浮鼠标按键（左键、右键）的状态机（安卓 MouseKeysLogic，与 iOS 一致）：
 * 点一下 = 单击（松手后等 DOUBLE_MS 没有第二下才发）；按住超过 HOLD_MS（或按着时光标开始移动）= 按下不放，期间移动即拖拽；
 * 双击 = 锁定按下，再点一下解锁。同一时刻只有一个键在用。
 */
export class MouseKeysLogic {
  private phase: Phase = Phase.IDLE;
  private btn: string = '';
  private at: number = 0;
  private swallowUp: boolean = false;

  get button(): string {
    return this.btn;
  }

  get isDown(): boolean {
    return this.phase === Phase.HELD || this.phase === Phase.LOCKED;
  }

  get isLocked(): boolean {
    return this.phase === Phase.LOCKED;
  }

  /** 画面上的单击要不要让开：键按着、锁定或刚按下时，画面轻点不再发单击。 */
  get busy(): boolean {
    return this.phase === Phase.HELD || this.phase === Phase.LOCKED || this.phase === Phase.PENDING;
  }

  down(b: string, now: number): Press[] {
    const out: Press[] = [];
    switch (this.phase) {
      case Phase.LOCKED: {
        out.push(new Press(this.btn, false));
        const same = this.btn === b;
        this.reset();
        if (same) {
          // 再点一下 = 解锁
          this.swallowUp = true;
          return out;
        }
        break;
      }
      case Phase.TAPPED:
        if (this.btn === b && now - this.at <= DOUBLE_MS) {
          // 双击的第二下：锁定按下
          this.phase = Phase.LOCKED;
          this.swallowUp = true;
          out.push(new Press(b, true));
          return out;
        }
        out.push(...this.click(this.btn));
        this.reset();
        break;
      case Phase.PENDING:
      case Phase.HELD:
        out.push(...this.finish());
        break;
      default:
        break;
    }
    this.phase = Phase.PENDING;
    this.btn = b;
    this.at = now;
    this.swallowUp = false;
    return out;
  }

  up(b: string, now: number): Press[] {
    if (this.swallowUp) {
      this.swallowUp = false;
      return [];
    }
    if (this.btn !== b) {
      return [];
    }
    if (this.phase === Phase.PENDING) {
      this.phase = Phase.TAPPED;
      this.at = now;
      return [];
    }
    if (this.phase === Phase.HELD) {
      this.reset();
      return [new Press(b, false)];
    }
    return [];
  }

  /** 到时间点检查：按住够久变成按下，单击等不到第二下就发出。 */
  tick(now: number): Press[] {
    if (this.phase === Phase.PENDING) {
      return now - this.at >= HOLD_MS ? this.hold() : [];
    }
    if (this.phase === Phase.TAPPED && now - this.at > DOUBLE_MS) {
      const out = this.click(this.btn);
      this.reset();
      return out;
    }
    return [];
  }

  /** 光标要移动了：键还按着没定性时先按下，保证拖拽从起点开始。 */
  beforeMove(): Press[] {
    return this.phase === Phase.PENDING ? this.hold() : [];
  }

  /** 下一个需要 tick 的时刻；没有返回 -1。 */
  deadline(): number {
    if (this.phase === Phase.PENDING) {
      return this.at + HOLD_MS;
    }
    if (this.phase === Phase.TAPPED) {
      return this.at + DOUBLE_MS + 1;
    }
    return -1;
  }

  /** 离开画面、切到触控、隐藏按键时：按着的键抬起，没发出的单击丢掉。 */
  cancel(): Press[] {
    const out = this.phase === Phase.HELD || this.phase === Phase.LOCKED ? [new Press(this.btn, false)] : [];
    this.reset();
    this.swallowUp = false;
    return out;
  }

  private hold(): Press[] {
    this.phase = Phase.HELD;
    return [new Press(this.btn, true)];
  }

  private finish(): Press[] {
    let out: Press[] = [];
    if (this.phase === Phase.PENDING) {
      out = this.click(this.btn);
    } else if (this.phase === Phase.HELD || this.phase === Phase.LOCKED) {
      out = [new Press(this.btn, false)];
    }
    this.reset();
    return out;
  }

  private click(b: string): Press[] {
    return [new Press(b, true), new Press(b, false)];
  }

  private reset(): void {
    this.phase = Phase.IDLE;
    this.btn = '';
  }
}

const BAR_W = 52;
const KEY_H = 56;
const HANDLE_H = 26;
export const MOUSE_KEYS_BAR_H = HANDLE_H + (KEY_H + 8) * 2 + 1;

/**
 * 悬浮鼠标按键条（安卓 MouseKeysBar）：顶部把手（只有拖把手才挪位置）、左键、右键。
 * fx / fy 是条左上角在可用区域里的比例位置，拖完把手 onMoved 记到本机偏好。
 */
@ComponentV2
export struct MouseKeysBar {
  @Param @Require logic: MouseKeysLogic;
  @Param fx: number = 0;
  @Param fy: number = 0.3;
  @Param areaW: number = 0;
  @Param areaH: number = 0;
  @Event onPress: (presses: Press[]) => void = (p: Press[]) => {};
  @Event onMoved: (x: number, y: number) => void = (x: number, y: number) => {};
  @Local version: number = 0;
  @Local posX: number = -1;
  @Local posY: number = -1;
  private dragFromX: number = 0;
  private dragFromY: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.posX = this.fx;
    this.posY = this.fy;
  }

  aboutToDisappear(): void {
    clearTimeout(this.timer);
  }

  private maxX(): number {
    return Math.max(0, this.areaW - BAR_W);
  }

  private maxY(): number {
    return Math.max(0, this.areaH - MOUSE_KEYS_BAR_H);
  }

  private run(out: Press[]): void {
    this.version++;
    if (out.length > 0) {
      this.onPress(out);
    }
    // 到时间点推进状态机（按住定性、单击发出）
    clearTimeout(this.timer);
    const d = this.logic.deadline();
    if (d >= 0) {
      this.timer = setTimeout(() => this.run(this.logic.tick(Date.now())), Math.max(0, d - Date.now()));
    }
  }

  @Builder
  keyButton(button: string, label: string) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Text(label)
        .fontSize(Type.footnote)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.isActive(button) ? theme.c.onAccentOnDark : '#FFFFFF')
        .width('100%')
        .height('100%')
        .textAlign(TextAlign.Center)
      if (this.isActive(button) && this.logic.isLocked) {
        Icon({ d: Lucide.lockFill, fillD: Lucide.lockFill, weight: 0, iconSize: 11, color: theme.c.onAccentOnDark })
          .margin(3)
      }
    }
    .margin(4)
    .width(BAR_W - 8)
    .height(KEY_H)
    .borderRadius(15)
    .backgroundColor(this.isActive(button) ? theme.c.accentOnDark : Color.Transparent)
    .accessibilityText(label)
    .onTouch((e: TouchEvent) => {
      e.stopPropagation();
      if (e.type === TouchType.Down) {
        this.run(this.logic.down(button, Date.now()));
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.run(this.logic.up(button, Date.now()));
      }
    })
  }

  private isActive(button: string): boolean {
    // 读 version：状态机变了重画
    return this.version >= 0 && this.logic.button === button && this.logic.isDown;
  }

  build() {
    Column() {
      Stack() {
        Icon({ d: Lucide.gripHorizontal, iconSize: 18, color: DockColors.DIM })
      }
      .width('100%')
      .height(HANDLE_H)
      .accessibilityText(t('rd_mouse_keys_move'))
      .gesture(
        PanGesture({ distance: 1 })
          .onActionStart(() => {
            this.dragFromX = this.posX * this.maxX();
            this.dragFromY = this.posY * this.maxY();
          })
          .onActionUpdate((e: GestureEvent) => {
            const mx = this.maxX();
            const my = this.maxY();
            this.posX = mx > 0 ? Math.min(mx, Math.max(0, this.dragFromX + e.offsetX)) / mx : 0;
            this.posY = my > 0 ? Math.min(my, Math.max(0, this.dragFromY + e.offsetY)) / my : 0;
          })
          .onActionEnd(() => this.onMoved(this.posX, this.posY))
          .onActionCancel(() => this.onMoved(this.posX, this.posY))
      )
      this.keyButton('left', t('rd_mouse_left'))
      Column().margin({ left: 8, right: 8 }).height(1).width(BAR_W - 16).backgroundColor(DockColors.LINE)
      this.keyButton('right', t('rd_mouse_right'))
    }
    .width(BAR_W)
    .height(MOUSE_KEYS_BAR_H)
    .borderRadius(20)
    .backgroundColor(DockColors.BG)
    .border({ width: 0.8, color: DockColors.RIM })
    .clip(true)
    .position({ x: this.posX * this.maxX(), y: this.posY * this.maxY() })
  }
}
