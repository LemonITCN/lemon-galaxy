import { hilog } from '@kit.PerformanceAnalysisKit';
import { TermSessionJs } from 'libgalaxy.so';
import { errorText } from '../core/Core';
import { prefs } from './Prefs';
import { SessionItem, SessionPresenter, Sessions, TerminalSession } from './Sessions';

/**
 * 导航：标签 + 页面栈（照安卓 app/Navigator.kt，路由名同名）。
 * 手机上栈空时显示标签首页（带标签栏与会话胶囊），栈不空时整屏显示栈顶页；
 * 平板 / 横屏：侧栏 + 380 中栏（标签首页）+ 右栏（栈顶页）；fullscreen 的路由（远程桌面、扫一扫）盖住整个窗口。
 * 终端 / 远程桌面也是路由；连接本身在 Sessions 里（离开页面不断开，从会话胶囊 / 侧栏回去）。
 */
export enum Tab {
  HOSTS = 0,
  SETTINGS = 1
}

/** 设置的二级页（安卓 SettingsPage，值与鸿蒙设置页原有名字一致）。 */
export enum SettingsPage {
  ACCOUNT = 'account',
  APPEARANCE = 'appearance',
  TERMINAL = 'terminal',
  LANGUAGE = 'language',
  REMOTE = 'remote',
  PRIVACY = 'privacy',
  ABOUT = 'about'
}

/** 编辑页的条目类型（安卓 EntryKind）。 */
export enum EntryKind {
  SSH = 'ssh',
  RDP = 'rdp',
  CREDENTIAL = 'credential',
  SNIPPET = 'snippet',
  DEVICE = 'device'
}

/** 凭据 / 片段 / 已知主机（安卓 ui/hosts/VaultKind）。 */
export enum VaultKind {
  CREDENTIALS = 'credentials',
  SNIPPETS = 'snippets',
  KNOWN_HOSTS = 'knownHosts'
}

/** 连接目标：被控设备，或加密库里的 SSH 主机（安卓 TargetRef）。 */
export class TargetRef {
  /** 'device' / 'ssh' */
  readonly kind: string;
  /** deviceId 或 SSH 主机条目 id */
  readonly id: string;

  constructor(kind: string, id: string) {
    this.kind = kind;
    this.id = id;
  }

  static device(deviceId: string): TargetRef {
    return new TargetRef('device', deviceId);
  }

  static ssh(hostId: string): TargetRef {
    return new TargetRef('ssh', hostId);
  }

  get isDevice(): boolean {
    return this.kind === 'device';
  }

  get isSsh(): boolean {
    return this.kind === 'ssh';
  }

  get key(): string {
    return (this.isDevice ? 'd:' : 's:') + this.id;
  }

  equals(o: TargetRef | null): boolean {
    return o !== null && o.kind === this.kind && o.id === this.id;
  }
}

/** 路由名（安卓 Route 的子类名；AI 的 Conversation / NewConversation 已随 AI 智能体去掉）。 */
export enum RouteName {
  TERMINAL = 'Terminal',
  FILES = 'Files',
  FILE_EDITOR = 'FileEditor',
  REMOTE = 'Remote',
  EDIT_ENTRY = 'EditEntry',
  VAULT = 'Vault',
  TRANSFERS = 'Transfers',
  LICENSES = 'Licenses',
  SETTINGS = 'Settings',
  QR_SCAN = 'QrScan',
  QR_CONFIRM = 'QrConfirm'
}

/**
 * 压栈打开的页面。用 Route.terminal(...) 这类工厂建，字段只读；同一页面判断用 key。
 * 参数按路由：
 * - Terminal(target)：终端页显示 Sessions 的当前标签（全局多标签，同安卓 TerminalController）
 * - Files(target) / FileEditor(target, path) / Remote(deviceId)
 * - EditEntry(entryKind, id | null 新建, folderId | null) / Vault(vaultKind) / Settings(page)
 * - Transfers / Licenses / QrScan / QrConfirm 无参数
 */
export class Route {
  private static seq: number = 0;
  readonly name: RouteName;
  readonly target: TargetRef | null = null;
  readonly path: string = '';
  readonly deviceId: string = '';
  readonly entryKind: EntryKind = EntryKind.SSH;
  /** EditEntry 的条目 id（'' = 新建） */
  readonly id: string = '';
  readonly folderId: string = '';
  readonly vaultKind: VaultKind = VaultKind.CREDENTIALS;
  readonly page: SettingsPage = SettingsPage.ACCOUNT;
  /** 每次压栈唯一（ForEach 键：同一页面先出栈再压栈要重新挂载） */
  readonly uid: number;

  private constructor(name: RouteName, target: TargetRef | null, path: string, deviceId: string,
    entryKind: EntryKind, id: string, folderId: string, vaultKind: VaultKind, page: SettingsPage) {
    this.name = name;
    this.target = target;
    this.path = path;
    this.deviceId = deviceId;
    this.entryKind = entryKind;
    this.id = id;
    this.folderId = folderId;
    this.vaultKind = vaultKind;
    this.page = page;
    this.uid = ++Route.seq;
  }

  private static of(name: RouteName): Route {
    return new Route(name, null, '', '', EntryKind.SSH, '', '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  static terminal(target: TargetRef | null): Route {
    return new Route(RouteName.TERMINAL, target, '', '', EntryKind.SSH, '', '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  static files(target: TargetRef): Route {
    return new Route(RouteName.FILES, target, '', '', EntryKind.SSH, '', '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  static fileEditor(target: TargetRef, path: string): Route {
    return new Route(RouteName.FILE_EDITOR, target, path, '', EntryKind.SSH, '', '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  static remote(deviceId: string): Route {
    return new Route(RouteName.REMOTE, null, '', deviceId, EntryKind.SSH, '', '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  /** id 为 null / '' 表示新建；folderId 为新建条目放进的文件夹。 */
  static editEntry(kind: EntryKind, id: string | null, folderId: string | null): Route {
    return new Route(RouteName.EDIT_ENTRY, null, '', '', kind, id ?? '', folderId ?? '', VaultKind.CREDENTIALS, SettingsPage.ACCOUNT);
  }

  static vault(kind: VaultKind): Route {
    return new Route(RouteName.VAULT, null, '', '', EntryKind.SSH, '', '', kind, SettingsPage.ACCOUNT);
  }

  static transfers(): Route {
    return Route.of(RouteName.TRANSFERS);
  }

  static licenses(): Route {
    return Route.of(RouteName.LICENSES);
  }

  static settings(page: SettingsPage): Route {
    return new Route(RouteName.SETTINGS, null, '', '', EntryKind.SSH, '', '', VaultKind.CREDENTIALS, page);
  }

  static qrScan(): Route {
    return Route.of(RouteName.QR_SCAN);
  }

  static qrConfirm(): Route {
    return Route.of(RouteName.QR_CONFIRM);
  }

  /** 远程桌面、扫一扫：盖住整个窗口（平板也不放右栏），转场淡入淡出。 */
  get fullscreen(): boolean {
    return this.name === RouteName.REMOTE || this.name === RouteName.QR_SCAN;
  }

  /** 同一页面的判断（安卓 data class 相等）。 */
  get key(): string {
    switch (this.name) {
      case RouteName.TERMINAL:
      case RouteName.FILES:
        return `${this.name}|${this.target?.key ?? ''}`;
      case RouteName.FILE_EDITOR:
        return `${this.name}|${this.target?.key ?? ''}|${this.path}`;
      case RouteName.REMOTE:
        return `${this.name}|${this.deviceId}`;
      case RouteName.EDIT_ENTRY:
        return `${this.name}|${this.entryKind}|${this.id}|${this.folderId}`;
      case RouteName.VAULT:
        return `${this.name}|${this.vaultKind}`;
      case RouteName.SETTINGS:
        return `${this.name}|${this.page}`;
      default:
        return this.name;
    }
  }

  is(name: RouteName): boolean {
    return this.name === name;
  }
}

/** 打开设备终端前询问是否接续那台设备上保留的会话（安卓 ResumeRequest）。 */
export class ResumeRequest {
  readonly deviceId: string;
  readonly sessions: TermSessionJs[];

  constructor(deviceId: string, sessions: TermSessionJs[]) {
    this.deviceId = deviceId;
    this.sessions = sessions;
  }
}

/** 返回钩子：返回 true 表示页面自己处理了这次返回（收面板、弹确认框），不出栈。 */
export type BackHook = () => boolean;

class BackEntry {
  readonly routeUid: number;
  readonly hook: BackHook;

  constructor(routeUid: number, hook: BackHook) {
    this.routeUid = routeUid;
    this.hook = hook;
  }
}

/** Navigator 需要的连接能力（AppModel 实现，避免循环引用）。 */
export interface NavHost {
  sessions: Sessions;
  listDeviceTerminals(deviceId: string): Promise<TermSessionJs[]>;
}

@ObservedV2
export class Navigator implements SessionPresenter {
  @Trace tab: Tab = Tab.HOSTS;
  /** 页面栈（整体替换数组，界面才会刷新） */
  @Trace stack: Route[] = [];
  /** 接续面板（有值就弹） */
  @Trace resume: ResumeRequest | null = null;
  host: NavHost | null = null;
  /** 页面登记的返回钩子（按路由，登记顺序；不参与界面刷新） */
  private backHooks: BackEntry[] = [];

  get top(): Route | null {
    return this.stack.length > 0 ? this.stack[this.stack.length - 1] : null;
  }

  get depth(): number {
    return this.stack.length;
  }

  // ---------------- 栈操作（安卓 Navigator） ----------------

  /** 压栈；同一个页面（key 相同）在栈顶时不重复压。 */
  push(route: Route): void {
    const t = this.top;
    if (t !== null && t.key === route.key) {
      return;
    }
    this.stack = this.stack.concat([route]);
  }

  /** 直接出栈，不问返回钩子（返回键、返回按钮用 back()）；栈空返回 false。 */
  pop(): boolean {
    if (this.stack.length === 0) {
      return false;
    }
    this.stack = this.stack.slice(0, this.stack.length - 1);
    return true;
  }

  // ---------------- 返回（安卓 BackHandler） ----------------

  /**
   * 登记一个返回钩子（页面 aboutToAppear 里登记、aboutToDisappear 里调返回的函数注销）。
   * 只在 route 是栈顶时被问；同一路由可登记多个，后登记的先问（同安卓 BackHandler 嵌套），
   * 钩子返回 true 就到此为止、不出栈。
   */
  onBack(route: Route, hook: BackHook): () => void {
    const entry = new BackEntry(route.uid, hook);
    this.backHooks.push(entry);
    return () => {
      const i = this.backHooks.indexOf(entry);
      if (i >= 0) {
        this.backHooks.splice(i, 1);
      }
    };
  }

  /**
   * 返回（系统返回键、页面左上返回按钮）：先按后登记先问的顺序问栈顶页面的返回钩子，有一个处理了就停；
   * 都没处理才出栈。栈空返回 false（交给系统）。确认放弃之类要直接离开的地方用 pop()。
   */
  back(): boolean {
    const t = this.top;
    if (t === null) {
      return false;
    }
    // 复制一份：钩子里可能注销 / 登记钩子
    const hooks = this.backHooks.filter((e: BackEntry) => e.routeUid === t.uid);
    for (let i = hooks.length - 1; i >= 0; i--) {
      if (hooks[i].hook()) {
        return true;
      }
    }
    return this.pop();
  }

  /** 换掉栈顶（栈空时等于 push）。 */
  replace(route: Route): void {
    const rest = this.stack.length > 0 ? this.stack.slice(0, this.stack.length - 1) : [];
    this.stack = rest.concat([route]);
  }

  /** 切标签并清栈。 */
  selectTab(t: Tab): void {
    this.tab = t;
    this.stack = [];
  }

  /** 清栈回到主机标签（退出登录）。 */
  reset(): void {
    this.stack = [];
    this.tab = Tab.HOSTS;
    this.resume = null;
  }

  /** 清栈后压一页（平板右栏换页、不叠在别的页面上：设置二级页、传输）。 */
  show(route: Route): void {
    if (this.stack.length === 1 && this.top !== null && this.top.key === route.key) {
      return;
    }
    this.stack = [route];
  }

  /** 去掉栈里满足条件的页面（会话关掉时用）。 */
  removeWhere(pred: (r: Route) => boolean): void {
    const rest = this.stack.filter((r: Route) => !pred(r));
    if (rest.length !== this.stack.length) {
      this.stack = rest;
    }
  }

  // ---------------- 会话（安卓 ui/app/Sessions.kt 的 openTerminal / openSession / closeSession） ----------------

  private sessions(): Sessions | null {
    return this.host?.sessions ?? null;
  }

  /**
   * 打开终端（安卓 Sessions.kt openTerminal）：设备终端在没有本地标签、且设置里开着「询问接续」时，先查那台设备上保留的会话
   * （最多等 4 秒），有就弹接续面板，没有（或查询失败、超时）直接打开。已有同目标的标签就切过去；SSH 主机同理。
   */
  openTerminal(target: TargetRef, title: string = ''): void {
    const s = this.sessions();
    if (s === null) {
      return;
    }
    if (target.isSsh) {
      s.openSshTerminal(target.id, title);
      return;
    }
    const hasLocal = s.terminals.some((x: TerminalSession) => !x.isSsh && x.deviceId === target.id);
    if (hasLocal || !prefs.askResumeTerminal || this.host === null) {
      s.openDeviceTerminal(target.id);
      return;
    }
    const deviceId = target.id;
    const timeout = new Promise<TermSessionJs[]>((resolve) => setTimeout(() => resolve([]), 4000));
    const query = this.host.listDeviceTerminals(deviceId).catch((e: Object) => {
      hilog.warn(0x4c47, 'LemonGalaxy', 'list terminals: %{public}s', errorText(e));
      return [] as TermSessionJs[];
    });
    Promise.race([query, timeout]).then((kept: TermSessionJs[]) => {
      if (kept.length === 0) {
        s.openDeviceTerminal(deviceId);
      } else {
        this.resume = new ResumeRequest(deviceId, kept);
      }
    });
  }

  /** 接续面板：接续某个保留的会话。 */
  resumeAttach(sessionId: string): void {
    const r = this.resume;
    this.resume = null;
    if (r !== null) {
      this.sessions()?.openDeviceTerminal(r.deviceId, sessionId);
    }
  }

  /** 接续面板：新开一个会话。 */
  resumeNew(): void {
    const r = this.resume;
    this.resume = null;
    if (r !== null) {
      this.sessions()?.openDeviceTerminal(r.deviceId, null, true);
    }
  }

  /** 打开远程桌面（同一台设备只开一个，已开就回到它）。 */
  openRemote(deviceId: string): void {
    this.sessions()?.openRemote(deviceId);
  }

  /** 回到某个打开中的会话（压栈进终端或远程桌面；当前已在终端页时换掉它）。 */
  openSession(id: string): void {
    const s = this.sessions();
    const it = s?.items.find((x: SessionItem) => x.id === id);
    if (s === null || it === undefined) {
      return;
    }
    s.show(id);
    if (it.terminal !== null) {
      const ts = it.terminal;
      const r = Route.terminal(ts.isSsh ? TargetRef.ssh(ts.hostId) : TargetRef.device(ts.deviceId));
      const t = this.top;
      if (t !== null && t.is(RouteName.TERMINAL)) {
        // 终端页显示的是全局当前标签，已在终端页就不再换页
        return;
      }
      this.push(r);
    } else if (it.remote !== null) {
      this.push(Route.remote(it.remote.deviceId));
    }
  }

  /** 关闭会话：终端断开（被控端保留，SSH 直接结束），远程桌面断开；对应页面出栈。 */
  closeSession(id: string): void {
    this.sessions()?.close(id);
  }

  // ---------------- Sessions 的回调（SessionPresenter） ----------------

  /** Sessions 新开了会话（或要回到已开的）：进它的页面。 */
  presentSession(id: string): void {
    this.openSession(id);
  }

  /** 会话关掉了：没有终端标签了终端页出栈，远程桌面按 deviceId 出栈。 */
  sessionsChanged(): void {
    const s = this.sessions();
    if (s === null) {
      return;
    }
    const hasTerminal = s.terminals.length > 0;
    const remotes = new Set<string>();
    for (const it of s.items) {
      if (it.remote !== null) {
        remotes.add(it.remote.deviceId);
      }
    }
    this.removeWhere((r: Route) => (r.is(RouteName.TERMINAL) && !hasTerminal)
      || (r.is(RouteName.REMOTE) && !remotes.has(r.deviceId)));
  }
}

/** 设置二级页名（字符串）转 SettingsPage；不认识的当账号与安全。 */
export function settingsPageOf(name: string): SettingsPage {
  switch (name) {
    case 'appearance': return SettingsPage.APPEARANCE;
    case 'terminal': return SettingsPage.TERMINAL;
    case 'language': return SettingsPage.LANGUAGE;
    case 'remote': return SettingsPage.REMOTE;
    case 'privacy': return SettingsPage.PRIVACY;
    case 'about': return SettingsPage.ABOUT;
    default: return SettingsPage.ACCOUNT;
  }
}
