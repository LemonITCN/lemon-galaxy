import { promptAction } from '@kit.ArkUI';
import { TotpAuthenticatorJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme } from '../../theme/Theme';
import { t } from '../../core/I18n';
import { SettingsHome } from './SettingsHome';
import {
  SettingsHost, AccountPage, AppearancePage, TerminalPage, LanguagePage, RemotePage, AiPage, PrivacyPage, AboutPage, LicensesPage
} from './SettingsPages';
import { TotpAddSheet, TotpCodeSheet, ChangePasswordSheet } from './TwoFactor';

class HostImpl implements SettingsHost {
  private root: SettingsRootState;

  constructor(root: SettingsRootState) {
    this.root = root;
  }

  back(): void {
    const p = app.settingsPage;
    app.settingsPage = p === 'licenses' ? (app.wide ? 'about' : app.settingsParent) : '';
  }

  open(page: string): void {
    app.settingsParent = app.settingsPage;
    app.settingsPage = page;
  }

  changePassword(): void {
    this.root.openSheet('password', null);
  }

  totpAdd(): void {
    this.root.wasOn = app.totpOn();
    this.root.openSheet('totpAdd', null);
  }

  totpRemove(a: TotpAuthenticatorJs): void {
    this.root.openSheet('totpCode', a);
  }

  totpDisable(): void {
    this.root.openSheet('totpCode', null);
  }

  logout(): void {
    promptAction.showDialog({
      title: t('settings_logout'),
      message: t('logout_message'),
      buttons: [
        { text: t('cancel'), color: theme.c.accent },
        { text: t('settings_logout'), color: theme.c.red },
      ]
    }).then((r: promptAction.ShowDialogSuccessResponse) => {
      if (r.index === 1) {
        app.settingsPage = '';
        app.logout();
      }
    }).catch(() => {});
  }
}

/** 面板状态（宿主与界面共用）。 */
@ObservedV2
class SettingsRootState {
  @Trace sheet: string = '';
  @Trace show: boolean = false;
  @Trace auth: TotpAuthenticatorJs | null = null;
  @Trace wasOn: boolean = false;

  openSheet(kind: string, auth: TotpAuthenticatorJs | null): void {
    this.sheet = kind;
    this.auth = auth;
    this.show = true;
  }
}

/**
 * 设置：首页 + 二级页。手机上点行压栈（返回键 / 侧滑返回回到首页）；平板左边 380 是首页列表（当前项高亮），
 * 右边是二级页，没选时显示「账号与安全」。修改密码、两步验证的面板在这里统一弹出。
 */
@ComponentV2
export struct SettingsRoot {
  @Local st: SettingsRootState = new SettingsRootState();
  private host: HostImpl = new HostImpl(this.st);

  aboutToAppear(): void {
    this.host = new HostImpl(this.st);
  }

  /** 当前显示的二级页（平板没选时是账号与安全）。@Builder 的按值参数变了不会重画，所以在构建里直接读。 */
  private current(): string {
    return app.settingsPage.length > 0 ? app.settingsPage : 'account';
  }

  private showBack(): boolean {
    return !app.wide || app.settingsPage === 'licenses';
  }

  @Builder
  page() {
    if (this.current() === 'account') {
      AccountPage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'appearance') {
      AppearancePage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'terminal') {
      TerminalPage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'language') {
      LanguagePage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'remote') {
      RemotePage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'ai') {
      AiPage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'privacy') {
      PrivacyPage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'about') {
      AboutPage({ host: this.host, showBack: this.showBack() })
    } else if (this.current() === 'licenses') {
      LicensesPage({ host: this.host })
    }
  }

  @Builder
  sheetContent() {
    Column() {
      if (this.st.sheet === 'password') {
        ChangePasswordSheet({ onDone: () => { this.st.show = false; } })
      } else if (this.st.sheet === 'totpAdd') {
        TotpAddSheet({ wasOn: this.st.wasOn, onDone: () => { this.st.show = false; } })
      } else if (this.st.sheet === 'totpCode') {
        TotpCodeSheet({ auth: this.st.auth, isLast: app.totp.items.length <= 1, onDone: () => { this.st.show = false; } })
      }
    }
    .width('100%')
  }

  private openFromHome(page: string): void {
    app.settingsParent = '';
    app.settingsPage = page;
  }

  build() {
    Stack() {
      if (app.wide) {
        Row() {
          Column() {
            SettingsHome({
              selected: app.settingsPage.length > 0 && app.settingsPage !== 'licenses' ? app.settingsPage : (app.settingsPage === 'licenses' ? 'about' : 'account'),
              onOpen: (p: string) => this.openFromHome(p),
              onTurnOnTotp: () => this.host.totpAdd()
            })
          }
          .width(380)
          .height('100%')
          Divider().vertical(true).strokeWidth(0.5).color(theme.c.opaqueSeparator)
          Column() {
            this.page()
          }
          .layoutWeight(1)
          .height('100%')
        }
        .width('100%')
        .height('100%')
      } else {
        SettingsHome({
          bottomInset: 90,
          onOpen: (p: string) => this.openFromHome(p),
          onTurnOnTotp: () => this.host.totpAdd()
        })
        if (app.settingsPage.length > 0) {
          Column() {
            this.page()
          }
          .width('100%')
          .height('100%')
          .transition(TransitionEffect.move(TransitionEdge.END).animation({ duration: 320, curve: Curve.FastOutSlowIn }))
        }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
    .bindSheet(this.st.show, this.sheetContent(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      backgroundColor: theme.c.groupedBackground,
      onDisappear: () => { this.st.show = false; }
    })
  }
}
