import { scanBarcode, scanCore } from '@kit.ScanKit';
import { app } from '../../model/AppModel';
import { prefs } from '../../model/Prefs';
import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { coreError } from '../../core/Core';
import { isValidServer, parseScannedServer } from '../../core/Links';
import { Field, CapsuleButton, ButtonKind, InfoButton } from '../../components/Controls';
import { Icon } from '../../components/Icon';

enum Step {
  FORM = 0,
  TOTP = 1,
  CHANGE = 2
}

/** 登录：卡片式（与 iOS 一致），输入框前带图标；需要时第二步填两步验证码或首次登录设新密码。 */
@ComponentV2
export struct LoginView {
  @Local server: string = prefs.lastServer;
  @Local username: string = prefs.lastUsername;
  @Local password: string = '';
  @Local totp: string = '';
  @Local newPassword: string = '';
  @Local confirm: string = '';
  @Local step: Step = Step.FORM;
  @Local busy: boolean = false;
  @Local error: string = '';

  private canSubmit(): boolean {
    if (this.busy) {
      return false;
    }
    switch (this.step) {
      case Step.FORM:
        return isValidServer(this.server) && this.username.trim().length > 0 && this.password.length > 0;
      case Step.TOTP:
        return this.totp.length === 6;
      default:
        return this.newPassword.length >= 8 && this.newPassword === this.confirm;
    }
  }

  private async submit(): Promise<void> {
    if (!this.canSubmit()) {
      return;
    }
    this.busy = true;
    this.error = '';
    try {
      if (this.step === Step.CHANGE) {
        await app.completeFirstLogin(this.server.trim(), this.username.trim(), this.newPassword);
      } else {
        const r = await app.login(this.server.trim(), this.username.trim(), this.password, this.step === Step.TOTP ? this.totp : null);
        if (r === 'needTotp') {
          this.step = Step.TOTP;
          this.totp = '';
        } else if (r === 'mustChangePassword') {
          this.step = Step.CHANGE;
        }
      }
    } catch (e) {
      const ce = coreError(e);
      this.error = ce.message;
      if (this.step === Step.TOTP) {
        this.totp = '';
      }
    }
    this.busy = false;
  }

  private scan(): void {
    const ctx = app.context;
    if (ctx === null) {
      return;
    }
    const opts: scanBarcode.ScanOptions = { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: true };
    scanBarcode.startScanForResult(ctx, opts).then((r: scanBarcode.ScanResult) => {
      const s = parseScannedServer(r.originalValue);
      if (s !== null) {
        this.server = s;
        this.error = '';
      } else {
        app.showToast(t('login_scan_invalid'), true);
      }
    }).catch(() => {
      // 用户取消扫码
    });
  }

  private title(): string {
    switch (this.step) {
      case Step.TOTP: return t('login_totp_title');
      case Step.CHANGE: return t('login_change_title');
      default: return 'LemonGalaxy';
    }
  }

  build() {
    Scroll() {
      Column() {
      Column() {
        Column({ space: 14 }) {
          Image($r('app.media.app_icon')).width(76).height(76).borderRadius(18)
          Text(this.title()).fontSize(Type.title1).fontWeight(FontWeight.Bold).fontColor(theme.c.label)
          if (this.step === Step.TOTP) {
            Row({ space: 4 }) {
              Text(t('login_totp_code')).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
              InfoButton({ text: t('login_totp_info'), iconSize: 14 })
            }
          } else if (this.step === Step.CHANGE) {
            Text(t('login_change_info')).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).textAlign(TextAlign.Center)
          }
        }
        .margin({ bottom: 26 })

        Column({ space: 12 }) {
          if (this.step === Step.FORM) {
            Row({ space: 8 }) {
              Field({
                text: this.server,
                placeholder: t('login_server_placeholder'),
                icon: Lucide.server,
                mono: true,
                onChange: (v: string) => { this.server = v; }
              }).layoutWeight(1)
              Stack() {
                Icon({ d: Lucide.scanQrCode, iconSize: 22, color: theme.c.accent })
              }
              .width(50).height(50).borderRadius(14).backgroundColor(theme.c.tertiaryFill)
              .onClick(() => this.scan())
            }
            Row({ space: 4 }) {
              Text(this.server.length > 0 && !isValidServer(this.server) ? t('login_server_invalid') : t('login_server'))
                .fontSize(Type.footnote)
                .fontColor(this.server.length > 0 && !isValidServer(this.server) ? theme.c.red : theme.c.secondaryLabel)
              InfoButton({ text: t('login_server_info'), iconSize: 13 })
            }
            .padding({ left: 6 })
            .width('100%')
            Field({ text: this.username, placeholder: t('login_username'), icon: Lucide.userRound, onChange: (v: string) => { this.username = v; } })
            Field({
              text: this.password,
              placeholder: t('login_password'),
              icon: Lucide.lock,
              secure: true,
              onChange: (v: string) => { this.password = v; },
              onSubmit: () => { this.submit(); }
            })
          } else if (this.step === Step.TOTP) {
            Field({
              text: this.totp,
              placeholder: t('login_totp_code'),
              icon: Lucide.shieldCheck,
              numeric: true,
              mono: true,
              maxLength: 6,
              onChange: (v: string) => {
                this.totp = v.replace(new RegExp('[^0-9]', 'g'), '');
                // 输满 6 位自动提交
                if (this.totp.length === 6) {
                  this.submit();
                }
              }
            })
          } else {
            Field({ text: this.newPassword, placeholder: t('login_change_new'), icon: Lucide.keyRound, secure: true, onChange: (v: string) => { this.newPassword = v; } })
            Field({ text: this.confirm, placeholder: t('login_change_confirm'), icon: Lucide.keyRound, secure: true, onChange: (v: string) => { this.confirm = v; } })
          }
          if (this.error.length > 0) {
            Row({ space: 6 }) {
              Icon({ d: Lucide.circleAlert, iconSize: 16, color: theme.c.red })
              Text(this.error).fontSize(Type.footnote).fontColor(theme.c.red).layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 4, right: 4 })
          }
          CapsuleButton({
            label: this.step === Step.FORM ? t('login_sign_in') : (this.step === Step.TOTP ? t('login_totp_verify') : t('login_change_submit')),
            kind: ButtonKind.FILLED,
            loading: this.busy,
            active: this.canSubmit(),
            onTap: () => { this.submit(); }
          })
            .margin({ top: 8 })
          if (this.step !== Step.FORM) {
            CapsuleButton({
              label: t('cancel'),
              kind: ButtonKind.PLAIN,
              onTap: () => {
                this.step = Step.FORM;
                this.error = '';
              }
            })
          }
        }
        .padding(20)
        .borderRadius(28)
        .backgroundColor(theme.c.cell)
      }
      .width('100%')
      .constraintSize({ maxWidth: 440 })
      .padding({ left: 20, right: 20, top: 60, bottom: 40 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .backgroundColor(theme.c.groupedBackground)
  }
}
