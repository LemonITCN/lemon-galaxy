import { theme, Type } from '../theme/Theme';
import { Icon } from './Icon';

/** 特殊键条上的一个键。sticky 的是修饰键（点一下锁定到下一个键）。 */
export class KeyDef {
  id: string;
  label: string;
  icon: string;
  sticky: boolean;

  constructor(id: string, label: string, icon: string = '', sticky: boolean = false) {
    this.id = id;
    this.label = label;
    this.icon = icon;
    this.sticky = sticky;
  }
}

/** 键盘上方的特殊键条（终端与远程桌面共用）：横向滚动的键帽，修饰键锁定时用强调色。 */
@ComponentV2
export struct KeyBar {
  @Param @Require keys: KeyDef[];
  @Param active: string[] = [];
  @Param dark: boolean = false;
  @Event onKey: (id: string) => void = (id: string) => {};

  private isOn(id: string): boolean {
    return this.active.indexOf(id) >= 0;
  }

  build() {
    Scroll() {
      Row({ space: 6 }) {
        ForEach(this.keys, (k: KeyDef) => {
          Stack() {
            if (k.icon.length > 0) {
              Icon({ d: k.icon, iconSize: 18, weight: 2, color: this.isOn(k.id) ? theme.c.onAccent : (this.dark ? '#FFFFFF' : theme.c.label) })
            } else {
              Text(k.label)
                .fontSize(Type.subheadline)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.isOn(k.id) ? theme.c.onAccent : (this.dark ? '#FFFFFF' : theme.c.label))
                .maxLines(1)
            }
          }
          .constraintSize({ minWidth: 44 })
          .padding({ left: 10, right: 10 })
          .height(38)
          .borderRadius(12)
          .backgroundColor(this.isOn(k.id) ? theme.c.accent : (this.dark ? '#33FFFFFF' : theme.c.tertiaryFill))
          .stateStyles({ pressed: { .opacity(0.6) } })
          .onClick(() => this.onKey(k.id))
        }, (k: KeyDef) => k.id)
      }
      .padding({ left: 8, right: 8 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .height(50)
    .width('100%')
  }
}

const SENTINEL = '​';

/**
 * 看不见的输入框：弹出系统键盘并把输入转成事件。框里始终留一个零宽字符，
 * 这样框「空」的时候按退格也能收到（变短 = 退格）。
 */
@ComponentV2
export struct KeyInput {
  @Param @Require inputId: string;
  /** 终端用英文输入（输入法不按拼音组词）；远程桌面用普通输入（可以打中文） */
  @Param ascii: boolean = false;
  @Event onText: (text: string) => void = (text: string) => {};
  @Event onBackspace: () => void = () => {};
  @Event onEnter: () => void = () => {};
  @Event onFocusChange: (focused: boolean) => void = (focused: boolean) => {};
  /** 物理键盘的按键（回车、退格、方向键、Esc、Tab 等）：返回 true 表示已处理 */
  @Event onHardKey: (e: KeyEvent) => boolean = (e: KeyEvent) => false;
  @Local value: string = SENTINEL;

  build() {
    TextInput({ text: this.value })
      .id(this.inputId)
      .width(1)
      .height(1)
      .opacity(0)
      .caretColor(Color.Transparent)
      .backgroundColor(Color.Transparent)
      .type(this.ascii ? InputType.USER_NAME : InputType.Normal)
      .enterKeyType(EnterKeyType.Send)
      .onChange((v: string) => {
        if (v === SENTINEL) {
          return;
        }
        if (v.length < SENTINEL.length || !v.startsWith(SENTINEL)) {
          // 零宽字符被删掉了：退格
          if (v.length < SENTINEL.length) {
            this.onBackspace();
          } else {
            this.onText(v.replace(SENTINEL, ''));
          }
        } else {
          const added = v.substring(SENTINEL.length);
          if (added.length > 0) {
            this.onText(added);
          }
        }
        this.value = '';
        this.value = SENTINEL;
      })
      .onSubmit((key: EnterKeyType, event: SubmitEvent) => {
        event.keepEditableState();
        this.onEnter();
      })
      .onKeyEvent((e: KeyEvent) => {
        if (this.onHardKey(e)) {
          e.stopPropagation();
        }
      })
      .onFocus(() => this.onFocusChange(true))
      .onBlur(() => this.onFocusChange(false))
  }
}
