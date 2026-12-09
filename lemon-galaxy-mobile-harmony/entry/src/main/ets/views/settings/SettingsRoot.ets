import { TotpAuthenticatorJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, RouteName, settingsPageOf } from '../../model/Navigator';
import { t } from '../../core/I18n';
import { SettingsHome } from './SettingsHome';
import {
  SettingsHost, AccountPage, AppearancePage, TerminalPage, LanguagePage, RemotePage, PrivacyPage, AboutPage, LicensesPage
} from './SettingsPages';
import { TotpAddSheet, TotpCodeSheet, ChangePasswordSheet } from './TwoFactor';
import { ConfirmDialog, iosAlertOptions, iosSheetOptions } from '../../components/Dialogs';

/** 面板状态（宿主与面板宿主共用，全局一份）。 */
@ObservedV2
class SettingsSheetState {
  @Trace sheet: string = '';
  @Trace show: boolean = false;
  @Trace auth: TotpAuthenticatorJs | null = null;
  @Trace wasOn: boolean = false;
  /** 退出登录确认框 */
  @Trace logout: boolean = false;

  openSheet(kind: string, auth: TotpAuthenticatorJs | null): void {
    this.sheet = kind;
    this.auth = auth;
    this.show = true;
  }
}

const sheets: SettingsSheetState = new SettingsSheetState();

/**
 * 打开设置二级页（安卓 SettingsHost.onOpen）：手机上压栈；平板右栏换成这一页（清栈，不叠在别的页面上）。
 */
export function openSettingsPage(page: string): void {
  const r = Route.settings(settingsPageOf(page));
  if (app.wide) {
    app.nav.show(r);
  } else {
    app.nav.push(r);
  }
}

/** 设置首页与二级页共用的操作：返回 / 打开走路由，修改密码与两步验证弹面板（SettingsSheetHost 里弹）。 */
class HostImpl implements SettingsHost {
  back(): void {
    app.nav.back();
  }

  open(page: string): void {
    if (page === 'licenses') {
      app.nav.push(Route.licenses());
    } else {
      openSettingsPage(page);
    }
  }

  changePassword(): void {
    sheets.openSheet('password', null);
  }

  totpAdd(): void {
    sheets.wasOn = app.totpOn();
    sheets.openSheet('totpAdd', null);
  }

  totpRemove(a: TotpAuthenticatorJs): void {
    sheets.openSheet('totpCode', a);
  }

  totpDisable(): void {
    sheets.openSheet('totpCode', null);
  }

  logout(): void {
    sheets.logout = true;
  }
}

export const settingsHost: SettingsHost = new HostImpl();

/**
 * 设置标签首页（手机整页、平板中栏）。平板上高亮右栏正在显示的二级页（栈里最后一个设置页；栈空时是默认的「账号与安全」）。
 */
@ComponentV2
export struct SettingsRoot {
  private selected(): string {
    if (!app.wide) {
      return '';
    }
    const stack = app.nav.stack;
    for (let i = stack.length - 1; i >= 0; i--) {
      if (stack[i].is(RouteName.SETTINGS)) {
        return stack[i].page;
      }
    }
    return stack.length === 0 ? 'account' : '';
  }

  build() {
    SettingsHome({
      selected: this.selected(),
      bottomInset: app.wide ? 0 : 90,
      onOpen: (p: string) => openSettingsPage(p)
    })
  }
}

/** 设置的二级页路由（Settings(page)）：手机压栈打开（带返回），平板显示在右栏。 */
@ComponentV2
export struct SettingsPageRoute {
  @Param @Require page: string;
  @Param showBack: boolean = true;

  build() {
    if (this.page === 'account') {
      AccountPage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'appearance') {
      AppearancePage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'terminal') {
      TerminalPage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'language') {
      LanguagePage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'remote') {
      RemotePage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'privacy') {
      PrivacyPage({ host: settingsHost, showBack: this.showBack })
    } else if (this.page === 'about') {
      AboutPage({ host: settingsHost, showBack: this.showBack })
    }
  }
}

/** 开源许可路由（Licenses）。 */
@ComponentV2
export struct LicensesRoute {
  build() {
    LicensesPage({ host: settingsHost })
  }
}

/** 修改密码、两步验证的面板与退出登录确认框的宿主：MainView 根上放一个，设置首页与各二级页共用。 */
@ComponentV2
export struct SettingsSheetHost {
  @Builder
  sheetContent() {
    Column() {
      if (sheets.sheet === 'password') {
        ChangePasswordSheet({ onDone: () => { sheets.show = false; } })
      } else if (sheets.sheet === 'totpAdd') {
        TotpAddSheet({ wasOn: sheets.wasOn, onDone: () => { sheets.show = false; } })
      } else if (sheets.sheet === 'totpCode') {
        TotpCodeSheet({ auth: sheets.auth, isLast: app.totp.items.length <= 1, onDone: () => { sheets.show = false; } })
      }
    }
    .width('100%')
  }

  @Builder
  logoutAlert() {
    ConfirmDialog({
      alertTitle: t('settings_logout'),
      message: t('logout_message'),
      confirmText: t('settings_logout'),
      destructive: true,
      onConfirm: () => {
        sheets.logout = false;
        app.nav.reset();
        app.logout();
      },
      onDismiss: () => { sheets.logout = false; }
    })
  }

  build() {
    Stack() {
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindSheet(sheets.show, this.sheetContent(), iosSheetOptions(() => { sheets.show = false; }))
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindContentCover(sheets.logout, this.logoutAlert(), iosAlertOptions(() => { sheets.logout = false; }))
    }
    .width('100%')
    .height(0)
    .hitTestBehavior(HitTestMode.None)
  }
}
