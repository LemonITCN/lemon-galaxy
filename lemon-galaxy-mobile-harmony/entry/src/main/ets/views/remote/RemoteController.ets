import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { AudioPlayback, ClipboardJs, CursorShapeJs, Display, DisplayInfoJs, Peer, RecordingInfoJs } from 'libgalaxy.so';
import { DisplayEvent, errorText, PeerEvent } from '../../core/Core';
import { t } from '../../core/I18n';
import { prefs, qualityOf, Quality } from '../../model/Prefs';
import { Connector, RemoteSession, SessionItem, SessionPresenter, Sessions } from '../../model/Sessions';

/**
 * 远程桌面控制器（安卓 ui/remote/RemoteDesktopController.kt 的移植）：画面、自动重连、虚拟屏、声音、录像、隐私屏、光标形状。
 * Sessions 里的 RemoteSession 只作会话列表的一项（标题、设备）；画面与工具都在这里，按会话 id 一一对应（remoteControllerFor）。
 * 离开画面不断开（会话胶囊回来）；点「断开」或在会话列表里关掉（会话从 Sessions 里去掉）才 close()。
 */

const TAG = 'LemonGalaxy';

export enum RemoteStatus {
  CONNECTING = 0,
  STREAMING = 1,
  /** 画面或会话断了，正在自动重连：最后一帧留着变暗，输入丢掉 */
  RECONNECTING = 2,
  FAILED = 3
}

/** 自动重连的等待间隔：1、2、4、8、15 秒，之后每 15 秒，共 10 次（约 2 分钟），四端一致。 */
const RECONNECT_DELAYS_MS: number[] = [1000, 2000, 4000, 8000, 15000, 15000, 15000, 15000, 15000, 15000];
/** 重连打开画面后最多等这么久出画面，没有就算这次失败、接着重试。 */
const RECONNECT_PICTURE_TIMEOUT_MS = 20000;
const PICTURE_POLL_MS = 250;

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve) => setTimeout(resolve, ms));
}

function pad2(n: number): string {
  return n < 10 ? '0' + n : String(n);
}

/** 录像文件名：LemonGalaxy-<设备名>-<yyyyMMdd-HHmmss>.mp4（文件系统不允许的字符换成 -）。 */
export function recordingFileName(deviceName: string, at: number): string {
  let safe = deviceName.replace(/[\\/:*?"<>|\x00-\x1f\x7f]/g, '-').trim();
  safe = safe.replace(/^\.+|\.+$/g, '');
  if (safe.length === 0) {
    safe = 'device';
  }
  const d = new Date(at);
  const ts = `${d.getFullYear()}${pad2(d.getMonth() + 1)}${pad2(d.getDate())}-${pad2(d.getHours())}${pad2(d.getMinutes())}${pad2(d.getSeconds())}`;
  return `LemonGalaxy-${safe}-${ts}.mp4`;
}

/** 录像计时：不到 1 小时 mm:ss，否则 h:mm:ss。 */
export function formatElapsed(ms: number): string {
  const total = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(total / 3600);
  const m = Math.floor(total % 3600 / 60);
  const s = total % 60;
  return h > 0 ? `${h}:${pad2(m)}:${pad2(s)}` : `${pad2(m)}:${pad2(s)}`;
}

/**
 * 远程桌面的本机偏好（键名与安卓 AppSettings 相同，与 Prefs 存在同一个 preferences 文件里）：
 * 声音、悬浮鼠标按键与位置、悬浮话筒与位置。AppModel.init 里 load。
 */
@ObservedV2
export class RemotePrefs {
  @Trace audio: boolean = true;
  @Trace mouseKeys: boolean = true;
  @Trace mouseKeysX: number = 0;
  @Trace mouseKeysY: number = 0.3;
  @Trace voicePad: boolean = true;
  @Trace voicePadX: number = 1;
  @Trace voicePadY: number = 0.8;
  /** 应用的 files 目录（录像存在 <filesDir>/Recordings） */
  filesDir: string = '';
  private store: preferences.Preferences | null = null;

  load(context: common.Context): void {
    this.filesDir = context.filesDir;
    try {
      const s = preferences.getPreferencesSync(context, { name: 'prefs' } as preferences.Options);
      this.store = s;
      this.audio = s.getSync('remote_audio', true) as boolean;
      this.mouseKeys = s.getSync('remote_mouse_keys', true) as boolean;
      this.mouseKeysX = s.getSync('mouse_keys_x', 0) as number;
      this.mouseKeysY = s.getSync('mouse_keys_y', 0.3) as number;
      this.voicePad = s.getSync('remote_voice_pad', true) as boolean;
      this.voicePadX = s.getSync('voice_pad_x', 1) as number;
      this.voicePadY = s.getSync('voice_pad_y', 0.8) as number;
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'remote prefs: %{public}s', errorText(e));
    }
  }

  private put(key: string, value: preferences.ValueType): void {
    const s = this.store;
    if (s === null) {
      return;
    }
    s.putSync(key, value);
    s.flush();
  }

  setAudio(v: boolean): void { this.audio = v; this.put('remote_audio', v); }
  setMouseKeys(v: boolean): void { this.mouseKeys = v; this.put('remote_mouse_keys', v); }
  setMouseKeysPos(x: number, y: number): void {
    this.mouseKeysX = x;
    this.mouseKeysY = y;
    this.put('mouse_keys_x', x);
    this.put('mouse_keys_y', y);
  }
  setVoicePad(v: boolean): void { this.voicePad = v; this.put('remote_voice_pad', v); }
  setVoicePadPos(x: number, y: number): void {
    this.voicePadX = x;
    this.voicePadY = y;
    this.put('voice_pad_x', x);
    this.put('voice_pad_y', y);
  }

  get recordingDir(): string {
    return this.filesDir.length > 0 ? this.filesDir + '/Recordings' : '';
  }
}

export const remotePrefs: RemotePrefs = new RemotePrefs();

@ObservedV2
export class RemoteController {
  readonly id: string;
  readonly deviceId: string;
  @Trace title: string;
  /** 被控端系统（windows / macos / linux…），连上后才有 */
  @Trace platform: string = '';
  @Trace status: RemoteStatus = RemoteStatus.CONNECTING;
  @Trace error: string = '';
  @Trace displays: DisplayInfoJs[] = [];
  /** 正在看的屏幕 id（-1 = 还没有） */
  @Trace displayId: number = -1;
  @Trace quality: string = prefs.defaultQuality;
  @Trace mouseMode: boolean = prefs.remoteMouseMode;
  /** 对端能力 client_cursor：鼠标模式下本机画光标 */
  @Trace clientCursor: boolean = false;
  /** 对端还有 cursor_shape：本机按远端形状画 */
  @Trace cursorShapes: boolean = false;
  /** 远端当前的光标形状（只在鼠标模式且 cursorShapes 时有）；null 时画内置箭头 */
  @Trace cursorShape: CursorShapeJs | null = null;
  /** 光标初始位置（打开 / 换屏时为屏幕中心）与被控端最近一次回报（被控屏幕像素），每次回报 cursorSeq 加一 */
  @Trace cursorX: number = 0;
  @Trace cursorY: number = 0;
  @Trace cursorVisible: boolean = true;
  @Trace cursorSeq: number = 0;
  @Trace videoW: number = 0;
  @Trace videoH: number = 0;
  /** 连接路径：connecting / lan / direct / relayUdp / relayTcp / closed（'' = 还不知道） */
  @Trace pathKind: string = '';
  @Trace rttMs: number = 0;
  /** 中转时经哪台中转节点（'' = 主服务器或不是中转） */
  @Trace relayNode: string = '';
  @Trace privacySupported: boolean = false;
  @Trace privacyAllowed: boolean = false;
  @Trace privacyOn: boolean = false;
  @Trace privacyBusy: boolean = false;
  @Trace audioSupported: boolean = false;
  @Trace audioOn: boolean = false;
  @Trace audioBusy: boolean = false;
  /** 录像开始的时刻（ms）；0 = 没在录 */
  @Trace recordingSince: number = 0;
  @Trace recordingBusy: boolean = false;
  /** 刚停下的录像（手动停或画面断开时），界面弹保存框；收起再回来也还在 */
  @Trace savedRecording: RecordingInfoJs | null = null;
  /** 最多能加几块虚拟屏（0 = 不支持或没有控制权限） */
  @Trace virtualMax: number = 0;
  /** 本会话里自己加的虚拟屏 id：只有这些能删 */
  @Trace myVirtualIds: number[] = [];
  @Trace virtualAdding: boolean = false;
  @Trace virtualRemoving: number[] = [];
  @Trace virtualAddedSeq: number = 0;
  @Trace virtualAdded: DisplayInfoJs | null = null;
  @Trace virtualRemovedSeq: number = 0;
  /** 没有控制权限：只看不控 */
  @Trace viewOnly: boolean = false;

  /** 当前这一路画面（输入也走它） */
  display: Display | null = null;
  private connector: Connector;
  private boundPeer: Peer | null = null;
  private listening: boolean = false;
  private surfaceId: string = '';
  /** 每打开 / 停掉一路画面加一：旧画面迟到的事件直接丢掉（安卓 activeSink） */
  private streamSeq: number = 0;
  private audio: AudioPlayback | null = null;
  private audioWanted: boolean = remotePrefs.audio;
  private audioGen: number = 0;
  private foreground: boolean = true;
  private stopped: boolean = false;
  private recGen: number = 0;
  /** 每次开始 / 取消重连加一（代替协程取消） */
  private reconnectGen: number = 0;
  private reconnectActive: boolean = false;
  private reconnectStep: number = 0;
  private reconnectPending: boolean = false;
  private reopenFirst: boolean = false;
  private lossSeq: number = 0;
  private lossReason: string = '';
  private everStreamed: boolean = false;
  private firstRetryUsed: boolean = false;
  private peerListener: (json: string) => void = (json: string) => this.onPeerEvent(json);

  constructor(id: string, connector: Connector, deviceId: string, title: string) {
    this.id = id;
    this.connector = connector;
    this.deviceId = deviceId;
    this.title = title;
  }

  // ---------------- 派生状态 ----------------

  /** 读状态（经方法读，await 前后的比较不被类型收窄） */
  statusIs(s: RemoteStatus): boolean {
    return this.status === s;
  }

  get recording(): boolean {
    return this.recordingSince > 0;
  }

  get virtualFull(): boolean {
    return this.myVirtualIds.length >= this.virtualMax;
  }

  /** 本机画光标：鼠标模式且被控端支持。 */
  get localCursor(): boolean {
    return this.mouseMode && this.clientCursor;
  }

  get isMac(): boolean {
    return this.platform === 'macos';
  }

  get currentDisplay(): DisplayInfoJs | null {
    return this.displays.find((d: DisplayInfoJs) => d.id === this.displayId) ?? null;
  }

  get remoteW(): number {
    return this.currentDisplay?.width ?? this.videoW;
  }

  get remoteH(): number {
    return this.currentDisplay?.height ?? this.videoH;
  }

  get displayIndex(): number {
    return Math.max(0, this.displays.findIndex((d: DisplayInfoJs) => d.id === this.displayId));
  }

  // ---------------- 会话绑定 ----------------

  /** 当前会话；连接断过、重新连上换了会话时重新绑定（能力、虚拟屏上限）。 */
  private async peer(): Promise<Peer> {
    const p = await this.connector.peer(this.deviceId);
    if (p !== this.boundPeer) {
      this.bind(p);
    }
    return p;
  }

  private bind(p: Peer): void {
    const previous = this.boundPeer;
    this.boundPeer = p;
    if (!this.listening) {
      this.listening = true;
      this.connector.addPeerListener(this.deviceId, this.peerListener);
    }
    let vmax = 0;
    try {
      vmax = p.virtualDisplayMax();
    } catch (e) {
      // 内核没有这个导出：当作不支持
    }
    const info = p.info();
    const caps = info.capabilities ?? [];
    if (previous !== null) {
      // 换了会话：上一个会话加的虚拟屏已被被控端删掉
      const mine = this.myVirtualIds;
      this.displays = this.displays.filter((d: DisplayInfoJs) => mine.indexOf(d.id) < 0);
    }
    this.platform = info.platform;
    this.pathKind = info.path.kind;
    this.rttMs = info.path.rttMs;
    this.relayNode = this.relayNodeOf(p);
    this.privacySupported = caps.indexOf('privacy') >= 0;
    this.privacyAllowed = info.canControl;
    this.viewOnly = !info.canControl;
    this.audioSupported = caps.indexOf('audio') >= 0;
    this.clientCursor = caps.indexOf('client_cursor') >= 0;
    this.cursorShapes = this.clientCursor && caps.indexOf('cursor_shape') >= 0;
    this.virtualMax = p.isClosed() ? 0 : vmax;
    this.myVirtualIds = [];
    this.virtualRemoving = [];
    if (previous !== null) {
      this.refreshDisplays();
    }
  }

  private relayNodeOf(p: Peer): string {
    try {
      return p.isClosed() ? '' : (p.relayNode() ?? '');
    } catch (e) {
      return '';
    }
  }

  private onPeerEvent(json: string): void {
    const ev = JSON.parse(json) as PeerEvent;
    if (ev.type === 'path') {
      this.pathKind = ev.kind ?? '';
      this.rttMs = ev.rttMs ?? 0;
      const p = this.boundPeer;
      this.relayNode = p !== null ? this.relayNodeOf(p) : '';
    } else if (ev.type === 'closed') {
      // 会话结束：被控端已自动关掉隐私屏、删掉本会话加的虚拟屏；声音通道随会话失效
      const mine = this.myVirtualIds;
      this.privacyOn = false;
      this.virtualMax = 0;
      this.displays = this.displays.filter((d: DisplayInfoJs) => mine.indexOf(d.id) < 0);
      this.myVirtualIds = [];
      this.virtualRemoving = [];
      this.pathKind = 'closed';
      this.stopAudio();
      this.stopRecording(false);
      if (!this.stopped && this.reconnectable()) {
        this.connectionLost(ev.reason ?? '', true);
      }
    }
  }

  private peerAlive(p: Peer | null): boolean {
    return p !== null && !p.isClosed();
  }

  /** 出过画面、现在正看着（或正在换屏 / 重连）：断了要自动重连。 */
  private reconnectable(): boolean {
    switch (this.status) {
      case RemoteStatus.STREAMING:
      case RemoteStatus.RECONNECTING:
        return true;
      case RemoteStatus.CONNECTING:
        return this.everStreamed;
      default:
        return false;
    }
  }

  // ---------------- 画面 ----------------

  private onDisplayEvent(seq: number, json: string): void {
    if (seq !== this.streamSeq) {
      return;
    }
    const ev = JSON.parse(json) as DisplayEvent;
    switch (ev.type) {
      case 'config': {
        const w = ev.width ?? 0;
        const h = ev.height ?? 0;
        const wasStreaming = this.statusIs(RemoteStatus.STREAMING);
        const changed = this.videoW !== w || this.videoH !== h;
        this.everStreamed = true;
        this.videoW = w;
        this.videoH = h;
        this.status = RemoteStatus.STREAMING;
        // 画面中途变了尺寸（对方改分辨率）：重新取屏幕信息
        if (wasStreaming && changed) {
          this.refreshDisplays();
        }
        break;
      }
      case 'firstFrame':
        // 新画面显示出第一帧：重连次数清零
        if (this.statusIs(RemoteStatus.STREAMING)) {
          this.reconnectStep = 0;
        }
        break;
      case 'cursor': {
        const d = this.display;
        if (d === null) {
          return;
        }
        const c = d.cursor();
        // 回报是画面像素，输入与界面用被控屏幕像素
        const rw = this.remoteW;
        const rh = this.remoteH;
        this.cursorX = this.videoW > 0 && rw > 0 ? Math.floor(c.x * rw / this.videoW) : c.x;
        this.cursorY = this.videoH > 0 && rh > 0 ? Math.floor(c.y * rh / this.videoH) : c.y;
        this.cursorVisible = c.visible;
        this.cursorSeq++;
        break;
      }
      case 'cursorShape': {
        // 已切到触控模式时迟到的形状不要
        const d = this.display;
        if (d === null || !this.cursorShapes || !this.mouseMode) {
          return;
        }
        try {
          const shape = d.cursorShape();
          if (shape !== null && shape.width > 0 && shape.height > 0 && shape.rgba.length >= shape.width * shape.height * 4) {
            this.cursorShape = shape;
          }
        } catch (e) {
          // 不合法的丢掉，接着用之前的
        }
        break;
      }
      case 'closed':
        if (ev.reason === 'stopped') {
          return;
        }
        this.streamClosed(ev.reason ?? t('rd_failed'));
        break;
      default:
        break;
    }
  }

  /** 当前这一路画面断了（不是自己停的）。 */
  private streamClosed(reason: string): void {
    if (this.stopped) {
      return;
    }
    if (this.reconnectable()) {
      this.connectionLost(reason, !this.peerAlive(this.boundPeer));
      return;
    }
    if (this.firstOpenFailed()) {
      return;
    }
    // 第一次打开就断了：显示失败（可重试）
    this.stopRecording(false);
    this.dropChannel();
    this.status = RemoteStatus.FAILED;
    this.error = reason;
  }

  /** 停掉当前这一路画面：之后的输入丢掉，迟到的回调不再算。 */
  private dropChannel(): void {
    this.streamSeq++;
    const d = this.display;
    this.display = null;
    if (d !== null) {
      try {
        d.stop();
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'display stop: %{public}s', errorText(e));
      }
    }
  }

  /**
   * 画面或会话断了：最后一帧留着变暗，按间隔自动重连。fresh（点了重试、回到前台）时次数从头算；
   * 之前不在重连时（新一次断开）会话还活着的，第一次先在原会话上只重开画面。在后台时只记下，回到前台再开始。
   */
  private connectionLost(reason: string, sessionDead: boolean, fresh: boolean = false): void {
    if (this.stopped) {
      return;
    }
    if (reason.length > 0) {
      this.lossReason = reason;
    }
    this.lossSeq++;
    if (fresh) {
      this.reconnectStep = 0;
    }
    if (fresh || !this.statusIs(RemoteStatus.RECONNECTING)) {
      this.reopenFirst = !sessionDead;
    } else if (sessionDead) {
      this.reopenFirst = false;
    }
    this.stopRecording(false);
    this.dropChannel();
    this.status = RemoteStatus.RECONNECTING;
    this.error = '';
    if (!this.foreground) {
      this.reconnectPending = true;
      return;
    }
    if (!this.reconnectActive) {
      this.reconnectLoop(++this.reconnectGen);
    }
  }

  private cancelReconnect(): void {
    this.reconnectGen++;
    this.reconnectActive = false;
  }

  private async reconnectLoop(gen: number): Promise<void> {
    this.reconnectActive = true;
    let lastError = '';
    while (this.reconnectStep < RECONNECT_DELAYS_MS.length) {
      await sleep(RECONNECT_DELAYS_MS[this.reconnectStep++]);
      if (gen !== this.reconnectGen) {
        return;
      }
      const seq = this.lossSeq;
      try {
        await this.reconnectOnce();
      } catch (e) {
        if (gen !== this.reconnectGen) {
          return;
        }
        const msg = errorText(e);
        if (msg.length > 0) {
          lastError = msg;
        }
        this.streamSeq++;
        continue;
      }
      if (gen !== this.reconnectGen) {
        return;
      }
      // 画面打开了：等真正出画面才算连上
      let waited = 0;
      while (seq === this.lossSeq && !this.statusIs(RemoteStatus.STREAMING) && waited < RECONNECT_PICTURE_TIMEOUT_MS) {
        await sleep(PICTURE_POLL_MS);
        if (gen !== this.reconnectGen) {
          return;
        }
        waited += PICTURE_POLL_MS;
      }
      if (seq !== this.lossSeq) {
        continue;
      }
      if (this.statusIs(RemoteStatus.STREAMING)) {
        this.reconnectActive = false;
        return;
      }
      // 一直没出画面：这次算失败
      this.dropChannel();
    }
    if (gen !== this.reconnectGen) {
      return;
    }
    this.reconnectActive = false;
    this.status = RemoteStatus.FAILED;
    this.error = lastError.length > 0 ? lastError : this.lossReason;
  }

  /** 重连一次：会话还活着时先在原会话上重开同一块屏；不行就经连接池重新连接，原来那块屏还在就开它，否则开主屏。 */
  private async reconnectOnce(): Promise<void> {
    const target = this.displayId;
    if (this.reopenFirst) {
      this.reopenFirst = false;
      if (target >= 0 && this.peerAlive(this.boundPeer)) {
        try {
          await this.open(target, true);
          return;
        } catch (e) {
          // 落到下面整条重新连接
        }
      }
    }
    const p = await this.peer();
    const asked = this.myVirtualIds.slice();
    const list = await p.listDisplays();
    const next = list.find((d: DisplayInfoJs) => d.id === target) ?? list.find((d: DisplayInfoJs) => d.primary) ?? (list.length > 0 ? list[0] : undefined);
    if (next === undefined) {
      throw new Error('no display');
    }
    this.applyDisplays(p, list, asked, null);
    await this.open(next.id, true);
  }

  /** 失败界面的「重试」：出过画面的按自动重连从头再来，第一次就没打开的重新打开。 */
  retry(): void {
    if (this.stopped) {
      return;
    }
    this.cancelReconnect();
    this.reconnectPending = false;
    if (this.everStreamed) {
      this.connectionLost(this.lossReason, !this.peerAlive(this.boundPeer), true);
    } else {
      this.dropChannel();
      this.status = RemoteStatus.CONNECTING;
      this.error = '';
      this.start();
    }
  }

  /**
   * 重新取到的屏幕列表。asked 是发请求时「自己加的」集合：其中列表里已经没有的，被控端那边没了，从集合去掉；
   * added 是刚加好的屏，列表里暂时还没有就先补上；请求发出之后才加好的屏保留不动。
   */
  private applyDisplays(p: Peer, fetched: DisplayInfoJs[], asked: number[], added: DisplayInfoJs | null): void {
    const list = fetched.slice();
    if (added !== null && !list.some((d: DisplayInfoJs) => d.id === added.id)) {
      list.push(added);
    }
    const mine = this.myVirtualIds;
    for (const d of this.displays) {
      if (mine.indexOf(d.id) >= 0 && asked.indexOf(d.id) < 0 && !list.some((x: DisplayInfoJs) => x.id === d.id)) {
        list.push(d);
      }
    }
    const ids = new Set<number>(list.map((d: DisplayInfoJs) => d.id));
    if (this.boundPeer === p) {
      this.myVirtualIds = mine.filter((id: number) => ids.has(id) || asked.indexOf(id) < 0);
    }
    this.displays = list;
  }

  async start(): Promise<void> {
    if (this.stopped) {
      return;
    }
    try {
      const p = await this.peer();
      const asked = this.myVirtualIds.slice();
      const list = await p.listDisplays();
      const first = list.find((d: DisplayInfoJs) => d.primary) ?? (list.length > 0 ? list[0] : undefined);
      if (first === undefined) {
        throw new Error('no display');
      }
      this.applyDisplays(p, list, asked, null);
      await this.open(first.id);
    } catch (e) {
      hilog.error(0x4c47, TAG, 'remote start failed: %{public}s', errorText(e));
      if (!this.firstOpenFailed()) {
        this.status = RemoteStatus.FAILED;
        this.error = errorText(e);
      }
    }
  }

  /**
   * 第一次打开画面没成：断开这台设备的会话、用新连接自动再试一次（复用的会话可能已经不通）。只试一次。
   */
  private firstOpenFailed(): boolean {
    if (this.firstRetryUsed || this.stopped || this.everStreamed) {
      return false;
    }
    this.firstRetryUsed = true;
    this.dropChannel();
    const p = this.boundPeer;
    if (p !== null) {
      try {
        p.disconnect();
      } catch (e) {
        // 已断
      }
    }
    this.connector.forgetPeer(this.deviceId);
    this.status = RemoteStatus.CONNECTING;
    this.error = '';
    this.start();
    return true;
  }

  /** 打开一路画面；reconnecting 为真时（自动重连）状态保持 RECONNECTING，出画面后变 STREAMING。 */
  private async open(displayId: number, reconnecting: boolean = false): Promise<void> {
    // 换屏幕 / 重开画面前先停录像拿到结果
    this.stopRecording(false);
    this.dropChannel();
    const d = this.displays.find((x: DisplayInfoJs) => x.id === displayId);
    this.displayId = displayId;
    this.status = reconnecting ? RemoteStatus.RECONNECTING : RemoteStatus.CONNECTING;
    this.error = '';
    if (d !== undefined) {
      this.cursorX = Math.floor(d.width / 2);
      this.cursorY = Math.floor(d.height / 2);
    }
    this.cursorVisible = true;
    this.cursorShape = null;
    const q: Quality = qualityOf(this.quality);
    const p = await this.peer();
    const seq = ++this.streamSeq;
    const ch = await p.openDisplay(displayId, q.fps, q.kbps, this.viewOnly, this.surfaceId.length > 0 ? this.surfaceId : '0',
      (json: string) => this.onDisplayEvent(seq, json));
    if (seq !== this.streamSeq) {
      // 打开期间断了、又换了画面或离开了：这一路不要了
      ch.stop();
      return;
    }
    this.display = ch;
    this.applyClientCursor();
    if (this.audioWanted) {
      this.startAudio();
    }
  }

  /** 重新取屏幕列表（分辨率变化、换了会话后）；失败不影响画面。 */
  private async refreshDisplays(): Promise<void> {
    try {
      const p = await this.peer();
      const asked = this.myVirtualIds.slice();
      const list = await p.listDisplays();
      if (list.length > 0 && this.boundPeer === p) {
        this.applyDisplays(p, list, asked, null);
      }
    } catch (e) {
      // 不影响画面
    }
  }

  switchDisplay(id: number): void {
    if (id === this.displayId) {
      return;
    }
    this.switchTo(id);
  }

  private async switchTo(id: number): Promise<void> {
    // 重连期间不换屏
    if (this.statusIs(RemoteStatus.RECONNECTING)) {
      return;
    }
    try {
      await this.open(id);
    } catch (e) {
      if (this.statusIs(RemoteStatus.RECONNECTING)) {
        return;
      }
      if (!this.peerAlive(this.boundPeer) && this.reconnectable()) {
        this.connectionLost(errorText(e), true);
      } else {
        this.status = RemoteStatus.FAILED;
        this.error = errorText(e);
      }
    }
  }

  /** 加一块虚拟屏：记入自己加的、重新取屏幕列表、直接切过去看。失败提示原因（加屏表单不关）。 */
  async addVirtualDisplay(width: number, height: number, refresh: number): Promise<void> {
    if (this.stopped || this.virtualAdding || this.virtualMax <= 0 || this.virtualFull) {
      return;
    }
    this.virtualAdding = true;
    let added: DisplayInfoJs | null = null;
    try {
      const p = await this.peer();
      const d = await p.addVirtualDisplay(width, height, refresh);
      this.myVirtualIds = this.myVirtualIds.concat([d.id]);
      const asked = this.myVirtualIds.slice();
      let fetched: DisplayInfoJs[] = [];
      try {
        fetched = await p.listDisplays();
      } catch (e) {
        fetched = [];
      }
      this.applyDisplays(p, fetched.length > 0 ? fetched : this.displays, asked, d);
      this.virtualAdding = false;
      this.virtualAdded = d;
      this.virtualAddedSeq++;
      added = d;
    } catch (e) {
      this.virtualAdding = false;
      const msg = errorText(e);
      if (msg.length > 0) {
        this.connector.showToast(t('rd_vd_add_failed', msg), true);
      }
    }
    if (added !== null && !this.stopped) {
      await this.switchTo(added.id);
    }
  }

  /** 删掉自己加的虚拟屏；正在看的就是它时先切回主屏再删。 */
  async removeVirtualDisplay(id: number): Promise<void> {
    if (this.stopped || this.myVirtualIds.indexOf(id) < 0 || this.virtualRemoving.indexOf(id) >= 0) {
      return;
    }
    this.virtualRemoving = this.virtualRemoving.concat([id]);
    try {
      const p = await this.peer();
      if (this.displayId === id) {
        const rest = this.displays.filter((d: DisplayInfoJs) => d.id !== id);
        const next = rest.find((d: DisplayInfoJs) => d.primary) ?? (rest.length > 0 ? rest[0] : undefined);
        if (next !== undefined) {
          await this.switchTo(next.id);
        }
      }
      await p.removeVirtualDisplay(id);
      this.myVirtualIds = this.myVirtualIds.filter((x: number) => x !== id);
      const asked = this.myVirtualIds.slice();
      let fetched: DisplayInfoJs[] = [];
      try {
        fetched = await p.listDisplays();
      } catch (e) {
        fetched = [];
      }
      this.applyDisplays(p, (fetched.length > 0 ? fetched : this.displays).filter((d: DisplayInfoJs) => d.id !== id), asked, null);
      this.virtualRemoving = this.virtualRemoving.filter((x: number) => x !== id);
      this.virtualRemovedSeq++;
    } catch (e) {
      this.virtualRemoving = this.virtualRemoving.filter((x: number) => x !== id);
      const msg = errorText(e);
      if (msg.length > 0) {
        this.connector.showToast(t('rd_vd_remove_failed', msg), true);
      }
    }
  }

  /** 改画质：自动档进出、帧率变了要重开画面；只改码率的直接调。 */
  setQuality(key: string): void {
    const old = qualityOf(this.quality);
    const q = qualityOf(key);
    if (q.key === old.key) {
      return;
    }
    this.quality = q.key;
    const id = this.displayId;
    if ((q.key === 'auto' || old.key === 'auto' || q.fps !== old.fps) && id >= 0 &&
      this.statusIs(RemoteStatus.STREAMING) && this.display !== null) {
      this.switchToCurrent(id);
    } else {
      this.display?.setBitrate(q.kbps);
    }
  }

  private async switchToCurrent(id: number): Promise<void> {
    if (this.statusIs(RemoteStatus.RECONNECTING)) {
      return;
    }
    try {
      await this.open(id);
    } catch (e) {
      if (this.statusIs(RemoteStatus.RECONNECTING)) {
        return;
      }
      if (!this.peerAlive(this.boundPeer) && this.reconnectable()) {
        this.connectionLost(errorText(e), true);
      } else {
        this.status = RemoteStatus.FAILED;
        this.error = errorText(e);
      }
    }
  }

  /** 操作方式（记住选择，下次打开沿用）。 */
  setMouseMode(on: boolean): void {
    this.mouseMode = on;
    prefs.setRemoteMouseMode(on);
    this.applyClientCursor();
  }

  /**
   * 鼠标模式本机画光标、被控端画面里不画；触控模式画回画面里。被控端还支持 cursor_shape 时形状跟着开关，
   * 每次开关都先清掉手上的形状，收到新形状前画内置箭头。
   */
  private applyClientCursor(): void {
    if (!this.clientCursor) {
      return;
    }
    const ch = this.display;
    if (ch === null) {
      return;
    }
    if (this.cursorShapes) {
      this.cursorShape = null;
    }
    try {
      if (this.mouseMode) {
        ch.setClientCursor(true);
        if (this.cursorShapes) {
          ch.setCursorShapes(true);
        }
      } else {
        if (this.cursorShapes) {
          ch.setCursorShapes(false);
        }
        ch.setClientCursor(false);
      }
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'client cursor: %{public}s', errorText(e));
    }
  }

  /** 切换隐私屏，失败时抛出（界面提示原因）。 */
  async setPrivacy(on: boolean): Promise<void> {
    if (this.privacyBusy) {
      return;
    }
    this.privacyBusy = true;
    try {
      const p = await this.connector.peer(this.deviceId);
      await p.setPrivacy(on);
      this.privacyOn = on;
    } finally {
      this.privacyBusy = false;
    }
  }

  /** 声音开关（记住选择）。 */
  setAudio(on: boolean): void {
    this.audioWanted = on;
    remotePrefs.setAudio(on);
    if (on) {
      this.startAudio();
    } else {
      this.stopAudio();
    }
  }

  /**
   * 远程画面在前台（页面显示且应用在前台）与否：离开先停掉声音和录像、暂停重连，回来按开关重新开始。
   */
  setForeground(fg: boolean): void {
    if (fg === this.foreground) {
      return;
    }
    this.foreground = fg;
    if (!fg) {
      this.stopAudio();
      this.stopRecording(false);
      if (this.reconnectActive) {
        this.cancelReconnect();
        this.streamSeq++;
        this.reconnectPending = true;
      }
      return;
    }
    if (this.stopped) {
      return;
    }
    const bound = this.boundPeer;
    if (this.reconnectPending) {
      this.reconnectPending = false;
      if (this.statusIs(RemoteStatus.RECONNECTING)) {
        this.connectionLost('', !this.peerAlive(bound), true);
      }
    } else if (bound !== null && !this.peerAlive(bound) && this.reconnectable()) {
      this.connectionLost('', true);
    } else if (this.audioWanted && this.display !== null) {
      this.startAudio();
    }
  }

  private async startAudio(): Promise<void> {
    if (!this.audioSupported || this.audioBusy || this.audio !== null || !this.foreground || this.stopped) {
      return;
    }
    const gen = ++this.audioGen;
    this.audioBusy = true;
    let a: AudioPlayback | null = null;
    let err = '';
    try {
      const p = await this.connector.peer(this.deviceId);
      a = await p.startAudio(1);
    } catch (e) {
      err = errorText(e);
    }
    if (gen !== this.audioGen) {
      // 等待期间被关掉了：这一路不要了
      a?.stop();
      return;
    }
    this.audioBusy = false;
    if (a !== null) {
      this.audio = a;
      this.audioOn = true;
    } else if (err.length > 0) {
      this.connector.showToast(t('rd_sound_failed', err), true);
    }
  }

  /** 停止本机播放（不改开关）。 */
  private stopAudio(): void {
    this.audioGen++;
    const a = this.audio;
    this.audio = null;
    this.audioOn = false;
    this.audioBusy = false;
    if (a !== null) {
      try {
        a.stop();
      } catch (e) {
        // 已停
      }
    }
  }

  /** 工具栏录像按钮：没在录就开始，在录就停止。 */
  toggleRecording(): void {
    if (this.recording) {
      this.stopRecording(false);
    } else {
      this.startRecording();
    }
  }

  private async startRecording(): Promise<void> {
    const ch = this.display;
    if (ch === null || this.recording || this.recordingBusy || this.stopped || !this.foreground) {
      return;
    }
    const dir = remotePrefs.recordingDir;
    if (dir.length === 0) {
      return;
    }
    const path = dir + '/' + recordingFileName(this.title, Date.now());
    const gen = ++this.recGen;
    this.recordingBusy = true;
    let err = '';
    try {
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir, true);
      }
      // 正在收听声音时一起录
      await ch.startRecording(path, this.audioOn);
    } catch (e) {
      err = errorText(e).length > 0 ? errorText(e) : ' ';
    }
    if (gen !== this.recGen || ch !== this.display) {
      // 等待期间被停掉、离开或换了画面：这一路不要了
      if (err.length === 0) {
        try {
          const info = ch.stopRecording();
          for (const f of info.paths) {
            fileIo.unlinkSync(f);
          }
        } catch (e) {
          // 已停
        }
      }
      return;
    }
    this.recordingBusy = false;
    this.recordingSince = err.length === 0 ? Date.now() : 0;
    if (err.trim().length > 0) {
      this.connector.showToast(t('rd_record_failed', err), true);
    }
  }

  /** 停止录像并交出结果；auto 为真表示关掉会话时自动停的（界面已不在，只提示保存位置）。 */
  stopRecording(auto: boolean): void {
    this.recGen++;
    const was = this.recording;
    if (was || this.recordingBusy) {
      this.recordingSince = 0;
      this.recordingBusy = false;
    }
    if (!was) {
      return;
    }
    const ch = this.display;
    if (ch === null) {
      return;
    }
    try {
      const info = ch.stopRecording();
      if (info.paths.length > 0) {
        if (auto) {
          const p = info.paths[0];
          this.connector.showToast(t('rd_record_auto_saved', p.substring(0, Math.max(0, p.lastIndexOf('/')))), false);
        } else {
          this.savedRecording = info;
        }
      }
    } catch (e) {
      const msg = errorText(e);
      if (msg.length > 0) {
        this.connector.showToast(t('rd_record_failed', msg), true);
      }
    }
  }

  /** XComponent 建好 / 销毁时调用（'' 表示没有表面了）。 */
  setSurface(id: string): void {
    this.surfaceId = id;
    const d = this.display;
    if (d !== null) {
      try {
        d.setSurface(id.length > 0 ? id : '0');
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'set surface: %{public}s', errorText(e));
      }
    }
  }

  /** 能不能发输入：有画面且有控制权限。 */
  get canInput(): boolean {
    return !this.viewOnly && this.display !== null;
  }

  async clipboardSendText(text: string): Promise<void> {
    const p = await this.connector.peer(this.deviceId);
    await p.clipboardSetText(text);
  }

  /** 取被控端剪贴板：文字或图片（其他类型返回 null）。 */
  async clipboardGet(): Promise<ClipboardJs | null> {
    const p = await this.connector.peer(this.deviceId);
    const d = await p.clipboardGet();
    if (d === null) {
      return null;
    }
    if (d.kind === 'text' && d.text !== null && d.text.length > 0) {
      return d;
    }
    if (d.kind === 'image' && d.image !== null && d.image.data.length > 0) {
      return d;
    }
    return null;
  }

  /**
   * 真正结束这个远程桌面（点「断开」、关掉会话）：除了 stop，还删掉本会话加的虚拟屏
   * （同一会话可能还被终端、文件用着，被控端不会自动删）。
   */
  close(): void {
    const mine = this.myVirtualIds.slice();
    const p = this.boundPeer;
    if (!this.stopped && mine.length > 0 && p !== null && this.peerAlive(p)) {
      for (const id of mine) {
        p.removeVirtualDisplay(id).catch(() => {});
      }
    }
    this.stop();
  }

  private stop(): void {
    if (this.stopped) {
      return;
    }
    this.stopRecording(true);
    this.stopped = true;
    this.stopAudio();
    // 关掉隐私屏（同一会话可能还被终端、文件用着，被控端不会自动关）
    if (this.privacyOn) {
      const p = this.boundPeer;
      if (p !== null && this.peerAlive(p)) {
        p.setPrivacy(false).catch(() => {});
      }
      this.privacyOn = false;
    }
    this.cancelReconnect();
    this.reconnectPending = false;
    this.dropChannel();
    if (this.listening) {
      this.listening = false;
      this.connector.removePeerListener(this.deviceId, this.peerListener);
    }
  }
}

// ---------------- 会话 → 控制器 ----------------

const controllers: Map<string, RemoteController> = new Map();

/** 会话对应的控制器（第一次进远程画面时建立并开始连接画面）。 */
export function remoteControllerFor(s: RemoteSession, connector: Connector): RemoteController {
  let c = controllers.get(s.id);
  if (c === undefined) {
    c = new RemoteController(s.id, connector, s.deviceId, s.title);
    controllers.set(s.id, c);
    c.start();
  }
  return c;
}

/**
 * 包一层 Navigator 的 SessionPresenter：会话关掉（断开、会话列表里关、退出登录）时把对应的控制器 close()
 * （停录像、关声音、关隐私屏、删自己加的虚拟屏），再交给 Navigator 出栈。AppModel.init 里装上。
 */
export class RemoteSessionsPresenter implements SessionPresenter {
  private inner: SessionPresenter;
  private sessions: Sessions;

  constructor(inner: SessionPresenter, sessions: Sessions) {
    this.inner = inner;
    this.sessions = sessions;
  }

  presentSession(id: string): void {
    this.inner.presentSession(id);
  }

  sessionsChanged(): void {
    const live = new Set<string>(this.sessions.items.map((it: SessionItem) => it.id));
    const gone: string[] = [];
    controllers.forEach((c: RemoteController, id: string) => {
      if (!live.has(id)) {
        gone.push(id);
      }
    });
    for (const id of gone) {
      controllers.get(id)?.close();
      controllers.delete(id);
    }
    this.inner.sessionsChanged();
  }
}
