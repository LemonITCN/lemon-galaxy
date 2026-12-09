import { app, AppModel } from '../model/AppModel';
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
    if (!app.signedIn) {
      return false;
    }
    // 接续面板开着：收起
    if (app.nav.resume !== null) {
      app.nav.resume = null;
      return true;
    }
    // 页面栈：先问栈顶页面的返回钩子（收面板、未保存确认），没处理再出栈（栈空交给系统，退到后台）
    return app.nav.back();
  }
}
