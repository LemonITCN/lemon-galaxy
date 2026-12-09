import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { asset } from '@kit.AssetStoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { bundleManager } from '@kit.AbilityKit';
import { i18n } from '@kit.LocalizationKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import galaxy from 'libgalaxy.so';
import { Client, DeviceJs, ServerJs, UserJs, VaultJs, Peer, SshPeer, TotpAuthenticatorJs } from 'libgalaxy.so';
import { ClientEvent, coreError, errorText, PromptEvent } from '../core/Core';
import { i18nState, t } from '../core/I18n';
import { prefs } from './Prefs';
import { theme } from '../theme/Theme';
import { Connector, Sessions } from './Sessions';
import { LocalUpgrade, UpStage, UpgradeEvent, UPGRADE_DONE_SHOWN_MS } from './Upgrade';

const TAG = 'LemonGalaxy';

export class ToastItem {
  id: number;
  text: string;
  error: boolean;

  constructor(id: number, text: string, error: boolean) {
    this.id = id;
    this.text = text;
    this.error = error;
  }
}

/** 两步验证验证器列表的读取状态（与安卓 TotpListState 一致）。 */
@ObservedV2
export class TotpState {
  @Trace loading: boolean = true;
  @Trace error: string = '';
  @Trace items: TotpAuthenticatorJs[] = [];
  @Trace loaded: boolean = false;
}

export enum Tab {
  HOSTS = 0,
  SETTINGS = 1
}

/** 应用的全局状态：账号、设备、加密库、会话、提示条、应用锁。 */
@ObservedV2
export class AppModel implements Connector {
  @Trace restored: boolean = false;
  @Trace signedIn: boolean = false;
  @Trace user: UserJs | null = null;
  @Trace server: ServerJs | null = null;
  @Trace clientState: string = 'loggedOut';
  @Trace devices: DeviceJs[] = [];
  @Trace vault: VaultJs | null = null;
  @Trace totp: TotpState = new TotpState();
  @Trace toast: ToastItem | null = null;
  @Trace locked: boolean = false;
  @Trace tab: number = Tab.HOSTS;
  @Trace prompt: PromptEvent | null = null;
  /** 窗口宽度（vp），决定手机布局还是平板分栏 */
  @Trace windowWidth: number = 400;
  @Trace windowHeight: number = 800;
  @Trace appVersion: string = '';
  /** 设置里打开的二级页（'' 为首页；手机上压栈显示、平板在右栏） */
  @Trace settingsPage: string = '';
  /** 二级页的上一页（关于 → 开源许可） */
  settingsParent: string = '';

  /** 手机上打开了二级页：底部标签栏让开 */
  get hideTabBar(): boolean {
    return !this.wide && this.tab === Tab.SETTINGS && this.settingsPage.length > 0;
  }
  sessions: Sessions = new Sessions();
  /** 本机发起的远程升级（按设备记，关掉详情再打开还在；退出登录清掉） */
  @Trace upgrades: Map<string, LocalUpgrade> = new Map();

  client: Client | null = null;
  window: window.Window | null = null;
  context: common.UIAbilityContext | null = null;
  private toastQueue: ToastItem[] = [];
  private toastSeq: number = 0;
  private toastTimer: number = -1;
  private peers: Map<string, Peer> = new Map();
  private lastTotpRefresh: number = 0;

  get wide(): boolean {
    return this.windowWidth >= 840 || (this.windowWidth >= 600 && this.windowWidth > this.windowHeight);
  }

  // ---------------- 启动 ----------------

  init(context: common.UIAbilityContext): void {
    this.context = context;
    i18nState.context = context;
    this.sessions.connector = this;
    prefs.load(context);
    theme.paletteKey = prefs.palette;
    this.applyThemeMode();
    try {
      const info = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT);
      this.appVersion = info.versionName;
    } catch (e) {
      this.appVersion = '0.1.0';
    }
    galaxy.coreInit({
      dataDir: context.filesDir + '/core',
      cacheDir: context.cacheDir + '/core',
      appVersion: this.appVersion,
      osVersion: deviceInfo.osFullName,
      hostname: deviceInfo.marketName.length > 0 ? deviceInfo.marketName : deviceInfo.productModel,
      locale: i18n.System.getAppPreferredLanguage(),
      debug: false
    });
    galaxy.setPromptHandler((json: string) => {
      this.prompt = JSON.parse(json) as PromptEvent;
    });
    try {
      this.client = new galaxy.Client(context.filesDir + '/secure', storeKey(), (json: string) => this.onClientEvent(json));
    } catch (e) {
      hilog.error(0x4c47, TAG, 'client init failed: %{public}s', errorText(e));
      this.showToast(errorText(e), true);
      this.restored = true;
      return;
    }
    this.locked = prefs.appLock;
    // 读本地会话并解密：放到下一轮，先把启动画面画出来
    setTimeout(() => {
      const c = this.client;
      if (c !== null && c.restore()) {
        this.afterSignIn();
      }
      this.restored = true;
    }, 0);
  }

  private onClientEvent(json: string): void {
    const ev = JSON.parse(json) as ClientEvent;
    switch (ev.type) {
      case 'state':
        this.clientState = ev.state ?? 'offline';
        if (this.clientState === 'online') {
          this.refreshAccount();
        }
        break;
      case 'devices':
        this.reloadDevices();
        break;
      case 'vault':
        this.reloadVault();
        break;
      case 'revoked':
        this.showToast(t('session_revoked'), true);
        this.resetAfterSignOut();
        break;
      default:
        break;
    }
  }

  private afterSignIn(): void {
    const c = this.client;
    if (c === null) {
      return;
    }
    this.signedIn = true;
    this.refreshAccount();
    this.clientState = c.state();
    this.reloadDevices();
    this.reloadVault();
    c.refreshDevices().catch((e: Object) => hilog.warn(0x4c47, TAG, 'refresh devices: %{public}s', errorText(e)));
  }

  refreshAccount(): void {
    const c = this.client;
    if (c === null) {
      return;
    }
    this.user = c.currentUser();
    this.server = c.server();
  }

  reloadDevices(): void {
    const c = this.client;
    if (c !== null) {
      this.devices = c.devices();
    }
  }

  reloadVault(): void {
    const c = this.client;
    if (c !== null) {
      this.vault = c.vault();
    }
  }

  async refreshDevices(): Promise<void> {
    const c = this.client;
    if (c === null) {
      return;
    }
    try {
      await c.refreshDevices();
    } catch (e) {
      this.showToast(errorText(e), true);
    }
    this.reloadDevices();
  }

  // ---------------- 登录 ----------------

  /** 返回 success / needTotp / mustChangePassword；失败抛 CoreError。 */
  async login(server: string, username: string, password: string, totp: string | null): Promise<string> {
    const c = this.client;
    if (c === null) {
      throw new Error(t('error_generic'));
    }
    const r = await c.login(server, username, password, totp);
    if (r === 'success') {
      prefs.setLastLogin(server, username);
      this.afterSignIn();
    }
    return r;
  }

  async completeFirstLogin(server: string, username: string, newPassword: string): Promise<void> {
    const c = this.client;
    if (c === null) {
      return;
    }
    await c.completeFirstLogin(newPassword);
    prefs.setLastLogin(server, username);
    this.afterSignIn();
  }

  async logout(): Promise<void> {
    this.sessions.closeAll();
    for (const p of this.peers.values()) {
      p.disconnect();
    }
    this.peers.clear();
    const c = this.client;
    if (c !== null) {
      try {
        await c.logout();
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'logout: %{public}s', errorText(e));
      }
    }
    this.resetAfterSignOut();
  }

  private resetAfterSignOut(): void {
    this.sessions.closeAll();
    this.upgrades = new Map();
    this.signedIn = false;
    this.user = null;
    this.server = null;
    this.devices = [];
    this.vault = null;
    this.totp = new TotpState();
    this.tab = Tab.HOSTS;
  }

  // ---------------- 两步验证 ----------------

  /** 打开设置首页或账号与安全时刷新（1.5 秒内只刷一次）。 */
  refreshTotp(force: boolean = false): void {
    const c = this.client;
    const u = this.user;
    if (c === null || u === null) {
      return;
    }
    const now = Date.now();
    if (!force && now - this.lastTotpRefresh < 1500) {
      return;
    }
    this.lastTotpRefresh = now;
    const st = this.totp;
    st.loading = true;
    st.error = '';
    c.totpList().then((items: TotpAuthenticatorJs[]) => {
      st.items = items;
      st.loaded = true;
      st.loading = false;
      // 验证器个数与账号上的开关以服务器为准
      this.refreshAccount();
    }).catch((e: Object) => {
      st.error = errorText(e);
      st.loading = false;
    });
  }

  totpOn(): boolean {
    const st = this.totp;
    if (st.loaded) {
      return st.items.length > 0;
    }
    return this.user?.totpEnabled ?? false;
  }

  // ---------------- 连接 ----------------

  /** 连到一台设备（同一台设备的会话共用连接，断了重连）。 */
  async peer(deviceId: string): Promise<Peer> {
    const old = this.peers.get(deviceId);
    if (old !== undefined && !old.isClosed()) {
      return old;
    }
    const c = this.client;
    if (c === null) {
      throw new Error(t('error_generic'));
    }
    const p = await c.connect(deviceId);
    this.peers.set(deviceId, p);
    return p;
  }

  async connectSsh(hostId: string, title: string): Promise<SshPeer> {
    const c = this.client;
    if (c === null) {
      throw new Error(t('error_generic'));
    }
    return await c.connectSsh(hostId, title);
  }

  private setUpgrade(id: string, u: LocalUpgrade): void {
    const m: Map<string, LocalUpgrade> = new Map(this.upgrades);
    m.set(id, u);
    this.upgrades = m;
  }

  /** 远程升级被控端：点了直接交给内核（经服务器发起，点完走开也行），进度按设备记。 */
  startUpgrade(deviceId: string): void {
    const c = this.client;
    if (c === null) {
      return;
    }
    this.setUpgrade(deviceId, new LocalUpgrade(UpStage.REQUESTING));
    c.upgradeDevice(deviceId, (json: string) => {
      const ev = JSON.parse(json) as UpgradeEvent;
      const cur = this.upgrades.get(deviceId);
      const version = ev.version ?? cur?.version ?? '';
      switch (ev.type) {
        case 'started':
          this.setUpgrade(deviceId, new LocalUpgrade(UpStage.INSTALLING, version));
          break;
        case 'progress':
          this.setUpgrade(deviceId, new LocalUpgrade(UpStage.INSTALLING, cur?.version ?? '', ev.text ?? ''));
          break;
        case 'offline':
          this.setUpgrade(deviceId, new LocalUpgrade(UpStage.RESTARTING, cur?.version ?? ''));
          break;
        case 'finished': {
          const name = this.deviceName(deviceId);
          if (ev.error !== undefined && ev.error !== null && ev.error.length > 0) {
            this.setUpgrade(deviceId, new LocalUpgrade(UpStage.FAILED, cur?.version ?? '', '', ev.error));
            this.showToast(name + '：' + t('upgrade_failed_reason', ev.error), true);
          } else {
            // 没开始就结束：本来就是最新版本
            const latest = cur === undefined || cur.stage === UpStage.REQUESTING;
            const done = new LocalUpgrade(UpStage.DONE, version, '', '', latest);
            this.setUpgrade(deviceId, done);
            // 完成只显示一分钟（和服务器、内核一致），到时收起、列表与详情跟着刷新；期间又开始新一轮的不动
            setTimeout(() => {
              const now = this.upgrades.get(deviceId);
              if (now !== undefined && now.stage === UpStage.DONE && now.at === done.at) {
                const m: Map<string, LocalUpgrade> = new Map(this.upgrades);
                m.delete(deviceId);
                this.upgrades = m;
              }
            }, UPGRADE_DONE_SHOWN_MS);
            this.showToast(name + '：' + (latest ? t('upgrade_latest') : t('upgrade_done', version)));
          }
          this.refreshDevices();
          break;
        }
        default:
          break;
      }
    });
  }

  forgetPeer(deviceId: string): void {
    this.peers.delete(deviceId);
  }

  deviceName(id: string): string {
    const v = this.vault;
    if (v !== null) {
      for (const m of v.deviceMetas) {
        if (m.deviceId === id && m.alias !== undefined && m.alias.length > 0) {
          return m.alias;
        }
      }
    }
    for (const d of this.devices) {
      if (d.id === id) {
        return d.hostname;
      }
    }
    return id.substring(0, 8);
  }

  /** 开发用：在平板上用手机尺寸的框显示（aa start ... --pb lg.phone true），核对手机布局 */
  @Trace phoneFrame: boolean = false;
  static readonly PHONE_W: number = 390;
  static readonly PHONE_H: number = 844;

  private realW: number = 400;
  private realH: number = 800;

  setWindowSize(w: number, h: number): void {
    this.realW = w;
    this.realH = h;
    this.applyFrame();
  }

  /** 手机尺寸框开关变了：按真实窗口或手机尺寸重算布局。 */
  applyFrame(): void {
    this.windowWidth = this.phoneFrame ? AppModel.PHONE_W : this.realW;
    this.windowHeight = this.phoneFrame ? AppModel.PHONE_H : this.realH;
  }

  /** 状态栏文字随应用深浅色；窗口底色同页面底色（转场、键盘弹起时不露白）。 */
  applySystemBars(): void {
    const win = this.window;
    if (win === null) {
      return;
    }
    const c = theme.c;
    try {
      win.setWindowBackgroundColor(c.groupedBackground);
      win.setWindowSystemBarProperties({
        statusBarContentColor: c.dark ? '#FFFFFF' : '#000000',
        navigationBarContentColor: c.dark ? '#FFFFFF' : '#000000'
      });
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'system bars: %{public}s', errorText(e));
    }
  }

  // ---------------- 提示条 ----------------

  showToast(text: string, error: boolean = false): void {
    this.toastSeq++;
    this.toastQueue.push(new ToastItem(this.toastSeq, text, error));
    if (this.toast === null) {
      this.nextToast();
    }
  }

  private nextToast(): void {
    const item = this.toastQueue.shift();
    this.toast = item ?? null;
    if (item === undefined) {
      return;
    }
    clearTimeout(this.toastTimer);
    this.toastTimer = setTimeout(() => {
      this.toast = null;
      setTimeout(() => this.nextToast(), 250);
    }, item.error ? 4500 : 2600);
  }

  dismissToast(): void {
    clearTimeout(this.toastTimer);
    this.toast = null;
    setTimeout(() => this.nextToast(), 250);
  }

  // ---------------- 外观与语言 ----------------

  applyThemeMode(): void {
    const ctx = this.context;
    if (ctx === null) {
      return;
    }
    const mode = prefs.themeMode === 'dark' ? ConfigurationConstant.ColorMode.COLOR_MODE_DARK
      : prefs.themeMode === 'light' ? ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT
        : ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET;
    ctx.getApplicationContext().setColorMode(mode);
  }

  setThemeMode(mode: string): void {
    prefs.setThemeMode(mode);
    this.applyThemeMode();
  }

  setPalette(key: string): void {
    prefs.setPalette(key);
    theme.paletteKey = key;
    this.applySystemBars();
  }

  /** '' 跟随系统、zh-Hans、en。 */
  setLanguage(lang: string): void {
    prefs.setLanguage(lang);
    try {
      if (lang.length > 0) {
        i18n.System.setAppPreferredLanguage(lang);
      } else {
        // 先按当前系统语言切一次（立即生效），再交回给系统跟随（只设 default 时资源要等重开才切回来）
        i18n.System.setAppPreferredLanguage(i18n.System.getSystemLanguage());
        i18n.System.setAppPreferredLanguage('default');
      }
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'set language: %{public}s', errorText(e));
    }
    galaxy.coreSetLocale(i18n.System.getAppPreferredLanguage());
    i18nState.bump();
  }

  coreError(e: Object): string {
    return coreError(e).message;
  }
}

/** 内核本地存储的 32 字节密钥：放在关键资产存储（HUKS 保护、首次解锁后可读），没有就新建。 */
function storeKey(): Uint8Array {
  const alias = new util.TextEncoder().encodeInto('lemongalaxy.store.key');
  const query: asset.AssetMap = new Map();
  query.set(asset.Tag.ALIAS, alias);
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
  try {
    const res = asset.querySync(query);
    if (res.length > 0) {
      const secret = res[0].get(asset.Tag.SECRET) as Uint8Array;
      if (secret !== undefined && secret.length === 32) {
        return secret;
      }
    }
  } catch (e) {
    // 没有：下面新建
  }
  const rand = cryptoFramework.createRandom();
  const key = rand.generateRandomSync(32).data;
  const attr: asset.AssetMap = new Map();
  attr.set(asset.Tag.ALIAS, alias);
  attr.set(asset.Tag.SECRET, key);
  attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED);
  try {
    asset.addSync(attr);
  } catch (e) {
    hilog.error(0x4c47, TAG, 'asset add failed: %{public}s', errorText(e));
  }
  return key;
}

export const app: AppModel = new AppModel();
