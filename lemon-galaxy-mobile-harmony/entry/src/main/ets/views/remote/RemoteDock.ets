import { display } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { DisplayInfoJs } from 'libgalaxy.so';
import { theme, Type } from '../../theme/Theme';
import { Glyphs, Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { ActivityIndicator, InfoButton } from '../../components/Controls';
import { QUALITIES, Quality } from '../../model/Prefs';
import { RemoteController, RemoteStatus } from './RemoteController';
import { DockColors, pathColor, pathDetail, pathHasRtt, pathLabel } from './DockStyle';
import { Hid } from './Hid';
import { VdResKind, VdSize, VirtualDisplayForm, VirtualDisplays } from './VirtualDisplays';

/** 右侧菜单的二级面板（安卓 RemotePanel）。 */
export enum DockPanel {
  NONE = 0,
  DISPLAY = 1,
  SHORTCUTS = 2,
  TOOLS = 3,
  MORE = 4
}

/** 右侧菜单里要宿主处理的操作（安卓 RemoteActions + DockCallbacks）。 */
export class DockActions {
  expand: (open: boolean) => void = () => {};
  panel: (p: DockPanel) => void = () => {};
  addOpen: (open: boolean) => void = () => {};
  switchDisplay: (step: number) => void = () => {};
  pickDisplay: (id: number) => void = () => {};
  keyboard: () => void = () => {};
  mouseMode: () => void = () => {};
  fit: () => void = () => {};
  actualSize: () => void = () => {};
  rotate: () => void = () => {};
  /** 组合键：最后一个是主键，前面是修饰键 */
  combo: (keys: number[]) => void = () => {};
  /** 内核特殊组合键：ctrlAltDel / winKey / altTab / taskManager / showDesktop / lockScreen */
  special: (name: string) => void = () => {};
  disconnect: () => void = () => {};
  minimize: () => void = () => {};
  files: () => void = () => {};
  toast: (text: string) => void = () => {};
  sound: (on: boolean) => void = () => {};
  privacy: (on: boolean) => void = () => {};
  record: () => void = () => {};
  mouseKeys: (on: boolean) => void = () => {};
  voicePad: (on: boolean) => void = () => {};
  clipboardSend: () => void = () => {};
  clipboardGet: () => void = () => {};
  addVirtual: (w: number, h: number, hz: number) => void = () => {};
  removeVirtual: (id: number) => void = () => {};
}

/** 快捷键 / 工具格子 / 档位胶囊的一项。 */
class Cell {
  label: string;
  icon: string;
  iconFill: boolean = false;
  selected: boolean = false;
  enabled: boolean = true;
  /** 工具：开启态（强调色底） */
  active: boolean = false;
  /** 工具：录像中（红底、等宽字） */
  danger: boolean = false;
  /** 断开这类：红字，底色照常 */
  destructive: boolean = false;
  badge: string = '';
  /** 档位胶囊的相对宽度 */
  weight: number = 1;
  run: () => void;

  constructor(label: string, icon: string, run: () => void) {
    this.label = label;
    this.icon = icon;
    this.run = run;
  }
}

function cell(label: string, icon: string, run: () => void): Cell {
  return new Cell(label, icon, run);
}

function rows(items: Cell[], cols: number): Cell[][] {
  const out: Cell[][] = [];
  for (let i = 0; i < items.length; i += cols) {
    out.push(items.slice(i, i + cols));
  }
  return out;
}

function pads(n: number): number[] {
  const out: number[] = [];
  for (let i = 0; i < n; i++) {
    out.push(i);
  }
  return out;
}

/** 不在中间换行：空格换成不换行空格，字与字之间加零宽连接符。 */
function unbreakable(s: string): string {
  return s.replace(/ /g, ' ').split('').join('⁠');
}

function haptic(): void {
  try {
    vibrator.startVibration({ type: 'time', duration: 20 }, { id: 0, usage: 'touch' });
  } catch (e) {
    // 没有马达
  }
}

const RAIL_W = 64;
const HANDLE_W = 22;
const HANDLE_H = 64;
const HANDLE_TOUCH_W = HANDLE_W + 14;
const HANDLE_TOUCH_H = 84;
const SLOP = 8;
const SWIPE = 28;

/** 把手的竖直位置（0..1），离开再回来保持（安卓 remember） */
let savedHandleFrac: number = 0.4;

/**
 * 右侧贴边菜单（安卓 RemoteDock，参照网易 UU 远程手机端）：
 * 收起时是贴右边缘的把手（轻点展开、上下滑切换显示器、长按后拖动改位置、旁边竖排小圆点）；
 * 展开是右侧竖排菜单（不滚动，高度自适应，菜单上上下滑同样切屏）；二级面板从菜单左侧弹出。
 */
@ComponentV2
export struct RemoteDock {
  @Param @Require ctl: RemoteController;
  @Param @Require acts: DockActions;
  @Param expanded: boolean = false;
  @Param panel: DockPanel = DockPanel.NONE;
  @Param addOpen: boolean = false;
  /** 录像计时（'' = 没在录） */
  @Param elapsed: string = '';
  @Param zoomed: boolean = false;
  @Param canActualSize: boolean = false;
  @Param atActualSize: boolean = false;
  @Param portrait: boolean = false;
  @Param keyboardOn: boolean = false;
  /** 手机上工具里有「收起画面」（平板不需要） */
  @Param phone: boolean = true;
  /** 语音输入板可用（views/voice 交付后为真） */
  @Param voiceAvailable: boolean = false;
  @Local areaW: number = 0;
  @Local areaH: number = 0;
  @Local handleFrac: number = savedHandleFrac;
  private cardScroller: Scroller = new Scroller();
  // 把手触摸
  private touchStartY: number = 0;
  private touchLastY: number = 0;
  private touchMode: number = 0;
  private touchLong: boolean = false;
  private longTimer: number = -1;

  private get mac(): boolean {
    return this.ctl.isMac;
  }

  private get multi(): boolean {
    return this.ctl.displays.length > 1;
  }

  // ---------------- 把手 ----------------

  private topLimit(): number {
    return 8;
  }

  private bottomLimit(): number {
    return Math.max(this.topLimit(), this.areaH - 8 - HANDLE_TOUCH_H);
  }

  private handleY(): number {
    const top = this.topLimit();
    return Math.min(Math.max(0, this.areaH - HANDLE_TOUCH_H), top + (this.bottomLimit() - top) * this.handleFrac);
  }

  private moveHandle(dy: number): void {
    const range = Math.max(1, this.bottomLimit() - this.topLimit());
    this.handleFrac = Math.min(1, Math.max(0, this.handleFrac + dy / range));
    savedHandleFrac = this.handleFrac;
  }

  private onHandleTouch(e: TouchEvent): void {
    e.stopPropagation();
    const p = e.touches.length > 0 ? e.touches[0] : (e.changedTouches.length > 0 ? e.changedTouches[0] : null);
    if (p === null) {
      return;
    }
    const y = p.windowY;
    switch (e.type) {
      case TouchType.Down:
        this.touchStartY = y;
        this.touchLastY = y;
        this.touchMode = 0;
        this.touchLong = false;
        clearTimeout(this.longTimer);
        this.longTimer = setTimeout(() => {
          if (this.touchMode === 0) {
            // 长按：进入拖动改位置
            this.touchMode = 2;
            this.touchLong = true;
            haptic();
          }
        }, 500);
        break;
      case TouchType.Move: {
        const d = y - this.touchLastY;
        this.touchLastY = y;
        if (this.touchMode === 0 && Math.abs(y - this.touchStartY) > SLOP) {
          clearTimeout(this.longTimer);
          this.touchMode = this.multi ? 1 : 2;
          if (this.touchMode === 2) {
            this.moveHandle(y - this.touchStartY);
          }
        } else if (this.touchMode === 2) {
          this.moveHandle(d);
        }
        break;
      }
      case TouchType.Up: {
        clearTimeout(this.longTimer);
        const dy = y - this.touchStartY;
        if (this.touchMode === 0 && !this.touchLong) {
          this.acts.expand(true);
        } else if (this.touchMode === 1 && Math.abs(dy) > SWIPE) {
          // 手指上滑 = 下一个显示器
          this.acts.switchDisplay(dy < 0 ? 1 : -1);
        }
        this.touchMode = 0;
        break;
      }
      case TouchType.Cancel:
        clearTimeout(this.longTimer);
        this.touchMode = 0;
        break;
      default:
        break;
    }
  }

  @Builder
  handle() {
    Stack({ alignContent: Alignment.End }) {
      Column({ space: 4 }) {
        // 连接路径：绿 = 局域网 / 直连，黄 = 中转；录像中为红
        if (this.ctl.recording || this.ctl.pathKind.length > 0) {
          Circle()
            .width(6)
            .height(6)
            .fill(this.ctl.recording ? DockColors.RECORD : pathColor(this.ctl.pathKind))
        }
        Icon({ d: Glyphs.chevronLeft, weight: Glyphs.chevronLeftWeight, iconSize: 20, color: '#FFFFFF' })
        if (this.multi) {
          Column({ space: 3 }) {
            ForEach(this.ctl.displays.slice(0, 5), (d: DisplayInfoJs) => {
              Circle()
                .width(d.id === this.ctl.displayId ? 5 : 4)
                .height(d.id === this.ctl.displayId ? 5 : 4)
                .fill(d.id === this.ctl.displayId ? theme.c.accentOnDark : '#66FFFFFF')
            }, (d: DisplayInfoJs) => String(d.id))
          }
          .alignItems(HorizontalAlign.Center)
        }
      }
      .width(HANDLE_W)
      .height(HANDLE_H)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .borderRadius({ topLeft: 16, bottomLeft: 16 })
      .backgroundColor(DockColors.HANDLE)
      .border({ width: { left: 0.8, top: 0.8, bottom: 0.8, right: 0 }, color: DockColors.RIM, radius: { topLeft: 16, bottomLeft: 16 } })
    }
    .width(HANDLE_TOUCH_W)
    .height(HANDLE_TOUCH_H)
    .accessibilityText(t('rd_menu_expand'))
    .onTouch((e: TouchEvent) => this.onHandleTouch(e))
  }

  // ---------------- 竖排菜单 ----------------

  private itemH(): number {
    const fixed = 24 + 30 + (this.multi ? 54 : 0) + 21;
    const maxH = this.areaH - 12;
    return Math.min(54, Math.max(36, (maxH - 16 - fixed) / (this.mac ? 4 : 6)));
  }

  @Builder
  railItem(icon: string, label: string, selected: boolean, active: boolean, danger: boolean, badge: string, run: () => void) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Icon({
          d: icon, iconSize: this.itemH() >= 46 ? 22 : 18, weight: 1.9,
          color: danger ? DockColors.DANGER : (active || selected ? theme.c.accentOnDark : '#FFFFFF')
        })
        if (badge.length > 0) {
          Circle().width(7).height(7).fill(badge).offset({ x: 3, y: -2 })
        }
      }
      Text(label)
        .fontSize(10)
        .lineHeight(12)
        .fontColor(danger ? DockColors.DANGER : (active || selected ? theme.c.accentOnDark : '#FFFFFF'))
        .opacity(0.92)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .margin({ top: this.itemH() >= 46 ? 3 : 1 })
    }
    .width(RAIL_W - 8)
    .height(this.itemH())
    .justifyContent(FlexAlign.Center)
    .borderRadius(16)
    .backgroundColor(selected ? '#1FFFFFFF' : Color.Transparent)
    .onClick(run)
  }

  private togglePanel(p: DockPanel): void {
    this.acts.panel(this.panel === p ? DockPanel.NONE : p);
  }

  @Builder
  railStatus() {
    Column() {
      if (this.ctl.pathKind.length > 0) {
        Row({ space: 4 }) {
          Circle().width(6).height(6).fill(pathColor(this.ctl.pathKind))
          Text(pathLabel(this.ctl.pathKind)).fontSize(10).lineHeight(12).fontColor('#FFFFFF').maxLines(1)
        }
        if (pathHasRtt(this.ctl.pathKind)) {
          Text(t('path_rtt', Math.round(this.ctl.rttMs))).fontSize(10).lineHeight(12).fontColor(DockColors.DIM).maxLines(1)
        }
      }
    }
    .width('100%')
    .height(30)
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .gesture(LongPressGesture().onAction(() => this.showPathDetail()))
  }

  private showPathDetail(): void {
    const s = pathDetail(this.ctl.pathKind, this.ctl.relayNode);
    if (s.length > 0) {
      haptic();
      this.acts.toast(s);
    }
  }

  @Builder
  rail() {
    Column() {
      Stack() {
        Icon({ d: Glyphs.chevronRight, weight: Glyphs.chevronRightWeight, iconSize: 20, color: DockColors.DIM })
      }
      .width('100%')
      .height(24)
      .accessibilityText(t('rd_menu_collapse'))
      .onClick(() => this.acts.expand(false))
      this.railStatus()
      if (this.multi) {
        Stack() {
          Icon({ d: Glyphs.chevronUp, weight: Glyphs.chevronUpWeight, iconSize: 18, color: '#FFFFFF' })
        }
        .width('100%')
        .height(17)
        .accessibilityText(t('rd_prev_display'))
        .onClick(() => this.acts.switchDisplay(-1))
        Text(`${this.ctl.displayIndex + 1} / ${this.ctl.displays.length}`)
          .fontSize(Type.footnote)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.accentOnDark)
          .height(20)
          .padding({ top: 2 })
        Stack() {
          Icon({ d: Glyphs.chevronDown, weight: Glyphs.chevronDownWeight, iconSize: 18, color: '#FFFFFF' })
        }
        .width('100%')
        .height(17)
        .accessibilityText(t('rd_next_display'))
        .onClick(() => this.acts.switchDisplay(1))
      }
      Column().width(36).height(1).backgroundColor(DockColors.LINE).margin({ top: 4, bottom: 4 })
      this.railItem(Lucide.monitor, t('rd_display'), this.panel === DockPanel.DISPLAY, false, false, '',
        () => this.togglePanel(DockPanel.DISPLAY))
      this.railItem(Lucide.keyboard, t('rd_keyboard'), false, this.keyboardOn, false, '', () => this.acts.keyboard())
      if (this.mac) {
        this.railItem(Lucide.squareStack, t('rd_all_windows'), false, false, false, '', () => {
          // 调度中心（⌃↑）；收起菜单，看得到对方弹出的所有窗口
          this.acts.combo([Hid.CTRL, Hid.UP]);
          this.acts.expand(false);
        })
        this.railItem(Lucide.ellipsis, this.elapsed.length > 0 ? this.elapsed : t('rd_more'),
          this.panel === DockPanel.MORE || this.panel === DockPanel.SHORTCUTS || this.panel === DockPanel.TOOLS,
          false, false, this.ctl.recording ? DockColors.RECORD : '', () => this.togglePanel(DockPanel.MORE))
      } else {
        this.railItem(Lucide.command, t('rd_shortcuts'), this.panel === DockPanel.SHORTCUTS, false, false, '',
          () => this.togglePanel(DockPanel.SHORTCUTS))
        this.railItem(this.ctl.mouseMode ? Lucide.mouse : Lucide.pointer,
          this.ctl.mouseMode ? t('rd_mode_mouse') : t('rd_mode_touch'), false, this.ctl.mouseMode, false, '',
          () => this.acts.mouseMode())
        this.railItem(Lucide.layoutGrid, this.elapsed.length > 0 ? this.elapsed : t('rd_tools'), this.panel === DockPanel.TOOLS,
          false, false, this.ctl.recording ? DockColors.RECORD : '', () => this.togglePanel(DockPanel.TOOLS))
        this.railItem(Lucide.unlink, t('rd_disconnect'), false, false, true, '', () => this.acts.disconnect())
      }
    }
    .width(RAIL_W)
    .padding({ top: 8, bottom: 8 })
    .alignItems(HorizontalAlign.Center)
    .borderRadius({ topLeft: 26, bottomLeft: 26 })
    .backgroundColor(DockColors.BG)
    .border({ width: { left: 0.8, top: 0.8, bottom: 0.8, right: 0 }, color: DockColors.RIM, radius: { topLeft: 26, bottomLeft: 26 } })
    .gesture(
      // 菜单上上下滑动：切换显示器（越过阈值后子项的点按随之取消）
      PanGesture({ direction: PanDirection.Vertical, distance: SLOP })
        .onActionEnd((e: GestureEvent) => {
          if (Math.abs(e.offsetY) > SWIPE) {
            this.acts.switchDisplay(e.offsetY < 0 ? 1 : -1);
          }
        })
    )
  }

  // ---------------- 二级面板 ----------------

  private panelW(): number {
    return Math.min(384, Math.max(200, this.areaW - RAIL_W - 24));
  }

  private panelTitle(): string {
    switch (this.panel) {
      case DockPanel.DISPLAY: return t('rd_display');
      case DockPanel.SHORTCUTS: return t('rd_shortcuts');
      case DockPanel.TOOLS: return t('rd_tools');
      default: return t('rd_more');
    }
  }

  private adding(): boolean {
    return this.addOpen && this.panel === DockPanel.DISPLAY && this.ctl.virtualMax > 0;
  }

  @Builder
  circleButton(d: string, weight: number, label: string, run: () => void) {
    Stack() {
      Icon({ d: d, weight: weight, iconSize: 20, color: DockColors.DIM })
    }
    .width(40)
    .height(40)
    .borderRadius(20)
    .accessibilityText(label)
    .onClick(run)
  }

  @Builder
  panelHeader() {
    if (this.adding()) {
      Row() {
        this.circleButton(Glyphs.chevronLeft, Glyphs.chevronLeftWeight, t('back'), () => this.acts.addOpen(false))
        Text(t('rd_vd_title')).fontSize(Type.subheadline).fontWeight(FontWeight.Medium).fontColor('#FFFFFF').maxLines(1)
        Text(t('rd_vd_count', this.ctl.myVirtualIds.length, this.ctl.virtualMax))
          .fontSize(Type.footnote)
          .fontColor(DockColors.DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: 8 })
          .flexShrink(1)
        Blank()
        InfoButton({ text: t('rd_vd_info'), tint: DockColors.DIM })
      }
      .width('100%')
      .padding({ left: 4, right: 4, top: 4 })
    } else {
      Row() {
        // 被控是 Mac 时快捷键、工具是从「更多」进来的：标题左边带返回
        if (this.mac && (this.panel === DockPanel.SHORTCUTS || this.panel === DockPanel.TOOLS)) {
          this.circleButton(Glyphs.chevronLeft, Glyphs.chevronLeftWeight, t('back'), () => this.acts.panel(DockPanel.MORE))
        }
        Text(this.panelTitle())
          .fontSize(Type.subheadline)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .layoutWeight(1)
        if (this.panel === DockPanel.TOOLS) {
          InfoButton({ text: t('rd_mode_info'), tint: DockColors.DIM })
        }
        this.circleButton(Glyphs.xMark, Glyphs.xMarkWeight, t('close'), () => this.acts.panel(DockPanel.NONE))
      }
      .width('100%')
      .padding({ left: this.mac && (this.panel === DockPanel.SHORTCUTS || this.panel === DockPanel.TOOLS) ? 4 : 16, right: 4, top: 4 })
    }
  }

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontSize(Type.footnote)
      .fontColor(DockColors.DIM)
      .width('100%')
      .margin({ top: 10, bottom: 6 })
  }

  @Builder
  chip(c: Cell) {
    Row({ space: 4 }) {
      if (c.icon.length > 0) {
        Icon({
          d: c.icon, iconSize: 16,
          color: !c.enabled ? DockColors.DISABLED : (c.selected ? theme.c.onAccentOnDark : '#FFFFFF')
        })
      }
      Text(c.label)
        .fontSize(this.isLong(c.label) ? 11 : 12)
        .lineHeight(this.isLong(c.label) ? 13 : 14)
        .maxLines(this.isLong(c.label) ? 2 : 1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .fontColor(!c.enabled ? DockColors.DISABLED : (c.selected ? theme.c.onAccentOnDark : '#FFFFFF'))
        .flexShrink(1)
    }
    .justifyContent(FlexAlign.Center)
    .constraintSize({ minHeight: 36 })
    .padding({ left: this.isLong(c.label) ? 6 : 3, right: this.isLong(c.label) ? 6 : 3, top: 4, bottom: 4 })
    .borderRadius(14)
    .backgroundColor(c.selected && c.enabled ? theme.c.accentOnDark : DockColors.CHIP)
    .layoutWeight(c.weight)
    .opacity(1)
    .onClick(() => {
      if (c.enabled) {
        c.run();
      }
    })
  }

  private isLong(s: string): boolean {
    return s.length > 12 || s.indexOf('（') >= 0 || s.indexOf('(') >= 0;
  }

  /** 固定列数的网格（不足一行的格子留空，保证每格等宽）。 */
  @Builder
  chipGrid(items: Cell[], cols: number) {
    Column({ space: 6 }) {
      ForEach(rows(items, cols), (row: Cell[]) => {
        Row({ space: 6 }) {
          ForEach(row, (c: Cell) => {
            this.chip(c)
          }, (c: Cell, i: number) => i + c.label)
          ForEach(pads(cols - row.length), (i: number) => {
            Blank().layoutWeight(1)
          }, (i: number) => 'pad' + i)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }, (row: Cell[], i: number) => i + ':' + row.map((c: Cell) => c.label + c.selected + c.enabled).join('|'))
    }
    .width('100%')
  }

  @Builder
  tile(c: Cell) {
    Column() {
      Stack({ alignContent: Alignment.TopEnd }) {
        Icon({
          d: c.icon, fillD: c.iconFill ? c.icon : '', weight: c.iconFill ? 0 : 1.9, iconSize: 22,
          color: this.tileFg(c)
        })
        if (c.badge.length > 0) {
          Circle().width(7).height(7).fill(c.badge).offset({ x: 3, y: -2 })
        }
      }
      Text(c.label)
        .fontSize(11)
        .lineHeight(13)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .fontColor(this.tileFg(c))
        .fontFamily(c.danger ? 'monospace' : undefined)
        .margin({ top: 4 })
    }
    .layoutWeight(1)
    .height(70)
    .justifyContent(FlexAlign.Center)
    .padding({ left: 4, right: 4, top: 6, bottom: 6 })
    .borderRadius(18)
    .backgroundColor(c.danger ? '#D9FF4245' : (c.active && c.enabled ? theme.c.accentOnDark : DockColors.CHIP))
    .onClick(() => {
      if (c.enabled) {
        c.run();
      }
    })
  }

  private tileFg(c: Cell): string {
    if (!c.enabled) {
      return DockColors.DISABLED;
    }
    if (c.destructive) {
      return DockColors.DANGER;
    }
    if (c.danger) {
      return '#FFFFFF';
    }
    return c.active ? theme.c.onAccentOnDark : '#FFFFFF';
  }

  @Builder
  tileGrid(items: Cell[], cols: number) {
    Column({ space: 6 }) {
      ForEach(rows(items, cols), (row: Cell[]) => {
        Row({ space: 6 }) {
          ForEach(row, (c: Cell) => {
            this.tile(c)
          }, (c: Cell, i: number) => i + c.label + c.active + c.enabled + c.danger)
          ForEach(pads(cols - row.length), (i: number) => {
            Blank().layoutWeight(1)
          }, (i: number) => 'pad' + i)
        }
        .width('100%')
      }, (row: Cell[], i: number) => i + ':' + row.map((c: Cell) => c.label + c.active + c.enabled + c.danger + c.badge).join('|'))
    }
    .width('100%')
    .padding({ top: 4 })
  }

  // ---------------- 显示器面板 ----------------

  @Builder
  displayCard(d: DisplayInfoJs, i: number) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Row() {
        Text(`${i + 1}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(d.id === this.ctl.displayId ? theme.c.onAccentOnDark : '#FFFFFF')
          .textAlign(TextAlign.Center)
          .width(24)
          .height(24)
          .borderRadius(8)
          .backgroundColor(d.id === this.ctl.displayId ? theme.c.accentOnDark : '#24FFFFFF')
        Column() {
          Text(d.name)
            .fontSize(Type.footnote)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(`${d.width}×${d.height}` +
            (d.primary ? ' · ' + unbreakable(t('rd_primary')) : '') +
            (d.isVirtual ? ' · ' + unbreakable(t('rd_virtual')) : '') +
            (this.ctl.myVirtualIds.indexOf(d.id) >= 0 ? ' · ' + unbreakable(t('rd_vd_mine')) : ''))
            .fontSize(11)
            .lineHeight(14)
            .fontColor(DockColors.DIM)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 8 })
        .flexShrink(1)
      }
      .height('100%')
      .constraintSize({ minWidth: 128, maxWidth: 220 })
      .padding({ left: 10, right: this.ctl.myVirtualIds.indexOf(d.id) >= 0 ? 28 : 10, top: 8, bottom: 8 })
      .borderRadius(16)
      .backgroundColor(d.id === this.ctl.displayId ? '#24' + theme.c.accentOnDark.substring(1) : DockColors.CHIP)
      .border({ width: 1, color: d.id === this.ctl.displayId ? theme.c.accentOnDark : Color.Transparent, radius: 16 })
      .onClick(() => this.acts.pickDisplay(d.id))
      if (this.ctl.myVirtualIds.indexOf(d.id) >= 0) {
        // 删除：触控区 32，看得见的是右上角一个小圆
        Stack({ alignContent: Alignment.TopEnd }) {
          if (this.ctl.virtualRemoving.indexOf(d.id) >= 0) {
            ActivityIndicator({ indicatorSize: 18, color: DockColors.DIM })
              .margin({ top: 6, right: 6 })
          } else {
            Stack() {
              Icon({ d: Glyphs.xMark, weight: Glyphs.xMarkWeight, iconSize: 12, color: '#FFFFFF' })
            }
            .width(18)
            .height(18)
            .borderRadius(9)
            .backgroundColor('#29FFFFFF')
            .margin({ top: 6, right: 6 })
          }
        }
        .width(32)
        .height(32)
        .accessibilityText(t('rd_vd_remove'))
        .onClick(() => {
          if (this.ctl.virtualRemoving.indexOf(d.id) < 0) {
            this.acts.removeVirtual(d.id);
          }
        })
      }
    }
    .height('100%')
  }

  /** 加满了、或正在加一块时，加屏卡片置灰（iOS AddVirtualDisplayCard enabled） */
  private addDisabled(): boolean {
    return this.ctl.virtualFull || this.ctl.virtualAdding;
  }

  @Builder
  addCard() {
    Row() {
      Stack() {
        Icon({ d: Glyphs.plus, weight: Glyphs.plusWeight, iconSize: 18, color: this.addDisabled() ? DockColors.DISABLED : '#FFFFFF' })
      }
      .width(24)
      .height(24)
      .borderRadius(8)
      .backgroundColor('#14FFFFFF')
      Column() {
        Text(t('rd_vd_add')).fontSize(Type.footnote).fontColor(this.addDisabled() ? DockColors.DISABLED : '#FFFFFF').maxLines(1)
        Text(`${this.ctl.myVirtualIds.length} / ${this.ctl.virtualMax}`)
          .fontSize(11)
          .lineHeight(14)
          .fontColor(this.addDisabled() ? DockColors.DISABLED : DockColors.DIM)
          .maxLines(1)
      }
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 8 })
    }
    .height('100%')
    .constraintSize({ minWidth: 128 })
    .padding({ left: 10, right: 10, top: 8, bottom: 8 })
    .border({ width: 1, color: this.addDisabled() ? '#29FFFFFF' : '#57FFFFFF', style: BorderStyle.Dashed, radius: 16 })
    .onClick(() => {
      if (!this.addDisabled()) {
        this.acts.addOpen(true);
      }
    })
  }

  private revealAddCard(): boolean {
    const list = this.ctl.displays;
    return this.ctl.virtualMax > 0 && list.length > 0 && list[list.length - 1].id === this.ctl.displayId;
  }

  /** 当前屏幕的卡片滚进可见范围（看的是最后一块时连「加虚拟屏」卡片一起露出来）。 */
  private scrollCards(): void {
    const idx = this.revealAddCard() ? this.ctl.displays.length : this.ctl.displayIndex;
    setTimeout(() => {
      try {
        this.cardScroller.scrollToIndex(idx, true, ScrollAlign.AUTO);
      } catch (e) {
        // 还没排版
      }
    }, 50);
  }

  private qualityCells(): Cell[] {
    return QUALITIES.map((q: Quality) => {
      const c = cell(t(q.label), '', () => this.ctl.setQuality(q.key));
      c.selected = this.ctl.quality === q.key;
      return c;
    });
  }

  private viewCells(): Cell[] {
    const fit = cell(t('rd_fit'), Lucide.scan, () => this.acts.fit());
    fit.selected = !this.zoomed;
    const actual = cell(t('rd_actual_size'), Lucide.zoomIn, () => this.acts.actualSize());
    actual.selected = this.atActualSize;
    actual.enabled = this.canActualSize;
    const rotate = cell(this.portrait ? t('rd_to_landscape') : t('rd_to_portrait'), Lucide.rotateCcwSquare, () => this.acts.rotate());
    return [fit, actual, rotate];
  }

  private statusLine(): string {
    const k = this.ctl.pathKind;
    const rtt = pathHasRtt(k) ? ' · ' + t('path_rtt', Math.round(this.ctl.rttMs)) : '';
    const d = this.ctl.currentDisplay;
    const res = d !== null ? ` · ${d.width}×${d.height}` : '';
    return pathLabel(k) + rtt + res;
  }

  @Builder
  displayPanel() {
    if (this.ctl.displays.length > 0 || this.ctl.virtualMax > 0) {
      List({ space: 8, scroller: this.cardScroller }) {
        ForEach(this.ctl.displays, (d: DisplayInfoJs, i: number) => {
          ListItem() {
            this.displayCard(d, i)
          }
          .height('100%')
        }, (d: DisplayInfoJs, i: number) => `${d.id}:${i}:${d.id === this.ctl.displayId}:${this.ctl.myVirtualIds.indexOf(d.id)}:${this.ctl.virtualRemoving.indexOf(d.id)}:${d.width}x${d.height}`)
        if (this.ctl.virtualMax > 0) {
          ListItem() {
            this.addCard()
          }
          .height('100%')
        }
      }
      .listDirection(Axis.Horizontal)
      .scrollBar(BarState.Off)
      .height(64)
      .width('100%')
      .margin({ top: 4 })
      .onAppear(() => this.scrollCards())
      if (this.multi) {
        Text(t('rd_swipe_hint'))
          .fontSize(11)
          .fontColor(DockColors.DIM)
          .width('100%')
          .margin({ top: 6 })
      }
    }
    this.sectionTitle(t('rd_quality'))
    Row({ space: 6 }) {
      ForEach(this.qualityCells(), (c: Cell) => {
        this.chip(c)
      }, (c: Cell) => c.label + c.selected)
    }
    .width('100%')
    this.sectionTitle(t('rd_view'))
    Row({ space: 6 }) {
      ForEach(this.viewCells(), (c: Cell) => {
        this.chip(c)
      }, (c: Cell) => c.label + c.selected + c.enabled)
    }
    .width('100%')
    if (this.ctl.pathKind.length > 0) {
      Row() {
        Circle().width(7).height(7).fill(pathColor(this.ctl.pathKind))
        Text(this.statusLine())
          .fontSize(Type.footnote)
          .fontColor(DockColors.DIM)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .margin({ left: 6 })
          .flexShrink(1)
        InfoButton({ text: t('path_info'), tint: DockColors.DIM })
      }
      .width('100%')
      .margin({ top: 10 })
      .gesture(LongPressGesture().onAction(() => this.showPathDetail()))
    }
  }

  // ---------------- 快捷键、工具、更多 ----------------

  /** 快捷键（与 iOS、安卓同一份清单）：系统组合键一组，编辑常用键一组。 */
  private shortcutCells(group: number): Cell[] {
    const mod = this.mac ? Hid.GUI : Hid.CTRL;
    if (group === 1) {
      return [
        cell(t('combo_copy'), '', () => this.acts.combo([mod, Hid.letter('c')])),
        cell(t('combo_paste'), '', () => this.acts.combo([mod, Hid.letter('v')])),
        cell(t('combo_cut'), '', () => this.acts.combo([mod, Hid.letter('x')])),
        cell(t('combo_undo'), '', () => this.acts.combo([mod, Hid.letter('z')])),
        cell(t('combo_select_all'), '', () => this.acts.combo([mod, Hid.letter('a')])),
      ];
    }
    if (this.mac) {
      return [
        cell(t('combo_cmd'), '', () => this.acts.combo([Hid.GUI])),
        cell(t('combo_cmd_tab'), '', () => this.acts.combo([Hid.GUI, Hid.TAB])),
        cell(t('combo_spotlight'), '', () => this.acts.combo([Hid.GUI, Hid.SPACE])),
        cell(t('combo_mission_control'), '', () => this.acts.combo([Hid.CTRL, Hid.UP])),
        cell(t('combo_close_window'), '', () => this.acts.combo([Hid.GUI, Hid.letter('w')])),
        cell(t('combo_quit_app'), '', () => this.acts.combo([Hid.GUI, Hid.letter('q')])),
        cell(t('combo_force_quit'), '', () => this.acts.combo([Hid.GUI, Hid.ALT, Hid.ESC])),
        cell(t('combo_lock'), '', () => this.acts.special('lockScreen')),
      ];
    }
    return [
      cell(t('combo_ctrl_alt_del'), '', () => this.acts.special('ctrlAltDel')),
      cell(t('combo_win'), '', () => this.acts.special('winKey')),
      cell(t('combo_alt_tab'), '', () => this.acts.special('altTab')),
      cell(t('combo_alt_f4'), '', () => this.acts.combo([Hid.ALT, Hid.f(4)])),
      cell(t('combo_task_manager'), '', () => this.acts.special('taskManager')),
      cell(t('combo_show_desktop'), '', () => this.acts.special('showDesktop')),
      cell(t('combo_lock'), '', () => this.acts.special('lockScreen')),
    ];
  }

  @Builder
  shortcutsPanel() {
    Column() {
      this.chipGrid(this.shortcutCells(0), 3)
    }
    .width('100%')
    .padding({ top: 4 })
    Column().width('100%').height(1).backgroundColor(DockColors.LINE).margin({ top: 12, bottom: 12 })
    this.chipGrid(this.shortcutCells(1), 3)
  }

  /** 工具：声音、隐私屏、录像、鼠标按键、语音输入、剪贴板、文件，三列方块（开启时高亮）。 */
  private toolCells(): Cell[] {
    const c = this.ctl;
    const out: Cell[] = [];
    if (c.audioSupported) {
      const x = cell(t('rd_sound'), c.audioOn ? Lucide.volume2 : Lucide.volumeX, () => this.acts.sound(!c.audioOn));
      x.active = c.audioOn;
      x.enabled = !c.audioBusy;
      out.push(x);
    }
    if (c.privacySupported) {
      const x = cell(c.privacyOn ? t('rd_privacy_on') : t('rd_privacy'), Lucide.eyeOff, () => this.acts.privacy(!c.privacyOn));
      x.active = c.privacyOn;
      x.enabled = c.privacyAllowed && !c.privacyBusy;
      out.push(x);
    }
    const rec = cell(this.elapsed.length > 0 ? this.elapsed : t('rd_record'), c.recording ? Glyphs.stopSquare : Lucide.circleDot,
      () => this.acts.record());
    rec.iconFill = c.recording;
    rec.danger = c.recording;
    // 录像中随时能点来停止（即使还没出画面 / 在重连），没录时要有画面才能开始（iOS RemotePanels.record）
    rec.enabled = (c.recording || c.status === RemoteStatus.STREAMING) && !c.recordingBusy;
    out.push(rec);
    const mk = cell(t('rd_mouse_keys'), Lucide.mouse, () => this.acts.mouseKeys(!this.mouseKeysOn()));
    mk.active = c.mouseMode && this.mouseKeysOn();
    mk.enabled = c.mouseMode;
    out.push(mk);
    if (this.voiceAvailable) {
      const vp = cell(t('rd_voice_pad'), Lucide.mic, () => this.acts.voicePad(!this.voicePadOn()));
      vp.active = this.voicePadOn();
      out.push(vp);
    }
    out.push(cell(t('rd_send_clipboard'), Lucide.clipboard, () => this.acts.clipboardSend()));
    out.push(cell(t('rd_get_clipboard'), Lucide.copy, () => this.acts.clipboardGet()));
    out.push(cell(t('rd_files'), Lucide.folderOpen, () => this.acts.files()));
    // 手机上：收起画面回到主界面，会话在后台照常运行（平板上画面与列表并排，不需要）
    if (this.phone) {
      out.push(cell(t('rd_minimize'), Lucide.minimize2, () => this.acts.minimize()));
    }
    return out;
  }

  @Param mouseKeysValue: boolean = true;
  @Param voicePadValue: boolean = true;

  private mouseKeysOn(): boolean {
    return this.mouseKeysValue;
  }

  private voicePadOn(): boolean {
    return this.voicePadValue;
  }

  /** 「更多」（被控是 Mac 时）：操作方式、快捷键、工具、断开。 */
  private moreCells(): Cell[] {
    const mode = cell(this.ctl.mouseMode ? t('rd_mode_mouse') : t('rd_mode_touch'), this.ctl.mouseMode ? Lucide.mouse : Lucide.pointer,
      () => this.acts.mouseMode());
    mode.active = this.ctl.mouseMode;
    const tools = cell(this.elapsed.length > 0 ? this.elapsed : t('rd_tools'), Lucide.layoutGrid, () => this.acts.panel(DockPanel.TOOLS));
    tools.badge = this.ctl.recording ? DockColors.RECORD : '';
    const disc = cell(t('rd_disconnect'), Lucide.unlink, () => this.acts.disconnect());
    disc.destructive = true;
    return [mode, cell(t('rd_shortcuts'), Lucide.command, () => this.acts.panel(DockPanel.SHORTCUTS)), tools, disc];
  }

  @Builder
  dockPanel() {
    Column() {
      this.panelHeader()
      Scroll() {
        Column() {
          if (this.panel === DockPanel.DISPLAY) {
            if (this.adding()) {
              AddDisplayForm({ ctl: this.ctl, acts: this.acts })
            } else {
              this.displayPanel()
            }
          } else if (this.panel === DockPanel.SHORTCUTS) {
            this.shortcutsPanel()
          } else if (this.panel === DockPanel.TOOLS) {
            this.tileGrid(this.toolCells(), 3)
          } else if (this.panel === DockPanel.MORE) {
            this.tileGrid(this.moreCells(), 2)
          }
        }
        .padding({ left: 14, right: 14, bottom: 14 })
        .width('100%')
      }
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
      .flexShrink(1)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width(this.panelW())
    .constraintSize({ maxHeight: this.areaH - 16 })
    .margin({ right: 8 })
    .borderRadius(26)
    .backgroundColor(DockColors.BG)
    .border({ width: 0.8, color: DockColors.RIM })
    .clip(true)
    // 吃掉面板内空白处的点按，不穿透到下面的收起层
    .onClick(() => {})
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.expanded) {
        // 点菜单外任意处收起（这层吃掉点按，不会误点到远端）
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#2E000000')
          .onClick(() => this.acts.expand(false))
          .transition(TransitionEffect.OPACITY.animation({ duration: 180 }))
        Row() {
          if (this.panel !== DockPanel.NONE) {
            this.dockPanel()
          }
          this.rail()
        }
        .alignItems(VerticalAlign.Center)
        .height('100%')
        .position({ right: 0, top: 0 })
        .hitTestBehavior(HitTestMode.Transparent)
        .transition(TransitionEffect.translate({ x: 80 }).combine(TransitionEffect.OPACITY).animation({ duration: 200, curve: Curve.EaseOut }))
      } else if (this.areaH > 0) {
        Column() {
          this.handle()
        }
        .position({ right: 0, top: this.handleY() })
      }
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
    .onAreaChange((o: Area, n: Area) => {
      this.areaW = Number(n.width);
      this.areaH = Number(n.height);
    })
  }

  @Monitor('ctl.displayId', 'ctl.displays')
  onDisplaysChanged(): void {
    if (this.expanded && this.panel === DockPanel.DISPLAY) {
      this.scrollCards();
    }
  }
}

/** 本机主屏物理像素（取横屏方向）；超出虚拟屏合法范围时为 null。 */
function localScreenSize(): VdSize | null {
  try {
    const d = display.getDefaultDisplaySync();
    return VirtualDisplays.localScreen(d.width, d.height);
  } catch (e) {
    return null;
  }
}

/**
 * 加虚拟屏表单（显示器面板内展开）：分辨率档位（含本机屏幕、自定义）、刷新率档位（含自定义）、主按钮。
 * 自定义值不合法时按钮置灰，输入框下方写出合法范围。
 */
@ComponentV2
struct AddDisplayForm {
  @Param @Require ctl: RemoteController;
  @Param @Require acts: DockActions;
  @Local form: VirtualDisplayForm = new VirtualDisplayForm();
  private local: VdSize | null = localScreenSize();

  @Builder
  sectionTitle(text: string) {
    Text(text)
      .fontSize(Type.footnote)
      .fontColor(DockColors.DIM)
      .width('100%')
      .margin({ top: 10, bottom: 6 })
  }

  @Builder
  chip(label: string, selected: boolean, weight: number, run: () => void) {
    Text(label)
      .fontSize(12)
      .maxLines(1)
      .textAlign(TextAlign.Center)
      .fontColor(selected ? theme.c.onAccentOnDark : '#FFFFFF')
      .height(36)
      .borderRadius(14)
      .backgroundColor(selected ? theme.c.accentOnDark : DockColors.CHIP)
      .layoutWeight(weight)
      .onClick(run)
  }

  @Builder
  numberField(value: string, label: string, suffix: string, error: boolean, onChange: (v: string) => void) {
    Row() {
      if (label.length > 0) {
        Text(label).fontSize(12).fontColor(DockColors.DIM).maxLines(1).margin({ right: 8 })
      }
      TextInput({ text: value })
        .type(InputType.Number)
        .fontSize(Type.footnote)
        .fontFamily('monospace')
        .fontColor('#FFFFFF')
        .caretColor(theme.c.accentOnDark)
        .backgroundColor(Color.Transparent)
        .padding(0)
        .height(36)
        .layoutWeight(1)
        .enterKeyType(EnterKeyType.Done)
        .onChange((v: string) => onChange(v))
      if (suffix.length > 0) {
        Text(suffix).fontSize(12).fontColor(DockColors.DIM).maxLines(1).margin({ left: 6 })
      }
    }
    .height(36)
    .layoutWeight(1)
    .padding({ left: 10, right: 10 })
    .borderRadius(12)
    .backgroundColor(DockColors.CHIP)
    .border({ width: 1, color: error ? '#B3FF4245' : Color.Transparent, radius: 12 })
  }

  @Builder
  rangeHint(invalid: boolean) {
    Text(t('rd_vd_range'))
      .fontSize(11)
      .lineHeight(14)
      .fontColor(invalid ? DockColors.DANGER : DockColors.DIM)
      .width('100%')
      .margin({ top: 4 })
  }

  /** 分辨率网格：常用档位 + 本机屏幕（可用时）+ 自定义，三列。 */
  private resRows(): number[][] {
    const n = VirtualDisplays.PRESETS.length + (this.local !== null ? 1 : 0) + 1;
    const out: number[][] = [];
    for (let i = 0; i < n; i += 3) {
      const r: number[] = [];
      for (let j = i; j < Math.min(n, i + 3); j++) {
        r.push(j);
      }
      out.push(r);
    }
    return out;
  }

  @Builder
  resChip(i: number) {
    if (i < VirtualDisplays.PRESETS.length) {
      this.chip(VirtualDisplays.PRESETS[i].label,
        this.form.kind === VdResKind.PRESET && this.form.preset.equals(VirtualDisplays.PRESETS[i]), 1,
        () => { this.form = this.form.selectPreset(VirtualDisplays.PRESETS[i]); })
    } else if (this.local !== null && i === VirtualDisplays.PRESETS.length) {
      this.chip(t('rd_vd_local'), this.form.kind === VdResKind.LOCAL, 1, () => { this.form = this.form.selectLocal(); })
    } else {
      this.chip(t('rd_vd_custom'), this.form.kind === VdResKind.CUSTOM, 1, () => { this.form = this.form.selectCustom(this.local); })
    }
  }

  private submit(): void {
    const size = this.form.size(this.local);
    const hz = this.form.refreshHz();
    if (size === null || hz <= 0) {
      return;
    }
    this.getUIContext().getFocusController().clearFocus();
    this.acts.addVirtual(size.width, size.height, hz);
  }

  build() {
    Column() {
      this.sectionTitle(t('rd_vd_resolution'))
      Column({ space: 6 }) {
        ForEach(this.resRows(), (r: number[]) => {
          Row({ space: 6 }) {
            ForEach(r, (i: number) => {
              this.resChip(i)
            }, (i: number) => `${i}:${this.form.kind}:${this.form.preset.label}`)
            ForEach(pads(3 - r.length), (i: number) => {
              Blank().layoutWeight(1)
            }, (i: number) => 'pad' + i)
          }
          .width('100%')
        }, (r: number[]) => r.join(',') + ':' + this.form.kind + ':' + this.form.preset.label)
      }
      .width('100%')
      if (this.form.kind === VdResKind.LOCAL && this.local !== null) {
        Text(t('rd_vd_local_size', this.local.width, this.local.height))
          .fontSize(11)
          .lineHeight(14)
          .fontColor(DockColors.DIM)
          .width('100%')
          .margin({ top: 6 })
      }
      if (this.form.kind === VdResKind.CUSTOM) {
        Row() {
          this.numberField(this.form.width, t('rd_vd_width'), '', this.form.sizeInvalid, (v: string) => {
            this.form = this.form.withWidth(v);
          })
          Text('×').fontSize(13).fontColor(DockColors.DIM).margin({ left: 6, right: 6 })
          this.numberField(this.form.height, t('rd_vd_height'), '', this.form.sizeInvalid, (v: string) => {
            this.form = this.form.withHeight(v);
          })
        }
        .width('100%')
        .margin({ top: 6 })
        // 范围说明含刷新率：自定义刷新率输错时这里也变红
        this.rangeHint(this.form.sizeInvalid || this.form.refreshInvalid)
      }
      this.sectionTitle(t('rd_vd_refresh'))
      Row({ space: 6 }) {
        ForEach(VirtualDisplays.REFRESH_RATES, (hz: number) => {
          this.chip(t('rd_vd_hz', hz), this.form.refresh === hz, 1, () => { this.form = this.form.selectRefresh(hz); })
        }, (hz: number) => `${hz}:${this.form.refresh === hz}`)
        this.chip(t('rd_vd_custom'), this.form.refresh === 0, 1.3, () => { this.form = this.form.selectCustomRefresh(); })
      }
      .width('100%')
      if (this.form.refresh === 0) {
        Row() {
          this.numberField(this.form.customRefresh, '', 'Hz', this.form.refreshInvalid, (v: string) => {
            this.form = this.form.withCustomRefresh(v);
          })
          Blank().layoutWeight(1)
        }
        .width('100%')
        .margin({ top: 6 })
        if (this.form.kind !== VdResKind.CUSTOM) {
          this.rangeHint(this.form.refreshInvalid)
        }
      }
      Stack() {
        if (this.ctl.virtualAdding) {
          ActivityIndicator({ indicatorSize: 18, color: theme.c.onAccentOnDark })
        } else {
          Text(this.ctl.virtualFull ? t('rd_vd_full', this.ctl.virtualMax) : t('rd_vd_add'))
            .fontSize(Type.subheadline)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.canSubmit() ? theme.c.onAccentOnDark : DockColors.DISABLED)
        }
      }
      .width('100%')
      .height(44)
      .margin({ top: 14 })
      .borderRadius(22)
      .backgroundColor(this.canSubmit() || this.ctl.virtualAdding ? theme.c.accentOnDark : DockColors.CHIP)
      .onClick(() => {
        if (this.canSubmit()) {
          this.submit();
        }
      })
    }
    .width('100%')
  }

  private canSubmit(): boolean {
    return this.form.canSubmit(this.local, this.ctl.myVirtualIds.length, this.ctl.virtualMax, this.ctl.virtualAdding);
  }
}
