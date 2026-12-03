import galaxy from 'libgalaxy.so';
import { Display, DisplayInfoJs, Peer, SshPeer, Terminal, TermStateJs } from 'libgalaxy.so';
import { DisplayEvent, errorText, PeerEvent, TermEvent } from '../core/Core';
import { t } from '../core/I18n';
import { prefs, qualityOf } from './Prefs';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 会话需要的连接能力（AppModel 实现，避免循环引用）。 */
export interface Connector {
  peer(deviceId: string): Promise<Peer>;
  connectSsh(hostId: string, title: string): Promise<SshPeer>;
  forgetPeer(deviceId: string): void;
  deviceName(deviceId: string): string;
  showToast(text: string, error: boolean): void;
}

export enum SessionState {
  CONNECTING = 0,
  OPEN = 1,
  EXITED = 2,
  FAILED = 3
}

/** 一个终端会话：设备终端（可接续被控端保留的会话）或 SSH 终端。屏幕模型在内核里，这里只转发与通知重画。 */
@ObservedV2
export class TerminalSession {
  id: string;
  deviceId: string;
  hostId: string;
  attach: string | null;
  @Trace title: string;
  @Trace state: SessionState = SessionState.CONNECTING;
  @Trace message: string = '';
  /** 有新输出时加一，终端视图据此取快照重画 */
  @Trace version: number = 0;
  term: Terminal | null = null;
  private ssh: SshPeer | null = null;
  cols: number = 80;
  rows: number = 24;
  private connector: Connector;

  constructor(id: string, connector: Connector, deviceId: string, hostId: string, title: string, attach: string | null) {
    this.id = id;
    this.connector = connector;
    this.deviceId = deviceId;
    this.hostId = hostId;
    this.title = title;
    this.attach = attach;
  }

  async start(): Promise<void> {
    this.state = SessionState.CONNECTING;
    this.message = '';
    const listener = (json: string) => this.onEvent(json);
    try {
      if (this.hostId.length > 0) {
        this.ssh = await this.connector.connectSsh(this.hostId, this.title);
        this.term = await this.ssh.openTerminal(this.cols, this.rows, listener);
      } else {
        const p = await this.connector.peer(this.deviceId);
        this.term = await p.openTerminal(this.cols, this.rows, this.attach, listener);
        // 断线后重连要接回同一个被控端会话
        this.attach = this.term.sessionId();
      }
      this.state = SessionState.OPEN;
      this.version++;
    } catch (e) {
      this.state = SessionState.FAILED;
      this.message = errorText(e);
      if (this.deviceId.length > 0) {
        this.connector.forgetPeer(this.deviceId);
      }
    }
  }

  private onEvent(json: string): void {
    const ev = JSON.parse(json) as TermEvent;
    if (ev.type === 'output') {
      this.version++;
    } else if (ev.type === 'exit') {
      this.state = SessionState.EXITED;
      this.message = ev.code !== undefined && ev.code !== null ? t('terminal_exited_code', ev.code) : t('terminal_exited');
      this.attach = null;
      this.version++;
    }
  }

  snapshot(scroll: number): TermStateJs | null {
    return this.term?.snapshot(scroll) ?? null;
  }

  write(text: string): void {
    if (this.state === SessionState.OPEN) {
      this.term?.write(text);
    }
  }

  resize(cols: number, rows: number): void {
    if (cols === this.cols && rows === this.rows) {
      return;
    }
    this.cols = cols;
    this.rows = rows;
    this.term?.resize(cols, rows);
  }

  reconnect(): void {
    this.term = null;
    this.start();
  }

  /** 关闭：设备终端断开但被控端保留会话；SSH 直接结束。 */
  close(): void {
    this.term?.detach();
    this.ssh?.disconnect();
    this.term = null;
  }
}

/** 远程桌面会话：一块屏幕的画面（硬件解码直接画到 XComponent）与输入。 */
@ObservedV2
export class RemoteSession {
  id: string;
  deviceId: string;
  @Trace title: string;
  @Trace state: SessionState = SessionState.CONNECTING;
  @Trace message: string = '';
  @Trace displays: DisplayInfoJs[] = [];
  @Trace displayIndex: number = 0;
  @Trace videoW: number = 0;
  @Trace videoH: number = 0;
  @Trace firstFrame: boolean = false;
  @Trace mouseMode: boolean = prefs.remoteMouseMode;
  @Trace quality: string = prefs.defaultQuality;
  @Trace canControl: boolean = true;
  @Trace pathKind: string = '';
  /** 被控端回报的光标（开了本地画光标时），版本号变了界面才去取 */
  @Trace cursorVersion: number = 0;
  @Trace clientCursor: boolean = false;
  @Trace rttMs: number = 0;
  peer: Peer | null = null;
  display: Display | null = null;
  private surfaceId: string = '';
  private opening: boolean = false;
  private connector: Connector;

  constructor(id: string, connector: Connector, deviceId: string, title: string) {
    this.id = id;
    this.connector = connector;
    this.deviceId = deviceId;
    this.title = title;
  }

  async start(): Promise<void> {
    this.state = SessionState.CONNECTING;
    this.message = '';
    this.firstFrame = false;
    try {
      const p = await this.connector.peer(this.deviceId);
      this.peer = p;
      const info = p.info();
      this.canControl = info.canControl;
      this.pathKind = info.path.kind;
      this.rttMs = info.path.rttMs;
      p.setListener((json: string) => this.onPeerEvent(json));
      const list = await p.listDisplays();
      this.displays = list;
      let idx = 0;
      for (let i = 0; i < list.length; i++) {
        if (list[i].primary) {
          idx = i;
        }
      }
      this.displayIndex = idx;
      await this.openDisplay();
    } catch (e) {
      hilog.error(0x4c47, 'LemonGalaxy', 'remote start failed: %{public}s %{public}s', errorText(e), (e as Error)?.stack ?? '');
      this.fail(errorText(e));
    }
  }

  private fail(msg: string): void {
    this.state = SessionState.FAILED;
    this.message = msg;
    this.connector.forgetPeer(this.deviceId);
  }

  private onPeerEvent(json: string): void {
    const ev = JSON.parse(json) as PeerEvent;
    if (ev.type === 'path') {
      this.pathKind = ev.kind ?? '';
      this.rttMs = ev.rttMs ?? 0;
    } else if (ev.type === 'closed' && this.state !== SessionState.FAILED) {
      this.display = null;
      this.fail(ev.reason ?? t('terminal_disconnected'));
    }
  }

  /** XComponent 建好 / 销毁时调用（id 为空表示没有表面了）。 */
  setSurface(id: string): void {
    this.surfaceId = id;
    const d = this.display;
    if (d !== null) {
      d.setSurface(id.length > 0 ? id : '0');
    } else if (id.length > 0 && this.peer !== null && this.state === SessionState.CONNECTING) {
      this.openDisplay();
    }
  }

  private async openDisplay(): Promise<void> {
    const p = this.peer;
    if (p === null || this.surfaceId.length === 0 || this.opening || this.displays.length === 0) {
      return;
    }
    this.opening = true;
    const q = qualityOf(this.quality);
    const disp = this.displays[Math.min(this.displayIndex, this.displays.length - 1)];
    try {
      const d = await p.openDisplay(disp.id, q.fps, q.kbps, !this.canControl, this.surfaceId, (json: string) => this.onDisplayEvent(json));
      this.display = d;
      // 被控端支持时本地画光标（跟手），画面里不再画
      this.clientCursor = (this.peer?.info().capabilities ?? []).indexOf('client_cursor') >= 0;
      if (this.clientCursor) {
        d.setClientCursor(true);
      }
      this.state = SessionState.OPEN;
    } catch (e) {
      hilog.error(0x4c47, 'LemonGalaxy', 'open display failed: %{public}s %{public}s', errorText(e), (e as Error)?.stack ?? '');
      this.fail(errorText(e));
    }
    this.opening = false;
  }

  private onDisplayEvent(json: string): void {
    const ev = JSON.parse(json) as DisplayEvent;
    if (ev.type === 'config') {
      this.videoW = ev.width ?? 0;
      this.videoH = ev.height ?? 0;
    } else if (ev.type === 'firstFrame') {
      this.firstFrame = true;
    } else if (ev.type === 'cursor') {
      this.cursorVersion++;
    } else if (ev.type === 'closed' && ev.reason !== 'stopped' && this.state === SessionState.OPEN) {
      this.display = null;
      this.fail(ev.reason ?? t('rd_failed'));
    }
  }

  async switchDisplay(i: number): Promise<void> {
    if (i === this.displayIndex || i < 0 || i >= this.displays.length) {
      return;
    }
    this.displayIndex = i;
    await this.reopen();
  }

  /** 改画质：码率、帧率都可能变，重开画面（与安卓一致）。 */
  async setQuality(key: string): Promise<void> {
    if (key === this.quality) {
      return;
    }
    this.quality = key;
    await this.reopen();
  }

  private async reopen(): Promise<void> {
    const d = this.display;
    this.display = null;
    d?.stop();
    this.firstFrame = false;
    this.videoW = 0;
    this.videoH = 0;
    this.state = SessionState.CONNECTING;
    await this.openDisplay();
  }

  async retry(): Promise<void> {
    this.display?.stop();
    this.display = null;
    this.peer = null;
    await this.start();
  }

  close(): void {
    this.display?.stop();
    this.display = null;
  }
}

export class SessionItem {
  id: string;
  terminal: TerminalSession | null;
  remote: RemoteSession | null;

  constructor(id: string, terminal: TerminalSession | null, remote: RemoteSession | null) {
    this.id = id;
    this.terminal = terminal;
    this.remote = remote;
  }

  get title(): string {
    return this.terminal?.title ?? this.remote?.title ?? '';
  }

  get isRemote(): boolean {
    return this.remote !== null;
  }
}

/** 打开中的会话：手机上全屏层呈现，收起后标签栏上方有「会话」胶囊回去；平板侧栏有「会话」分组。 */
@ObservedV2
export class Sessions {
  @Trace items: SessionItem[] = [];
  @Trace activeId: string = '';
  @Trace shown: boolean = false;
  connector: Connector | null = null;
  private seq: number = 0;

  get active(): SessionItem | null {
    for (const it of this.items) {
      if (it.id === this.activeId) {
        return it;
      }
    }
    return this.items.length > 0 ? this.items[this.items.length - 1] : null;
  }

  private add(item: SessionItem): void {
    this.items = this.items.concat([item]);
    this.activeId = item.id;
    this.shown = true;
  }

  openDeviceTerminal(deviceId: string, attach: string | null): void {
    const c = this.connector;
    if (c === null) {
      return;
    }
    const s = new TerminalSession('s' + (++this.seq), c, deviceId, '', c.deviceName(deviceId), attach);
    this.add(new SessionItem(s.id, s, null));
    s.start();
  }

  openSshTerminal(hostId: string, title: string): void {
    const c = this.connector;
    if (c === null) {
      return;
    }
    const s = new TerminalSession('s' + (++this.seq), c, '', hostId, title, null);
    this.add(new SessionItem(s.id, s, null));
    s.start();
  }

  openRemote(deviceId: string): void {
    const c = this.connector;
    if (c === null) {
      return;
    }
    // 同一台设备的远程桌面只开一个
    for (const it of this.items) {
      if (it.remote !== null && it.remote.deviceId === deviceId) {
        this.activeId = it.id;
        this.shown = true;
        return;
      }
    }
    const s = new RemoteSession('s' + (++this.seq), c, deviceId, c.deviceName(deviceId));
    this.add(new SessionItem(s.id, null, s));
    s.start();
  }

  show(id: string): void {
    this.activeId = id;
    this.shown = true;
  }

  close(id: string): void {
    const rest: SessionItem[] = [];
    for (const it of this.items) {
      if (it.id === id) {
        it.terminal?.close();
        it.remote?.close();
      } else {
        rest.push(it);
      }
    }
    this.items = rest;
    if (this.activeId === id) {
      this.activeId = rest.length > 0 ? rest[rest.length - 1].id : '';
    }
    if (rest.length === 0) {
      this.shown = false;
    }
  }

  closeAll(): void {
    for (const it of this.items) {
      it.terminal?.close();
      it.remote?.close();
    }
    this.items = [];
    this.activeId = '';
    this.shown = false;
  }
}

/** 让 ArkTS 知道 galaxy 模块被用到（类型从 libgalaxy.so 导入）。 */
export function coreVersion(): string {
  return galaxy.coreVersion();
}
