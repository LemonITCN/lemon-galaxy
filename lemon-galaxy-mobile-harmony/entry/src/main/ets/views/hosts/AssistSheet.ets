import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { InfoButton, IosButton, ActivityIndicator, CircleGlyph } from '../../components/Controls';
import { IosSheet } from '../../components/Dialogs';
import { HostAction } from './HostCommon';
import { SheetRow } from './HostActions';

/** 临时协助的进度（安卓 AssistState）。 */
export enum AssistStage {
  IDLE = 0,
  WAITING = 1,
  FAILED = 2,
  CONNECTED = 3
}

export class AssistState {
  readonly stage: AssistStage;
  readonly message: string;
  /** 连上后放进连接池的合成 id（assist:…） */
  readonly deviceId: string;
  readonly name: string;
  readonly hasDisplay: boolean;

  constructor(stage: AssistStage, message: string = '', deviceId: string = '', name: string = '', hasDisplay: boolean = true) {
    this.stage = stage;
    this.message = message;
    this.deviceId = deviceId;
    this.name = name;
    this.hasDisplay = hasDisplay;
  }
}

/**
 * 临时协助（安卓 AssistSheet）：输入 9 位设备码与验证码 → 等对方本人点允许 → 连上后给出远程桌面 / 终端 / 文件入口。
 */
@ComponentV2
export struct AssistSheet {
  @Param @Require state: AssistState;
  @Event onConnect: (code: string, verify: string) => void = (code: string, verify: string) => {};
  @Event onOpen: (a: HostAction) => void = (a: HostAction) => {};
  @Event onClose: () => void = () => {};
  @Local code: string = '';
  @Local verify: string = '';

  private digits(): string {
    return this.code.replace(new RegExp('[^0-9]', 'g'), '');
  }

  private canConnect(): boolean {
    return this.digits().length === 9 && this.verify.length >= 6 && this.state.stage !== AssistStage.WAITING;
  }

  @Builder
  connected() {
    Column() {
      Row() {
        CircleGlyph({ icon: Glyphs.checkmark, bgColor: theme.c.green, circleSize: 24 })
        Text(t('assist_connected', this.state.name))
          .fontSize(Type.headline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .margin({ left: 10 })
          .flexShrink(1)
      }
      .width('100%')
      .padding({ left: 24, right: 24, top: 4, bottom: 4 })
      Column() {
        Column() {
          if (this.state.hasDisplay) {
            SheetRow({ icon: Lucide.monitor, text: t('action_remote_desktop'), first: true, onTap: () => this.onOpen(HostAction.REMOTE) })
          }
          SheetRow({ icon: Lucide.squareTerminal, text: t('action_terminal'), first: !this.state.hasDisplay,
            onTap: () => this.onOpen(HostAction.TERMINAL) })
          SheetRow({ icon: Lucide.folder, text: t('action_files'), onTap: () => this.onOpen(HostAction.FILES) })
        }
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.sheetCell)
        .clip(true)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 16 })
    }
    .width('100%')
  }

  @Builder
  field(value: string, placeholder: string, numeric: boolean, onChange: (v: string) => void) {
    TextInput({ text: value, placeholder: placeholder })
      .type(numeric ? InputType.Number : InputType.Normal)
      .fontSize(Type.title3)
      .fontFamily('monospace')
      .fontColor(theme.c.label)
      .placeholderColor(theme.c.tertiaryLabel)
      .placeholderFont({ size: Type.title3 })
      .caretColor(theme.c.accent)
      .enabled(this.state.stage !== AssistStage.WAITING)
      .height(50)
      .padding({ left: 14, right: 14 })
      .borderRadius(14)
      .backgroundColor(theme.c.tertiaryFill)
      .width('100%')
      .onChange((v: string) => onChange(v))
  }

  @Builder
  form() {
    Column({ space: 10 }) {
      this.field(this.code, t('assist_device_code'), true, (v: string) => {
        this.code = v.replace(new RegExp('[^0-9 ]', 'g'), '').substring(0, 11);
      })
      this.field(this.verify, t('assist_verification'), false, (v: string) => { this.verify = v.trim(); })
      Row() {
        InfoButton({ text: t('assist_info'), iconSize: 15 })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      if (this.state.stage === AssistStage.WAITING) {
        Row() {
          ActivityIndicator({ indicatorSize: 18 })
          Text(t('assist_waiting'))
            .fontSize(Type.subheadline)
            .fontColor(theme.c.secondaryLabel)
            .margin({ left: 10 })
        }
        .padding({ top: 4, bottom: 4 })
      }
      if (this.state.stage === AssistStage.FAILED) {
        Row() {
          Icon({ d: Lucide.triangleAlert, iconSize: 17, color: theme.c.red })
          Text(this.state.message)
            .fontSize(Type.subheadline)
            .fontColor(theme.c.red)
            .margin({ left: 8 })
            .layoutWeight(1)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      IosButton({
        text: t('assist_connect'),
        active: this.canConnect() || this.state.stage === AssistStage.WAITING,
        loading: this.state.stage === AssistStage.WAITING,
        onTap: () => this.onConnect(this.digits(), this.verify)
      })
        .margin({ top: 4 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20 })
  }

  @Builder
  body() {
    Column() {
      if (this.state.stage === AssistStage.CONNECTED) {
        this.connected()
      } else {
        this.form()
      }
    }
    .width('100%')
    .padding({ top: 6, bottom: 16 })
  }

  build() {
    IosSheet({
      sheetTitle: t('assist_title'),
      onClose: () => this.onClose(),
      content: () => { this.body(); }
    })
  }
}
