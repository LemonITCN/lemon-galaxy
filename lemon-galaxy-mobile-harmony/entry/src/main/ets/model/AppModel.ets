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
import { Client, DeviceJs, ServerJs, UserJs, VaultJs, Peer, SshPeer, TotpAuthenticatorJs, TermSessionJs, PathJs } from 'libgalaxy.so';
import { ClientEvent, coreError, errorText, PeerEvent, PromptEvent } from '../core/Core';
import { i18nState, t } from '../core/I18n';
import { prefs } from './Prefs';
import { theme } from '../theme/Theme';
import { Connector, Sessions } from './Sessions';
import { Navigator, NavHost } from './Navigator';
import { Hosts, ASSIST_PREFIX } from './Hosts';
import { LocalUpgrade, UpStage, UpgradeEvent, UPGRADE_DONE_SHOWN_MS } from './Upgrade';
import { RemoteSessionsPresenter, remotePrefs } from '../views/remote/RemoteController';

export { Tab } from './Navigator';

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

/** 应用的全局状态：账号、设备、加密库、会话、提示条、应用锁。 */
@ObservedV2
export class AppModel implements Connector, NavHost {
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
  @Trace prompt: PromptEvent | null = null;
  /** 窗口宽度（vp），决定手机布局还是平板分栏 */
  @Trace windowWidth: number = 400;
  @Trace windowHeight: number = 800;
  @Trace appVersion: string = '';
  sessions: Sessions = new Sessions();
  /** 标签与页面栈（见 Navigator.ets） */
  nav: Navigator = new Navigator();
  /** 设备与主机（设备 + 加密库条目、树，见 Hosts.ets） */
  hosts: Hosts = new Hosts();
  /** 本机发起的远程升级（按设备记，关掉详情再打开还在；退出登录清掉） */
  @Trace upgrades: Map<string, LocalUpgrade> = new Map();

  client: Client | null = null;
  window: window.Window | null = null;
  context: common.UIAbilityContext | null = null;
  private toastQueue: ToastItem[] = [];
  private toastSeq: number = 0;
  private toastTimer: number = -1;
  private peers: Map<string, Peer> = new Map();
  /** SSH 主机连接池（终端、文件共用；安卓 ConnectionManager.ssh） */
  private sshPeers: Map<string, SshPeer> = new Map();
  /** 每台设备连接上的事件订阅（Peer 只有一个监听位，这里统一分发） */
  private peerListeners: Map<string, ((json: string) => void)[]> = new Map();
  /** 每台已连接设备的当前路径与延迟（终端、远程桌面顶部显示；安卓 ConnectionManager.paths） */
  @Trace paths: Map<string, PathJs> = new Map();
  private lastTotpRefresh: number = 0;

  get wide(): boolean {
    return this.windowWidth >= 840 || (this.windowWidth >= 600 && this.windowWidth > this.windowHeight);
  }

  // ---------------- 启动 ----------------

  init(context: common.UIAbilityContext): void {
    this.context = context;
    i18nState.context = context;
    this.sessions.connector = this;
    // 远程桌面会话关掉时先收掉它的控制器（录像、声音、隐私屏、虚拟屏），再交给 Navigator 出栈
    this.sessions.presenter = new RemoteSessionsPresenter(this.nav, this.sessions);
    this.nav.host = this;
    this.hosts.bind(() => this.client, (msg: string) => this.showToast(msg, true));
    prefs.load(context);
    remotePrefs.load(context);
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
    // 读本地会话并解密：放到下一轮，先把启动画面画出来
    setTimeout(() => {
      const c = this.client;
      if (c !== null && c.restore()) {
        this.afterSignIn();
      }
      // 应用锁只在已登录时上锁（登录页不锁，iOS AppModel）
      this.locked = prefs.appLock && this.signedIn;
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
    this.hosts.reload();
  }

  reloadVault(): void {
    const c = this.client;
    if (c !== null) {
      this.vault = c.vault();
    }
    this.hosts.reload();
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
    this.disconnectAll();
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

  /** 退出登录时要清理的其它模块（如传输队列）在这里登记，避免互相 import。 */
  signOutHooks: Array<() => void> = [];

  private resetAfterSignOut(): void {
    this.signOutHooks.forEach((h: () => void) => h());
    this.sessions.closeAll();
    this.disconnectAll();
    this.upgrades = new Map();
    this.signedIn = false;
    this.user = null;
    this.server = null;
    this.devices = [];
    this.vault = null;
    this.hosts.clear();
    this.totp = new TotpState();
    this.nav.reset();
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
    p.setListener((json: string) => this.onPeerEvent(deviceId, json));
    this.setPath(deviceId, p.path());
    return p;
  }

  /** SSH 主机连接（同一台主机的终端、文件共用一条，断了重连）；要密码 / 确认主机密钥时走 prompt。 */
  async connectSsh(hostId: string, title: string): Promise<SshPeer> {
    const old = this.sshPeers.get(hostId);
    if (old !== undefined && !old.isClosed()) {
      return old;
    }
    const c = this.client;
    if (c === null) {
      throw new Error(t('error_generic'));
    }
    const p = await c.connectSsh(hostId, title);
    this.sshPeers.set(hostId, p);
    return p;
  }

  private onPeerEvent(deviceId: string, json: string): void {
    const ev = JSON.parse(json) as PeerEvent;
    if (ev.type === 'path') {
      const path: PathJs = { kind: ev.kind ?? '', rttMs: ev.rttMs ?? 0, remoteAddr: ev.remoteAddr ?? '' };
      this.setPath(deviceId, path);
    } else if (ev.type === 'closed') {
      this.setPath(deviceId, null);
    }
    const list = this.peerListeners.get(deviceId);
    if (list !== undefined) {
      for (const l of list.slice()) {
        l(json);
      }
    }
  }

  private setPath(deviceId: string, path: PathJs | null): void {
    const m: Map<string, PathJs> = new Map(this.paths);
    if (path === null) {
      if (!m.has(deviceId)) {
        return;
      }
      m.delete(deviceId);
    } else {
      m.set(deviceId, path);
    }
    this.paths = m;
  }

  addPeerListener(deviceId: string, listener: (json: string) => void): void {
    const list = this.peerListeners.get(deviceId) ?? [];
    if (list.indexOf(listener) < 0) {
      list.push(listener);
    }
    this.peerListeners.set(deviceId, list);
  }

  removePeerListener(deviceId: string, listener: (json: string) => void): void {
    const list = this.peerListeners.get(deviceId);
    if (list !== undefined) {
      this.peerListeners.set(deviceId, list.filter((l: (json: string) => void) => l !== listener));
    }
  }

  /** 断开全部设备与 SSH 连接（退出登录、会话被吊销）。 */
  private disconnectAll(): void {
    for (const p of this.peers.values()) {
      try {
        p.disconnect();
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'disconnect: %{public}s', errorText(e));
      }
    }
    this.peers.clear();
    for (const p of this.sshPeers.values()) {
      try {
        p.disconnect();
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'ssh disconnect: %{public}s', errorText(e));
      }
    }
    this.sshPeers.clear();
    this.paths = new Map();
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

  /** 被控端保留的终端会话（打开设备终端前的接续询问用）。 */
  async listDeviceTerminals(deviceId: string): Promise<TermSessionJs[]> {
    const p = await this.peer(deviceId);
    return await p.listTerminals();
  }

  /**
   * 临时协助连上的设备放进连接池（合成 id assist:<设备 id>，安卓 ConnectionManager.registerAssist），
   * 远程桌面、终端、文件按这个 id 用这条连接。返回合成 id。
   */
  registerAssist(p: Peer): string {
    const info = p.info();
    const id = ASSIST_PREFIX + info.deviceId;
    this.peers.set(id, p);
    const d: DeviceJs = {
      id: id, kind: 'worker', platform: info.platform, hostname: info.hostname, osVersion: info.osVersion, arch: info.arch,
      appVersion: '', online: true, lanSeen: false, lastSeenAt: Date.now(), isSelf: false, updateVersion: '', canWake: false
    };
    this.hosts.putAssist(d);
    return id;
  }

  forgetPeer(deviceId: string): void {
    this.peers.delete(deviceId);
    this.setPath(deviceId, null);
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
    const assist = this.hosts.data.device(id);
    if (assist !== null) {
      return assist.hostname;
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
