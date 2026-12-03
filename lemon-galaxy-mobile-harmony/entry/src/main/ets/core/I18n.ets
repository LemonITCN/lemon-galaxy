import { common } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';

/**
 * 文案：资源名与安卓端 strings.xml 相同（scripts/sync-strings.py 生成）。
 * 用 t('settings_title') 取当前语言的文字；改语言后 version 变化，读过文案的界面自动重画。
 */
@ObservedV2
export class I18nState {
  @Trace version: number = 0;
  context: common.Context | null = null;

  bump(): void {
    this.version++;
  }
}

export const i18nState: I18nState = new I18nState();

export function t(name: string, ...args: (string | number)[]): string {
  // 读一下 version：改语言时界面跟着重画
  const v = i18nState.version;
  const ctx = i18nState.context;
  if (ctx === null || v < 0) {
    return name;
  }
  try {
    if (args.length === 0) {
      return ctx.resourceManager.getStringByNameSync(name);
    }
    return ctx.resourceManager.getStringByNameSync(name, ...args);
  } catch (e) {
    return name;
  }
}

/** 当前界面语言是不是中文（内核错误文字跟着它）。 */
export function isChinese(): boolean {
  const lang = i18n.System.getAppPreferredLanguage();
  return lang.startsWith('zh');
}
