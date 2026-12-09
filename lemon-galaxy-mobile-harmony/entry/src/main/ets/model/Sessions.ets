import galaxy from 'libgalaxy.so';
import { Peer, SshPeer, Terminal, TermSessionJs, TermStateJs } from 'libgalaxy.so';
import { errorText, PeerEvent, TermEvent } from '../core/Core';
import { hilog } from '@kit.PerformanceAnalysisKit';

/** 会话需要的连接能力（AppModel 实现，避免循环引用；安卓 ConnectionManager）。 */
export interface Connector {
  /** 一台设备的连接（终端、文件、远程桌面共用一条，断了重连） */
  peer(deviceId: string): Promise<Peer>;
  /** 一台 SSH 主机的连接（终端、文件共用一条） */
  connectSsh(hostId: string, title: string): Promise<SshPeer>;
  forgetPeer(deviceId: string): void;
  /** 订阅一台设备连接上的事件（路径变化、断开）；Peer 只有一个监听位，由连接池统一分发 */
  addPeerListener(deviceId: string, listener: (json: string) => void): void;
  removePeerListener(deviceId: string, listener: (json: string) => void): void;
  deviceName(deviceId: string): string;
  showToast(text: string, error: boolean): void;
}

/** 会话打开 / 关掉时通知界面（Navigator 实现：压栈进页面、关掉的页面出栈）。 */
export interface SessionPresenter {
  presentSession(id: string): void;
  sessionsChanged(): void;
}

/** 状态（终端标签同安卓 TabStatus：Connecting / Connected / Detached / Exited / Failed）。 */
export enum SessionState {
  CONNECTING = 0,
  OPEN = 1,
  EXITED = 2,
  FAILED = 3,
  DETACHED = 4
}

/**
 * 一个终端标签（安卓 TerminalTab）：目标是设备（可接续被控端保留的会话）或 SSH 主机，同一目标可开多个。
 * 屏幕模型在内核里，这里只转发输入与通知重画。
 */
@ObservedV2
export class TerminalSession {
  id: string;
  deviceId: string;
  hostId: string;
  /** 目标名（设备名 / SSH 主机名） */
  targetName: string;
  /** 标题：程序用 OSC 设置的标题，没有时是目标名 */
  @Trace title: string;
  @Trace state: SessionState = SessionState.CONNECTING;
  /** 失败原因 */
  @Trace message: string = '';
  /** 已退出时的退出码（-1 = 未知） */
  @Trace exitCode: number = -1;
  /** 有新输出时加一，终端视图据此取快照重画 */
  @Trace version: number = 0;
  /** SSH 连接路径（内核报的 direct / device:<名> / ssh:<名>，连上后才有） */
  @Trace sshVia: string = '';
  /** 被控端会话 id（设备终端；断线重连、接续用） */
  remoteSessionId: string = '';
  term: Terminal | null = null;
  cols: number = 80;
  rows: number = 24;
  private connector: Connector;
  private screenTitle: string = '';
  /** 每次连接加一：旧连接迟到的事件不再处理（安卓 Sink.active） */
  private generation: number = 0;
  /** 盯着设备连接的断开（连上后登记，断开 / 关掉时注销） */
  private peerWatch: ((json: string) => void) | null = null;

  constructor(id: string, connector: Connector, deviceId: string, hostId: string, targetName: string) {
    this.id = id;
    this.connector = connector;
    this.deviceId = deviceId;
    this.hostId = hostId;
    this.targetName = targetName;
    this.title = targetName;
  }

  get isSsh(): boolean {
    return this.hostId.length > 0;
  }

  /** 连接（attachId 非空时接续被控端那个会话）。 */
  async connect(attachId: string | null): Promise<void> {
    this.state = SessionState.CONNECTING;
    this.message = '';
    this.exitCode = -1;
    const gen = ++this.generation;
    const listener = (json: string) => {
      if (gen === this.generation) {
        this.onEvent(json);
      }
    };
    try {
      let term: Terminal;
      if (this.isSsh) {
        const ssh = await this.connector.connectSsh(this.hostId, this.targetName);
        this.sshVia = ssh.info().via;
        term = await ssh.openTerminal(this.cols, this.rows, listener);
      } else {
        const p = await this.connector.peer(this.deviceId);
        term = await p.openTerminal(this.cols, this.rows, attachId, listener);
      }
      if (gen !== this.generation) {
        // 等连接期间被断开 / 关掉了
        term.detach();
        return;
      }
      this.term = term;
      // 打开要等连接，期间视图量好的尺寸只记下了：连上后按当前尺寸补发一次（接续已有会话时也以本机视图为准）
      term.resize(this.cols, this.rows);
      if (!this.isSsh) {
        this.remoteSessionId = term.sessionId();
        this.watchPeer(gen);
      }
      // 被控端给的会话标题（shell 名），程序用 OSC 设置标题后会被覆盖
      try {
        const remoteTitle = term.title();
        if (remoteTitle.trim().length > 0 && this.title === this.targetName) {
          this.title = remoteTitle;
        }
      } catch (e) {
        // 拿不到标题不影响使用
      }
      this.state = SessionState.OPEN;
      this.version++;
    } catch (e) {
      if (gen !== this.generation) {
        return;
      }
      this.state = SessionState.FAILED;
      this.message = errorText(e);
      if (!this.isSsh) {
        this.connector.forgetPeer(this.deviceId);
      }
    }
  }

  /**
   * 端到端连接断了（网络切换、被控端下线）：标成已分离（有原因时标成失败），点重连即接续被控端保留的会话
   * （iOS TerminalSession closeWatch）。
   */
  private watchPeer(gen: number): void {
    this.unwatchPeer();
    const l = (json: string) => {
      const ev = JSON.parse(json) as PeerEvent;
      if (ev.type !== 'closed' || gen !== this.generation) {
        return;
      }
      if (this.state !== SessionState.OPEN && this.state !== SessionState.CONNECTING) {
        return;
      }
      this.generation++;
      this.dropTerm(false);
      const reason = ev.reason ?? '';
      if (reason.length > 0) {
        this.state = SessionState.FAILED;
        this.message = reason;
      } else {
        this.state = SessionState.DETACHED;
      }
      this.version++;
    };
    this.peerWatch = l;
    this.connector.addPeerListener(this.deviceId, l);
  }

  private unwatchPeer(): void {
    const l = this.peerWatch;
    this.peerWatch = null;
    if (l !== null) {
      this.connector.removePeerListener(this.deviceId, l);
    }
  }

  private onEvent(json: string): void {
    const ev = JSON.parse(json) as TermEvent;
    if (ev.type === 'output') {
      this.version++;
    } else if (ev.type === 'exit') {
      this.state = SessionState.EXITED;
      this.exitCode = ev.code !== undefined && ev.code !== null ? ev.code : -1;
      this.version++;
    }
  }

  /** 终端视图取到的屏幕标题（程序用 OSC 设置）：变了才更新，空则回到目标名（安卓 onTitleChanged）。 */
  setScreenTitle(title: string): void {
    if (title === this.screenTitle) {
      return;
    }
    this.screenTitle = title;
    this.title = title.trim().length > 0 ? title : this.targetName;
  }

  snapshot(scroll: number): TermStateJs | null {
    return this.term?.snapshot(scroll) ?? null;
  }

  write(text: string): void {
    if (this.state === SessionState.OPEN) {
      this.term?.write(text);
    }
  }

  /** 片段、输入框整段发送。 */
  sendText(text: string): void {
    this.write(text);
  }

  resize(cols: number, rows: number): void {
    if (cols === this.cols && rows === this.rows) {
      return;
    }
    this.cols = cols;
    this.rows = rows;
    this.term?.resize(cols, rows);
  }

  /** 断线后重连：设备会话接续原会话（被控端会回放最近输出），SSH 新开一个。 */
  reconnect(): void {
    const attach = !this.isSsh && this.remoteSessionId.length > 0 ? this.remoteSessionId : null;
    this.dropTerm(false);
    this.connect(attach);
  }

  /** 断开但被控端保留会话（之后可以接续）。 */
  detach(): void {
    this.generation++;
    this.dropTerm(false);
    this.state = SessionState.DETACHED;
  }

  /** 结束会话（被控端那边的 shell 也结束）。 */
  kill(): void {
    this.generation++;
    this.dropTerm(true);
  }

  private dropTerm(kill: boolean): void {
    this.unwatchPeer();
    const term = this.term;
    this.term = null;
    if (term !== null) {
      try {
        if (kill) {
          term.kill();
        } else {
          term.detach();
        }
      } catch (e) {
        hilog.warn(0x4c47, 'LemonGalaxy', 'terminal close: %{public}s', errorText(e));
      }
    }
  }
}

/**
 * 远程桌面会话在会话列表里的一项（标题、设备）。只是列表项：不连接、不取屏幕、不动连接池；
 * 连接、画面与工具都在 views/remote/RemoteController（按会话 id 对应，进远程画面时由 remoteControllerFor 建立），
 * 会话从 Sessions 里去掉时由 RemoteSessionsPresenter 收掉对应的控制器。
 */
@ObservedV2
export class RemoteSession {
  readonly id: string;
  readonly deviceId: string;
  @Trace title: string;

  constructor(id: string, deviceId: string, title: string) {
    this.id = id;
    this.deviceId = deviceId;
    this.title = title;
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
    if (this.terminal !== null) {
      return this.terminal.title.trim().length > 0 ? this.terminal.title : this.terminal.targetName;
    }
    return this.remote?.title ?? '';
  }

  get isRemote(): boolean {
    return this.remote !== null;
  }
}

/**
 * 打开中的会话（安卓 TerminalController + SessionHub）：终端标签（全局，可跨设备，同一目标可多开）与远程桌面。
 * 离开页面不断开；标签栏上方「会话」胶囊、平板侧栏「会话」分组回去。开 / 关会话时通知 presenter（Navigator）压栈 / 出栈。
 */
@ObservedV2
export class Sessions {
  @Trace items: SessionItem[] = [];
  /** 最近看的会话（胶囊、会话列表里的当前项；安卓 SessionHub.last） */
  @Trace activeId: string = '';
  /** 终端页当前标签（安卓 TerminalController.active） */
  @Trace terminalId: string = '';
  connector: Connector | null = null;
  presenter: SessionPresenter | null = null;
  private seq: number = 0;

  /** 胶囊上显示的会话：最近看的那个，没有就按列表顺序第一个（远程桌面在前、终端在后，同安卓）。 */
  get active(): SessionItem | null {
    for (const it of this.items) {
      if (it.id === this.activeId) {
        return it;
      }
    }
    const remote = this.items.find((x: SessionItem) => x.remote !== null);
    if (remote !== undefined) {
      return remote;
    }
    return this.items.length > 0 ? this.items[0] : null;
  }

  /** 全部终端标签（打开顺序）。 */
  get terminals(): TerminalSession[] {
    const out: TerminalSession[] = [];
    for (const it of this.items) {
      if (it.terminal !== null) {
        out.push(it.terminal);
      }
    }
    return out;
  }

  /** 终端页显示的标签：当前标签，没有就第一个。 */
  get activeTerminal(): TerminalSession | null {
    const all = this.terminals;
    for (const s of all) {
      if (s.id === this.terminalId) {
        return s;
      }
    }
    return all.length > 0 ? all[0] : null;
  }

  private add(item: SessionItem): void {
    this.items = this.items.concat([item]);
  }

  private present(id: string): void {
    this.activeId = id;
    this.presenter?.presentSession(id);
  }

  /**
   * 打开终端（安卓 TerminalController.open）：attach 非空时接续被控端那个会话（本机已开着就切过去，没连上就重连）；
   * 否则不要求新建时已有同目标的标签就切过去；都没有才新开一个标签。打开后进终端页。
   */
  private openTerminal(deviceId: string, hostId: string, title: string, attach: string | null, forceNew: boolean): void {
    const c = this.connector;
    if (c === null) {
      return;
    }
    for (const s of this.terminals) {
      const sameTarget = hostId.length > 0 ? s.hostId === hostId : (s.deviceId === deviceId && s.hostId.length === 0);
      if (attach !== null && attach.length > 0) {
        if (s.remoteSessionId === attach && sameTarget) {
          this.terminalId = s.id;
          if (s.state !== SessionState.OPEN) {
            s.connect(attach);
          }
          this.present(s.id);
          return;
        }
      } else if (!forceNew && sameTarget) {
        this.terminalId = s.id;
        this.present(s.id);
        return;
      }
    }
    const name = hostId.length > 0 ? title : c.deviceName(deviceId);
    const s = new TerminalSession('s' + (++this.seq), c, deviceId, hostId, name);
    this.add(new SessionItem(s.id, s, null));
    this.terminalId = s.id;
    s.connect(attach);
    this.present(s.id);
  }

  openDeviceTerminal(deviceId: string, attach: string | null = null, forceNew: boolean = false): void {
    this.openTerminal(deviceId, '', '', attach, forceNew);
  }

  openSshTerminal(hostId: string, title: string, forceNew: boolean = false): void {
    this.openTerminal('', hostId, title, null, forceNew);
  }

  /** 给某个终端标签的同一目标新开一个会话（终端页「新会话」）。 */
  newSessionLike(s: TerminalSession): void {
    if (s.isSsh) {
      this.openSshTerminal(s.hostId, s.targetName, true);
    } else {
      this.openDeviceTerminal(s.deviceId, null, true);
    }
  }

  openRemote(deviceId: string): void {
    const c = this.connector;
    if (c === null) {
      return;
    }
    // 同一台设备的远程桌面只开一个
    for (const it of this.items) {
      if (it.remote !== null && it.remote.deviceId === deviceId) {
        this.present(it.id);
        return;
      }
    }
    // 只登记列表项；连接由远程画面的控制器负责（Navigator 压栈进页面时建立）
    const s = new RemoteSession('s' + (++this.seq), deviceId, c.deviceName(deviceId));
    this.add(new SessionItem(s.id, null, s));
    this.present(s.id);
  }

  /** 终端页切换标签。 */
  selectTerminal(id: string): void {
    this.terminalId = id;
    this.activeId = id;
  }

  /** 回到某个会话（只记下，页面由 Navigator 压栈）。 */
  show(id: string): void {
    this.activeId = id;
    const it = this.items.find((x: SessionItem) => x.id === id);
    if (it !== undefined && it.terminal !== null) {
      this.terminalId = id;
    }
  }

  /** 关闭终端标签：kill 为假时只断开，被控端保留会话。 */
  closeTerminal(id: string, kill: boolean): void {
    const it = this.items.find((x: SessionItem) => x.id === id);
    if (it === undefined || it.terminal === null) {
      return;
    }
    if (kill) {
      it.terminal.kill();
    } else {
      it.terminal.detach();
    }
    this.remove(id);
  }

  /** 关闭会话（会话列表、侧栏）：终端断开（被控端保留，SSH 直接结束），远程桌面断开。 */
  close(id: string): void {
    const it = this.items.find((x: SessionItem) => x.id === id);
    if (it === undefined) {
      return;
    }
    if (it.terminal !== null) {
      this.closeTerminal(id, it.terminal.isSsh);
      return;
    }
    // 远程桌面：控制器由 presenter（RemoteSessionsPresenter）在 sessionsChanged 里收掉
    this.remove(id);
  }

  private remove(id: string): void {
    const rest = this.items.filter((x: SessionItem) => x.id !== id);
    this.items = rest;
    if (this.activeId === id) {
      this.activeId = rest.length > 0 ? rest[rest.length - 1].id : '';
    }
    if (this.terminalId === id) {
      const terms = rest.filter((x: SessionItem) => x.terminal !== null);
      this.terminalId = terms.length > 0 ? terms[terms.length - 1].id : '';
    }
    this.presenter?.sessionsChanged();
  }

  closeAll(): void {
    for (const it of this.items) {
      it.terminal?.detach();
    }
    this.items = [];
    this.activeId = '';
    this.terminalId = '';
    this.presenter?.sessionsChanged();
  }

  /** 被控端上保留的终端会话（会话面板）。 */
  async remoteSessions(deviceId: string): Promise<TermSessionJs[]> {
    const c = this.connector;
    if (c === null) {
      return [];
    }
    const p = await c.peer(deviceId);
    return await p.listTerminals();
  }

  async killRemote(deviceId: string, sessionId: string): Promise<void> {
    const c = this.connector;
    if (c === null) {
      return;
    }
    const p = await c.peer(deviceId);
    await p.killTerminal(sessionId);
  }
}

/** 让 ArkTS 知道 galaxy 模块被用到（类型从 libgalaxy.so 导入）。 */
export function coreVersion(): string {
  return galaxy.coreVersion();
}
