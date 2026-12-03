import { pasteboard } from '@kit.BasicServicesKit';
import { TotpAuthenticatorJs, TotpSetupJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { coreError } from '../../core/Core';
import { Icon } from '../../components/Icon';
import { Card, Row1 } from '../../components/Lists';
import { Field, CapsuleButton, ButtonKind } from '../../components/Controls';

function day(ms: number): string {
  const d = new Date(ms);
  const p = (n: number): string => (n < 10 ? '0' : '') + n;
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
}

/** 内核错误码 → 当前语言的文字（其余显示内核给的文字）。 */
export function totpErrorText(e: Object): string {
  const ce = coreError(e);
  switch (ce.code) {
    case 'totp_invalid': return t('totp_err_invalid');
    case 'totp_current_invalid': return t('totp_err_current_invalid');
    case 'totp_last': return t('totp_err_last');
    default: return ce.message;
  }
}

/**
 * 两步验证一节（与安卓 / iOS 一致）：状态行 → 每个验证器一行（名字、添加于 · 最近使用、红色删除）→
 * 添加验证器 → 关闭两步验证（红字）；未开启时只有「开启两步验证」。读失败时一行错误 + 重试。
 */
@ComponentV2
export struct TwoFactorSection {
  @Event onAdd: () => void = () => {};
  @Event onRemove: (a: TotpAuthenticatorJs) => void = (a: TotpAuthenticatorJs) => {};
  @Event onDisable: () => void = () => {};

  @Builder
  trash(a: TotpAuthenticatorJs) {
    Icon({ d: Lucide.trash2, iconSize: 19, color: theme.c.red })
      .padding(6)
      .onClick(() => this.onRemove(a))
  }

  build() {
    Card({ header: t('settings_two_factor'), headerInfo: t('totp_section_info') }) {
      Row1({
        title: t('totp_status'),
        icon: Lucide.shieldCheck,
        iconColor: app.totpOn() ? theme.c.green : theme.c.gray,
        value: !app.totpOn() ? t('tf_off') : (app.totp.loaded ? t('totp_status_on', app.totp.items.length) : t('tf_on')),
        first: true
      })
      if (app.totp.loading && !app.totp.loaded && app.totpOn()) {
        Row() {
          LoadingProgress().width(22).height(22).color(theme.c.secondaryLabel)
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')
        .padding(12)
      } else if (app.totp.error.length > 0) {
        Row({ space: 10 }) {
          Icon({ d: Lucide.triangleAlert, iconSize: 18, color: theme.c.orange })
          Text(app.totp.error).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).maxLines(3).layoutWeight(1)
          CapsuleButton({ label: t('retry'), kind: ButtonKind.TINTED, small: true, full: false, onTap: () => app.refreshTotp(true) })
        }
        .padding({ left: 16, right: 14, top: 10, bottom: 10 })
        .width('100%')
      } else {
        ForEach(app.totp.items, (a: TotpAuthenticatorJs) => {
          Row1({
            title: a.name.length > 0 ? a.name : t('totp_auth_default_name'),
            subtitle: t('totp_auth_added', day(a.createdAtMs)) + ' · ' + (a.lastUsedAtMs > 0 ? t('totp_auth_last_used', day(a.lastUsedAtMs)) : t('totp_auth_never_used')),
            icon: Lucide.smartphone,
            iconColor: theme.c.blue,
            hasTrailing: true,
            trailing: () => {
              this.trash(a)
            }
          })
        }, (a: TotpAuthenticatorJs) => String(a.id))
      }
      if (app.totpOn()) {
        Row1({ title: t('totp_add'), titleColor: theme.c.accent, onTap: () => this.onAdd() })
        Row1({ title: t('totp_disable_title'), titleColor: theme.c.red, onTap: () => this.onDisable() })
      } else {
        Row1({ title: t('totp_setup_title'), titleColor: theme.c.accent, onTap: () => this.onAdd() })
      }
    }
  }
}

/** 添加验证器（未开启时即开启）：二维码 + 密钥（4 位一组、复制、在验证器中打开）+ 名字 + 新验证码 + 已开启时已有验证码。 */
@ComponentV2
export struct TotpAddSheet {
  @Param wasOn: boolean = false;
  @Event onDone: () => void = () => {};
  @Local setup: TotpSetupJs | null = null;
  @Local loadError: string = '';
  @Local name: string = '';
  @Local code: string = '';
  @Local current: string = '';
  @Local error: string = '';
  @Local busy: boolean = false;

  aboutToAppear(): void {
    const c = app.client;
    if (c === null) {
      return;
    }
    c.totpSetup().then((s: TotpSetupJs) => { this.setup = s; }).catch((e: Object) => { this.loadError = totpErrorText(e); });
  }

  private grouped(secret: string): string {
    const out: string[] = [];
    for (let i = 0; i < secret.length; i += 4) {
      out.push(secret.substring(i, i + 4));
    }
    return out.join(' ');
  }

  private async submit(): Promise<void> {
    const c = app.client;
    if (c === null || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await c.totpAdd(this.code, this.name.trim().length > 0 ? this.name.trim() : null, this.wasOn ? this.current : null);
      app.showToast(this.wasOn ? t('totp_added_toast') : t('totp_enabled_toast'));
      app.refreshTotp(true);
      this.onDone();
    } catch (e) {
      const ce = coreError(e);
      this.error = totpErrorText(e);
      if (ce.code === 'totp_current_invalid') {
        this.current = '';
      } else if (ce.code === 'totp_invalid') {
        this.code = '';
      }
    }
    this.busy = false;
  }

  build() {
    Scroll() {
      Column({ space: 14 }) {
        Text(this.wasOn ? t('totp_add') : t('totp_setup_title'))
          .fontSize(Type.headline).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
        if (this.setup === null) {
          if (this.loadError.length > 0) {
            Text(this.loadError).fontSize(Type.subheadline).fontColor(theme.c.red)
          } else {
            LoadingProgress().width(32).height(32).color(theme.c.secondaryLabel).margin(30)
          }
        } else {
          Text(t('totp_setup_info')).fontSize(Type.footnote).fontColor(theme.c.secondaryLabel).width('100%')
          Stack() {
            QRCode(this.setup.otpauthUri).color(Color.Black).backgroundColor(Color.White).width(180).height(180)
          }
          .padding(14)
          .borderRadius(16)
          .backgroundColor(Color.White)
          Row({ space: 8 }) {
            Text(this.grouped(this.setup.secret))
              .fontSize(Type.subheadline).fontFamily('monospace').fontColor(theme.c.label)
              .layoutWeight(1).copyOption(CopyOptions.LocalDevice)
            Icon({ d: Lucide.copy, iconSize: 19, color: theme.c.accent })
              .padding(6)
              .onClick(() => {
                const s = this.setup;
                if (s !== null) {
                  pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, s.secret));
                  app.showToast(t('copied'));
                }
              })
          }
          .padding({ left: 14, right: 8 })
          .height(48)
          .width('100%')
          .borderRadius(14)
          .backgroundColor(theme.c.tertiaryFill)
          CapsuleButton({
            label: t('totp_open_authenticator'), kind: ButtonKind.TINTED, small: true, full: false, icon: Lucide.externalLink,
            onTap: () => {
              const s = this.setup;
              if (s !== null) {
                app.context?.openLink(s.otpauthUri).catch(() => app.showToast(t('totp_open_failed'), true));
              }
            }
          })
          Field({ text: this.name, placeholder: t('totp_name_placeholder'), icon: Lucide.smartphone, maxLength: 40, onChange: (v: string) => { this.name = v; } })
          Field({
            text: this.code, placeholder: t('totp_new_code'), icon: Lucide.shieldCheck, numeric: true, mono: true, maxLength: 6,
            onChange: (v: string) => { this.code = v; }
          })
          if (this.wasOn) {
            Field({
              text: this.current, placeholder: t('totp_current_code'), icon: Lucide.keyRound, numeric: true, mono: true, maxLength: 6,
              onChange: (v: string) => { this.current = v; }
            })
          }
          if (this.error.length > 0) {
            Text(this.error).fontSize(Type.footnote).fontColor(theme.c.red).width('100%')
          }
          CapsuleButton({
            label: this.wasOn ? t('totp_add_done') : t('totp_enable'),
            kind: ButtonKind.FILLED,
            loading: this.busy,
            active: this.code.length === 6 && (!this.wasOn || this.current.length === 6),
            onTap: () => { this.submit(); }
          })
        }
      }
      .padding({ left: 20, right: 20, top: 8, bottom: 30 })
      .width('100%')
    }
    .scrollBar(BarState.Off)
  }
}

/** 删除一个验证器 / 关闭两步验证：输任一个验证器的验证码。 */
@ComponentV2
export struct TotpCodeSheet {
  @Param auth: TotpAuthenticatorJs | null = null;
  @Param isLast: boolean = false;
  @Event onDone: () => void = () => {};
  @Local code: string = '';
  @Local error: string = '';
  @Local busy: boolean = false;

  private async submit(): Promise<void> {
    const c = app.client;
    if (c === null || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      const a = this.auth;
      if (a !== null) {
        await c.totpRemove(a.id, this.code);
        app.showToast(this.isLast ? t('totp_disabled_toast') : t('totp_removed_toast'));
      } else {
        await c.totpDisable(this.code);
        app.showToast(t('totp_disabled_toast'));
      }
      app.refreshTotp(true);
      this.onDone();
    } catch (e) {
      this.error = totpErrorText(e);
      this.code = '';
    }
    this.busy = false;
  }

  build() {
    Column({ space: 14 }) {
      Text(this.auth !== null ? t('totp_remove_title', this.auth.name.length > 0 ? this.auth.name : t('totp_auth_default_name')) : t('totp_disable_title'))
        .fontSize(Type.headline).fontWeight(FontWeight.Medium).fontColor(theme.c.label).width('100%')
      Text(this.auth !== null ? (this.isLast ? t('totp_remove_last_message') : t('totp_remove_message')) : t('totp_disable_message'))
        .fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).width('100%')
      Field({
        text: this.code, placeholder: t('totp_any_code'), icon: Lucide.shieldCheck, numeric: true, mono: true, maxLength: 6,
        onChange: (v: string) => { this.code = v; }
      })
      if (this.error.length > 0) {
        Text(this.error).fontSize(Type.footnote).fontColor(theme.c.red).width('100%')
      }
      CapsuleButton({
        label: this.auth !== null ? t('delete') : t('totp_disable'),
        kind: ButtonKind.DESTRUCTIVE,
        loading: this.busy,
        active: this.code.length === 6,
        onTap: () => { this.submit(); }
      })
    }
    .padding({ left: 20, right: 20, top: 8, bottom: 30 })
    .width('100%')
  }
}

/** 修改密码（开启两步验证时要验证码）。 */
@ComponentV2
export struct ChangePasswordSheet {
  @Event onDone: () => void = () => {};
  @Local current: string = '';
  @Local next: string = '';
  @Local confirm: string = '';
  @Local totp: string = '';
  @Local error: string = '';
  @Local busy: boolean = false;

  private validation(): string {
    if (this.next.length > 0 && this.next.length < 8) {
      return t('password_too_short');
    }
    if (this.confirm.length > 0 && this.confirm !== this.next) {
      return t('password_mismatch');
    }
    return '';
  }

  private async submit(): Promise<void> {
    const c = app.client;
    if (c === null || this.busy) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await c.changePassword(this.current, this.next, this.totp.length > 0 ? this.totp : null);
      app.showToast(t('cp_done'));
      this.onDone();
    } catch (e) {
      this.error = coreError(e).message;
    }
    this.busy = false;
  }

  build() {
    Column({ space: 12 }) {
      Text(t('settings_change_password')).fontSize(Type.headline).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
      Field({ text: this.current, placeholder: t('cp_current'), icon: Lucide.lock, secure: true, onChange: (v: string) => { this.current = v; } })
      Field({ text: this.next, placeholder: t('cp_new'), icon: Lucide.keyRound, secure: true, onChange: (v: string) => { this.next = v; } })
      Field({ text: this.confirm, placeholder: t('cp_confirm'), icon: Lucide.keyRound, secure: true, onChange: (v: string) => { this.confirm = v; } })
      if (app.user?.totpEnabled ?? false) {
        Field({ text: this.totp, placeholder: t('login_totp_code'), icon: Lucide.shieldCheck, numeric: true, mono: true, maxLength: 6, onChange: (v: string) => { this.totp = v; } })
      }
      if (this.validation().length > 0 || this.error.length > 0) {
        Text(this.error.length > 0 ? this.error : this.validation()).fontSize(Type.footnote).fontColor(theme.c.red).width('100%')
      }
      CapsuleButton({
        label: t('save'),
        kind: ButtonKind.FILLED,
        loading: this.busy,
        active: this.current.length > 0 && this.next.length >= 8 && this.next === this.confirm,
        onTap: () => { this.submit(); }
      })
    }
    .padding({ left: 20, right: 20, top: 8, bottom: 30 })
    .width('100%')
  }
}
