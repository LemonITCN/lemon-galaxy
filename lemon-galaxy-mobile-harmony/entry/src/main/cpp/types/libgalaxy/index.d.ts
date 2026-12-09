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

// ======================== A1 加密库与协助（native/galaxy-ohos/src/vault.rs）========================
// 加密库条目以 JSON 字符串往返：client.vaultEntries() 得 VaultEntryJs[]（JSON.parse），
// client.vaultSave(JSON.stringify(entry)) 存回。下面的 class 同名 interface 只是给已有类追加方法（声明合并，.d.ts 不过 ArkTS 检查）。

/** SSH 认证方式：type = password（password 可为 null：连时再问）/ privateKey（credentialId 指向 credential 条目）/ agent / interactive */
export interface SshAuthJs {
  type: string;
  password?: string | null;
  credentialId?: string;
}

/**
 * 条目内容。type 决定有哪些字段（其余字段不出现）：
 * - folder：name, color(null|"#RRGGBB" 等), expanded
 * - deviceMeta：deviceId, alias(null), tags, note, favorite
 * - sshHost：label, host, port, username, auth(SshAuthJs), jumpDeviceId(null), jumpHostId(null), tags, note, favorite, terminalTheme(null)
 * - rdpHost：label, host, port, username, password(null), domain(null), jumpDeviceId(null), tags, note, favorite
 * - credential：label, username, password(null), privateKey(null), passphrase(null)
 * - snippet：label, command, tags
 * - knownHost：host, port, keyType, fingerprint
 * - preferences：json（偏好 JSON 文本）
 * - portForward：label, viaDeviceId(null), viaSshHostId(null), localPort(0=自动), remoteHost, remotePort, autoStart, note
 * 保存时缺的字段按空值处理（"" / [] / false / 0 / null）。
 */
export interface VaultDataJs {
  /** folder / deviceMeta / sshHost / rdpHost / credential / snippet / knownHost / preferences / portForward */
  type: string;
  name?: string;
  color?: string | null;
  expanded?: boolean;
  deviceId?: string;
  alias?: string | null;
  label?: string;
  host?: string;
  port?: number;
  username?: string;
  auth?: SshAuthJs;
  password?: string | null;
  domain?: string | null;
  jumpDeviceId?: string | null;
  jumpHostId?: string | null;
  terminalTheme?: string | null;
  privateKey?: string | null;
  passphrase?: string | null;
  command?: string;
  keyType?: string;
  fingerprint?: string;
  json?: string;
  viaDeviceId?: string | null;
  viaSshHostId?: string | null;
  localPort?: number;
  remoteHost?: string;
  remotePort?: number;
  autoStart?: boolean;
  tags?: string[];
  note?: string;
  favorite?: boolean;
}

export interface VaultEntryJs {
  /** 新建时传 "" */
  id: string;
  folderId: string | null;
  sort: number;
  /** 毫秒；保存时忽略 */
  updatedAt: number;
  data: VaultDataJs;
}

/** openRdp 的结果：直连时就是主机本身；经设备转发时是 127.0.0.1 上的临时端口（用完 closeRdp(forwardId)） */
export interface RdpTargetJs {
  label: string;
  host: string;
  port: number;
  username: string;
  domain: string | null;
  password: string | null;
  forwarded: boolean;
  forwardId: string;
}

export interface Client {
  /** 加密库全部条目：JSON 数组字符串，元素是 VaultEntryJs。离线时为缓存。变化时 Client 监听收到 {"type":"vault"} */
  vaultEntries(): string;
  /** 保存（entry.id 为 "" 则新建）；参数与返回值都是 VaultEntryJs 的 JSON 字符串，返回的含新 id */
  vaultSave(entryJson: string): Promise<string>;
  vaultDelete(id: string): Promise<void>;
  /** 临时协助：对方给的设备码 + 验证码 */
  connectAssist(deviceCode: string, verificationCode: string): Promise<Peer>;
  /** 准备连接 RDP 主机（鸿蒙没有系统 RDP 客户端，界面目前只提示不支持） */
  openRdp(hostId: string): Promise<RdpTargetJs>;
  closeRdp(forwardId: string): void;
  /** totpSetup 之后用 6 位码确认开启两步验证 */
  totpVerify(code: string): Promise<void>;
}

// ======================== A1 结束 ========================

// ======================== A2 文件与传输（native/galaxy-ohos/src/files.rs）========================
// 本地路径一律是应用沙箱里的真实路径：DocumentViewPicker / PhotoViewPicker 给的 URI 要先在 ArkTS 侧拷进（上传）或拷出（另存为）沙箱。

export interface FileEntryJs {
  name: string;
  path: string;
  /** file / dir / symlink / other */
  kind: string;
  size: number;
  /** Unix 权限位 */
  mode: number;
  /** 修改时间（毫秒，0 = 未知） */
  modifiedAt: number;
  owner: string;
  group: string;
  linkTarget: string | null;
}

export class FileClient {
  home(): Promise<string>;
  list(path: string): Promise<FileEntryJs[]>;
  stat(path: string): Promise<FileEntryJs>;
  realpath(path: string): Promise<string>;
  /** 新建文件夹（含上级） */
  mkdir(path: string): Promise<void>;
  /** 改名与移动（目标已存在时报错） */
  rename(from: string, to: string): Promise<void>;
  remove(path: string, recursive: boolean): Promise<void>;
  /** mode 为权限位，如 0o755 */
  chmod(path: string, mode: number): Promise<void>;
  /** 按文件名（content 为真时按内容）搜索，最多 500 条 */
  search(root: string, pattern: string, content: boolean): Promise<FileEntryJs[]>;
  /** 读 UTF-8 文本；maxBytes 为 0 时上限 8 MB，超限或不是 UTF-8 报错 */
  readText(path: string, maxBytes: number): Promise<string>;
  /** 整个覆盖写入 */
  writeText(path: string, text: string): Promise<void>;
  /** 下载到本地（已有部分则续传），立即返回；事件见 Transfer */
  download(remote: string, local: string, listener: (json: string) => void): Transfer;
  /** 上传本地文件（远端已有部分则续传），立即返回；事件见 Transfer */
  upload(local: string, remote: string, listener: (json: string) => void): Transfer;
}

/**
 * 一次上传或下载。事件：{"type":"progress","done":n,"total":n}（最多 100 ms 一次）/ {"type":"finished","error":null|"..."}。
 * pause 不发 finished；resume 后从断点续传；cancel 发 finished（error 为取消原因）。
 */
export class Transfer {
  cancel(): void;
  pause(): void;
  resume(): void;
}

export interface Peer {
  /** 这台设备的文件（要文件权限，见 info().canFiles） */
  files(): FileClient;
}

export interface SshPeer {
  /** 这台 SSH 主机的文件（SFTP） */
  files(): FileClient;
}

// ======================== A2 结束 ========================

// ======================== A4 远程工具与声音（native/galaxy-ohos/src/remote_tools.rs、audio.rs）========================
// 虚拟屏列表就是 Peer.listDisplays() 里 isVirtual 为真的那些。

export interface ImageJs {
  /** image/png、image/jpeg 等 */
  mime: string;
  /** 图片文件内容（编码后的，不是像素） */
  data: Uint8Array;
  width: number;
  height: number;
}

/** 远端剪贴板。kind：text（看 text）/ image（看 image）/ files（看 paths，被控端上的路径） */
export interface ClipboardJs {
  kind: string;
  text: string | null;
  image: ImageJs | null;
  paths: string[] | null;
}

/** 远端光标形状：RGBA 像素（不预乘，逐行），热点为像素坐标；同一个 id 形状不变，可按 id 缓存 */
export interface CursorShapeJs {
  id: string;
  width: number;
  height: number;
  hotX: number;
  hotY: number;
  rgba: Uint8Array;
}

export interface RecordingInfoJs {
  /** 写出的文件（录像中途分辨率变了会分成几个） */
  paths: string[];
  durationMs: number;
  bytes: number;
}

/** 正在播放的远端声音（OHAudio） */
export class AudioPlayback {
  /** 0..1 */
  setVolume(volume: number): void;
  setMuted(muted: boolean): void;
  isActive(): boolean;
  /** 停止收听并关闭输出 */
  stop(): void;
}

/** 一条正在运行的端口映射（本机 127.0.0.1:localPort → 目标），stop() 前一直有效 */
export class PortForward {
  localPort(): number;
  stop(): void;
}

export interface Peer {
  /** 最多能加几块虚拟屏（能力 "virtual_display"）；不支持或没有控制权限时为 0 */
  virtualDisplayMax(): number;
  /** 加一块虚拟屏（refresh 为 0 时 60 Hz），返回它的屏幕信息，再用 id 调 openDisplay；断开时被控端自动删掉 */
  addVirtualDisplay(width: number, height: number, refresh: number): Promise<DisplayInfoJs>;
  removeVirtualDisplay(displayId: number): Promise<void>;
  /** 远端剪贴板（文字 / 图片 / 文件路径），空时为 null */
  clipboardGet(): Promise<ClipboardJs | null>;
  /** 把图片放进远端剪贴板：data 为 PNG / JPEG 文件内容，宽高不知道时填 0 */
  clipboardSetImage(mime: string, data: Uint8Array, width: number, height: number): Promise<void>;
  /**
   * 开始收听被控端的系统声音（能力 "audio"），用 OHAudio 播放；volume 0..1。
   * 注意：内核还没加 start_audio_with 时（libgalaxy 没开 host-audio 特性）一律抛错，界面按「不支持声音」处理。
   */
  startAudio(volume: number): Promise<AudioPlayback>;
}

export interface Display {
  /**
   * 要远端光标形状（能力 "cursor_shape"），一般与 setClientCursor(true) 一起开。
   * 打开后先来一次当前形状，之后形状变了再来，事件 {"type":"cursorShape","id":"..."}，用 cursorShape() 取
   */
  setCursorShapes(on: boolean): void;
  /** 最新的远端光标形状；还没收到时为 null */
  cursorShape(): CursorShapeJs | null;
  /**
   * 录像到 path（沙箱里的 .mp4，画面原样写入不重编码）；withAudio 为真时正在收听的声音也录进去。
   * 内核录像只认 H.264，画面是 H.265 时会失败（与安卓相同）
   */
  startRecording(path: string, withAudio: boolean): Promise<void>;
  /** 停止录像并返回写出的文件；没在录时抛错。stop() 关画面时会顺带结束录像但不返回信息 */
  stopRecording(): RecordingInfoJs;
  isRecording(): boolean;
}

export interface Client {
  /** 启动加密库里的端口映射条目（type portForward）；经 SSH 要密码 / 确认主机密钥时走 setPromptHandler，title 是弹框标题 */
  startPortForward(entryId: string, title: string): Promise<PortForward>;
  /** 语音输入模型 ID；模型文件放在 <数据目录>/<模型 ID>/（encoder.int8.onnx、decoder.onnx、joiner.int8.onnx、tokens.txt） */
  voiceModelId(): string;
  /** 整个模型的字节数 */
  voiceModelSize(): number;
  /** dir 里的模型是否已下好（很快） */
  voiceModelReady(dir: string): boolean;
  /**
   * 把语音模型下到 dir（先自己的服务器、再官网，核对 SHA-256，可续传），立即返回。
   * 事件：{"type":"progress","done":n,"total":n}（最多 100 ms 一次）/ {"type":"finished","error":null|"..."}
   */
  downloadVoiceModel(dir: string, listener: (json: string) => void): void;
}

// ======================== A4 结束 ========================
