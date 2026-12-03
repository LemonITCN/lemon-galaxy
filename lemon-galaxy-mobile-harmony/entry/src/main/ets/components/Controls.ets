import { theme, Type } from '../theme/Theme';
import { Icon } from './Icon';
import { Lucide } from '../theme/Lucide';

/** i 图标：点开弹出说明（说明文字不直接堆在界面上）。 */
@ComponentV2
export struct InfoButton {
  @Param @Require text: string;
  @Param iconSize: number = 16;
  @Local show: boolean = false;

  @Builder
  popup() {
    Text(this.text)
      .fontSize(Type.subheadline)
      .fontColor(theme.c.label)
      .padding({ left: 16, right: 16, top: 12, bottom: 12 })
      .constraintSize({ maxWidth: 300 })
  }

  build() {
    Icon({ d: Lucide.info, iconSize: this.iconSize, color: theme.c.tertiaryLabel, weight: 2 })
      .padding(4)
      .onClick(() => { this.show = !this.show; })
      .bindPopup(this.show, {
        builder: () => { this.popup(); },
        placement: Placement.Bottom,
        popupColor: theme.c.elevated,
        backgroundBlurStyle: BlurStyle.NONE,
        radius: 16,
        onStateChange: (e) => {
          if (!e.isVisible) {
            this.show = false;
          }
        }
      })
  }
}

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

/** 空状态：大号细线图标 + 标题 + 可选说明。 */
@ComponentV2
export struct EmptyState {
  @Param @Require icon: string;
  @Param @Require title: string;
  @Param message: string = '';

  build() {
    Column({ space: 10 }) {
      Icon({ d: this.icon, iconSize: 52, weight: 1.2, color: theme.c.tertiaryLabel })
      Text(this.title).fontSize(Type.title3).fontWeight(FontWeight.Medium).fontColor(theme.c.label).textAlign(TextAlign.Center)
      if (this.message.length > 0) {
        Text(this.message).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).textAlign(TextAlign.Center)
      }
    }
    .padding(32)
    .width('100%')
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
