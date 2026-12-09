import { app } from '../../model/AppModel';
import { prefs } from '../../model/Prefs';
import { theme, Type } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { coreError } from '../../core/Core';
import { isValidServer, parseScannedServer } from '../../core/Links';
import { Field, InfoButton, IosButton, ButtonStyle, CircleIconButton } from '../../components/Controls';
import { Icon } from '../../components/Icon';
import { QrScanner } from '../qr/QrScanScreen';

enum Step {
  FORM = 0,
  TOTP = 1,
  CHANGE = 2
}

/**
 * 登录（安卓 ui/login/LoginScreen.kt，两端同一版式）：应用标志 + 名称 + 当前步骤，下面一张卡片放输入框与主按钮。
 * 步骤：账号密码 → 需要时两步验证（输满 6 位自动提交）→ 首次登录设置新密码。
 * 扫服务器地址码用应用内的全屏扫码页（与扫一扫同一个界面）。
 */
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
  @Local scanning: boolean = false;
  @Local scanMessage: string = '';
  private scanDone: boolean = false;
  private scanTimer: number = -1;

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

  private back(): void {
    this.step = Step.FORM;
    this.error = '';
  }

  private openScan(): void {
    this.scanDone = false;
    this.scanMessage = '';
    this.scanning = true;
  }

  private scanned(text: string): void {
    if (this.scanDone) {
      return;
    }
    const s = parseScannedServer(text);
    if (s !== null) {
      this.scanDone = true;
      this.server = s;
      this.error = '';
      this.scanning = false;
    } else if (this.scanMessage.length === 0) {
      this.scanMessage = t('login_scan_invalid');
      clearTimeout(this.scanTimer);
      this.scanTimer = setTimeout(() => { this.scanMessage = ''; }, 2500);
    }
  }

  private stepTitle(): string {
    switch (this.step) {
      case Step.TOTP: return t('login_totp_title');
      case Step.CHANGE: return t('login_change_title');
      default: return t('login_title');
    }
  }

  private serverInvalid(): boolean {
    return this.server.trim().length > 0 && !isValidServer(this.server);
  }

  @Builder
  scanCover() {
    QrScanner({
      title: t('login_scan'),
      hint: t('login_scan_prompt'),
      message: this.scanMessage,
      onBack: () => { this.scanning = false; },
      onDecoded: (text: string) => this.scanned(text)
    })
  }

  @Builder
  smallError(text: string) {
    Text(text)
      .fontSize(Type.caption1)
      .fontColor(theme.c.red)
      .padding({ left: 4 })
      .width('100%')
  }

  /** 服务器地址框：前面服务器图标，后面扫码按钮与 i。 */
  @Builder
  serverField() {
    Row({ space: 10 }) {
      Icon({ d: Lucide.server, iconSize: 19, color: theme.c.secondaryLabel })
      TextInput({ text: this.server, placeholder: t('login_server_placeholder') })
        .type(InputType.URL)
        .fontSize(Type.callout)
        .fontFamily('monospace')
        .fontColor(theme.c.label)
        .placeholderColor(theme.c.tertiaryLabel)
        .backgroundColor(Color.Transparent)
        .caretColor(theme.c.accent)
        .padding(0)
        .layoutWeight(1)
        .height(48)
        .enterKeyType(EnterKeyType.Next)
        .onChange((v: string) => { this.server = v.trim(); })
      Row() {
        CircleIconButton({
          icon: Lucide.scanQrCode, buttonSize: 34, glyphSize: 21, tint: theme.c.accent, bgColor: Color.Transparent,
          onTap: () => this.openScan()
        })
          .accessibilityText(t('login_scan'))
        InfoButton({ text: t('login_server_info') })
      }
    }
    .padding({ left: 14, right: 4 })
    .height(50)
    .width('100%')
    .borderRadius(14)
    .backgroundColor(theme.c.tertiaryFill)
    .border({ width: this.serverInvalid() ? 1 : 0, color: theme.c.red, radius: 14 })
  }

  @Builder
  credentials() {
    Column({ space: 6 }) {
      this.serverField()
      if (this.serverInvalid()) {
        this.smallError(t('login_server_invalid'))
      }
    }
    .width('100%')
    Field({ text: this.username, placeholder: t('login_username'), icon: Lucide.user, onChange: (v: string) => { this.username = v; } })
    Field({
      text: this.password,
      placeholder: t('login_password'),
      icon: Lucide.lock,
      secure: true,
      onChange: (v: string) => { this.password = v; },
      onSubmit: () => { this.submit(); }
    })
    IosButton({ text: t('login_sign_in'), active: this.canSubmit() || this.busy, loading: this.busy, onTap: () => { this.submit(); } })
      .margin({ top: 4 })
  }

  @Builder
  totpStep() {
    Row({ space: 10 }) {
      Icon({ d: Lucide.shieldCheck, iconSize: 19, color: theme.c.secondaryLabel })
      TextInput({ text: this.totp, placeholder: t('login_totp_code') })
        .type(InputType.Number)
        .maxLength(6)
        .fontSize(Type.title2)
        .fontFamily('monospace')
        .letterSpacing(6)
        .textAlign(TextAlign.Center)
        .fontColor(theme.c.label)
        .placeholderColor(theme.c.tertiaryLabel)
        .placeholderFont({ size: Type.body })
        .backgroundColor(Color.Transparent)
        .caretColor(theme.c.accent)
        .padding(0)
        .layoutWeight(1)
        .height(48)
        .defaultFocus(true)
        .onChange((v: string) => {
          this.totp = v.replace(new RegExp('[^0-9]', 'g'), '').substring(0, 6);
          // 输满 6 位自动提交
          if (this.totp.length === 6 && !this.busy) {
            this.submit();
          }
        })
        .onSubmit(() => { this.submit(); })
      Blank().width(19)
    }
    .padding({ left: 14, right: 10 })
    .height(50)
    .width('100%')
    .borderRadius(14)
    .backgroundColor(theme.c.tertiaryFill)
    IosButton({ text: t('login_totp_verify'), active: this.canSubmit() || this.busy, loading: this.busy, onTap: () => { this.submit(); } })
      .margin({ top: 4 })
    this.backLink()
  }

  @Builder
  changeStep() {
    Column({ space: 6 }) {
      Field({ text: this.newPassword, placeholder: t('login_change_new'), icon: Lucide.lock, secure: true, onChange: (v: string) => { this.newPassword = v; } })
      if (this.newPassword.length > 0 && this.newPassword.length < 8) {
        this.smallError(t('password_too_short'))
      }
    }
    .width('100%')
    Column({ space: 6 }) {
      Field({
        text: this.confirm, placeholder: t('login_change_confirm'), icon: Lucide.lock, secure: true,
        onChange: (v: string) => { this.confirm = v; },
        onSubmit: () => { this.submit(); }
      })
      if (this.confirm.length > 0 && this.confirm !== this.newPassword) {
        this.smallError(t('password_mismatch'))
      }
    }
    .width('100%')
    IosButton({ text: t('login_change_submit'), active: this.canSubmit() || this.busy, loading: this.busy, onTap: () => { this.submit(); } })
      .margin({ top: 4 })
    this.backLink()
  }

  @Builder
  backLink() {
    IosButton({
      text: t('back'), buttonStyle: ButtonStyle.PLAIN, icon: Glyphs.chevronLeft, fullWidth: 1,
      onTap: () => this.back()
    })
  }

  build() {
    Scroll() {
      Column() {
        Column() {
          Image($r('app.media.app_icon'))
            .width(76)
            .height(76)
            .borderRadius(20)
            .shadow({ radius: 14, color: '#40000000', offsetY: 4 })
          Text(t('app_name'))
            .fontSize(Type.largeTitle)
            .fontWeight(FontWeight.Bold)
            .fontColor(theme.c.label)
            .margin({ top: 14 })
          Row() {
            Text(this.stepTitle()).fontSize(Type.headline).fontWeight(FontWeight.Medium).fontColor(theme.c.secondaryLabel)
            if (this.step === Step.TOTP) {
              InfoButton({ text: t('login_totp_info') })
            } else if (this.step === Step.CHANGE) {
              InfoButton({ text: t('login_change_info') })
            }
          }
          .margin({ top: 4 })

          Column({ space: 12 }) {
            if (this.step === Step.FORM) {
              this.credentials()
            } else if (this.step === Step.TOTP) {
              this.totpStep()
            } else {
              this.changeStep()
            }
            if (this.error.length > 0) {
              Row({ space: 8 }) {
                Icon({ d: Lucide.triangleAlert, iconSize: 17, color: theme.c.red })
                  .margin({ top: 1 })
                Text(this.error).fontSize(Type.callout).fontColor(theme.c.red).layoutWeight(1)
              }
              .alignItems(VerticalAlign.Top)
              .width('100%')
            }
          }
          .padding(20)
          .borderRadius(26)
          .backgroundColor(theme.c.cell)
          .margin({ top: 26 })
        }
        .width('100%')
        .constraintSize({ maxWidth: 440 })
        .padding({ left: 22, right: 22, top: 40, bottom: 40 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .height('100%')
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
    .backgroundColor(theme.c.groupedBackground)
    .bindContentCover(this.scanning, this.scanCover(), {
      modalTransition: ModalTransition.DEFAULT,
      backgroundColor: Color.Black,
      onDisappear: () => { this.scanning = false; }
    })
  }
}
