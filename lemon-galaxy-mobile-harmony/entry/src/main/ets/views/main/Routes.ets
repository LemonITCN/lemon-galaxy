import { app } from '../../model/AppModel';
import { Route, RouteName } from '../../model/Navigator';
import { RemoteSession, SessionItem } from '../../model/Sessions';
import { RemoteView } from '../remote/RemoteView';
import { remoteControllerFor } from '../remote/RemoteController';
import { TerminalScreen } from '../terminal/TerminalScreen';
import { SettingsPageRoute, LicensesRoute } from '../settings/SettingsRoot';
import { QrScanRoute, QrConfirmRoute } from '../qr/QrRoutes';
import { FilesRoute } from '../files/FilesView';
import { FileEditorRoute } from '../files/FileEditor';
import { TransfersRoute } from '../files/TransfersView';
import { EditEntryRoute } from '../editor/EntryEditor';
import { VaultRoute } from '../vault/VaultPages';

/**
 * 路由分发（安卓 ui/app/Routes.kt 的 RouteContent）：一个路由画成哪一页。
 * showBack：手机上恒为真；平板右栏里栈只有一页时为假（EditEntry / FileEditor / Licenses 例外，见 MainView）。
 * 各组做好页面后只改这里自己那一行（把占位换成真页面）。
 */
@ComponentV2
export struct RouteContent {
  @Param @Require route: Route;
  @Param showBack: boolean = true;

  build() {
    if (this.route.is(RouteName.TERMINAL)) {
      TerminalRoute({ route: this.route, showBack: this.showBack })
    } else if (this.route.is(RouteName.REMOTE)) {
      RemoteRoute({ route: this.route })
    } else if (this.route.is(RouteName.FILES)) {
      FilesRoute({ route: this.route, showBack: this.showBack })
    } else if (this.route.is(RouteName.FILE_EDITOR)) {
      FileEditorRoute({ route: this.route, showBack: this.showBack })
    } else if (this.route.is(RouteName.EDIT_ENTRY)) {
      EditEntryRoute({ route: this.route, showBack: this.showBack })
    } else if (this.route.is(RouteName.VAULT)) {
      VaultRoute({ route: this.route, showBack: this.showBack })
    } else if (this.route.is(RouteName.TRANSFERS)) {
      TransfersRoute({ showBack: this.showBack })
    } else if (this.route.is(RouteName.LICENSES)) {
      LicensesRoute()
    } else if (this.route.is(RouteName.SETTINGS)) {
      SettingsPageRoute({ page: this.route.page, showBack: this.showBack })
    } else if (this.route.is(RouteName.QR_SCAN)) {
      QrScanRoute()
    } else if (this.route.is(RouteName.QR_CONFIRM)) {
      QrConfirmRoute({ showBack: this.showBack, route: this.route })
    }
  }
}

function remoteOf(route: Route): RemoteSession | null {
  const it = app.sessions.items.find((x: SessionItem) => x.remote !== null && x.remote.deviceId === route.deviceId);
  return it?.remote ?? null;
}

/**
 * Terminal(target)：终端页（安卓 TerminalRoute）。显示 Sessions 的当前终端标签（全局多标签），返回 = 出栈（会话在后台保持）；
 * 标签全关掉后页面由 Navigator.sessionsChanged 出栈。
 */
@ComponentV2
export struct TerminalRoute {
  @Param @Require route: Route;
  @Param showBack: boolean = true;

  build() {
    TerminalScreen({ showBack: this.showBack })
  }
}

/**
 * Remote(deviceId)：远程桌面（安卓 RemoteRoute），全屏路由。画面与工具在 RemoteController（按会话 id 对应，离开不断开）；
 * 「收起」= 出栈，「断开」= 关掉会话（页面随之出栈）。
 */
@ComponentV2
export struct RemoteRoute {
  @Param @Require route: Route;

  build() {
    Stack() {
      if (remoteOf(this.route) !== null) {
        RemoteView({ ctl: remoteControllerFor(remoteOf(this.route)!, app), route: this.route })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
  }
}
