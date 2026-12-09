import { theme, Type, Metrics, withAlpha } from '../theme/Theme';
import { Icon } from './Icon';
import { Lucide, Glyphs } from '../theme/Lucide';
import { t } from '../core/I18n';
import { emptyBuilder } from './Builders';
import { ActivityIndicator, BadgeDot, CircleIconButton } from './Controls';

// 对应安卓 ui/components/Bars.kt：玻璃按钮、导航栏、大标题页、标签栏、侧栏、搜索框。

/**
 * 导航栏上的玻璃圆按钮（安卓 GlassIconButton：返回、单个操作）。
 * iconSize 是按钮直径（沿用旧名），glyphSize 是图标大小。
 */
@ComponentV2
export struct GlassButton {
  @Param @Require icon: string;
  @Param tint: ResourceColor | undefined = undefined;
  /** 按钮直径（安卓 size，默认 44） */
  @Param iconSize: number = Metrics.barButton;
  /** 图标大小（安卓 iconSize，默认 21） */
  @Param glyphSize: number = 21;
  /** 线宽（24 坐标系）；Glyphs 的字形传对应的 *Weight */
  @Param weight: number = 1.9;
  @Param active: boolean = true;
  @Param badge: boolean = false;
  /** 深色玻璃（叠在远程画面等深色内容上） */
  @Param dark: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack() {
        Icon({
          d: this.icon,
          iconSize: this.glyphSize,
          color: this.tint ?? (this.dark ? '#FFFFFF' : theme.c.label),
          weight: this.weight
        })
      }
      .width(this.iconSize)
      .height(this.iconSize)
      .borderRadius(this.iconSize / 2)
      .backgroundColor(this.dark ? theme.c.glassDark : theme.c.glassTint)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
      .border({ width: 0.8, color: this.dark ? '#47FFFFFF' : theme.c.glassRim })
      .shadow({ radius: 10, color: theme.c.glassShadow, offsetY: 3 })
      .opacity(this.active ? 1 : 0.4)
      .stateStyles({ pressed: { .scale({ x: 1.08, y: 1.08 }) } })
      .animation({ duration: 150 })
      .onClick(() => {
        if (this.active) {
          this.onTap();
        }
      })
      if (this.badge) {
        BadgeDot().margin({ top: 3, right: 3 }).hitTestBehavior(HitTestMode.None)
      }
    }
  }
}

/** 返回按钮（玻璃圆按钮 + 粗线左箭头）。 */
@ComponentV2
export struct BackButton {
  @Event onTap: () => void = () => {};

  build() {
    GlassButton({ icon: Glyphs.chevronLeft, weight: Glyphs.chevronLeftWeight, glyphSize: 20, onTap: () => this.onTap() })
  }
}

/** 玻璃胶囊里并排几个按钮（iOS 26 导航栏右侧的按钮组）。content 里放 BarIcon。 */
@ComponentV2
export struct GlassGroup {
  @BuilderParam content: () => void = emptyBuilder;
  @Param dark: boolean = false;

  build() {
    Row() {
      this.content()
    }
    .height(Metrics.barButton)
    .padding({ left: 2, right: 2 })
    .borderRadius(Metrics.barButton / 2)
    .backgroundColor(this.dark ? theme.c.glassDark : theme.c.glassTint)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
    .border({ width: 0.8, color: this.dark ? '#47FFFFFF' : theme.c.glassRim })
    .shadow({ radius: 10, color: theme.c.glassShadow, offsetY: 3 })
  }
}

/** GlassGroup 里的一个按钮（40×44）；badge 小红点，badgeText 数字角标。 */
@ComponentV2
export struct BarIcon {
  @Param @Require icon: string;
  @Param tint: ResourceColor | undefined = undefined;
  @Param active: boolean = true;
  @Param glyphSize: number = 21;
  @Param weight: number = 1.9;
  @Param badge: boolean = false;
  @Param badgeText: string = '';
  @Event onTap: () => void = () => {};
  @Local pressed: boolean = false;

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Stack() {
        Icon({ d: this.icon, iconSize: this.glyphSize, color: this.tint ?? theme.c.label, weight: this.weight })
      }
      .width(40)
      .height(Metrics.barButton)
      .opacity(!this.active ? 0.3 : (this.pressed ? 0.5 : 1))
      if (this.badge) {
        BadgeDot().margin({ top: 7, right: 5 })
      }
      if (this.badgeText.length > 0) {
        BadgeDot({ text: this.badgeText }).margin({ top: 3 })
      }
    }
    .width(40)
    .height(Metrics.barButton)
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        this.pressed = true;
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .onClick(() => {
      if (this.active) {
        this.onTap();
      }
    })
  }
}

/** 导航栏上的文字按钮（玻璃胶囊）；prominent 为真时是强调色实心（「完成」「保存」）。 */
@ComponentV2
export struct BarTextButton {
  @Param @Require text: string;
  @Param active: boolean = true;
  @Param prominent: boolean = false;
  @Param loading: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Row({ space: 6 }) {
      if (this.loading) {
        ActivityIndicator({ indicatorSize: 16, color: this.prominent ? theme.c.onAccent : theme.c.secondaryLabel })
      }
      Text(this.text)
        .fontSize(Type.headline)
        .fontWeight(FontWeight.Medium)
        .fontColor(!this.active ? theme.c.tertiaryLabel : (this.prominent ? theme.c.onAccent : theme.c.label))
        .maxLines(1)
    }
    .height(Metrics.barButton)
    .padding({ left: 16, right: 16 })
    .borderRadius(Metrics.barButton / 2)
    .backgroundColor(this.prominent && this.active ? theme.c.accent : theme.c.glassTint)
    .backgroundBlurStyle(this.prominent && this.active ? BlurStyle.NONE : BlurStyle.COMPONENT_THIN)
    .border({ width: this.prominent && this.active ? 0 : 0.8, color: theme.c.glassRim })
    .shadow({ radius: 10, color: theme.c.glassShadow, offsetY: 3 })
    .stateStyles({ pressed: { .scale({ x: 1.05, y: 1.05 }) } })
    .animation({ duration: 150 })
    .onClick(() => {
      if (this.active && !this.loading) {
        this.onTap();
      }
    })
  }
}

/** 导航栏下沿的渐变色（安卓 scrollEdge 的近似：内容滚到栏下面时自上而下淡入底色）。 */
function edgeColors(bg: string): Array<[ResourceColor, number]> {
  return [[withAlpha(bg, 0.92), 0], [withAlpha(bg, 0.72), 0.5], [withAlpha(bg, 0), 1]];
}

/**
 * 大标题页（各标签页的首页，安卓 LargeTitlePage）：列表顶部 34 号粗体大标题（右侧可放 titleTrailing），
 * 滚上去以后导航栏中间淡入小标题；左上可有返回按钮（onBack），右上放 actions。
 * refreshable 为真时内建下拉刷新（refreshing / onRefresh）。bottomInset 给浮动标签栏留位置。
 * 平板上内容限宽 760 居中。
 */
@ComponentV2
export struct LargeTitlePage {
  @Param @Require title: string;
  @BuilderParam content: () => void;
  @BuilderParam actions: () => void = emptyBuilder;
  /** 大标题下方、列表之前（搜索框、筛选胶囊） */
  @BuilderParam belowTitle: () => void = emptyBuilder;
  /** 大标题右侧（安卓 titleTrailing：连接状态等） */
  @BuilderParam titleTrailing: () => void = emptyBuilder;
  /** 浮在页面上方的内容（安卓 overlay） */
  @BuilderParam overlayContent: () => void = emptyBuilder;
  @Param bottomInset: number = 0;
  @Param pageColor: string | undefined = undefined;
  @Param maxContentWidth: number = Metrics.maxContentWidth;
  @Param refreshable: boolean = false;
  @Param refreshing: boolean = false;
  @Event onRefresh: () => void = () => {};
  /** 有值时左上角显示返回按钮 */
  @Event onBack: (() => void) | undefined = undefined;
  /** 列表滚动时（左滑行收回等） */
  @Event onScroll: (y: number) => void = (y: number) => {};
  @Local scrollY: number = 0;
  @Local pageWidth: number = 0;
  private scroller: Scroller = new Scroller();

  private bg(): string {
    return this.pageColor ?? theme.c.groupedBackground;
  }

  private side(): number {
    return Math.max(0, (this.pageWidth - this.maxContentWidth) / 2);
  }

  @Builder
  list() {
    Scroll(this.scroller) {
      Column() {
        Row({ space: 8 }) {
          Text(this.title)
            .fontSize(Type.largeTitle)
            .fontWeight(FontWeight.Bold)
            .fontColor(theme.c.label)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .flexShrink(1)
          this.titleTrailing()
        }
        .width('100%')
        .padding({ left: Metrics.margin + 4, right: Metrics.margin, top: Metrics.navBarHeight - 6, bottom: 12 })
        this.belowTitle()
        this.content()
        Blank().height(this.bottomInset + 24)
      }
      .width('100%')
      .padding({ left: this.side(), right: this.side() })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Top)
    .onDidScroll(() => {
      this.scrollY = this.scroller.currentOffset().yOffset;
      this.onScroll(this.scrollY);
    })
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.refreshable) {
        Refresh({ refreshing: this.refreshing, builder: this.refreshIndicator() }) {
          this.list()
        }
        .onRefreshing(() => this.onRefresh())
      } else {
        this.list()
      }
      // 导航栏：左返回、中间小标题（大标题滚走后淡入）、右侧按钮
      Stack() {
        Text(this.title)
          .fontSize(Type.headline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: '56%' })
          .opacity(this.scrollY > 30 ? 1 : 0)
          .animation({ duration: 180 })
        Row({ space: 8 }) {
          if (this.onBack !== undefined) {
            BackButton({ onTap: () => { if (this.onBack !== undefined) { this.onBack(); } } })
          }
          Blank()
          this.actions()
        }
        .width('100%')
        .padding({ left: 12, right: 12 })
      }
      .width('100%')
      .height(Metrics.navBarHeight)
      .linearGradient({ direction: GradientDirection.Bottom, colors: edgeColors(this.bg()) })
      this.overlayContent()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.bg())
    .onAreaChange((o: Area, n: Area) => { this.pageWidth = Number(n.width); })
  }

  @Builder
  refreshIndicator() {
    Stack() {
      ActivityIndicator({ indicatorSize: 22 })
    }
    .width('100%')
    .height(48)
    .translate({ y: Metrics.navBarHeight - 6 })
  }
}

/** 二级页的导航栏：左侧返回（玻璃圆按钮）+ leading、居中标题（可带副标题）、右侧按钮。 */
@ComponentV2
export struct InlineBar {
  @Param @Require title: string;
  @Param subtitle: string = '';
  @Param showBack: boolean = true;
  @BuilderParam actions: () => void = emptyBuilder;
  @BuilderParam leading: () => void = emptyBuilder;
  @Event onBack: () => void = () => {};

  build() {
    Stack() {
      Column() {
        Text(this.title)
          .fontSize(Type.headline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.subtitle.length > 0) {
          Text(this.subtitle)
            .fontSize(Type.caption1)
            .fontColor(theme.c.secondaryLabel)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .constraintSize({ maxWidth: '56%' })
      Row({ space: 8 }) {
        if (this.showBack) {
          BackButton({ onTap: () => this.onBack() })
        }
        this.leading()
        Blank()
        this.actions()
      }
      .width('100%')
      .padding({ left: 12, right: 12 })
    }
    .width('100%')
    .height(Metrics.navBarHeight)
  }
}

/** 二级页：导航栏 + 可滚动内容（分组卡片）。 */
@ComponentV2
export struct InlinePage {
  @Param @Require title: string;
  @Param subtitle: string = '';
  @Param showBack: boolean = true;
  @BuilderParam content: () => void;
  @BuilderParam actions: () => void = emptyBuilder;
  @BuilderParam leading: () => void = emptyBuilder;
  @Event onBack: () => void = () => {};

  build() {
    Column() {
      InlineBar({
        title: this.title,
        subtitle: this.subtitle,
        showBack: this.showBack,
        actions: this.actions,
        leading: this.leading,
        onBack: () => this.onBack()
      })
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
  badge: boolean;

  constructor(label: string, icon: string, iconFill: string, badge: boolean = false) {
    this.label = label;
    this.icon = icon;
    this.iconFill = iconFill;
    this.badge = badge;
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
          Stack({ alignContent: Alignment.TopEnd }) {
            Icon({
              d: it.icon,
              fillD: i === this.selected ? it.iconFill : '',
              iconSize: 24,
              weight: 1.9,
              color: i === this.selected ? theme.c.accent : theme.c.label
            })
            if (it.badge) {
              BadgeDot()
            }
          }
          Text(it.label)
            .fontSize(10.5)
            .fontWeight(FontWeight.Medium)
            .fontColor(i === this.selected ? theme.c.accent : theme.c.label)
            .maxLines(1)
        }
        .justifyContent(FlexAlign.Center)
        .width(84)
        .height(54)
        .borderRadius(27)
        .backgroundColor(i === this.selected ? (theme.c.dark ? '#1FFFFFFF' : '#0F000000') : Color.Transparent)
        .stateStyles({ pressed: { .scale({ x: 0.94, y: 0.94 }) } })
        .animation({ duration: 150 })
        .onClick(() => this.onSelect(i))
      }, (it: TabItem) => it.label)
    }
    .padding(4)
    .borderRadius(31)
    .backgroundColor(theme.c.glassTint)
    .backgroundBlurStyle(BlurStyle.COMPONENT_THICK)
    .border({ width: 0.8, color: theme.c.glassRim })
    .shadow({ radius: 18, color: theme.c.glassShadow, offsetY: 6 })
  }
}

/**
 * iOS 搜索框（安卓 SearchField）：灰底胶囊，左侧放大镜，有内容时右侧出现清除按钮。
 */
@ComponentV2
export struct SearchField {
  @Param @Require value: string;
  @Param placeholder: string = '';
  @Event onChange: (v: string) => void = (v: string) => {};
  @Event onSubmit: () => void = () => {};

  build() {
    Row({ space: 8 }) {
      Icon({ d: Lucide.search, iconSize: 19, color: theme.c.secondaryLabel })
      TextInput({ text: this.value, placeholder: this.placeholder })
        .fontSize(Type.body)
        .fontColor(theme.c.label)
        .placeholderColor(theme.c.tertiaryLabel)
        .placeholderFont({ size: Type.body })
        .backgroundColor(Color.Transparent)
        .caretColor(theme.c.accent)
        .enterKeyType(EnterKeyType.Search)
        .padding(0)
        .borderRadius(0)
        .layoutWeight(1)
        .height(46)
        .onChange((v: string) => this.onChange(v))
        .onSubmit(() => this.onSubmit())
      if (this.value.length > 0) {
        CircleIconButton({
          icon: Glyphs.xMark,
          weight: Glyphs.xMarkWeight,
          buttonSize: 20,
          glyphSize: 10,
          tint: theme.c.cell,
          bgColor: theme.c.tertiaryLabel,
          onTap: () => this.onChange('')
        })
          .accessibilityText(t('clear'))
      }
    }
    .padding({ left: 14, right: 12 })
    .height(48)
    .width('100%')
    .borderRadius(24)
    .backgroundColor(theme.c.tertiaryFill)
  }
}
