import galaxy from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type } from '../../theme/Theme';
import { t } from '../../core/I18n';
import { PromptEvent } from '../../core/Core';
import { Field, CapsuleButton, ButtonKind } from '../../components/Controls';

/** SSH 直连时内核要的东西：密码 / 口令 / 键盘交互问题、主机密钥确认。点外面不关（主机密钥变化默认拒绝）。 */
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

  @Builder
  askCard(p: PromptEvent) {
    Column({ space: 14 }) {
      Text(p.title ?? t('secret_prompt_title')).fontSize(Type.headline).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
      Text(p.prompt ?? '').fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).width('100%')
      Field({
        text: this.answer,
        placeholder: t('secret_hint'),
        secure: !(p.echo ?? false),
        onChange: (v: string) => { this.answer = v; },
        onSubmit: () => this.respond(p, this.answer)
      })
      Row({ space: 10 }) {
        CapsuleButton({ label: t('cancel'), kind: ButtonKind.GRAY, onTap: () => this.respond(p, null) }).layoutWeight(1)
        CapsuleButton({ label: t('ok'), kind: ButtonKind.FILLED, onTap: () => this.respond(p, this.answer) }).layoutWeight(1)
      }
    }
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  hostKeyCard(p: PromptEvent) {
    Column({ space: 12 }) {
      Text(p.changed ? t('host_key_changed_title') : t('host_key_new_title'))
        .fontSize(Type.headline).fontWeight(FontWeight.Medium)
        .fontColor(p.changed ? theme.c.red : theme.c.label)
      Text(p.changed ? t('host_key_changed_message', (p.host ?? '') + ':' + (p.port ?? 22)) : t('host_key_new_message', (p.host ?? '') + ':' + (p.port ?? 22)))
        .fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
      Column({ space: 4 }) {
        Text(t('host_key_type') + '  ' + (p.keyType ?? '')).fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
        Text(p.fingerprint ?? '').fontSize(Type.footnote).fontFamily('monospace').fontColor(theme.c.label).copyOption(CopyOptions.LocalDevice)
      }
      .alignItems(HorizontalAlign.Start)
      .padding(12)
      .width('100%')
      .borderRadius(14)
      .backgroundColor(theme.c.tertiaryFill)
      if (p.changed) {
        Text(t('host_key_changed_hint')).fontSize(Type.footnote).fontColor(theme.c.red)
      }
      Row({ space: 10 }) {
        CapsuleButton({ label: t('cancel'), kind: ButtonKind.GRAY, onTap: () => this.trust(p, false) }).layoutWeight(1)
        CapsuleButton({
          label: p.changed ? t('host_key_trust_anyway') : t('host_key_trust'),
          kind: p.changed ? ButtonKind.DESTRUCTIVE : ButtonKind.FILLED,
          onTap: () => this.trust(p, true)
        }).layoutWeight(1)
      }
    }
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    if (app.prompt !== null) {
      Stack() {
        Column() {
          if (app.prompt.kind === 'hostKey') {
            this.hostKeyCard(app.prompt)
          } else {
            this.askCard(app.prompt)
          }
        }
        .padding(22)
        .width('88%')
        .constraintSize({ maxWidth: 420 })
        .borderRadius(32)
        .backgroundColor(theme.c.elevated)
        .shadow({ radius: 30, color: theme.c.glassShadow, offsetY: 8 })
      }
      .width('100%')
      .height('100%')
      .backgroundColor(theme.c.scrim)
      .onClick(() => {})
    }
  }
}
