import { theme, Type, Metrics } from '../theme/Theme';
import { Icon, IconTile, Chevron } from './Icon';
import { InfoButton } from './Controls';

/** 分组标题（卡片上方的小号次要色文字，可带 i 说明）。 */
@ComponentV2
export struct SectionHeader {
  @Param @Require text: string;
  @Param info: string = '';

  build() {
    Row({ space: 6 }) {
      Text(this.text).fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
      if (this.info.length > 0) {
        InfoButton({ text: this.info, iconSize: 14 })
      }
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
        .backgroundColor(theme.c.cell)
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
 * 列表行：左侧图标块、标题（与副标题）、右侧值 / 自定义尾部、箭头。
 * 不是分组里的第一行时（first = false）上面画一条从文字起点开始的分隔线。
 */
@ComponentV2
export struct Row1 {
  @Param @Require title: string;
  @Param subtitle: string = '';
  @Param subtitleMono: boolean = false;
  @Param icon: string = '';
  @Param iconColor: ResourceColor = '#8E8E93';
  @Param value: string = '';
  @Param chevron: boolean = false;
  @Param first: boolean = false;
  @Param titleColor: ResourceColor | undefined = undefined;
  @Param titleCenter: boolean = false;
  @Param selected: boolean = false;
  @Param info: string = '';
  /** 标题优先：放不下时标题折行（最多两行），右侧值省略 */
  @Param titleLines: number = 2;
  @Param active: boolean = true;
  @BuilderParam trailing: () => void = emptyBuilder;
  @Param hasTrailing: boolean = false;
  @BuilderParam leading: () => void = emptyBuilder;
  @Param hasLeading: boolean = false;
  @Event onTap: (() => void) | undefined = undefined;

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 12 }) {
        if (this.hasLeading) {
          this.leading()
        } else if (this.icon.length > 0) {
          IconTile({ d: this.icon, color: this.iconColor })
        }
        Column({ space: 2 }) {
          Row({ space: 6 }) {
            Text(this.title)
              .fontSize(Type.body)
              .fontColor(this.titleColor ?? (this.selected ? theme.c.accent : theme.c.label))
              .maxLines(this.titleLines)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .textAlign(this.titleCenter ? TextAlign.Center : TextAlign.Start)
              .layoutWeight(this.titleCenter ? 1 : 0)
            if (this.info.length > 0) {
              InfoButton({ text: this.info, iconSize: 15 })
            }
          }
          .width(this.titleCenter ? '100%' : 'auto')
          if (this.subtitle.length > 0) {
            Text(this.subtitle)
              .fontSize(this.subtitleMono ? Type.footnote : Type.subheadline)
              .fontFamily(this.subtitleMono ? 'monospace' : undefined)
              .fontColor(theme.c.secondaryLabel)
              .maxLines(2)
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
      .padding({ left: 16, right: 14, top: 11, bottom: 11 })
      .constraintSize({ minHeight: Metrics.rowHeight })
      .width('100%')
      if (!this.first) {
        Divider()
          .strokeWidth(0.5)
          .color(theme.c.separator)
          .margin({ left: this.icon.length > 0 || this.hasLeading ? 58 : 16 })
      }
    }
    .width('100%')
    .opacity(this.active ? 1 : 0.4)
    .backgroundColor(this.selected ? theme.c.fill : Color.Transparent)
    .stateStyles({
      pressed: {
        .backgroundColor(this.onTap !== undefined && this.active ? theme.c.cellPressed : Color.Transparent)
      }
    })
    .onClick(() => {
      if (this.active && this.onTap !== undefined) {
        this.onTap();
      }
    })
  }
}

@Builder
export function emptyBuilder() {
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
      Row({ space: 12 }) {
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
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: this.icon.length > 0 ? 58 : 16 })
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
      Row({ space: 12 }) {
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
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: this.icon.length > 0 ? 58 : 16 })
      }
    }
    .width('100%')
    .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) } })
    .onClick(() => this.onTap())
  }
}

