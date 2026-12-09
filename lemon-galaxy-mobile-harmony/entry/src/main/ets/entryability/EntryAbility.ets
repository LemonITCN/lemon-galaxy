import { AbilityConstant, Configuration, ConfigurationConstant, UIAbility, Want } from '@kit.AbilityKit';
import { display, window, KeyboardAvoidMode } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { app } from '../model/AppModel';
import { prefs } from '../model/Prefs';
import { transfers } from '../model/Transfers';
import { theme, Density } from '../theme/Theme';
import { i18nState } from '../core/I18n';

const TAG = 'LemonGalaxy';

export default class EntryAbility extends UIAbility {
  private backgroundAt: number = 0;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    try {
      Density.value = display.getDefaultDisplaySync().densityPixels;
    } catch (e) {
      Density.value = 2;
    }
    theme.dark = this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    app.init(this.context);
    // 传输列表不持久化：上次下到应用里、还没导出的文件已经没有入口，启动时清掉
    transfers.purgeStale();
    this.applyLaunchOptions(want);
  }

  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.applyLaunchOptions(want);
  }

  /** 开发用启动参数：--pb lg.phone true 用手机尺寸框显示（平板上核对手机布局）。 */
  private applyLaunchOptions(want: Want): void {
    const phone = want.parameters?.['lg.phone'];
    if (typeof phone === 'boolean') {
      app.phoneFrame = phone;
      app.applyFrame();
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(0x4c47, TAG, 'loadContent failed %{public}d', err.code);
        return;
      }
      // 键盘弹出时页面缩高（不整体上推）：终端、远程桌面的键条贴着键盘，内容重排
      try {
        windowStage.getMainWindowSync().getUIContext().setKeyboardAvoidMode(KeyboardAvoidMode.RESIZE);
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'keyboard avoid mode failed');
      }
    });
    windowStage.getMainWindow().then((win: window.Window) => {
      app.window = win;
      const rect = win.getWindowProperties().windowRect;
      app.setWindowSize(px2vp(rect.width), px2vp(rect.height));
      win.on('windowSizeChange', (size: window.Size) => {
        app.setWindowSize(px2vp(size.width), px2vp(size.height));
      });
      app.applySystemBars();
    });
  }

  onConfigurationUpdate(config: Configuration): void {
    const dark = config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    if (dark !== theme.dark) {
      theme.dark = dark;
      app.applySystemBars();
    }
    i18nState.bump();
  }

  onForeground(): void {
    // 应用锁：从后台回来要先解锁（离开不到 2 秒的不算，比如系统弹框）；只在已登录时上锁
    if (prefs.appLock && app.signedIn && this.backgroundAt > 0 && Date.now() - this.backgroundAt > 2000) {
      app.locked = true;
    }
    this.backgroundAt = 0;
  }

  onBackground(): void {
    this.backgroundAt = Date.now();
  }
}
