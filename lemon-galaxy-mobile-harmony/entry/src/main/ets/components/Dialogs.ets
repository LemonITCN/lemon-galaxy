import { theme, Type, Metrics } from '../theme/Theme';
import { Glyphs } from '../theme/Lucide';
import { t } from '../core/I18n';
import { Icon } from './Icon';
import { emptyBuilder } from './Builders';
import { ActivityIndicator, CircleIconButton, IosButton, ButtonStyle, ButtonSize } from './Controls';

// 对应安卓 ui/components/Dialogs.kt：提示框（IosAlert / ConfirmDialog / TextInputDialog）、底部面板（IosSheet）、
// 弹出菜单（IosMenu 系列）。
//
// ArkUI 的弹层都挂在宿主组件的属性上，用法：
//   菜单：  宿主.bindMenu(this.open, () => { this.menu() }, iosMenuOptions(() => { this.open = false; }))
//           长按菜单同理，宿主上 onLongPress（Row1 的 onLongPress）里把 open 置真。
//           @Builder menu() { IosMenu() { IosMenuItem({ text, icon, onTap: () => { this.open = false; ... } }) IosMenuDivider() ... } }
//           菜单项不会自己关菜单：onTap 里先把 open 置假。
//   面板：  宿主.bindSheet(this.show, this.sheet(), iosSheetOptions(() => { this.show = false; }))
//           @Builder sheet() { IosSheet({ title, onClose: () => { this.show = false; }, content: () => { ... } }) }
//   提示框：宿主.bindContentCover(this.ask, this.alert(), iosAlertOptions(() => { this.ask = false; }))
//           @Builder alert() { ConfirmDialog({ title, message, confirmText, destructive: true, onConfirm, onDismiss }) }
//   一个组件上 bindSheet、bindContentCover 各只能挂一个：要挂多个就套几层 Column 分别挂。

// ---------------- 提示框 ----------------

export enum AlertRole {
  DEFAULT,
  PREFERRED,
  CANCEL,
  DESTRUCTIVE
}

/** 提示框的一个按钮；loading 时按钮显示转圈（如提交中）。 */
export class AlertAction {
  text: string;
  role: AlertRole;
  enabled: boolean;
  loading: boolean;
  onClick: () => void;

  constructor(text: string, role: AlertRole, onClick: () => void, enabled: boolean = true, loading: boolean = false) {
    this.text = text;
    this.role = role;
    this.onClick = onClick;
    this.enabled = enabled;
    this.loading = loading;
  }
}

function roleStyle(r: AlertRole): ButtonStyle {
  switch (r) {
    case AlertRole.PREFERRED: return ButtonStyle.FILLED;
    case AlertRole.DESTRUCTIVE: return ButtonStyle.DESTRUCTIVE_GRAY;
    case AlertRole.CANCEL: return ButtonStyle.NEUTRAL;
    default: return ButtonStyle.GRAY;
  }
}

/** bindContentCover 的参数（提示框用）：透明底、淡入淡出、返回键关闭。 */
export function iosAlertOptions(onDismiss: () => void): ContentCoverOptions {
  return {
    modalTransition: ModalTransition.ALPHA,
    backgroundColor: Color.Transparent,
    onWillDismiss: (a: DismissContentCoverAction) => {
      a.dismiss();
      onDismiss();
    },
    onDisappear: () => onDismiss()
  };
}

/**
 * iOS 26 提示框（安卓 IosAlert）：遮罩 + 居中大圆角卡片（32），标题与说明左对齐，
 * 按钮是并排（三个以上或文字太长时竖排）的胶囊。content 放在说明下面（输入框等，设 hasContent）。
 * 放在 bindContentCover 的 builder 里（见 iosAlertOptions）。
 */
@ComponentV2
export struct IosAlert {
  @Param alertTitle: string = '';
  @Param message: string = '';
  @Param actions: AlertAction[] = [];
  @Param dismissOnOutside: boolean = true;
  @BuilderParam content: () => void = emptyBuilder;
  @Param hasContent: boolean = false;
  @BuilderParam icon: () => void = emptyBuilder;
  @Param hasIcon: boolean = false;
  @Event onDismiss: () => void = () => {};

  private stacked(): boolean {
    return this.actions.length > 2 || this.actions.some((a: AlertAction) => a.text.length > 12);
  }

  private ordered(): AlertAction[] {
    const st = this.stacked();
    const cancel = this.actions.filter((a: AlertAction) => a.role === AlertRole.CANCEL);
    const rest = this.actions.filter((a: AlertAction) => a.role !== AlertRole.CANCEL);
    // 并排：取消在左；竖排：取消在最下
    return st ? rest.concat(cancel) : cancel.concat(rest);
  }

  @Builder
  button(a: AlertAction) {
    IosButton({
      text: a.text,
      buttonStyle: roleStyle(a.role),
      buttonSize: ButtonSize.LARGE,
      active: a.enabled,
      loading: a.loading,
      fullWidth: 1,
      onTap: () => a.onClick()
    })
  }

  build() {
    Stack() {
      Column() {
        Scroll() {
          Column() {
            if (this.hasIcon) {
              this.icon()
              Blank().height(12)
            }
            if (this.alertTitle.length > 0) {
              Text(this.alertTitle)
                .fontSize(Type.headline)
                .fontWeight(FontWeight.Bold)
                .fontColor(theme.c.label)
                .width('100%')
            }
            if (this.message.length > 0) {
              Text(this.message)
                .fontSize(Type.subheadline)
                .fontColor(theme.c.label)
                .opacity(0.85)
                .width('100%')
                .margin({ top: this.alertTitle.length > 0 ? 6 : 0 })
            }
            if (this.hasContent) {
              Column() {
                this.content()
              }
              .width('100%')
              .margin({ top: 14 })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .scrollBar(BarState.Off)
        .flexShrink(1)
        .align(Alignment.TopStart)
        Blank().height(20)
        if (this.stacked()) {
          Column({ space: 8 }) {
            ForEach(this.ordered(), (a: AlertAction) => {
              this.button(a)
            }, (a: AlertAction, i: number) => i + a.text)
          }
          .width('100%')
        } else {
          Row({ space: 10 }) {
            ForEach(this.ordered(), (a: AlertAction) => {
              Column() {
                this.button(a)
              }
              .layoutWeight(1)
            }, (a: AlertAction, i: number) => i + a.text)
          }
          .width('100%')
        }
      }
      .width('100%')
      .constraintSize({ maxWidth: 340, maxHeight: '80%' })
      .padding({ left: 22, right: 22, top: 22, bottom: 18 })
      .borderRadius(Metrics.alertRadius)
      .backgroundColor(theme.c.alertBackground)
      .shadow({ radius: 40, color: '#59000000', offsetY: 8 })
      .margin({ left: 28, right: 28 })
      .onClick(() => {})
      .transition(TransitionEffect.scale({ x: 1.1, y: 1.1 }).combine(TransitionEffect.OPACITY).animation({ duration: 220 }))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.dark ? '#80000000' : '#40000000')
    .onClick(() => {
      if (this.dismissOnOutside) {
        this.onDismiss();
      }
    })
  }
}

/** 确认对话框（安卓 ConfirmDialog）：取消 + 确认；确认后自动 onDismiss。destructive 为真时确认键红字。 */
@ComponentV2
export struct ConfirmDialog {
  @Param @Require alertTitle: string;
  @Param message: string = '';
  @Param @Require confirmText: string;
  @Param destructive: boolean = false;
  @Event onConfirm: () => void = () => {};
  @Event onDismiss: () => void = () => {};

  build() {
    IosAlert({
      alertTitle: this.alertTitle,
      message: this.message,
      actions: [
        new AlertAction(t('cancel'), AlertRole.CANCEL, () => this.onDismiss()),
        new AlertAction(this.confirmText, this.destructive ? AlertRole.DESTRUCTIVE : AlertRole.PREFERRED, () => {
          this.onConfirm();
          this.onDismiss();
        })
      ],
      onDismiss: () => this.onDismiss()
    })
  }
}

/** 输入框校验：返回 '' 表示通过，返回 ' ' 表示不能确认但不显示提示，其它文字是红字提示。 */
export type InputValidator = (v: string) => string;

/** 默认校验：空白不能确认。 */
export const notBlank: InputValidator = (v: string): string => v.trim().length === 0 ? ' ' : '';

/**
 * 单行输入对话框（安卓 TextInputDialog：重命名、新建文件夹）：标题 + 输入框（label 为占位文字）+ 取消 / 确认。
 * 确认时把去掉首尾空白的值交给 onConfirm 并自动 onDismiss。
 */
@ComponentV2
export struct TextInputDialog {
  @Param @Require alertTitle: string;
  @Param label: string = '';
  @Param initial: string = '';
  @Param confirmText: string = '';
  @Param validate: InputValidator = notBlank;
  @Event onConfirm: (v: string) => void = (v: string) => {};
  @Event onDismiss: () => void = () => {};
  @Local value: string = '';

  aboutToAppear(): void {
    this.value = this.initial;
  }

  private error(): string {
    return this.validate(this.value);
  }

  @Builder
  field() {
    Column() {
      TextInput({ text: this.value, placeholder: this.label })
        .fontSize(Type.body)
        .fontColor(theme.c.label)
        .placeholderColor(theme.c.tertiaryLabel)
        .caretColor(theme.c.accent)
        .height(48)
        .padding({ left: 14, right: 14 })
        .borderRadius(14)
        .backgroundColor(this.error().trim().length > 0 ? '#1AFF383C' : theme.c.tertiaryFill)
        .defaultFocus(true)
        .onChange((v: string) => { this.value = v; })
        .onSubmit(() => this.submit())
      if (this.error().trim().length > 0) {
        Text(this.error())
          .fontSize(Type.footnote)
          .fontColor(theme.c.red)
          .padding({ left: 6, top: 6 })
          .width('100%')
      }
    }
    .width('100%')
  }

  private submit(): void {
    if (this.error().length === 0) {
      this.onConfirm(this.value.trim());
      this.onDismiss();
    }
  }

  build() {
    IosAlert({
      alertTitle: this.alertTitle,
      actions: [
        new AlertAction(t('cancel'), AlertRole.CANCEL, () => this.onDismiss()),
        new AlertAction(this.confirmText.length > 0 ? this.confirmText : t('ok'), AlertRole.PREFERRED, () => this.submit(),
          this.error().length === 0)
      ],
      hasContent: true,
      content: () => { this.field(); },
      onDismiss: () => this.onDismiss()
    })
  }
}

// ---------------- 底部面板 ----------------

/** bindSheet 的参数（IosSheet 用）：透明底（卡片由 IosSheet 自己画）、按内容高度、始终从底部升起。 */
export function iosSheetOptions(onDismiss: () => void): SheetOptions {
  return {
    height: SheetSize.FIT_CONTENT,
    dragBar: false,
    showClose: false,
    preferType: SheetType.BOTTOM,
    backgroundColor: Color.Transparent,
    blurStyle: BlurStyle.NONE,
    shadow: { radius: 0, color: Color.Transparent },
    borderWidth: 0,
    maskColor: theme.c.dark ? '#80000000' : '#40000000',
    onDisappear: () => onDismiss()
  };
}

/**
 * iOS 26 面板（安卓 IosSheet）：四边留 8 的大圆角卡片（34），顶部小把手；有 sheetTitle 时居中标题与左上关闭（showClose 可关）；
 * 没有标题也没有确认时只有把手；
 * 有 onConfirm（hasConfirm）时左上关闭、右上强调色确认勾（confirmEnabled / confirmBusy）。
 * 里面的分组卡片用 theme.c.sheetCell 底色（抬高一层）。放在 bindSheet 的 builder 里（见 iosSheetOptions）。
 */
@ComponentV2
export struct IosSheet {
  @Param sheetTitle: string = '';
  @Param showClose: boolean = true;
  @Param hasConfirm: boolean = false;
  @Param confirmEnabled: boolean = true;
  @Param confirmBusy: boolean = false;
  @BuilderParam content: () => void = emptyBuilder;
  @Event onClose: () => void = () => {};
  @Event onConfirm: () => void = () => {};

  private hasHeader(): boolean {
    return this.sheetTitle.length > 0 || this.hasConfirm;
  }

  build() {
    Column() {
      Column() {
        Row()
          .width(36)
          .height(5)
          .borderRadius(2.5)
          .backgroundColor(theme.c.tertiaryLabel)
          .margin({ top: 6 })
        if (this.hasHeader()) {
          Stack() {
            if (this.sheetTitle.length > 0) {
              Text(this.sheetTitle)
                .fontSize(Type.headline)
                .fontWeight(FontWeight.Bold)
                .fontColor(theme.c.label)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ left: 52, right: 52 })
            }
            Row() {
              if (this.hasConfirm || this.showClose) {
                CircleIconButton({
                  icon: Glyphs.xMark,
                  weight: Glyphs.xMarkWeight,
                  buttonSize: 36,
                  glyphSize: 14,
                  onTap: () => this.onClose()
                })
                  .accessibilityText(t(this.hasConfirm ? 'cancel' : 'close'))
              }
              Blank()
              if (this.hasConfirm) {
                if (this.confirmBusy) {
                  Stack() {
                    ActivityIndicator({ indicatorSize: 16, color: theme.c.onAccent })
                  }
                  .width(36)
                  .height(36)
                  .borderRadius(18)
                  .backgroundColor(theme.c.accent)
                } else {
                  CircleIconButton({
                    icon: Glyphs.checkmark,
                    weight: Glyphs.checkmarkWeight,
                    buttonSize: 36,
                    glyphSize: 16,
                    tint: this.confirmEnabled ? theme.c.onAccent : theme.c.tertiaryLabel,
                    bgColor: this.confirmEnabled ? theme.c.accent : theme.c.tertiaryFill,
                    active: this.confirmEnabled,
                    onTap: () => this.onConfirm()
                  })
                    .accessibilityText(t('done'))
                }
              }
            }
            .width('100%')
          }
          .width('100%')
          .constraintSize({ minHeight: 52 })
          .padding({ left: 14, right: 14 })
        } else {
          Blank().height(10)
        }
        this.content()
      }
      .width('100%')
      .borderRadius(Metrics.sheetRadius)
      .backgroundColor(theme.c.sheetBackground)
      .shadow({ radius: 30, color: '#40000000', offsetY: 4 })
      .clip(true)
    }
    .width('100%')
    .padding({ left: 8, right: 8, bottom: 8 })
  }
}

// ---------------- 菜单 ----------------

/** bindMenu / bindContextMenu 的参数（IosMenu 用）：圆角 22、无箭头、浅灰 / 深灰底。 */
export function iosMenuOptions(onDismiss: () => void, placement: Placement = Placement.BottomRight): MenuOptions {
  return {
    placement: placement,
    enableArrow: false,
    borderRadius: Metrics.menuRadius,
    backgroundColor: theme.c.menuBackground,
    backgroundBlurStyle: BlurStyle.NONE,
    offset: { x: 0, y: 6 },
    onDisappear: () => onDismiss()
  };
}

/** 弹出菜单的内容列（安卓 IosMenu）：宽 250，里面放 IosMenuItem / IosMenuDivider / IosMenuHeader。 */
@ComponentV2
export struct IosMenu {
  @BuilderParam content: () => void = emptyBuilder;
  @Param menuWidth: number = 250;

  build() {
    Column() {
      this.content()
    }
    .width(this.menuWidth)
    .padding({ top: 6, bottom: 6 })
  }
}

/**
 * 菜单项（安卓 IosMenuItem）：文字在左、图标在右；destructive 红色；
 * checkable 为真时左侧留出勾选位（checked 画勾）；subtitle 小字说明。
 */
@ComponentV2
export struct IosMenuItem {
  @Param @Require text: string;
  @Param icon: string = '';
  @Param iconFill: string = '';
  @Param destructive: boolean = false;
  @Param checkable: boolean = false;
  @Param checked: boolean = false;
  @Param active: boolean = true;
  @Param subtitle: string = '';
  @Event onTap: () => void = () => {};

  build() {
    Row() {
      if (this.checkable) {
        Stack() {
          if (this.checked) {
            Icon({
              d: Glyphs.checkmark,
              iconSize: 16,
              weight: Glyphs.checkmarkWeight,
              color: this.destructive ? theme.c.red : theme.c.label
            })
          }
        }
        .width(26)
        .alignContent(Alignment.Start)
      }
      Column() {
        Text(this.text)
          .fontSize(Type.body)
          .fontColor(this.destructive ? theme.c.red : theme.c.label)
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(Type.footnote)
            .fontColor(theme.c.secondaryLabel)
            .maxLines(2)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (this.icon.length > 0) {
        Icon({
          d: this.icon,
          fillD: this.iconFill,
          iconSize: 20,
          color: this.destructive ? theme.c.red : theme.c.label
        })
          .margin({ left: 12 })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 44 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .opacity(this.active ? 1 : 0.4)
    .stateStyles({ pressed: { .backgroundColor(this.active ? theme.c.quaternaryFill : Color.Transparent) } })
    .onClick(() => {
      if (this.active) {
        this.onTap();
      }
    })
  }
}

/** 菜单里的分组间隔（安卓 IosMenuDivider：6 高的浅灰条）。 */
@ComponentV2
export struct IosMenuDivider {
  build() {
    Row()
      .width('100%')
      .height(6)
      .backgroundColor(theme.c.quaternaryFill)
      .margin({ top: 4, bottom: 4 })
  }
}

/** 菜单里的小标题（安卓 IosMenuHeader）。 */
@ComponentV2
export struct IosMenuHeader {
  @Param @Require text: string;

  build() {
    Text(this.text)
      .fontSize(Type.footnote)
      .fontColor(theme.c.secondaryLabel)
      .padding({ left: 16, right: 16, top: 8, bottom: 4 })
      .width('100%')
  }
}

/** 数据驱动的菜单项（一次性列出整份菜单时用 IosMenuList）。 */
export class MenuEntry {
  /** item / divider / header */
  kind: string = 'item';
  text: string = '';
  icon: string = '';
  iconFill: string = '';
  destructive: boolean = false;
  checkable: boolean = false;
  checked: boolean = false;
  enabled: boolean = true;
  subtitle: string = '';
  action: () => void = () => {};

  static item(text: string, icon: string, action: () => void): MenuEntry {
    const e = new MenuEntry();
    e.text = text;
    e.icon = icon;
    e.action = action;
    return e;
  }

  static check(text: string, checked: boolean, action: () => void): MenuEntry {
    const e = new MenuEntry();
    e.text = text;
    e.checkable = true;
    e.checked = checked;
    e.action = action;
    return e;
  }

  static destructiveItem(text: string, icon: string, action: () => void): MenuEntry {
    const e = MenuEntry.item(text, icon, action);
    e.destructive = true;
    return e;
  }

  static divider(): MenuEntry {
    const e = new MenuEntry();
    e.kind = 'divider';
    return e;
  }

  static header(text: string): MenuEntry {
    const e = new MenuEntry();
    e.kind = 'header';
    e.text = text;
    return e;
  }
}

/** 按 MenuEntry 列表画整份菜单；点某项先 onClose 再执行该项。 */
@ComponentV2
export struct IosMenuList {
  @Param @Require entries: MenuEntry[];
  @Param menuWidth: number = 250;
  @Event onClose: () => void = () => {};

  build() {
    Column() {
      ForEach(this.entries, (e: MenuEntry) => {
        if (e.kind === 'divider') {
          IosMenuDivider()
        } else if (e.kind === 'header') {
          IosMenuHeader({ text: e.text })
        } else {
          IosMenuItem({
            text: e.text,
            icon: e.icon,
            iconFill: e.iconFill,
            destructive: e.destructive,
            checkable: e.checkable,
            checked: e.checked,
            active: e.enabled,
            subtitle: e.subtitle,
            onTap: () => {
              this.onClose();
              e.action();
            }
          })
        }
      }, (e: MenuEntry, i: number) => `${i}:${e.kind}:${e.text}:${e.checked}`)
    }
    .width(this.menuWidth)
    .padding({ top: 6, bottom: 6 })
  }
}
