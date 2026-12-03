import { app, AppModel, Tab } from '../model/AppModel';
import { theme } from '../theme/Theme';
import { LoginView } from '../views/login/LoginView';
import { MainView } from '../views/main/MainView';
import { ToastHost, LockView } from '../components/Feedback';
import { PromptHost } from '../views/main/PromptHost';

/** 应用根：登录 / 主界面切换、提示条、应用锁、SSH 询问。 */
@Entry
@ComponentV2
struct Index {
  build() {
    if (app.phoneFrame) {
      Stack() {
        Stack() {
          this.content()
        }
        .width(AppModel.PHONE_W)
        .height(AppModel.PHONE_H)
        .clip(true)
        .borderRadius(40)
        .border({ width: 1, color: '#55888888' })
      }
      .width('100%')
      .height('100%')
      .backgroundColor('#1F1F1F')
    } else {
      this.content()
    }
  }

  @Builder
  content() {
    Stack({ alignContent: Alignment.Top }) {
      if (!app.restored) {
        Column().width('100%').height('100%')
      } else if (!app.signedIn) {
        LoginView()
      } else {
        MainView()
      }
      PromptHost()
      ToastHost()
      if (app.locked) {
        LockView()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }

  onBackPress(): boolean | void {
    // 会话全屏层开着：收起（会话在后台保持）
    if (app.sessions.shown) {
      app.sessions.shown = false;
      return true;
    }
    // 设置二级页：返回上一页
    if (app.signedIn && app.tab === Tab.SETTINGS && app.settingsPage.length > 0 && (!app.wide || app.settingsPage === 'licenses')) {
      app.settingsPage = app.settingsPage === 'licenses' ? (app.wide ? 'about' : app.settingsParent) : '';
      return true;
    }
    return false;
  }
}
