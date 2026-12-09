import { theme, Type, Metrics, withAlpha } from '../theme/Theme';
import { Glyphs, Lucide } from '../theme/Lucide';
import { Icon, IconTile, Chevron } from './Icon';
import { InfoButton } from './Controls';
import { IosMenu, IosMenuItem, iosMenuOptions } from './Dialogs';
import { emptyBuilder } from './Builders';

export { emptyBuilder };

/** 分组标题（卡片上方的小号次要色文字，可带 i 说明）。 */
@ComponentV2
export struct SectionHeader {
  @Param @Require text: string;
  @Param info: string = '';
  /** 标题右侧（安卓 headerTrailing） */
  @BuilderParam trailing: () => void = emptyBuilder;

  build() {
    Row({ space: 6 }) {
      Text(this.text).fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
      if (this.info.length > 0) {
        InfoButton({ text: this.info, iconSize: 14 })
      }
      Blank()
      this.trailing()
    }
    .padding({ left: Metrics.margin + 16, right: Metrics.margin + 16, top: 22, bottom: 7 })
    .width('100%')
  }
}

@ComponentV2
export struct SectionFooter {
  @Param @Require text: string;

  build() {
    Text(this.text)
      .fontSize(Type.footnote)
      .fontColor(theme.c.secondaryLabel)
      .padding({ left: Metrics.margin + 16, right: Metrics.margin + 16, top: 7 })
      .width('100%')
  }
}

/** 分组卡片：圆角 26 的单元格底色容器，内容是若干行。 */
@ComponentV2
export struct Card {
  @BuilderParam content: () => void;
  @Param header: string = '';
  @Param headerInfo: string = '';
  @Param footer: string = '';
  @Param inset: number = Metrics.margin;
  /** 卡片底色（面板里用 theme.c.sheetCell） */
  @Param cardBackground: ResourceColor | undefined = undefined;

  build() {
    Column() {
      if (this.header.length > 0) {
        SectionHeader({ text: this.header, info: this.headerInfo })
      } else {
        Blank().height(20)
      }
      Column() {
        Column() {
          this.content()
        }
        .width('100%')
        .backgroundColor(this.cardBackground ?? theme.c.cell)
        .borderRadius(Metrics.cardRadius)
        .clip(true)
      }
      .width('100%')
      .padding({ left: this.inset, right: this.inset })
      if (this.footer.length > 0) {
        SectionFooter({ text: this.footer })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}

/**
 * 列表行（安卓 ListRow）：左侧图标块（icon + iconColor 画彩色方块；plainIcon 为真时只画线描图标，色 iconTint 默认强调色）
 * 或自定义 leading（hasLeading）；标题（可带 info、titleAccessory）、副标题（subtitleLines 行）；右侧值 / 自定义尾部 / 箭头。
 * 不是分组里的第一行时（first = false）上面画一条分隔线：默认从文字起点开始，separatorInset >= 0 时用它。
 * indent 是整行左缩进（树形列表每层 18，见 Metrics.depthIndent），分隔线跟着缩进。
 * onTap 点按、onLongPress 长按（长按菜单：宿主上 bindMenu）。
 */
@ComponentV2
export struct Row1 {
  @Param @Require title: string;
  @Param subtitle: string = '';
  @Param subtitleMono: boolean = false;
  @Param subtitleLines: number = 2;
  @Param subtitleColor: ResourceColor | undefined = undefined;
  /** 副标题可长按选中复制（已知主机指纹，iOS textSelection） */
  @Param subtitleCopyable: boolean = false;
  @Param icon: string = '';
  @Param iconFill: string = '';
  @Param iconColor: ResourceColor = '#8E8E93';
  @Param plainIcon: boolean = false;
  @Param iconTint: ResourceColor | undefined = undefined;
  @Param value: string = '';
  @Param chevron: boolean = false;
  @Param first: boolean = false;
  @Param titleColor: ResourceColor | undefined = undefined;
  @Param titleCenter: boolean = false;
  @Param titleBold: boolean = false;
  @Param selected: boolean = false;
  @Param info: string = '';
  /** 标题优先：放不下时标题折行（最多两行），右侧值省略 */
  @Param titleLines: number = 2;
  @Param active: boolean = true;
  @Param indent: number = 0;
  @Param separatorInset: number = -1;
  @Param leadingWidth: number = Metrics.tile;
  @Param minHeight: number = Metrics.rowHeight;
  @BuilderParam trailing: () => void = emptyBuilder;
  @Param hasTrailing: boolean = false;
  @BuilderParam leading: () => void = emptyBuilder;
  @Param hasLeading: boolean = false;
  @BuilderParam titleAccessory: () => void = emptyBuilder;
  @Event onTap: (() => void) | undefined = undefined;
  @Event onLongPress: (() => void) | undefined = undefined;

  private dividerInset(): number {
    if (this.separatorInset >= 0) {
      return this.separatorInset;
    }
    const lead = this.hasLeading ? this.leadingWidth : (this.icon.length > 0 ? Metrics.tile : -1);
    return this.indent + Metrics.margin + (lead >= 0 ? lead + 14 : 0);
  }

  private tappable(): boolean {
    return this.active && (this.onTap !== undefined || this.onLongPress !== undefined);
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 14 }) {
        if (this.hasLeading) {
          Stack() {
            this.leading()
          }
          .width(this.leadingWidth)
        } else if (this.icon.length > 0) {
          if (this.plainIcon) {
            Stack() {
              Icon({ d: this.icon, fillD: this.iconFill, iconSize: 23, color: this.iconTint ?? theme.c.accent })
            }
            .width(Metrics.tile)
            .height(Metrics.tile)
          } else {
            IconTile({ d: this.icon, color: this.iconColor })
          }
        }
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.title)
              .fontSize(Type.body)
              .fontWeight(this.titleBold ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.titleColor ?? (this.selected ? theme.c.accent : theme.c.label))
              .maxLines(this.titleLines)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(this.titleCenter ? TextAlign.Center : TextAlign.Start)
              .layoutWeight(this.titleCenter ? 1 : 0)
              .flexShrink(1)
            if (this.info.length > 0) {
              InfoButton({ text: this.info, iconSize: 15 })
            }
            this.titleAccessory()
          }
          .width(this.titleCenter ? '100%' : 'auto')
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(this.subtitleMono ? Type.footnote : Type.subheadline)
              .fontFamily(this.subtitleMono ? 'monospace' : undefined)
              .fontColor(this.subtitleColor ?? theme.c.secondaryLabel)
              .maxLines(this.subtitleLines)
              .copyOption(this.subtitleCopyable ? CopyOptions.LocalDevice : CopyOptions.None)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .alignItems(this.titleCenter ? HorizontalAlign.Center : HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.value.length > 0) {
          Text(this.value)
            .fontSize(Type.body)
            .fontColor(theme.c.secondaryLabel)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .textAlign(TextAlign.End)
            .constraintSize({ maxWidth: '42%' })
        }
        if (this.hasTrailing) {
          this.trailing()
        }
        if (this.chevron) {
          Chevron()
        }
      }
      .padding({ left: Metrics.margin + this.indent, right: Metrics.margin - 2, top: 9, bottom: 9 })
      .constraintSize({ minHeight: this.minHeight })
      .width('100%')
      .opacity(this.active ? 1 : 0.45)
      if (!this.first) {
        Divider()
          .strokeWidth(0.5)
          .color(theme.c.separator)
          .margin({ left: this.dividerInset() })
      }
    }
    .width('100%')
    .backgroundColor(this.selected ? withAlpha(theme.c.accent, theme.c.dark ? 0.22 : 0.12) : Color.Transparent)
    .stateStyles({
      pressed: {
        .backgroundColor(this.tappable() ? theme.c.cellPressed : Color.Transparent)
      }
    })
    .onClick(() => {
      if (this.active && this.onTap !== undefined) {
        this.onTap();
      }
    })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => {
          if (this.active && this.onLongPress !== undefined) {
            this.onLongPress();
          }
        })
    )
    .onGestureJudgeBegin((info: GestureInfo, e: BaseGestureEvent) => {
      if (info.type === GestureControl.GestureType.LONG_PRESS_GESTURE && (this.onLongPress === undefined || !this.active)) {
        return GestureJudgeResult.REJECT;
      }
      return GestureJudgeResult.CONTINUE;
    })
  }
}


/** 开关行（iOS 绿色开关）。 */
@ComponentV2
export struct ToggleRow {
  @Param @Require title: string;
  @Param @Require isOn: boolean;
  @Param icon: string = '';
  @Param iconColor: ResourceColor = '#34C759';
  @Param first: boolean = false;
  @Param info: string = '';
  @Param active: boolean = true;
  @Event onChange: (on: boolean) => void = (on: boolean) => {};

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 14 }) {
        if (this.icon.length > 0) {
          IconTile({ d: this.icon, color: this.iconColor })
        }
        Row({ space: 6 }) {
          Text(this.title).fontSize(Type.body).fontColor(theme.c.label).maxLines(2)
          if (this.info.length > 0) {
            InfoButton({ text: this.info, iconSize: 15 })
          }
        }
        .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.isOn })
          .selectedColor(theme.c.green)
          .enabled(this.active)
          .onChange((on: boolean) => {
            if (on !== this.isOn) {
              this.onChange(on);
            }
          })
      }
      .padding({ left: 16, right: 14, top: 8, bottom: 8 })
      .constraintSize({ minHeight: Metrics.rowHeight })
      .width('100%')
      if (!this.first) {
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: this.icon.length > 0 ? Metrics.iconRowInset : Metrics.margin })
      }
    }
    .width('100%')
    .opacity(this.active ? 1 : 0.5)
  }
}

/** 勾选行：选中项右侧强调色对勾。 */
@ComponentV2
export struct CheckRow {
  @Param @Require title: string;
  @Param @Require checked: boolean;
  @Param subtitle: string = '';
  @Param value: string = '';
  @Param icon: string = '';
  @Param iconColor: ResourceColor = '#8E8E93';
  @Param first: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 14 }) {
        if (this.icon.length > 0) {
          IconTile({ d: this.icon, color: this.iconColor })
        }
        Column({ space: 2 }) {
          Text(this.title).fontSize(Type.body).fontColor(theme.c.label)
          if (this.subtitle.length > 0) {
            Text(this.subtitle).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        if (this.value.length > 0) {
          Text(this.value).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
        }
        Stack() {
          if (this.checked) {
            Icon({ d: 'M20 6 9 17l-5-5', iconSize: 20, weight: 2.6, color: theme.c.accent })
          }
        }
        .width(22)
      }
      .padding({ left: 16, right: 14, top: 11, bottom: 11 })
      .constraintSize({ minHeight: Metrics.rowHeight })
      .width('100%')
      if (!this.first) {
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: this.icon.length > 0 ? Metrics.iconRowInset : Metrics.margin })
      }
    }
    .width('100%')
    .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) } })
    .onClick(() => this.onTap())
  }
}


/**
 * 选择一项的行（安卓 MenuPickerRow，iOS 弹出菜单式 Picker）：右侧显示当前值和上下箭头，点开是带勾的菜单。
 * options 是选项值，labels 是对应显示文字（不给就显示值）。
 */
@ComponentV2
export struct MenuPickerRow {
  @Param @Require title: string;
  @Param @Require options: string[];
  @Param labels: string[] = [];
  @Param @Require selected: string;
  @Param icon: string = '';
  @Param iconColor: ResourceColor = '#8E8E93';
  @Param first: boolean = false;
  @Param info: string = '';
  @Param active: boolean = true;
  @Event onSelect: (v: string) => void = (v: string) => {};
  @Local open: boolean = false;

  private labelOf(v: string): string {
    const i = this.options.indexOf(v);
    return i >= 0 && i < this.labels.length ? this.labels[i] : v;
  }

  @Builder
  menu() {
    IosMenu() {
      ForEach(this.options, (o: string) => {
        IosMenuItem({
          text: this.labelOf(o),
          checkable: true,
          checked: o === this.selected,
          onTap: () => {
            this.open = false;
            this.onSelect(o);
          }
        })
      }, (o: string) => o)
    }
  }

  @Builder
  current() {
    Row({ space: 4 }) {
      Text(this.labelOf(this.selected))
        .fontSize(Type.body)
        .fontColor(theme.c.secondaryLabel)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: 150 })
      Icon({ d: Glyphs.chevronUpDown, iconSize: 15, weight: Glyphs.chevronUpDownWeight, color: theme.c.secondaryLabel })
    }
    .bindMenu(this.open, () => { this.menu(); }, iosMenuOptions(() => { this.open = false; }))
  }

  build() {
    Row1({
      title: this.title,
      icon: this.icon,
      iconColor: this.iconColor,
      first: this.first,
      info: this.info,
      active: this.active,
      hasTrailing: true,
      trailing: () => { this.current(); },
      onTap: () => { this.open = true; }
    })
  }
}

/**
 * 分组表单里的一行输入框（安卓 FieldRow，iOS 表单式：没有边框，占位文字即标签）。
 * label 不为空时左侧显示固定 104 宽的标签。secure 密码框（带显示 / 隐藏）；multiline 多行（minLines 行高）；
 * mono 等宽；inputType 键盘类型（如 InputType.Number）。trailing（hasTrailing）放在输入框右侧。
 */
@ComponentV2
export struct FieldRow {
  @Param @Require value: string;
  @Param placeholder: string = '';
  @Param label: string = '';
  @Param secure: boolean = false;
  @Param active: boolean = true;
  @Param multiline: boolean = false;
  @Param minLines: number = 1;
  @Param mono: boolean = false;
  @Param inputType: InputType = InputType.Normal;
  @Param maxLength: number = 4096;
  @Param first: boolean = false;
  @BuilderParam trailing: () => void = emptyBuilder;
  @Param hasTrailing: boolean = false;
  @Event onChange: (v: string) => void = (v: string) => {};
  @Event onSubmit: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row() {
        if (this.label.length > 0) {
          Text(this.label)
            .fontSize(Type.body)
            .fontColor(theme.c.label)
            .maxLines(1)
            .width(104)
        }
        if (this.multiline) {
          TextArea({ text: this.value, placeholder: this.placeholder })
            .fontSize(this.mono ? Type.subheadline : Type.body)
            .fontFamily(this.mono ? 'monospace' : undefined)
            .fontColor(this.active ? theme.c.label : theme.c.secondaryLabel)
            .placeholderColor(theme.c.tertiaryLabel)
            .placeholderFont({ size: Type.body })
            .backgroundColor(Color.Transparent)
            .caretColor(theme.c.accent)
            .maxLength(this.maxLength)
            .padding(0)
            .borderRadius(0)
            .layoutWeight(1)
            .constraintSize({ minHeight: Math.max(1, this.minLines) * 22 })
            .enabled(this.active)
            .onChange((v: string) => this.onChange(v))
        } else {
          TextInput({ text: this.value, placeholder: this.placeholder })
            .type(this.secure ? InputType.Password : this.inputType)
            .fontSize(Type.body)
            .fontFamily(this.mono ? 'monospace' : undefined)
            .fontColor(this.active ? theme.c.label : theme.c.secondaryLabel)
            .placeholderColor(theme.c.tertiaryLabel)
            .placeholderFont({ size: Type.body })
            .backgroundColor(Color.Transparent)
            .caretColor(theme.c.accent)
            .maxLength(this.maxLength)
            .showPasswordIcon(this.secure)
            .padding(0)
            .borderRadius(0)
            .layoutWeight(1)
            .height(36)
            .enabled(this.active)
            .onChange((v: string) => this.onChange(v))
            .onSubmit(() => this.onSubmit())
        }
        if (this.hasTrailing) {
          this.trailing()
        }
      }
      .width('100%')
      .constraintSize({ minHeight: Metrics.rowHeight })
      .padding({ left: Metrics.margin, right: Metrics.margin - 4, top: 6, bottom: 6 })
      .alignItems(this.multiline ? VerticalAlign.Top : VerticalAlign.Center)
      if (!this.first) {
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: Metrics.margin })
      }
    }
    .width('100%')
  }
}

/** 表单下方的红色错误提示（安卓 FormError）。 */
@ComponentV2
export struct FormError {
  @Param @Require text: string;

  build() {
    Row({ space: 8 }) {
      Icon({ d: Lucide.triangleAlert, iconSize: 15, color: theme.c.red })
        .margin({ top: 1 })
      Text(this.text)
        .fontSize(Type.footnote)
        .fontColor(theme.c.red)
        .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: Metrics.margin + 4, right: Metrics.margin + 4, top: 4, bottom: 4 })
  }
}
