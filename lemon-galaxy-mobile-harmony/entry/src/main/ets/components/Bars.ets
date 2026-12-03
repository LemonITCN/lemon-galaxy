import { theme, Type } from '../theme/Theme';
import { Icon } from './Icon';
import { Lucide } from '../theme/Lucide';
import { emptyBuilder } from './Lists';

/** 导航栏上 44 的玻璃圆按钮。 */
@ComponentV2
export struct GlassButton {
  @Param @Require icon: string;
  @Param tint: ResourceColor | undefined = undefined;
  @Param iconSize: number = 40;
  @Event onTap: () => void = () => {};

  build() {
    Stack() {
      Icon({ d: this.icon, iconSize: this.iconSize * 0.5, color: this.tint ?? theme.c.label, weight: 2 })
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.iconSize / 2)
    .backgroundColor(theme.c.glassTint)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .border({ width: 0.5, color: theme.c.glassRim })
    .shadow({ radius: 10, color: theme.c.glassShadow, offsetY: 3 })
    .stateStyles({ pressed: { .scale({ x: 0.92, y: 0.92 }) } })
    .animation({ duration: 150 })
    .onClick(() => this.onTap())
  }
}

/**
 * 标签页首页：大标题（34 粗），滚上去后顶部淡入小标题与模糊底；右上角放导航栏按钮。
 * 内容放在 content 里（一列卡片）；bottomInset 给浮动标签栏留位置。
 */
@ComponentV2
export struct LargeTitlePage {
  @Param @Require title: string;
  @BuilderParam content: () => void;
  @BuilderParam actions: () => void = emptyBuilder;
  @BuilderParam belowTitle: () => void = emptyBuilder;
  @Param bottomInset: number = 0;
  @Local scrollY: number = 0;
  private scroller: Scroller = new Scroller();

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Scroll(this.scroller) {
        Column() {
          Text(this.title)
            .fontSize(Type.largeTitle)
            .fontWeight(FontWeight.Bold)
            .fontColor(theme.c.label)
            .padding({ left: 20, right: 20, top: 56, bottom: 2 })
            .width('100%')
          this.belowTitle()
          this.content()
          Blank().height(this.bottomInset + 32)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
      .onDidScroll(() => {
        this.scrollY = this.scroller.currentOffset().yOffset;
      })
      // 顶部小标题栏：大标题滚走后出现
      Stack() {
        Text(this.title)
          .fontSize(Type.headline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .opacity(Math.min(1, Math.max(0, (this.scrollY - 30) / 20)))
        Row() {
          Blank()
          this.actions()
        }
        .width('100%')
        .padding({ right: 12 })
      }
      .width('100%')
      .height(52)
      .backgroundBlurStyle(this.scrollY > 8 ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE)
      .backgroundColor(this.scrollY > 8 ? (theme.c.dark ? '#990A0A0A' : '#B3F2F2F7') : Color.Transparent)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }
}

/** 二级页的导航栏：左侧返回（玻璃圆按钮）、居中标题、右侧可放按钮。 */
@ComponentV2
export struct InlineBar {
  @Param @Require title: string;
  @Param showBack: boolean = true;
  @BuilderParam actions: () => void = emptyBuilder;
  @Event onBack: () => void = () => {};

  build() {
    Stack() {
      Text(this.title)
        .fontSize(Type.headline)
        .fontWeight(FontWeight.Medium)
        .fontColor(theme.c.label)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: '60%' })
      Row() {
        if (this.showBack) {
          GlassButton({ icon: Lucide.chevronLeft, onTap: () => this.onBack() })
        }
        Blank()
        this.actions()
      }
      .width('100%')
      .padding({ left: 12, right: 12 })
    }
    .width('100%')
    .height(56)
  }
}

/** 二级页：导航栏 + 可滚动内容（分组卡片）。 */
@ComponentV2
export struct InlinePage {
  @Param @Require title: string;
  @Param showBack: boolean = true;
  @BuilderParam content: () => void;
  @BuilderParam actions: () => void = emptyBuilder;
  @Event onBack: () => void = () => {};

  build() {
    Column() {
      InlineBar({ title: this.title, showBack: this.showBack, actions: this.actions, onBack: () => this.onBack() })
      Scroll() {
        Column() {
          this.content()
          Blank().height(40)
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }
}

export class TabItem {
  label: string;
  icon: string;
  iconFill: string;

  constructor(label: string, icon: string, iconFill: string) {
    this.label = label;
    this.icon = icon;
    this.iconFill = iconFill;
  }
}

/** 手机底部悬浮玻璃胶囊标签栏：选中项垫一块浅胶囊，图标与文字用强调色。 */
@ComponentV2
export struct FloatingTabBar {
  @Param @Require items: TabItem[];
  @Param @Require selected: number;
  @Event onSelect: (i: number) => void = (i: number) => {};

  build() {
    Row() {
      ForEach(this.items, (it: TabItem, i: number) => {
        Column({ space: 2 }) {
          Icon({
            d: it.icon,
            fillD: i === this.selected ? it.iconFill : '',
            iconSize: 22,
            weight: 1.9,
            color: i === this.selected ? theme.c.accent : theme.c.label
          })
          Text(it.label)
            .fontSize(10)
            .fontWeight(FontWeight.Medium)
            .fontColor(i === this.selected ? theme.c.accent : theme.c.label)
        }
        .justifyContent(FlexAlign.Center)
        .width(84)
        .height(54)
        .borderRadius(27)
        .backgroundColor(i === this.selected ? theme.c.tertiaryFill : Color.Transparent)
        .onClick(() => this.onSelect(i))
      }, (it: TabItem) => it.label)
    }
    .padding(4)
    .borderRadius(31)
    .backgroundColor(theme.c.glassTint)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .border({ width: 0.5, color: theme.c.glassRim })
    .shadow({ radius: 18, color: theme.c.glassShadow, offsetY: 6 })
  }
}
