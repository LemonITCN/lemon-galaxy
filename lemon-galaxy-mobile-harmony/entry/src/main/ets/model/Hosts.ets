import { hilog } from '@kit.PerformanceAnalysisKit';
import { Client, DeviceJs, VaultDataJs, VaultEntryJs, SshAuthJs } from 'libgalaxy.so';
import { errorText } from '../core/Core';

/*
 * 设备与主机的数据（照安卓 app/HostsController.kt）：账号设备 + 加密库条目，树 / 平铺生成，
 * 收藏、移动、文件夹展开收起、保存、删除、移除设备。界面读 app.hosts.data（整体替换，读它的界面自动重画）。
 */

const TAG = 'LemonGalaxy';

/** 加密库条目类型（VaultDataJs.type）。 */
export class VaultType {
  static readonly FOLDER: string = 'folder';
  static readonly DEVICE_META: string = 'deviceMeta';
  static readonly SSH_HOST: string = 'sshHost';
  static readonly RDP_HOST: string = 'rdpHost';
  static readonly CREDENTIAL: string = 'credential';
  static readonly SNIPPET: string = 'snippet';
  static readonly KNOWN_HOST: string = 'knownHost';
}

/** 条目内容深拷贝（ArkTS 没有对象展开，用 JSON 往返）。 */
export function copyData(d: VaultDataJs): VaultDataJs {
  return JSON.parse(JSON.stringify(d)) as VaultDataJs;
}

/** 条目深拷贝。 */
export function copyEntry(e: VaultEntryJs): VaultEntryJs {
  return JSON.parse(JSON.stringify(e)) as VaultEntryJs;
}

export function newEntry(folderId: string | null, data: VaultDataJs): VaultEntryJs {
  const e: VaultEntryJs = { id: '', folderId: folderId, sort: 0, updatedAt: Date.now(), data: data };
  return e;
}

function str(v: string | null | undefined): string {
  return v ?? '';
}

function tagsOf(d: VaultDataJs): string[] {
  return d.tags ?? [];
}

/** 临时协助连上的设备（合成 id assist:…，安卓 AssistPeers）：不在账号设备列表里，但界面要能按 id 找到名称与平台。 */
export const ASSIST_PREFIX: string = 'assist:';

/** 某一时刻的设备 + 加密库快照（安卓 HostsData）。 */
export class HostsData {
  readonly devices: DeviceJs[];
  readonly vault: VaultEntryJs[];
  /** 临时协助连上的设备 */
  readonly assist: DeviceJs[];

  constructor(devices: DeviceJs[], vault: VaultEntryJs[], assist: DeviceJs[]) {
    this.devices = devices;
    this.vault = vault;
    this.assist = assist;
  }

  entry(id: string): VaultEntryJs | null {
    return this.vault.find((e: VaultEntryJs) => e.id === id) ?? null;
  }

  /** 设备：账号设备列表里没有时再看临时协助连上的设备。 */
  device(id: string): DeviceJs | null {
    const d = this.devices.find((x: DeviceJs) => x.id === id);
    if (d !== undefined) {
      return d;
    }
    if (id.startsWith(ASSIST_PREFIX)) {
      return this.assist.find((x: DeviceJs) => x.id === id) ?? null;
    }
    return null;
  }

  /** 设备离线（局域网里也没发现）且内核说能远程开机。 */
  canWake(id: string): boolean {
    const d = this.device(id);
    return d !== null && d.canWake && !d.online && !d.lanSeen;
  }

  metaFor(deviceId: string): VaultEntryJs | null {
    return this.vault.find((e: VaultEntryJs) => e.data.type === VaultType.DEVICE_META && e.data.deviceId === deviceId) ?? null;
  }

  ofType(type: string): VaultEntryJs[] {
    return this.vault.filter((e: VaultEntryJs) => e.data.type === type);
  }

  get folders(): VaultEntryJs[] {
    return this.ofType(VaultType.FOLDER);
  }

  get credentials(): VaultEntryJs[] {
    return this.ofType(VaultType.CREDENTIAL);
  }

  get snippets(): VaultEntryJs[] {
    return this.ofType(VaultType.SNIPPET);
  }

  get sshHosts(): VaultEntryJs[] {
    return this.ofType(VaultType.SSH_HOST);
  }

  get knownHosts(): VaultEntryJs[] {
    return this.ofType(VaultType.KNOWN_HOST);
  }

  deviceName(id: string): string {
    const m = this.metaFor(id);
    const alias = m !== null ? str(m.data.alias).trim() : '';
    if (alias.length > 0) {
      return alias;
    }
    const d = this.device(id);
    return d !== null ? d.hostname : id.substring(0, 8);
  }

  /** SSH 主机名称（条目不在时为 id）。 */
  sshLabel(id: string): string {
    const e = this.entry(id);
    return e !== null && e.data.type === VaultType.SSH_HOST ? str(e.data.label) : id;
  }

  /** 文件夹的完整路径「A / B」（移动对话框、搜索结果、编辑页的文件夹选择用）。 */
  folderPath(folderId: string | null | undefined): string {
    const parts: string[] = [];
    let cur: string | null = folderId ?? null;
    let guard = 0;
    while (cur !== null && cur.length > 0 && guard++ < 32) {
      const e = this.entry(cur);
      if (e === null || e.data.type !== VaultType.FOLDER) {
        break;
      }
      parts.unshift(str(e.data.name));
      cur = e.folderId;
    }
    return parts.join(' / ');
  }
}

/** 树里的一个可连接条目（安卓 HostItem：Device / Ssh / Rdp）。 */
export class HostItem {
  /** device / ssh / rdp */
  readonly kind: string;
  /** 设备（kind = device） */
  readonly device: DeviceJs | null;
  /** SSH / RDP 的条目；设备时是它的 DeviceMeta 条目（可能没有） */
  readonly entry: VaultEntryJs | null;

  private constructor(kind: string, device: DeviceJs | null, entry: VaultEntryJs | null) {
    this.kind = kind;
    this.device = device;
    this.entry = entry;
  }

  static ofDevice(d: DeviceJs, meta: VaultEntryJs | null): HostItem {
    return new HostItem('device', d, meta);
  }

  static ofSsh(e: VaultEntryJs): HostItem {
    return new HostItem('ssh', null, e);
  }

  static ofRdp(e: VaultEntryJs): HostItem {
    return new HostItem('rdp', null, e);
  }

  get isDevice(): boolean {
    return this.kind === 'device';
  }

  get isSsh(): boolean {
    return this.kind === 'ssh';
  }

  get isRdp(): boolean {
    return this.kind === 'rdp';
  }

  /** 条目内容（设备没有 DeviceMeta 时为 null） */
  get data(): VaultDataJs | null {
    return this.entry?.data ?? null;
  }

  /** 设备 id / 条目 id */
  get id(): string {
    return this.isDevice ? this.device!.id : this.entry!.id;
  }

  get key(): string {
    return this.kind + ':' + this.id;
  }

  get folderId(): string | null {
    return this.entry?.folderId ?? null;
  }

  get title(): string {
    if (this.isDevice) {
      const alias = str(this.data?.alias).trim();
      return alias.length > 0 ? alias : this.device!.hostname;
    }
    return str(this.data?.label);
  }

  get tags(): string[] {
    const d = this.data;
    return d === null ? [] : tagsOf(d);
  }

  get favorite(): boolean {
    return this.data?.favorite ?? false;
  }

  get sort(): number {
    if (this.isDevice && this.entry === null) {
      return Number.MAX_SAFE_INTEGER;
    }
    return this.entry?.sort ?? 0;
  }

  get note(): string {
    return str(this.data?.note);
  }

  get searchText(): string {
    const parts: string[] = [];
    if (this.isDevice) {
      const d = this.device!;
      parts.push(this.title, d.hostname, d.osVersion, this.note);
    } else {
      const h = this.data!;
      parts.push(str(h.label), str(h.host), str(h.username), str(h.note));
    }
    return parts.concat(this.tags).join('\n').toLowerCase();
  }

  /** SSH：user@host[:port]；RDP：[user@]host[:port] */
  get address(): string {
    const h = this.data;
    if (h === null || this.isDevice) {
      return '';
    }
    const port = h.port ?? 0;
    if (this.isSsh) {
      return str(h.username) + '@' + str(h.host) + (port !== 22 ? ':' + port : '');
    }
    const user = str(h.username);
    return (user.trim().length > 0 ? user + '@' : '') + str(h.host) + (port !== 3389 ? ':' + port : '');
  }

  /** 设备在线或局域网可达（安卓 reachable） */
  get reachable(): boolean {
    const d = this.device;
    return d !== null && (d.online || d.lanSeen);
  }

  /** 设备有没有图形界面（能远程桌面，安卓 hasDisplay）：macOS / Windows / Linux */
  get hasDisplay(): boolean {
    const p = this.device?.platform ?? '';
    return p === 'macos' || p === 'windows' || p === 'linux';
  }
}

/** 列表里的一行：文件夹或条目（安卓 TreeRow）。path：搜索 / 筛选结果里条目所在的文件夹路径。 */
export class TreeRow {
  readonly depth: number;
  readonly folder: VaultEntryJs | null;
  readonly item: HostItem | null;
  readonly expanded: boolean;
  readonly count: number;
  readonly path: string;

  constructor(depth: number, folder: VaultEntryJs | null, item: HostItem | null, expanded: boolean, count: number, path: string) {
    this.depth = depth;
    this.folder = folder;
    this.item = item;
    this.expanded = expanded;
    this.count = count;
    this.path = path;
  }

  get key(): string {
    return this.folder !== null ? 'folder:' + this.folder.id : this.item!.key;
  }
}

function compareNum(a: number, b: number): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

function compareStr(a: string, b: string): number {
  return a < b ? -1 : (a > b ? 1 : 0);
}

/** 树的生成（安卓 HostTree，纯函数）。 */
export class HostTree {
  static items(data: HostsData): HostItem[] {
    const metaByDevice: Map<string, VaultEntryJs> = new Map();
    for (const e of data.vault) {
      if (e.data.type === VaultType.DEVICE_META && e.data.deviceId !== undefined) {
        metaByDevice.set(e.data.deviceId, e);
      }
    }
    const out: HostItem[] = [];
    // 手机端只能主控、不能被控，不出现在可连接列表里
    for (const d of data.devices) {
      if (d.kind !== 'mobile') {
        out.push(HostItem.ofDevice(d, metaByDevice.get(d.id) ?? null));
      }
    }
    for (const e of data.vault) {
      if (e.data.type === VaultType.SSH_HOST) {
        out.push(HostItem.ofSsh(e));
      }
    }
    for (const e of data.vault) {
      if (e.data.type === VaultType.RDP_HOST) {
        out.push(HostItem.ofRdp(e));
      }
    }
    return out;
  }

  static allTags(data: HostsData): string[] {
    const set = new Set<string>();
    for (const it of HostTree.items(data)) {
      for (const tg of it.tags) {
        set.add(tg);
      }
    }
    return Array.from(set).sort(compareStr);
  }

  /**
   * 生成列表行。query / tag / favoritesOnly 任一生效时返回平铺结果（收藏优先、再按标题，带文件夹路径），
   * 否则返回按展开状态折叠的树。tag 为 '' 表示不按标签筛。
   */
  static rows(data: HostsData, query: string, tag: string, favoritesOnly: boolean): TreeRow[] {
    const all = HostTree.items(data);
    const q = query.trim().toLowerCase();
    if (q.length > 0 || tag.length > 0 || favoritesOnly) {
      const parts = q.split(' ');
      const list = all.filter((it: HostItem) => (q.length === 0 || parts.every((p: string) => it.searchText.indexOf(p) >= 0))
        && (tag.length === 0 || it.tags.indexOf(tag) >= 0)
        && (!favoritesOnly || it.favorite));
      list.sort((a: HostItem, b: HostItem) => {
        if (a.favorite !== b.favorite) {
          return a.favorite ? -1 : 1;
        }
        return compareStr(a.title.toLowerCase(), b.title.toLowerCase());
      });
      return list.map((it: HostItem) => new TreeRow(0, null, it, false, 0, data.folderPath(it.folderId)));
    }
    const folders = data.folders;
    const folderIds = new Set<string>(folders.map((f: VaultEntryJs) => f.id));
    const parentOf = (id: string | null): string => (id !== null && folderIds.has(id)) ? id : '';
    const foldersByParent: Map<string, VaultEntryJs[]> = new Map();
    for (const f of folders) {
      const p = parentOf(f.folderId);
      const arr = foldersByParent.get(p) ?? [];
      arr.push(f);
      foldersByParent.set(p, arr);
    }
    const itemsByFolder: Map<string, HostItem[]> = new Map();
    for (const it of all) {
      const p = parentOf(it.folderId);
      const arr = itemsByFolder.get(p) ?? [];
      arr.push(it);
      itemsByFolder.set(p, arr);
    }
    const out: TreeRow[] = [];
    const countIn = (folderId: string, guard: number): number => {
      let n = (itemsByFolder.get(folderId) ?? []).length;
      if (guard < 32) {
        for (const c of foldersByParent.get(folderId) ?? []) {
          n += countIn(c.id, guard + 1);
        }
      }
      return n;
    };
    const walk = (parent: string, depth: number): void => {
      if (depth > 32) {
        return;
      }
      const subs = (foldersByParent.get(parent) ?? []).slice().sort((a: VaultEntryJs, b: VaultEntryJs) => compareNum(a.sort, b.sort));
      for (const f of subs) {
        const expanded = f.data.expanded ?? false;
        out.push(new TreeRow(depth, f, null, expanded, countIn(f.id, 0), ''));
        if (expanded) {
          walk(f.id, depth + 1);
        }
      }
      const items = (itemsByFolder.get(parent) ?? []).slice().sort((a: HostItem, b: HostItem) => {
        const na = a.isDevice && a.entry === null ? 1 : 0;
        const nb = b.isDevice && b.entry === null ? 1 : 0;
        if (na !== nb) {
          return na - nb;
        }
        const s = compareNum(a.sort, b.sort);
        if (s !== 0) {
          return s;
        }
        const oa = a.isDevice && a.device!.online ? 0 : 1;
        const ob = b.isDevice && b.device!.online ? 0 : 1;
        if (oa !== ob) {
          return oa - ob;
        }
        return compareStr(a.title.toLowerCase(), b.title.toLowerCase());
      });
      for (const it of items) {
        out.push(new TreeRow(depth, null, it, false, 0, ''));
      }
    };
    walk('', 0);
    return out;
  }

  /** 某个文件夹及其所有子孙文件夹的 id（移动时不能移进自己）。 */
  static descendants(data: HostsData, folderId: string): Set<string> {
    const result = new Set<string>([folderId]);
    let changed = true;
    while (changed) {
      changed = false;
      for (const f of data.folders) {
        if (f.folderId !== null && result.has(f.folderId) && !result.has(f.id)) {
          result.add(f.id);
          changed = true;
        }
      }
    }
    return result;
  }
}

/** 默认 SSH 认证（连接时再问密码）。 */
export function passwordAuth(password: string | null): SshAuthJs {
  const a: SshAuthJs = { type: 'password', password: password };
  return a;
}

/** 设备与主机：设备列表 + 加密库条目的增删改（安卓 HostsController）。 */
@ObservedV2
export class Hosts {
  @Trace data: HostsData = new HostsData([], [], []);
  @Trace refreshing: boolean = false;
  private clientOf: () => Client | null = () => null;
  private onError: (msg: string) => void = (msg: string) => {};
  private assist: Map<string, DeviceJs> = new Map();

  bind(clientOf: () => Client | null, onError: (msg: string) => void): void {
    this.clientOf = clientOf;
    this.onError = onError;
  }

  /** 重读设备与加密库（内核 devices / vault 事件、每次保存后）。 */
  reload(): void {
    const c = this.clientOf();
    if (c === null) {
      this.data = new HostsData([], [], Array.from(this.assist.values()));
      return;
    }
    let devices: DeviceJs[] = [];
    let vault: VaultEntryJs[] = [];
    try {
      devices = c.devices();
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'devices: %{public}s', errorText(e));
    }
    try {
      vault = JSON.parse(c.vaultEntries()) as VaultEntryJs[];
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'vault entries: %{public}s', errorText(e));
    }
    this.data = new HostsData(devices, vault, Array.from(this.assist.values()));
  }

  clear(): void {
    this.assist.clear();
    this.data = new HostsData([], [], []);
  }

  /** 记下临时协助连上的设备（合成 id）。 */
  putAssist(d: DeviceJs): void {
    this.assist.set(d.id, d);
    this.data = new HostsData(this.data.devices, this.data.vault, Array.from(this.assist.values()));
  }

  /** 下拉刷新：向服务器要设备列表后重读。 */
  async refresh(): Promise<void> {
    const c = this.clientOf();
    if (c === null) {
      return;
    }
    this.refreshing = true;
    try {
      await c.refreshDevices();
    } catch (e) {
      this.onError(errorText(e));
    }
    this.reload();
    this.refreshing = false;
  }

  /** 远程开机：返回代发设备名（空字符串表示本机），失败抛出。 */
  async wake(deviceId: string): Promise<string[]> {
    const c = this.clientOf();
    if (c === null) {
      return [];
    }
    return await c.wakeDevice(deviceId);
  }

  private launchSafe(block: (c: Client) => Promise<void>): void {
    const c = this.clientOf();
    if (c === null) {
      return;
    }
    block(c).catch((e: Object) => {
      const msg = errorText(e);
      if (msg.length > 0) {
        this.onError(msg);
      }
    }).finally(() => this.reload());
  }

  save(entry: VaultEntryJs, done?: (saved: VaultEntryJs) => void): void {
    this.launchSafe(async (c: Client) => {
      const saved = JSON.parse(await c.vaultSave(JSON.stringify(entry))) as VaultEntryJs;
      if (done !== undefined) {
        done(saved);
      }
    });
  }

  /** 等结果的保存（编辑页用：保存时转圈，出错抛出、就地显示，存成功才关；iOS EditorForm）。 */
  async saveAwait(entry: VaultEntryJs): Promise<void> {
    const c = this.clientOf();
    if (c === null) {
      return;
    }
    try {
      await c.vaultSave(JSON.stringify(entry));
    } finally {
      this.reload();
    }
  }

  /** 等结果的删除（编辑页里的删除，出错抛出）。 */
  async deleteAwait(id: string): Promise<void> {
    const c = this.clientOf();
    if (c === null) {
      return;
    }
    try {
      await c.vaultDelete(id);
    } finally {
      this.reload();
    }
  }

  private entryFor(id: string | null, folderId: string | null, data: VaultDataJs): VaultEntryJs {
    const existing = id !== null && id.length > 0 ? this.data.entry(id) : null;
    if (existing !== null) {
      const e = copyEntry(existing);
      e.data = data;
      e.folderId = folderId;
      return e;
    }
    return newEntry(folderId, data);
  }

  /** 保存条目内容：已有的换掉内容与文件夹，没有就新建。 */
  saveData(id: string | null, folderId: string | null, data: VaultDataJs): void {
    this.save(this.entryFor(id, folderId, data));
  }

  /** saveData 的等结果版本（出错抛出）。 */
  async saveDataAwait(id: string | null, folderId: string | null, data: VaultDataJs): Promise<void> {
    await this.saveAwait(this.entryFor(id, folderId, data));
  }

  delete(id: string): void {
    this.launchSafe(async (c: Client) => {
      await c.vaultDelete(id);
    });
  }

  removeDevice(deviceId: string): void {
    const meta = this.data.metaFor(deviceId);
    this.launchSafe(async (c: Client) => {
      await c.removeDevice(deviceId);
      if (meta !== null) {
        await c.vaultDelete(meta.id);
      }
    });
  }

  setFolderExpanded(folder: VaultEntryJs, expanded: boolean): void {
    if (folder.data.type !== VaultType.FOLDER) {
      return;
    }
    const e = copyEntry(folder);
    e.data.expanded = expanded;
    // 先改本地，界面立即响应
    const d = this.data;
    this.data = new HostsData(d.devices, d.vault.map((x: VaultEntryJs) => x.id === folder.id ? e : x), d.assist);
    this.save(e);
  }

  /** 设备的别名、标签、收藏、所在文件夹存在 DeviceMeta 里；还没有就新建一条。 */
  updateDeviceMeta(deviceId: string, folderId: string | null, moveFolder: boolean, block: (m: VaultDataJs) => VaultDataJs): void {
    this.save(this.deviceMetaEntry(deviceId, folderId, moveFolder, block));
  }

  /** updateDeviceMeta 的等结果版本（出错抛出）。 */
  async updateDeviceMetaAwait(deviceId: string, folderId: string | null, moveFolder: boolean,
    block: (m: VaultDataJs) => VaultDataJs): Promise<void> {
    await this.saveAwait(this.deviceMetaEntry(deviceId, folderId, moveFolder, block));
  }

  private deviceMetaEntry(deviceId: string, folderId: string | null, moveFolder: boolean,
    block: (m: VaultDataJs) => VaultDataJs): VaultEntryJs {
    const existing = this.data.metaFor(deviceId);
    let meta: VaultDataJs;
    if (existing !== null) {
      meta = copyData(existing.data);
    } else {
      const m: VaultDataJs = { type: VaultType.DEVICE_META, deviceId: deviceId, alias: null, tags: [], note: '', favorite: false };
      meta = m;
    }
    const entry = existing !== null ? copyEntry(existing) : newEntry(null, meta);
    entry.data = block(meta);
    if (moveFolder) {
      entry.folderId = folderId;
    }
    return entry;
  }

  toggleFavorite(item: HostItem): void {
    if (item.isDevice) {
      this.updateDeviceMeta(item.device!.id, null, false, (m: VaultDataJs) => {
        m.favorite = !(m.favorite ?? false);
        return m;
      });
    } else if (item.entry !== null) {
      const e = copyEntry(item.entry);
      e.data.favorite = !(e.data.favorite ?? false);
      this.save(e);
    }
  }

  move(item: HostItem, folderId: string | null): void {
    if (item.isDevice) {
      this.updateDeviceMeta(item.device!.id, folderId, true, (m: VaultDataJs) => m);
    } else if (item.entry !== null) {
      const e = copyEntry(item.entry);
      e.folderId = folderId;
      this.save(e);
    }
  }

  moveFolder(folder: VaultEntryJs, parent: string | null): void {
    const e = copyEntry(folder);
    e.folderId = parent;
    this.save(e);
  }
}
