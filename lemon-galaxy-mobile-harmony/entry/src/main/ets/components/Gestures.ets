import { curves } from '@kit.ArkUI';
import { theme, Type, Metrics, Density } from '../theme/Theme';
import { Icon } from './Icon';
import { emptyBuilder } from './Builders';

// 对应安卓 ui/components/Gestures.kt：iOS 式左滑操作行。只从右往左滑（按钮在右侧）。

/** 行滑出的一个操作按钮（安卓 SwipeAction）。color 为按钮底色。 */
export class SwipeAction {
  label: string;
  icon: string;
  iconFill: string;
  color: ResourceColor;
  onClick: () => void;

  constructor(label: string, icon: string, color: ResourceColor, onClick: () => void, iconFill: string = '') {
    this.label = label;
    this.icon = icon;
    this.color = color;
    this.onClick = onClick;
    this.iconFill = iconFill;
  }
}

/** 松手时速度超过这个（vp/秒）按甩动方向决定打开 / 收回，否则按露出是否过半。 */
const FLING_VELOCITY: number = 400;
/** 拉过打开宽度后的阻尼尺度 */
const RUBBER: number = 48;

let rowSeq: number = 0;

/**
 * 一组滑动行（一个列表，安卓 SwipeRowGroup）：同一时间只有一行打开。开始拖另一行时之前打开的那行动画收回。
 * 列表滚动时调 closeAll()；页面最外层 .onTouch((e) => group.closeIfOutside(e))：点到打开那行以外的地方收回它。
 */
@ObservedV2
export class SwipeRowGroup {
  @Trace openRow: string = '';
  /** 打开那行在窗口里的范围（vp） */
  openRect: number[] = [];

  get hasOpen(): boolean {
    return this.openRow.length > 0;
  }

  closeAll(): void {
    this.openRow = '';
    this.openRect = [];
  }

  /** 按下点在打开那行以外就收回（不吞掉这次点按）。 */
  closeIfOutside(e: TouchEvent): void {
    if (e.type !== TouchType.Down || !this.hasOpen || e.touches.length === 0) {
      return;
    }
    const x = e.touches[0].windowX;
    const y = e.touches[0].windowY;
    const r = this.openRect;
    if (r.length === 4 && x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3]) {
      return;
    }
    this.closeAll();
  }
}

/**
 * iOS 式左滑操作（安卓 SwipeActionsRow，只给 trailing）：向左滑露出右侧按钮；
 * 松手时按露出比例与甩动速度决定完全打开或收回（弹簧过渡，不会停在中间）；拉过打开宽度有阻尼。
 * 打开时点内容处先收回、不触发行本身的点按；点按钮执行并收回。给了 group 时同组只开一行。
 * 放在 Card 里时按钮被卡片圆角裁剪，与 iOS 一致。content 的底色由本组件画（cell 色，可用 rowBackground 改）。
 */
@ComponentV2
export struct SwipeActionsRow {
  @Param trailing: SwipeAction[] = [];
  @Param group: SwipeRowGroup | undefined = undefined;
  @Param rowBackground: ResourceColor | undefined = undefined;
  @BuilderParam content: () => void = emptyBuilder;
  @Local dx: number = 0;
  @Local rowHeight: number = 0;
  private me: string = '';
  private startOffset: number = 0;
  private dragging: boolean = false;
  private target: number = 0;

  aboutToAppear(): void {
    rowSeq++;
    this.me = `swipe-row-${rowSeq}`;
  }

  /** 别的行打开 / 整组收回时，自己动画收回。 */
  @Monitor('group.openRow')
  onGroupChange(): void {
    const g = this.group;
    if (g !== undefined && g.openRow !== this.me && !this.dragging && (this.dx !== 0 || this.target !== 0)) {
      this.settle(0, 0);
    }
  }

  private openW(): number {
    return Metrics.swipeButtonWidth * this.trailing.length;
  }

  private markOpen(): void {
    const g = this.group;
    if (g === undefined) {
      return;
    }
    g.openRow = this.me;
    try {
      const info = this.getUIContext().getComponentUtils().getRectangleById(this.me);
      const d = Density.value;
      g.openRect = [info.windowOffset.x / d, info.windowOffset.y / d, info.size.width / d, info.size.height / d];
    } catch (e) {
      g.openRect = [];
    }
  }

  private settle(target: number, velocity: number): void {
    this.target = target;
    if (target !== 0) {
      this.markOpen();
    }
    const dist = target - this.dx;
    const v = Math.abs(dist) > 1 ? velocity / dist : 0;
    this.getUIContext().animateTo({ curve: curves.interpolatingSpring(v, 1, 400, 31) }, () => {
      this.dx = target;
    });
    const g = this.group;
    if (target === 0 && g !== undefined && g.openRow === this.me) {
      g.closeAll();
    }
  }

  private close(): void {
    this.settle(0, 0);
  }

  private rubber(over: number): number {
    return 0.45 / (1 + Math.max(0, over) / RUBBER);
  }

  build() {
    Stack({ alignContent: Alignment.End }) {
      // 底下的按钮：只在滑开时画（否则卡片圆角边缘会透出按钮颜色）；拉过头时按钮跟着变宽
      if (this.dx < 0) {
        Row() {
          ForEach(this.trailing, (a: SwipeAction) => {
            Column({ space: 3 }) {
              Icon({ d: a.icon, fillD: a.iconFill, iconSize: 20, color: Color.White })
              Text(a.label)
                .fontSize(Type.caption1)
                .fontWeight(FontWeight.Medium)
                .fontColor(Color.White)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .height('100%')
            .padding({ left: 4, right: 4 })
            .justifyContent(FlexAlign.Center)
            .backgroundColor(a.color)
            .onClick(() => {
              this.close();
              a.onClick();
            })
          }, (a: SwipeAction, i: number) => i + a.label)
        }
        .width(Math.max(this.openW(), -this.dx))
        .height(this.rowHeight > 0 ? this.rowHeight : '100%')
      }
      Stack() {
        this.content()
        // 打开时点内容处收回，不触发行本身的点按
        if (this.dx !== 0) {
          Column()
            .width('100%')
            .height('100%')
            .onClick(() => this.close())
        }
      }
      .width('100%')
      .backgroundColor(this.rowBackground ?? theme.c.cell)
      .translate({ x: this.dx })
      .onAreaChange((o: Area, n: Area) => { this.rowHeight = Number(n.height); })
    }
    .id(this.me)
    .width('100%')
    .clip(true)
    .gesture(
      PanGesture({ direction: PanDirection.Horizontal, distance: 8 })
        .onActionStart(() => {
          if (this.trailing.length === 0) {
            return;
          }
          this.dragging = true;
          this.startOffset = this.dx;
          // 开始拖这一行：之前打开的别的行收回
          this.markOpen();
        })
        .onActionUpdate((e: GestureEvent) => {
          if (this.trailing.length === 0) {
            return;
          }
          const w = this.openW();
          const next = this.startOffset + e.offsetX;
          if (next > 0) {
            this.dx = 0;
          } else if (next < -w) {
            const over = -w - next;
            // 阻尼：越往外越拉不动（按超出量积分近似）
            this.dx = -w - over * this.rubber(over);
          } else {
            this.dx = next;
          }
        })
        .onActionEnd((e: GestureEvent) => {
          if (this.trailing.length === 0) {
            return;
          }
          this.dragging = false;
          const w = this.openW();
          const v = e.velocityX;
          let target = 0;
          if (this.dx < 0) {
            if (v < -FLING_VELOCITY) {
              target = -w;
            } else if (v > FLING_VELOCITY) {
              target = 0;
            } else {
              target = -this.dx > w / 2 ? -w : 0;
            }
          }
          this.settle(target, v);
        })
        .onActionCancel(() => {
          this.dragging = false;
          this.settle(this.dx < -this.openW() / 2 ? -this.openW() : 0, 0);
        })
    )
  }
}
