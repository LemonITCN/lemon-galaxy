import { pasteboard } from '@kit.BasicServicesKit';
import { i18n } from '@kit.LocalizationKit';
import { TotpAuthenticatorJs, TotpSetupJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type, Metrics, withAlpha } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { coreError } from '../../core/Core';
import { Icon } from '../../components/Icon';
import { Card, Row1, FieldRow, FormError } from '../../components/Lists';
import { IosSheet } from '../../components/Dialogs';
import { ActivityIndicator, CircleIconButton, IosButton, ButtonStyle, ButtonSize } from '../../components/Controls';
import { relativeTime } from '../../components/Common';
import { SwipeAction, SwipeActionsRow } from '../../components/Gestures';

/*
 * 设置页「两步验证」一节与相关面板（安卓 ui/settings/TwoFactorViews.kt、SettingsDialogs.kt）：
 * 一个账号可以有多个验证器（每台手机上的验证器 App 各扫一个二维码，登录时任一个的验证码都认）。
 * 密码、验证码一律在半屏面板里输。
 */

/** 中等长度的日期（安卓 DateFormat.MEDIUM：2026年12月9日 / Dec 9, 2026）。 */
function mediumDate(ms: number): string {
  try {
    const lang = i18n.System.getAppPreferredLanguage();
    return new Intl.DateTimeFormat(lang, { dateStyle: 'medium' }).format(new Date(ms));
  } catch (e) {
    const d = new Date(ms);
    return d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate();
  }
}

function authName(a: TotpAuthenticatorJs): string {
  return a.name.trim().length > 0 ? a.name : t('totp_auth_default_name');
}

/** 「添加于 日期 · 最近使用 相对时间」或「… · 还没用来登录过」；旧版服务器（没有添加时间）只显示后半句。 */
function authDetail(a: TotpAuthenticatorJs): string {
  const used = a.lastUsedAtMs > 0 ? t('totp_auth_last_used', relativeTime(a.lastUsedAtMs)) : t('totp_auth_never_used');
  if (a.createdAtMs <= 0) {
    return used;
  }
  return t('totp_auth_added', mediumDate(a.createdAtMs)) + ' · ' + used;
}

/** 只留数字、最多 6 位。 */
function digits6(v: string): string {
  return v.replace(new RegExp('[^0-9]', 'g'), '').substring(0, 6);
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
 * 两步验证一节：状态行 → 每个验证器一行（名字、添加于 · 最近使用、红色删除）→
 * 添加验证器 → 关闭两步验证（红字）；未开启时只有「开启两步验证」。读失败时一行错误 + 重试。
 */
@ComponentV2
export struct TwoFactorSection {
  @Event onAdd: () => void = () => {};
  @Event onRemove: (a: TotpAuthenticatorJs) => void = (a: TotpAuthenticatorJs) => {};
  @Event onDisable: () => void = () => {};

  @Builder
  trash(a: TotpAuthenticatorJs) {
    CircleIconButton({
      icon: Lucide.trash2, buttonSize: 32, glyphSize: 16, tint: theme.c.red, bgColor: withAlpha(theme.c.red, 0.12),
      onTap: () => this.onRemove(a)
    })
      .accessibilityText(t('delete'))
  }

  @Builder
  authRow(a: TotpAuthenticatorJs) {
    Row1({
      title: authName(a),
      subtitle: authDetail(a),
      subtitleLines: 2,
      icon: Lucide.smartphone,
      iconColor: theme.c.blue,
      minHeight: 58,
      hasTrailing: true,
      trailing: () => {
        this.trash(a)
      }
    })
  }

  @Builder
  retry() {
    IosButton({
      text: t('retry'), buttonStyle: ButtonStyle.TINTED, buttonSize: ButtonSize.SMALL,
      onTap: () => app.refreshTotp(true)
    })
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
      if (app.totp.error.length > 0) {
        Row1({
          title: app.totp.error,
          titleColor: theme.c.secondaryLabel,
          titleLines: 3,
          icon: Lucide.triangleAlert,
          plainIcon: true,
          iconTint: theme.c.orange,
          hasTrailing: true,
          trailing: () => { this.retry(); }
        })
      } else if (!app.totp.loaded) {
        if (app.totpOn()) {
          Row() {
            ActivityIndicator()
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .padding({ top: 14, bottom: 14 })
        }
      } else {
        ForEach(app.totp.items, (a: TotpAuthenticatorJs) => {
          // 左滑也能删（iOS TwoFactorViews swipeActions）
          SwipeActionsRow({
            trailing: [new SwipeAction(t('delete'), Lucide.trash2, theme.c.red, () => this.onRemove(a))],
            content: () => { this.authRow(a); }
          })
        }, (a: TotpAuthenticatorJs) => String(a.id) + '|' + a.lastUsedAtMs)
      }
      if (app.totpOn()) {
        Row1({
          title: t('totp_add'), titleColor: theme.c.accent, icon: Lucide.plus, plainIcon: true, iconTint: theme.c.accent,
          onTap: () => this.onAdd()
        })
        Row1({ title: t('totp_disable_title'), titleColor: theme.c.red, onTap: () => this.onDisable() })
      } else {
        Row1({
          title: t('totp_setup_title'), titleColor: theme.c.accent, icon: Lucide.plus, plainIcon: true, iconTint: theme.c.accent,
          onTap: () => this.onAdd()
        })
      }
    }
  }
}

/**
 * 添加验证器（第一次开启也用它）：二维码 + 密钥（可复制、可在本机验证器中打开）+ 名字 + 新验证器的验证码，
 * 已开启时再填一个已有验证器的验证码。验证码不对时只清空对应那一栏。
 */
@ComponentV2
export struct TotpAddSheet {
  @Param wasOn: boolean = false;
  @Event onDone: () => void = () => {};
  @Local setup: TotpSetupJs | null = null;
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
    c.totpSetup().then((s: TotpSetupJs) => { this.setup = s; }).catch((e: Object) => { this.error = totpErrorText(e); });
  }

  private grouped(secret: string): string {
    const out: string[] = [];
    for (let i = 0; i < secret.length; i += 4) {
      out.push(secret.substring(i, i + 4));
    }
    return out.join(' ');
  }

  private canConfirm(): boolean {
    return this.setup !== null && this.code.length === 6 && (!this.wasOn || this.current.length === 6);
  }

  private async submit(): Promise<void> {
    const c = app.client;
    if (c === null || this.busy || !this.canConfirm()) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await c.totpAdd(this.code, this.name.trim().length > 0 ? this.name.trim() : null, this.wasOn ? this.current : null);
      app.showToast(this.wasOn ? t('totp_added_toast') : t('totp_enabled_toast'));
      app.refreshTotp(true);
      this.busy = false;
      this.onDone();
      return;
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

  @Builder
  form() {
    Scroll() {
      Column() {
        if (this.setup === null) {
          if (this.error.length === 0) {
            Row() {
              ActivityIndicator()
            }
            .justifyContent(FlexAlign.Center)
            .width('100%')
            .padding(32)
          }
        } else {
          Row() {
            Stack() {
              QRCode(this.setup.otpauthUri).color(Color.Black).backgroundColor(Color.White).width(160).height(160)
            }
            .width(184)
            .height(184)
            .borderRadius(14)
            .backgroundColor(Color.White)
            .accessibilityText(t('totp_qr_desc'))
          }
          .justifyContent(FlexAlign.Center)
          .width('100%')
          .padding({ top: 8 })
          Card({ header: t('totp_secret'), headerInfo: t('totp_setup_info'), cardBackground: theme.c.sheetCell }) {
            Row() {
              Text(this.grouped(this.setup.secret))
                .fontSize(Type.headline)
                .fontWeight(FontWeight.Medium)
                .fontFamily('monospace')
                .fontColor(theme.c.label)
                .copyOption(CopyOptions.LocalDevice)
            }
            .width('100%')
            .padding({ left: Metrics.margin, right: Metrics.margin, top: 14, bottom: 14 })
            Row1({
              title: t('copy'), titleColor: theme.c.accent, icon: Lucide.copy, plainIcon: true, iconTint: theme.c.accent,
              onTap: () => {
                const s = this.setup;
                if (s !== null) {
                  pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, s.secret));
                  app.showToast(t('copied'));
                }
              }
            })
            Row1({
              title: t('totp_open_authenticator'), titleColor: theme.c.accent, icon: Lucide.externalLink, plainIcon: true,
              iconTint: theme.c.accent,
              onTap: () => {
                const s = this.setup;
                if (s !== null) {
                  app.context?.openLink(s.otpauthUri).catch(() => app.showToast(t('totp_open_failed'), true));
                }
              }
            })
          }
          Card({ header: t('totp_name'), cardBackground: theme.c.sheetCell }) {
            FieldRow({
              value: this.name, placeholder: t('totp_name_placeholder'), maxLength: 40, first: true,
              onChange: (v: string) => { this.name = v; }
            })
          }
          Card({ header: t('totp_new_code'), cardBackground: theme.c.sheetCell }) {
            FieldRow({
              value: this.code, placeholder: t('totp_six_digits'), inputType: InputType.Number, maxLength: 6, first: true,
              onChange: (v: string) => { this.code = digits6(v); },
              onSubmit: () => { this.submit(); }
            })
          }
          if (this.wasOn) {
            Card({ header: t('totp_current_code'), cardBackground: theme.c.sheetCell }) {
              FieldRow({
                value: this.current, placeholder: t('totp_six_digits'), inputType: InputType.Number, maxLength: 6, first: true,
                onChange: (v: string) => { this.current = digits6(v); },
                onSubmit: () => { this.submit(); }
              })
            }
          }
        }
        if (this.error.length > 0) {
          Column() {
            FormError({ text: this.error })
          }
          .width('100%')
          .padding({ top: 12 })
        }
        Blank().height(16)
      }
      .width('100%')
    }
    .scrollBar(BarState.Off)
    .constraintSize({ maxHeight: app.windowHeight * 0.82 })
  }

  build() {
    IosSheet({
      sheetTitle: this.wasOn ? t('totp_add') : t('totp_setup_title'),
      hasConfirm: true,
      confirmEnabled: this.canConfirm(),
      confirmBusy: this.busy,
      onClose: () => { if (!this.busy) { this.onDone(); } },
      onConfirm: () => { this.submit(); },
      content: () => { this.form(); }
    })
  }
}

/**
 * 输入一个验证码再执行：删除一个验证器（auth 不为空），或关闭两步验证（删掉全部）。
 * 验证码不对时清空重填，面板不关。
 */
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
    if (c === null || this.busy || this.code.length !== 6) {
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
      this.busy = false;
      this.onDone();
      return;
    } catch (e) {
      this.error = totpErrorText(e);
      this.code = '';
    }
    this.busy = false;
  }

  @Builder
  form() {
    Column() {
      Text(this.auth !== null ? (this.isLast ? t('totp_remove_last_message') : t('totp_remove_message')) : t('totp_disable_message'))
        .fontSize(Type.subheadline)
        .fontColor(theme.c.secondaryLabel)
        .width('100%')
        .padding({ left: Metrics.margin + 4, right: Metrics.margin + 4, top: 4 })
      Card({ header: '', cardBackground: theme.c.sheetCell }) {
        FieldRow({
          value: this.code, placeholder: t('totp_any_code'), inputType: InputType.Number, maxLength: 6, first: true,
          onChange: (v: string) => { this.code = digits6(v); },
          onSubmit: () => { this.submit(); }
        })
      }
      if (this.error.length > 0) {
        Column() {
          FormError({ text: this.error })
        }
        .width('100%')
        .padding({ top: 8 })
      }
      Column() {
        IosButton({
          text: this.auth !== null ? t('delete') : t('totp_disable'),
          buttonStyle: ButtonStyle.DESTRUCTIVE,
          loading: this.busy,
          active: this.code.length === 6,
          onTap: () => { this.submit(); }
        })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 20, bottom: 20 })
    }
    .width('100%')
  }

  build() {
    IosSheet({
      sheetTitle: this.auth !== null ? t('totp_remove_title', authName(this.auth)) : t('totp_disable_title'),
      onClose: () => { if (!this.busy) { this.onDone(); } },
      content: () => { this.form(); }
    })
  }
}

/** 修改密码（表单面板）：当前密码、新密码、确认，开了两步验证时再填验证码。 */
@ComponentV2
export struct ChangePasswordSheet {
  @Event onDone: () => void = () => {};
  @Local current: string = '';
  @Local next: string = '';
  @Local confirm: string = '';
  @Local totp: string = '';
  @Local error: string = '';
  @Local busy: boolean = false;

  private requireTotp(): boolean {
    return app.user?.totpEnabled ?? false;
  }

  private hint(): string {
    if (this.next.length > 0 && this.next.length < 8) {
      return t('password_too_short');
    }
    if (this.confirm.length > 0 && this.confirm !== this.next) {
      return t('password_mismatch');
    }
    return '';
  }

  private ok(): boolean {
    return this.current.length > 0 && this.next.length >= 8 && this.next === this.confirm &&
      (!this.requireTotp() || this.totp.length === 6);
  }

  private async submit(): Promise<void> {
    const c = app.client;
    if (c === null || this.busy || !this.ok()) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      await c.changePassword(this.current, this.next, this.requireTotp() ? this.totp : null);
      app.showToast(t('cp_done'));
      this.busy = false;
      this.onDone();
      return;
    } catch (e) {
      this.error = coreError(e).message;
    }
    this.busy = false;
  }

  @Builder
  form() {
    Column() {
      Card({ header: '', cardBackground: theme.c.sheetCell }) {
        FieldRow({ value: this.current, placeholder: t('cp_current'), secure: true, first: true, onChange: (v: string) => { this.current = v; } })
      }
      Card({ header: '', footer: this.hint(), cardBackground: theme.c.sheetCell }) {
        FieldRow({ value: this.next, placeholder: t('cp_new'), secure: true, first: true, onChange: (v: string) => { this.next = v; } })
        FieldRow({ value: this.confirm, placeholder: t('cp_confirm'), secure: true, onChange: (v: string) => { this.confirm = v; } })
      }
      if (this.requireTotp()) {
        Card({ header: '', cardBackground: theme.c.sheetCell }) {
          FieldRow({
            value: this.totp, placeholder: t('login_totp_code'), inputType: InputType.Number, maxLength: 6, mono: true, first: true,
            onChange: (v: string) => { this.totp = digits6(v); },
            onSubmit: () => { this.submit(); }
          })
        }
      }
      if (this.error.length > 0) {
        Column() {
          FormError({ text: this.error })
        }
        .width('100%')
        .padding({ top: 12 })
      }
      Blank().height(20)
    }
    .width('100%')
  }

  build() {
    IosSheet({
      sheetTitle: t('settings_change_password'),
      hasConfirm: true,
      confirmEnabled: this.ok(),
      confirmBusy: this.busy,
      onClose: () => { if (!this.busy) { this.onDone(); } },
      onConfirm: () => { this.submit(); },
      content: () => { this.form(); }
    })
  }
}
