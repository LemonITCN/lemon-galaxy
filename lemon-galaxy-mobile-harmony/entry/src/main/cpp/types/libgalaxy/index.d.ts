// LemonGalaxy 内核（Rust）在鸿蒙上的接口：native/galaxy-ohos（napi-ohos）导出，见那里的 src/lib.rs。
// 约定：回调参数是一个 JSON 字符串；内核错误抛出 Error，message 是 JSON {"kind","code","message"}（core/CoreError.ets 解开）。

export interface CoreConfigJs {
  dataDir: string;
  cacheDir: string;
  appVersion: string;
  osVersion: string;
  hostname: string;
  locale: string;
  debug: boolean;
}

export const coreInit: (config: CoreConfigJs) => void;
export const coreVersion: () => string;
export const coreSetLocale: (locale: string) => void;
export const coreLogPath: () => string;
export const supportsHevc: () => boolean;

/** SSH 询问：{"kind":"ask",id,title,prompt,echo} / {"kind":"hostKey",id,host,port,keyType,fingerprint,changed} */
export const setPromptHandler: (callback: (json: string) => void) => void;
export const respondPrompt: (id: number, answer: string | null) => void;
export const respondHostKey: (id: number, trust: boolean) => void;

export interface UserJs {
  id: number;
  username: string;
  displayName: string;
  aiEnabled: boolean;
  totpEnabled: boolean;
}

export interface ServerJs {
  address: string;
  name: string;
  version: string;
}

/** 被控端经服务器报的升级状态（谁发起的都有） */
export interface DeviceUpdateJs {
  /** checking / downloading / installing / restarting / done / failed */
  stage: string;
  version: string;
  done: number;
  total: number;
  error: string;
  speedBps: number;
  etaSecs: number;
  text: string;
}

export interface DeviceJs {
  id: string;
  kind: string;
  platform: string;
  hostname: string;
  osVersion: string;
  arch: string;
  appVersion: string;
  online: boolean;
  lanSeen: boolean;
  lastSeenAt: number;
  isSelf: boolean;
  updateVersion: string;
  updateState?: DeviceUpdateJs;
  canWake: boolean;
}

export interface FolderJs {
  id: string;
  parentId?: string;
  name: string;
  color?: string;
  sort: number;
}

export interface SshHostJs {
  id: string;
  folderId?: string;
  label: string;
  host: string;
  port: number;
  username: string;
  tags: string[];
  note: string;
  favorite: boolean;
  jumpDeviceId?: string;
  jumpHostId?: string;
  sort: number;
}

export interface DeviceMetaJs {
  entryId: string;
  deviceId: string;
  folderId?: string;
  alias?: string;
  tags: string[];
  note: string;
  favorite: boolean;
}

export interface VaultJs {
  folders: FolderJs[];
  sshHosts: SshHostJs[];
  deviceMetas: DeviceMetaJs[];
}

export interface TotpSetupJs {
  secret: string;
  otpauthUri: string;
}

export interface TotpAuthenticatorJs {
  id: number;
  name: string;
  createdAtMs: number;
  lastUsedAtMs: number;
}

export interface QrScanJs {
  deviceName: string;
  deviceKind: string;
  platform: string;
  osVersion: string;
  appVersion: string;
  ip: string;
  expiresAtMs: number;
  grantsControl: boolean;
}

export class Client {
  /** listener：{"type":"state","state":"online"} / {"type":"devices"} / {"type":"vault"} / {"type":"revoked"} */
  constructor(storeDir: string, storeKey: Uint8Array, listener: (json: string) => void);
  deviceId(): string;
  /** loggedOut / connecting / online / offline */
  state(): string;
  currentUser(): UserJs | null;
  server(): ServerJs | null;
  restore(): boolean;
  /** success / needTotp / mustChangePassword */
  login(server: string, username: string, password: string, totp: string | null): Promise<string>;
  completeFirstLogin(newPassword: string): Promise<void>;
  changePassword(oldPassword: string, newPassword: string, totp: string | null): Promise<void>;
  logout(): Promise<void>;
  totpSetup(): Promise<TotpSetupJs>;
  totpList(): Promise<TotpAuthenticatorJs[]>;
  totpAdd(code: string, name: string | null, currentCode: string | null): Promise<void>;
  totpRemove(id: number, code: string): Promise<void>;
  totpDisable(code: string): Promise<void>;
  devices(): DeviceJs[];
  refreshDevices(): Promise<void>;
  removeDevice(deviceId: string): Promise<void>;
  setLanDiscovery(active: boolean): void;
  vault(): VaultJs;
  saveDeviceMeta(deviceId: string, alias: string | null, favorite: boolean): Promise<void>;
  canWake(deviceId: string): boolean;
  /** 远程升级被控端：{"type":"started",version} / {"type":"progress",text} / {"type":"offline"} / {"type":"finished",version,error} */
  upgradeDevice(deviceId: string, listener: (json: string) => void): void;
  wakeDevice(deviceId: string): Promise<string[]>;
  connect(deviceId: string): Promise<Peer>;
  connectSsh(hostId: string, title: string): Promise<SshPeer>;
  qrScan(text: string): Promise<QrScanJs>;
  qrApprove(): Promise<void>;
  qrReject(): Promise<void>;
}

export interface PathJs {
  /** connecting / lan / direct / relayUdp / relayTcp / closed */
  kind: string;
  rttMs: number;
  remoteAddr: string;
}

export interface PeerInfoJs {
  deviceId: string;
  hostname: string;
  platform: string;
  osVersion: string;
  arch: string;
  systemUser: string;
  shell: string;
  canView: boolean;
  canControl: boolean;
  canFiles: boolean;
  canTerminal: boolean;
  canClipboard: boolean;
  capabilities: string[];
  path: PathJs;
}

export interface DisplayInfoJs {
  id: number;
  name: string;
  width: number;
  height: number;
  scale: number;
  primary: boolean;
  isVirtual: boolean;
}

export interface TermSessionJs {
  id: string;
  title: string;
  createdAt: number;
  attached: boolean;
}

export interface SshInfoJs {
  hostId: string;
  label: string;
  host: string;
  port: number;
  username: string;
  via: string;
}

export class Peer {
  info(): PeerInfoJs;
  path(): PathJs;
  /** 路径是中转时经哪台中转节点（节点名称）；null = 经主服务器中转（或不是中转） */
  relayNode(): string | null;
  isClosed(): boolean;
  /** {"type":"path",kind,rttMs,remoteAddr} / {"type":"closed",reason} */
  setListener(listener: (json: string) => void): void;
  disconnect(): void;
  listDisplays(): Promise<DisplayInfoJs[]>;
  listTerminals(): Promise<TermSessionJs[]>;
  killTerminal(sessionId: string): Promise<void>;
  openTerminal(cols: number, rows: number, attachSession: string | null, listener: (json: string) => void): Promise<Terminal>;
  /** {"type":"config",width,height,codec} / {"type":"firstFrame"} / {"type":"closed",reason} */
  openDisplay(displayId: number, maxFps: number, bitrateKbps: number, viewOnly: boolean, surfaceId: string, listener: (json: string) => void): Promise<Display>;
  setPrivacy(on: boolean): Promise<void>;
  clipboardGetText(): Promise<string | null>;
  clipboardSetText(text: string): Promise<void>;
}

export class SshPeer {
  info(): SshInfoJs;
  isClosed(): boolean;
  disconnect(): void;
  openTerminal(cols: number, rows: number, listener: (json: string) => void): Promise<Terminal>;
}

export interface TermSpanJs {
  text: string;
  cells: number;
  fg: number;
  bg: number;
  flags: number;
}

export interface TermLineJs {
  spans: TermSpanJs[];
  wrapped: boolean;
}

export interface TermStateJs {
  rows: number;
  cols: number;
  lines: TermLineJs[];
  cursorRow: number;
  cursorCol: number;
  cursorVisible: boolean;
  title: string;
  alternateScreen: boolean;
  applicationCursor: boolean;
  bracketedPaste: boolean;
  mouseMode: string;
  mouseSgr: boolean;
  scrollOffset: number;
  scrollbackLen: number;
  bellCount: number;
}

/** 事件：{"type":"output"}（取 snapshot 重画）/ {"type":"exit","code":0} */
export class Terminal {
  sessionId(): string;
  title(): string;
  write(text: string): void;
  writeBytes(data: Uint8Array): void;
  resize(cols: number, rows: number): void;
  detach(): void;
  kill(): void;
  snapshot(scrollOffset: number): TermStateJs;
  textBetween(startRow: number, startCol: number, endRow: number, endCol: number): string;
  text(): string;
}

export interface CursorJs {
  x: number;
  y: number;
  visible: boolean;
}

/** 事件另有 {"type":"cursor"}（开了 setClientCursor 后被控端光标动了，调 cursor() 取） */
export class Display {
  mouseMove(x: number, y: number): void;
  /** left / right / middle / back / forward */
  mouseButton(button: string, down: boolean, x: number, y: number): void;
  wheel(dx: number, dy: number): void;
  key(hidUsage: number, down: boolean): void;
  text(text: string): void;
  touch(id: number, phase: string, x: number, y: number): void;
  combo(name: string): void;
  requestKeyframe(): void;
  setClientCursor(on: boolean): void;
  cursor(): CursorJs;
  setBitrate(kbps: number): void;
  setSurface(surfaceId: string): boolean;
  stop(): void;
}
