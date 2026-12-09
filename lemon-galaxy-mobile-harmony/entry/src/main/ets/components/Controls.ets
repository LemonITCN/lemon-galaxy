import { theme, Type, withAlpha } from '../theme/Theme';
import { Icon } from './Icon';
import { Lucide, Glyphs } from '../theme/Lucide';
import { t } from '../core/I18n';

/** i 图标：点开弹出说明气泡（界面上不铺说明文字）。iconSize 是图标大小（安卓 size 默认 18）。 */
@ComponentV2
export struct InfoButton {
  @Param @Require text: string;
  @Param iconSize: number = 18;
  @Param tint: ResourceColor | undefined = undefined;
  @Local show: boolean = false;

  @Builder
  popup() {
    Text(this.text)
      .fontSize(Type.subheadline)
      .fontColor(theme.c.label)
      .padding({ left: 16, right: 16, top: 13, bottom: 13 })
      .constraintSize({ maxWidth: 320 })
  }

  build() {
    Icon({ d: Lucide.info, iconSize: this.iconSize, color: this.tint ?? theme.c.tertiaryLabel })
      .padding(5)
      .accessibilityText(t('info'))
      .onClick(() => { this.show = !this.show; })
      .bindPopup(this.show, {
        builder: () => { this.popup(); },
        placement: Placement.Bottom,
        popupColor: theme.c.glassThick,
        backgroundBlurStyle: BlurStyle.COMPONENT_THICK,
        radius: 20,
        enableArrow: false,
        onStateChange: (e) => {
          if (!e.isVisible) {
            this.show = false;
          }
        }
      })
  }
}

/** CapsuleButton 的样式（GRAY 是灰底正文色字，对应安卓 ButtonStyle.Neutral）。新代码用 IosButton + ButtonStyle。 */
export enum ButtonKind {
  FILLED,
  TINTED,
  GRAY,
  PLAIN,
  DESTRUCTIVE
}

/** 胶囊按钮（主操作强调色实心，次要灰底 / 浅强调色底）。 */
@ComponentV2
export struct CapsuleButton {
  @Param @Require label: string;
  @Param kind: ButtonKind = ButtonKind.FILLED;
  @Param small: boolean = false;
  @Param full: boolean = true;
  @Param loading: boolean = false;
  @Param active: boolean = true;
  @Param icon: string = '';
  @Event onTap: () => void = () => {};

  fg(): ResourceColor {
    const c = theme.c;
    switch (this.kind) {
      case ButtonKind.FILLED: return c.onAccent;
      case ButtonKind.TINTED: return c.accent;
      case ButtonKind.GRAY: return c.label;
      case ButtonKind.DESTRUCTIVE: return c.red;
      default: return c.accent;
    }
  }

  bg(): ResourceColor {
    const c = theme.c;
    switch (this.kind) {
      case ButtonKind.FILLED: return c.accent;
      case ButtonKind.TINTED: return c.dark ? '#33' + c.accent.substring(1) : '#1F' + c.accent.substring(1);
      case ButtonKind.GRAY: return c.tertiaryFill;
      case ButtonKind.DESTRUCTIVE: return c.dark ? '#33FF4245' : '#1FFF383C';
      default: return Color.Transparent;
    }
  }

  build() {
    Row({ space: 6 }) {
      if (this.loading) {
        LoadingProgress().width(this.small ? 16 : 20).height(this.small ? 16 : 20).color(this.fg())
      } else {
        if (this.icon.length > 0) {
          Icon({ d: this.icon, iconSize: this.small ? 15 : 18, color: this.fg(), weight: 2 })
        }
        Text(this.label)
          .fontSize(this.small ? Type.subheadline : Type.body)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.fg())
          .maxLines(1)
      }
    }
    .justifyContent(FlexAlign.Center)
    .height(this.small ? 32 : 50)
    .padding({ left: this.small ? 14 : 20, right: this.small ? 14 : 20 })
    .width(this.full ? '100%' : 'auto')
    .borderRadius(this.small ? 16 : 25)
    .backgroundColor(this.bg())
    .opacity(this.active ? 1 : 0.4)
    .stateStyles({ pressed: { .opacity(0.7) } })
    .onClick(() => {
      if (this.active && !this.loading) {
        this.onTap();
      }
    })
  }
}

/** 分段控件：胶囊轨道 + 滑动胶囊滑块。 */
@ComponentV2
export struct Segmented {
  @Param @Require items: string[];
  @Param @Require selected: number;
  @Event onSelect: (i: number) => void = (i: number) => {};
  @Local w: number = 0;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.w > 0 && this.items.length > 0) {
        Row()
          .width(this.w / this.items.length - 4)
          .height(28)
          .borderRadius(14)
          .backgroundColor(theme.c.dark ? '#636366' : Color.White)
          .shadow({ radius: 6, color: '#1F000000', offsetY: 2 })
          .translate({ x: 2 + this.selected * this.w / this.items.length })
          .animation({ duration: 250, curve: Curve.EaseOut })
      }
      Row() {
        ForEach(this.items, (label: string, i: number) => {
          Text(label)
            .fontSize(Type.subheadline)
            .fontWeight(i === this.selected ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(theme.c.label)
            .textAlign(TextAlign.Center)
            .maxLines(1)
            .layoutWeight(1)
            .height(32)
            .onClick(() => this.onSelect(i))
        }, (label: string, i: number) => i + label)
      }
      .width('100%')
    }
    .height(32)
    .width('100%')
    .borderRadius(16)
    .backgroundColor(theme.c.tertiaryFill)
    .onAreaChange((o: Area, n: Area) => { this.w = Number(n.width); })
  }
}

/** 筛选芯片。 */
@ComponentV2
export struct Chip {
  @Param @Require label: string;
  @Param selected: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Text(this.label)
      .fontSize(Type.subheadline)
      .fontWeight(this.selected ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.selected ? theme.c.onAccent : theme.c.label)
      .padding({ left: 14, right: 14 })
      .height(32)
      .borderRadius(16)
      .backgroundColor(this.selected ? theme.c.accent : theme.c.tertiaryFill)
      .onClick(() => this.onTap())
  }
}

@ComponentV2
export struct StatusDot {
  @Param @Require color: ResourceColor;
  @Param iconSize: number = 8;

  build() {
    Circle().width(this.iconSize).height(this.iconSize).fill(this.color)
  }
}

/**
 * 空状态（安卓 EmptyState）：大号细线图标 + 一句话（title）+ 可选说明（message）+ 可选按钮（actionLabel / onAction）。
 */
@ComponentV2
export struct EmptyState {
  @Param @Require icon: string;
  @Param @Require title: string;
  @Param message: string = '';
  @Param actionLabel: string = '';
  @Param actionIcon: string = '';
  @Event onAction: () => void = () => {};

  build() {
    Column() {
      Icon({ d: this.icon, iconSize: 46, weight: 1.7, color: theme.c.tertiaryLabel })
      Text(this.title)
        .fontSize(Type.headline)
        .fontWeight(FontWeight.Medium)
        .fontColor(theme.c.secondaryLabel)
        .textAlign(TextAlign.Center)
        .margin({ top: 14 })
      if (this.message.length > 0) {
        Text(this.message)
          .fontSize(Type.subheadline)
          .fontColor(theme.c.tertiaryLabel)
          .textAlign(TextAlign.Center)
          .margin({ top: 4 })
      }
      if (this.actionLabel.length > 0) {
        IosButton({
          text: this.actionLabel,
          icon: this.actionIcon,
          buttonStyle: ButtonStyle.TINTED,
          buttonSize: ButtonSize.MEDIUM,
          onTap: () => this.onAction()
        })
          .margin({ top: 16 })
      }
    }
    .padding({ left: 32, right: 32, top: 56, bottom: 56 })
    .width('100%')
    .justifyContent(FlexAlign.Center)
  }
}

/** 表单输入框（前面可带图标），圆角 14 的填充底。 */
@ComponentV2
export struct Field {
  @Param @Require text: string;
  @Param placeholder: string = '';
  @Param icon: string = '';
  @Param secure: boolean = false;
  @Param mono: boolean = false;
  @Param numeric: boolean = false;
  @Param maxLength: number = 512;
  @Param active: boolean = true;
  @Event onChange: (v: string) => void = (v: string) => {};
  @Event onSubmit: () => void = () => {};

  build() {
    Row({ space: 10 }) {
      if (this.icon.length > 0) {
        Icon({ d: this.icon, iconSize: 19, color: theme.c.secondaryLabel })
      }
      TextInput({ text: this.text, placeholder: this.placeholder })
        .type(this.secure ? InputType.Password : (this.numeric ? InputType.Number : InputType.Normal))
        .fontSize(Type.body)
        .fontColor(theme.c.label)
        .fontFamily(this.mono ? 'monospace' : undefined)
        .placeholderColor(theme.c.tertiaryLabel)
        .backgroundColor(Color.Transparent)
        .caretColor(theme.c.accent)
        .maxLength(this.maxLength)
        .padding(0)
        .layoutWeight(1)
        .height(48)
        .enabled(this.active)
        .showPasswordIcon(this.secure)
        .onChange((v: string) => this.onChange(v))
        .onSubmit(() => this.onSubmit())
    }
    .padding({ left: 14, right: 10 })
    .height(50)
    .width('100%')
    .borderRadius(14)
    .backgroundColor(theme.c.tertiaryFill)
  }
}

// ---------------- 安卓 Controls.kt / Common.kt 对应组件 ----------------

/** 按钮样式（安卓 ButtonStyle）。 */
export enum ButtonStyle {
  /** 强调色实心胶囊（主要操作） */
  FILLED,
  /** 强调色浅底 + 强调色文字 */
  TINTED,
  /** 灰底 + 强调色文字 */
  GRAY,
  /** 灰底 + 正文色文字 */
  NEUTRAL,
  /** 只有强调色文字 */
  PLAIN,
  /** 红色实心 */
  DESTRUCTIVE,
  /** 灰底 + 红字 */
  DESTRUCTIVE_GRAY
}

/** 按钮尺寸（安卓 ButtonSize）：高度 50 / 40 / 32 / 28。 */
export enum ButtonSize {
  LARGE,
  MEDIUM,
  SMALL,
  MINI
}

function sizeHeight(s: ButtonSize): number {
  switch (s) {
    case ButtonSize.LARGE: return 50;
    case ButtonSize.MEDIUM: return 40;
    case ButtonSize.SMALL: return 32;
    default: return 28;
  }
}

function sizePad(s: ButtonSize): number {
  switch (s) {
    case ButtonSize.LARGE: return 22;
    case ButtonSize.MEDIUM: return 18;
    case ButtonSize.SMALL: return 14;
    default: return 11;
  }
}

function sizeIcon(s: ButtonSize): number {
  switch (s) {
    case ButtonSize.LARGE: return 20;
    case ButtonSize.MEDIUM: return 18;
    case ButtonSize.SMALL: return 16;
    default: return 14;
  }
}

function sizeFont(s: ButtonSize): number {
  switch (s) {
    case ButtonSize.LARGE: return Type.headline;
    case ButtonSize.MEDIUM: return Type.subheadline;
    case ButtonSize.SMALL: return Type.footnote;
    default: return Type.caption1;
  }
}

/**
 * iOS 按钮（安卓 IosButton）：胶囊形，按下变淡并略缩小。
 * fullWidth 默认只有 LARGE 撑满（传 1 / 0 强制撑满 / 不撑满，-1 按尺寸）。
 */
@ComponentV2
export struct IosButton {
  @Param @Require text: string;
  @Param buttonStyle: ButtonStyle = ButtonStyle.FILLED;
  @Param buttonSize: ButtonSize = ButtonSize.LARGE;
  @Param active: boolean = true;
  @Param loading: boolean = false;
  @Param icon: string = '';
  @Param fullWidth: number = -1;
  @Event onTap: () => void = () => {};

  private colors(): string[] {
    const c = theme.c;
    if (!this.active) {
      return [c.tertiaryFill, c.tertiaryLabel];
    }
    switch (this.buttonStyle) {
      case ButtonStyle.FILLED: return [c.accent, c.onAccent];
      case ButtonStyle.TINTED: return [withAlpha(c.accent, c.dark ? 0.24 : 0.14), c.accent];
      case ButtonStyle.GRAY: return [c.tertiaryFill, c.accent];
      case ButtonStyle.NEUTRAL: return [c.tertiaryFill, c.label];
      case ButtonStyle.PLAIN: return ['#00000000', c.accent];
      case ButtonStyle.DESTRUCTIVE: return [c.red, '#FFFFFF'];
      default: return [c.tertiaryFill, c.red];
    }
  }

  private full(): boolean {
    return this.fullWidth < 0 ? this.buttonSize === ButtonSize.LARGE : this.fullWidth > 0;
  }

  build() {
    Row({ space: this.loading ? 8 : 6 }) {
      if (this.loading) {
        ActivityIndicator({ indicatorSize: sizeIcon(this.buttonSize), color: this.colors()[1] })
      } else if (this.icon.length > 0) {
        Icon({ d: this.icon, iconSize: sizeIcon(this.buttonSize), color: this.colors()[1], weight: 2 })
      }
      if (this.text.length > 0) {
        Text(this.text)
          .fontSize(sizeFont(this.buttonSize))
          .fontWeight(this.buttonSize === ButtonSize.MINI ? FontWeight.Medium : FontWeight.Bold)
          .fontColor(this.colors()[1])
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .textAlign(TextAlign.Center)
      }
    }
    .justifyContent(FlexAlign.Center)
    .width(this.full() ? '100%' : 'auto')
    .constraintSize({ minHeight: sizeHeight(this.buttonSize) })
    .padding({
      left: this.buttonStyle === ButtonStyle.PLAIN ? 6 : sizePad(this.buttonSize),
      right: this.buttonStyle === ButtonStyle.PLAIN ? 6 : sizePad(this.buttonSize)
    })
    .borderRadius(sizeHeight(this.buttonSize) / 2)
    .backgroundColor(this.colors()[0])
    .stateStyles({ pressed: { .opacity(this.active && !this.loading ? 0.7 : 1).scale({ x: 0.97, y: 0.97 }) } })
    .animation({ duration: 120 })
    .onClick(() => {
      if (this.active && !this.loading) {
        this.onTap();
      }
    })
  }
}

/** 圆形图标按钮（不带玻璃，安卓 CircleIconButton）：灰底或透明底，用于面板里的关闭、加减等。 */
@ComponentV2
export struct CircleIconButton {
  @Param @Require icon: string;
  /** 按钮直径（安卓 size，默认 30） */
  @Param buttonSize: number = 30;
  /** 图标大小，默认直径一半 */
  @Param glyphSize: number = 0;
  @Param weight: number = 2.2;
  @Param tint: ResourceColor | undefined = undefined;
  @Param bgColor: ResourceColor | undefined = undefined;
  @Param active: boolean = true;
  /** 实心字形（Glyphs 里 Weight 为 0 的）：fillD 与 d 相同 */
  @Param filled: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Stack() {
      Icon({
        d: this.icon,
        fillD: this.filled ? this.icon : '',
        iconSize: this.glyphSize > 0 ? this.glyphSize : this.buttonSize * 0.5,
        color: this.tint ?? theme.c.secondaryLabel,
        weight: this.weight
      })
    }
    .width(this.buttonSize)
    .height(this.buttonSize)
    .borderRadius(this.buttonSize / 2)
    .backgroundColor(this.bgColor ?? theme.c.tertiaryFill)
    .opacity(this.active ? 1 : 0.35)
    .stateStyles({ pressed: { .opacity(this.active ? 0.55 : 0.35) } })
    .onClick(() => {
      if (this.active) {
        this.onTap();
      }
    })
  }
}

/** 实心圆里放一个字形（checkmark.circle.fill、xmark.circle.fill 这类，安卓 CircleGlyph）。 */
@ComponentV2
export struct CircleGlyph {
  @Param @Require icon: string;
  @Param @Require bgColor: ResourceColor;
  @Param glyphWeight: number = 2.6;
  @Param circleSize: number = 22;
  @Param tint: ResourceColor = Color.White;
  @Param iconScale: number = 0.58;

  build() {
    Stack() {
      Icon({ d: this.icon, iconSize: this.circleSize * this.iconScale, color: this.tint, weight: this.glyphWeight })
    }
    .width(this.circleSize)
    .height(this.circleSize)
    .borderRadius(this.circleSize / 2)
    .backgroundColor(this.bgColor)
  }
}

/** 列表多选用的圆形勾选框（iOS 编辑模式，安卓 CheckCircle）。 */
@ComponentV2
export struct CheckCircle {
  @Param @Require checked: boolean;
  @Param circleSize: number = 22;

  build() {
    if (this.checked) {
      CircleGlyph({
        icon: Glyphs.checkmark,
        glyphWeight: Glyphs.checkmarkWeight,
        bgColor: theme.c.accent,
        tint: theme.c.onAccent,
        circleSize: this.circleSize,
        iconScale: 0.56
      })
    } else {
      Circle()
        .width(this.circleSize - 2)
        .height(this.circleSize - 2)
        .fill(Color.Transparent)
        .stroke(theme.c.tertiaryLabel)
        .strokeWidth(1.5)
        .margin(1)
    }
  }
}

/** 筛选用的胶囊（安卓 FilterPill，选中：强调色实心）；可带图标（iconTint 为未选中时图标色，如收藏的橙色星）。 */
@ComponentV2
export struct FilterPill {
  @Param @Require text: string;
  @Param selected: boolean = false;
  @Param icon: string = '';
  @Param iconFill: string = '';
  @Param iconTint: ResourceColor | undefined = undefined;
  @Event onTap: () => void = () => {};

  build() {
    Row({ space: 5 }) {
      if (this.icon.length > 0) {
        Icon({
          d: this.icon,
          fillD: this.iconFill,
          iconSize: 15,
          color: this.selected ? theme.c.onAccent : (this.iconTint ?? theme.c.label),
          weight: 2
        })
      }
      Text(this.text)
        .fontSize(Type.subheadline)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.selected ? theme.c.onAccent : theme.c.label)
        .maxLines(1)
    }
    .height(32)
    .padding({ left: 13, right: 13 })
    .borderRadius(16)
    .backgroundColor(this.selected ? theme.c.accent : theme.c.tertiaryFill)
    .stateStyles({ pressed: { .opacity(0.7) } })
    .onClick(() => this.onTap())
  }
}

/** 灰色小标签（主机的标签等，安卓 Tag）。 */
@ComponentV2
export struct Tag {
  @Param @Require text: string;
  @Param color: ResourceColor | undefined = undefined;

  build() {
    Text(this.text)
      .fontSize(Type.caption1)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.color ?? theme.c.secondaryLabel)
      .maxLines(1)
      .padding({ left: 7, right: 7, top: 2, bottom: 2 })
      .borderRadius(100)
      .backgroundColor(theme.c.tertiaryFill)
  }
}

/** 风险级别、状态等彩色小标签（安卓 Pill）；filled 为真时实心白字。color 用 '#RRGGBB' 字符串。 */
@ComponentV2
export struct Pill {
  @Param @Require text: string;
  @Param @Require color: string;
  @Param filled: boolean = false;

  build() {
    Text(this.text)
      .fontSize(Type.caption1)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.filled ? '#FFFFFF' : this.color)
      .maxLines(1)
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      .borderRadius(100)
      .backgroundColor(this.filled ? this.color : withAlpha(this.color, theme.c.dark ? 0.22 : 0.13))
  }
}

/** 红色数字角标 / 小红点（安卓 BadgeDot）：text 为空是 9 的小红点。 */
@ComponentV2
export struct BadgeDot {
  @Param text: string = '';

  build() {
    if (this.text.length === 0) {
      Circle().width(9).height(9).fill(theme.c.red)
    } else {
      Text(this.text)
        .fontSize(Type.caption2)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .constraintSize({ minWidth: 18, minHeight: 18 })
        .padding({ left: 5, right: 5 })
        .borderRadius(9)
        .backgroundColor(theme.c.red)
    }
  }
}

/** 细线进度条（安卓 ProgressBar）；progress < 0 时是来回移动的不定进度。 */
@ComponentV2
export struct ProgressBar {
  @Param progress: number = -1;
  @Param color: ResourceColor | undefined = undefined;
  @Param barHeight: number = 4;
  @Local w: number = 0;
  @Local run: boolean = false;

  build() {
    Stack({ alignContent: Alignment.Start }) {
      if (this.progress >= 0) {
        Row()
          .width(`${Math.round(Math.max(0, Math.min(1, this.progress)) * 1000) / 10}%`)
          .height('100%')
          .borderRadius(this.barHeight / 2)
          .backgroundColor(this.color ?? theme.c.accent)
          .animation({ duration: 250 })
      } else if (this.w > 0) {
        Row()
          .width(this.w * 0.35)
          .height('100%')
          .borderRadius(this.barHeight / 2)
          .backgroundColor(this.color ?? theme.c.accent)
          .translate({ x: this.run ? this.w : -this.w * 0.35 })
          .animation({ duration: 1100, curve: Curve.Linear, iterations: -1, playMode: PlayMode.Normal })
          .onAppear(() => { this.run = true; })
      }
    }
    .width('100%')
    .height(this.barHeight)
    .borderRadius(this.barHeight / 2)
    .backgroundColor(theme.c.fill)
    .clip(true)
    .onAreaChange((o: Area, n: Area) => { this.w = Number(n.width); })
  }
}

/** iOS 的菊花转圈（八根辐条，逐格变淡，安卓 ActivityIndicator）。 */
@ComponentV2
export struct ActivityIndicator {
  @Param indicatorSize: number = 20;
  @Param color: ResourceColor | undefined = undefined;
  @Local step: number = 0;
  private timer: number = -1;
  private readonly spokes: number[] = [0, 1, 2, 3, 4, 5, 6, 7];

  aboutToAppear(): void {
    this.timer = setInterval(() => { this.step = (this.step + 1) % 8; }, 100);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private alphaOf(i: number): number {
    const age = ((this.step - i) % 8 + 8) % 8;
    return Math.max(0.25, 1 - age * 0.1);
  }

  build() {
    Stack() {
      ForEach(this.spokes, (i: number) => {
        Column() {
          Row()
            .width(this.indicatorSize / 2 * 0.19)
            .height(this.indicatorSize / 2 * 0.52 + this.indicatorSize / 2 * 0.19 / 2)
            .borderRadius(this.indicatorSize)
            .backgroundColor(this.color ?? theme.c.secondaryLabel)
            .opacity(this.alphaOf(i))
        }
        .width(this.indicatorSize)
        .height(this.indicatorSize)
        .justifyContent(FlexAlign.Start)
        .rotate({ angle: i * 45, centerX: '50%', centerY: '50%' })
      }, (i: number) => i.toString())
    }
    .width(this.indicatorSize)
    .height(this.indicatorSize)
  }
}

/** 等待中的整页占位：居中的菊花（安卓 LoadingBox）。 */
@ComponentV2
export struct LoadingBox {
  build() {
    Stack() {
      ActivityIndicator({ indicatorSize: 26 })
    }
    .width('100%')
    .height('100%')
  }
}
