import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/** 远程画面画质档位：码率与帧率上限（与安卓 VideoQuality 一致）。 */
export class Quality {
  key: string;
  label: string;
  kbps: number;
  fps: number;

  constructor(key: string, label: string, kbps: number, fps: number) {
    this.key = key;
    this.label = label;
    this.kbps = kbps;
    this.fps = fps;
  }
}

export const QUALITIES: Quality[] = [
  new Quality('auto', 'quality_auto', 0, 60),
  new Quality('smooth', 'quality_smooth', 2000, 30),
  new Quality('balanced', 'quality_balanced', 6000, 60),
  new Quality('hd', 'quality_hd', 12000, 60),
  new Quality('ultra', 'quality_ultra', 30000, 60),
];

export function qualityOf(key: string): Quality {
  for (const q of QUALITIES) {
    if (q.key === key) {
      return q;
    }
  }
  return QUALITIES[0];
}

/**
 * 界面偏好（本机）。改了立即写盘；主题、语言由 AppModel 应用到系统。
 * 键名与安卓 AppSettings 相同，方便以后做偏好同步。
 */
@ObservedV2
export class Prefs {
  @Trace themeMode: string = 'system';
  @Trace palette: string = 'galaxy';
  @Trace terminalTheme: string = 'lemon-dark';
  @Trace terminalFontSize: number = 14;
  @Trace terminalInputBox: boolean = false;
  @Trace askResumeTerminal: boolean = true;
  @Trace appLock: boolean = false;
  @Trace defaultQuality: string = 'auto';
  @Trace remoteMouseMode: boolean = true;
  /** '' 跟随系统、zh-Hans、en */
  @Trace language: string = '';
  @Trace lastServer: string = '';
  @Trace lastUsername: string = '';
  /** 申请过相机 / 麦克风权限（之后仍没授权，只能去系统设置里开；安卓 cameraAsked / micAsked） */
  @Trace cameraAsked: boolean = false;
  @Trace micAsked: boolean = false;

  private store: preferences.Preferences | null = null;

  static readonly FONT_MIN: number = 8;
  static readonly FONT_MAX: number = 28;

  load(context: common.Context): void {
    this.store = preferences.getPreferencesSync(context, { name: 'prefs' } as preferences.Options);
    const s = this.store;
    this.themeMode = s.getSync('theme_mode', 'system') as string;
    this.palette = s.getSync('palette', 'galaxy') as string;
    this.terminalTheme = s.getSync('terminal_theme', 'lemon-dark') as string;
    this.terminalFontSize = s.getSync('terminal_font_size', 14) as number;
    this.terminalInputBox = s.getSync('terminal_input_box', false) as boolean;
    this.askResumeTerminal = s.getSync('ask_resume_terminal', true) as boolean;
    this.appLock = s.getSync('app_lock', false) as boolean;
    this.defaultQuality = s.getSync('default_quality', 'auto') as string;
    this.remoteMouseMode = (s.getSync('remote_input_mode', 'mouse') as string) !== 'touch';
    this.language = s.getSync('language', '') as string;
    this.lastServer = s.getSync('last_server', '') as string;
    this.lastUsername = s.getSync('last_username', '') as string;
    this.cameraAsked = s.getSync('camera_asked', false) as boolean;
    this.micAsked = s.getSync('mic_asked', false) as boolean;
  }

  private put(key: string, value: preferences.ValueType): void {
    if (this.store === null) {
      return;
    }
    this.store.putSync(key, value);
    this.store.flush();
  }

  setThemeMode(v: string): void { this.themeMode = v; this.put('theme_mode', v); }
  setPalette(v: string): void { this.palette = v; this.put('palette', v); }
  setTerminalTheme(v: string): void { this.terminalTheme = v; this.put('terminal_theme', v); }
  setTerminalFontSize(v: number): void {
    const n = Math.round(Math.min(Prefs.FONT_MAX, Math.max(Prefs.FONT_MIN, v)));
    this.terminalFontSize = n;
    this.put('terminal_font_size', n);
  }
  setTerminalInputBox(v: boolean): void { this.terminalInputBox = v; this.put('terminal_input_box', v); }
  setAskResumeTerminal(v: boolean): void { this.askResumeTerminal = v; this.put('ask_resume_terminal', v); }
  setAppLock(v: boolean): void { this.appLock = v; this.put('app_lock', v); }
  setDefaultQuality(v: string): void { this.defaultQuality = v; this.put('default_quality', v); }
  setRemoteMouseMode(v: boolean): void { this.remoteMouseMode = v; this.put('remote_input_mode', v ? 'mouse' : 'touch'); }
  setLanguage(v: string): void { this.language = v; this.put('language', v); }
  setCameraAsked(v: boolean): void { this.cameraAsked = v; this.put('camera_asked', v); }
  setMicAsked(v: boolean): void { this.micAsked = v; this.put('mic_asked', v); }
  setLastLogin(server: string, username: string): void {
    this.lastServer = server;
    this.lastUsername = username;
    this.put('last_server', server);
    this.put('last_username', username);
  }
}

export const prefs: Prefs = new Prefs();
