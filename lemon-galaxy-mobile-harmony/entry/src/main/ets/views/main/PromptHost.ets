import galaxy from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type, withAlpha } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { PromptEvent } from '../../core/Core';
import { Icon, IconTile } from '../../components/Icon';
import { Field, IosButton, ButtonStyle, InfoButton } from '../../components/Controls';
import { IosSheet, iosSheetOptions } from '../../components/Dialogs';

/**
 * SSH 直连时内核要的东西（安卓 SshPromptDialogs）：密码 / 口令 / 键盘交互问题、主机密钥确认。用半屏面板。
 * 下滑关掉面板 = 取消（主机密钥按不信任处理）。
 */
@ComponentV2
export struct PromptHost {
  @Local answer: string = '';

  private respond(p: PromptEvent, text: string | null): void {
    galaxy.respondPrompt(p.id, text);
    app.prompt = null;
    this.answer = '';
  }

  private trust(p: PromptEvent, ok: boolean): void {
    galaxy.respondHostKey(p.id, ok);
    app.prompt = null;
  }

  /** 面板被下滑 / 点外面 / 返回键关掉（只有用户操作才走这里，答完由代码关的不算）：取消。 */
  private dismissed(): void {
    const p = app.prompt;
    if (p === null) {
      return;
    }
    if (p.kind === 'hostKey') {
      this.trust(p, false);
    } else {
      this.respond(p, null);
    }
  }

  private options(): SheetOptions {
    const o = iosSheetOptions(() => {});
    o.onWillDismiss = (action: DismissSheetAction) => {
      this.dismissed();
      action.dismiss();
    };
    return o;
  }

  private address(p: PromptEvent): string {
    const host = p.host ?? '';
    const port = p.port ?? 22;
    return port === 22 ? host : host + ':' + port;
  }

  @Builder
  header(icon: string, color: string, title: string, message: string) {
    Column({ space: 10 }) {
      IconTile({ d: icon, color: color, iconSize: 40 })
      Text(title)
        .fontSize(Type.headline)
        .fontWeight(FontWeight.Bold)
        .fontColor(theme.c.label)
        .textAlign(TextAlign.Center)
      if (message.length > 0) {
        Text(message)
          .fontSize(Type.subheadline)
          .fontColor(theme.c.secondaryLabel)
          .textAlign(TextAlign.Center)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  twoButtons(left: string, leftStyle: ButtonStyle, onLeft: () => void, right: string, rightStyle: ButtonStyle, onRight: () => void) {
    Row({ space: 10 }) {
      Column() {
        IosButton({ text: left, buttonStyle: leftStyle, onTap: () => onLeft() })
      }
      .layoutWeight(1)
      Column() {
        IosButton({ text: right, buttonStyle: rightStyle, onTap: () => onRight() })
      }
      .layoutWeight(1)
    }
    .width('100%')
  }

  @Builder
  askBody(p: PromptEvent) {
    Column({ space: 16 }) {
      this.header(Lucide.keyRound, theme.c.accent, p.title ?? t('secret_prompt_title'), (p.prompt ?? '').trim())
      Field({
        text: this.answer,
        secure: !(p.echo ?? false),
        onChange: (v: string) => { this.answer = v; },
        onSubmit: () => this.respond(p, this.answer)
      })
      this.infoLine(t('ssh_secret_info'))
      this.twoButtons(t('cancel'), ButtonStyle.NEUTRAL, () => this.respond(p, null),
        t('ok'), ButtonStyle.FILLED, () => this.respond(p, this.answer))
    }
    .padding({ left: 20, right: 20, top: 4, bottom: 20 })
  }

  /** 右对齐的说明 i（iOS AssistConnectView 里 SSH 询问、主机密钥两节的脚注） */
  @Builder
  infoLine(text: string) {
    Row() {
      Blank()
      InfoButton({ text: text, iconSize: 15 })
    }
    .width('100%')
    .margin({ top: -10 })
  }

  @Builder
  fieldLine(label: string, value: string) {
    Column({ space: 2 }) {
      Text(label).fontSize(Type.caption1).fontColor(theme.c.secondaryLabel)
      Text(value)
        .fontSize(Type.subheadline)
        .fontFamily('monospace')
        .fontColor(theme.c.label)
        .copyOption(CopyOptions.LocalDevice)
    }
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  hostKeyBody(p: PromptEvent) {
    Column({ space: 16 }) {
      this.header(p.changed ? Lucide.triangleAlert : Lucide.keyRound, p.changed ? theme.c.red : theme.c.accent,
        t(p.changed ? 'host_key_changed_title' : 'host_key_new_title'),
        t(p.changed ? 'host_key_changed_message' : 'host_key_new_message', this.address(p)))
      Column({ space: 10 }) {
        this.fieldLine(t('host_key_host'), this.address(p))
        this.fieldLine(t('host_key_type'), p.keyType ?? '')
        this.fieldLine(t('host_key_fingerprint'), (p.fingerprint ?? '').replace(/^SHA256:/, ''))
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(14)
      .borderRadius(16)
      .backgroundColor(theme.c.tertiaryFill)
      .border({ width: p.changed ? 1 : 0, color: withAlpha(theme.c.red, 0.6) })
      this.infoLine(t(p.changed ? 'host_key_changed_info' : 'host_key_info'))
      if (p.changed) {
        Row({ space: 6 }) {
          Icon({ d: Lucide.triangleAlert, iconSize: 16, color: theme.c.red })
          Text(t('host_key_changed_hint')).fontSize(Type.footnote).fontColor(theme.c.red).layoutWeight(1)
        }
        .width('100%')
        // 变化时「取消」是主按钮，信任降为红字的次要按钮
        this.twoButtons(t('host_key_trust_anyway'), ButtonStyle.DESTRUCTIVE_GRAY, () => this.trust(p, true),
          t('cancel'), ButtonStyle.FILLED, () => this.trust(p, false))
      } else {
        this.twoButtons(t('cancel'), ButtonStyle.NEUTRAL, () => this.trust(p, false),
          t('host_key_trust'), ButtonStyle.FILLED, () => this.trust(p, true))
      }
    }
    .padding({ left: 20, right: 20, top: 4, bottom: 20 })
  }

  @Builder
  body() {
    if (app.prompt !== null) {
      if (app.prompt.kind === 'hostKey') {
        this.hostKeyBody(app.prompt)
      } else {
        this.askBody(app.prompt)
      }
    }
  }

  @Builder
  sheet() {
    IosSheet({ showClose: false, content: () => { this.body(); } })
  }

  build() {
    Column()
      .width('100%')
      .height(0)
      .hitTestBehavior(HitTestMode.None)
      .bindSheet(app.prompt !== null, this.sheet(), this.options())
  }
}
