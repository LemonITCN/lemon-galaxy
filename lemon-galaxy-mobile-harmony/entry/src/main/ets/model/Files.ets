import { preferences } from '@kit.ArkData';
import { FileClient, FileEntryJs } from 'libgalaxy.so';
import { errorText } from '../core/Core';
import { app } from './AppModel';
import { TargetRef } from './Navigator';

/*
 * 远端文件浏览（照安卓 ui/files/FileBrowser.kt 的 FileBrowserController / FileBrowserState）。
 * 设备走 Peer.files()，SSH 主机走 SshPeer.files()（SFTP）；连接都从 AppModel 的连接池拿（终端、文件共用一条）。
 */

/** 条目类型（内核 FileEntryJs.kind）。 */
export class FileKind {
  static readonly FILE: string = 'file';
  static readonly DIR: string = 'dir';
  static readonly SYMLINK: string = 'symlink';
  static readonly OTHER: string = 'other';
}

/** 排序键（安卓 SortKey，偏好里存 key）。 */
export class SortKey {
  static readonly NAME: string = 'name';
  static readonly SIZE: string = 'size';
  static readonly MODIFIED: string = 'modified';

  static of(key: string): string {
    return key === SortKey.SIZE || key === SortKey.MODIFIED ? key : SortKey.NAME;
  }
}

/** 文本编辑器最多读 2 MB（安卓 MAX_EDIT_BYTES）。 */
export const MAX_EDIT_BYTES: number = 2097152;

/** 面包屑里的一段：显示名与它的完整路径。 */
export class PathCrumb {
  name: string;
  path: string;

  constructor(name: string, path: string) {
    this.name = name;
    this.path = path;
  }
}

/** 连接目标的显示名（设备别名 / 主机名，SSH 主机名称）。 */
export function targetName(target: TargetRef): string {
  return target.isDevice ? app.deviceName(target.id) : app.hosts.data.sshLabel(target.id);
}

/** 目标的文件客户端（安卓 ConnectionManager.files）：连接池里有就复用，断了重连。 */
export async function fileClient(target: TargetRef): Promise<FileClient> {
  if (target.isDevice) {
    const p = await app.peer(target.id);
    return p.files();
  }
  const s = await app.connectSsh(target.id, targetName(target));
  return s.files();
}

/** 路径的最后一段（文件名）。 */
export function baseName(path: string): string {
  const i = path.lastIndexOf('/');
  return i >= 0 ? path.substring(i + 1) : path;
}

/** 路径的上一级（根的上一级还是根）。 */
export function parentOf(path: string): string {
  const i = path.lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : '/';
}

/** 文件名自然排序：数字按数值比，不分大小写（同 Finder / iOS localizedStandardCompare） */
const NATURAL: Intl.Collator = new Intl.Collator(undefined, { numeric: true, sensitivity: 'base' });

/** 权限字符串（安卓 permString）：drwxr-xr-x。 */
export function permString(kind: string, mode: number): string {
  let t = '-';
  if (kind === FileKind.DIR) {
    t = 'd';
  } else if (kind === FileKind.SYMLINK) {
    t = 'l';
  } else if (kind === FileKind.OTHER) {
    t = 's';
  }
  const chars = 'rwxrwxrwx';
  let s = t;
  for (let i = 0; i < 9; i++) {
    s += (mode & (1 << (8 - i))) !== 0 ? chars.charAt(i) : '-';
  }
  return s;
}

/** 八进制三位（不足补 0）。 */
export function octalOf(mode: number): string {
  const s = (mode >>> 0).toString(8);
  return s.length >= 3 ? s : '000'.substring(s.length) + s;
}

const TEXT_EXT: Set<string> = new Set<string>([
  'txt', 'md', 'log', 'conf', 'cfg', 'ini', 'json', 'yaml', 'yml', 'toml', 'xml', 'html', 'css', 'js', 'ts', 'kt', 'java',
  'rs', 'go', 'py', 'rb', 'sh', 'bash', 'zsh', 'c', 'h', 'cpp', 'hpp', 'sql', 'env', 'properties', 'gradle', 'csv', 'service'
]);

/** 扩展名（小写，没有为 ''）。 */
export function extOf(name: string): string {
  const i = name.lastIndexOf('.');
  return i >= 0 ? name.substring(i + 1).toLowerCase() : '';
}

/** 看扩展名猜是否文本（真正判断交给 readText 的结果，安卓 looksText）。 */
export function looksText(e: FileEntryJs): boolean {
  if (e.kind !== FileKind.FILE) {
    return false;
  }
  return TEXT_EXT.has(extOf(e.name)) || (e.name.indexOf('.') < 0 && e.size < 512 * 1024) || e.name.startsWith('.');
}

function pad2(n: number): string {
  return n < 10 ? '0' + n : String(n);
}

/** 修改时间（yyyy-MM-dd HH:mm，安卓 dateFmt）；0 = 未知时为空。 */
export function formatDate(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const d = new Date(ms);
  return `${d.getFullYear()}-${pad2(d.getMonth() + 1)}-${pad2(d.getDate())} ${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
}

// ---------------- 偏好：排序、倒序、显示隐藏文件（安卓 AppSettings.fileSort / fileSortDescending / showHiddenFiles） ----------------

class FilePrefs {
  private store(): preferences.Preferences | null {
    const ctx = app.context;
    if (ctx === null) {
      return null;
    }
    try {
      // 与 Prefs.ets 同一个存储文件（getPreferencesSync 同名返回同一实例）
      return preferences.getPreferencesSync(ctx, { name: 'prefs' } as preferences.Options);
    } catch (e) {
      return null;
    }
  }

  get sort(): string {
    return SortKey.of((this.store()?.getSync('file_sort', SortKey.NAME) ?? SortKey.NAME) as string);
  }

  get descending(): boolean {
    return (this.store()?.getSync('file_sort_descending', false) ?? false) as boolean;
  }

  get showHidden(): boolean {
    return (this.store()?.getSync('show_hidden_files', false) ?? false) as boolean;
  }

  save(sort: string, descending: boolean, showHidden: boolean): void {
    const s = this.store();
    if (s === null) {
      return;
    }
    s.putSync('file_sort', sort);
    s.putSync('file_sort_descending', descending);
    s.putSync('show_hidden_files', showHidden);
    s.flush();
  }
}

const filePrefs: FilePrefs = new FilePrefs();

/** 文本编辑器保存成功的通知：正在看那个目录的文件列表据此刷新（iOS FilesView 保存后刷新列表）。 */
@ObservedV2
export class FileSaveSignal {
  @Trace version: number = 0;
  targetKey: string = '';
  path: string = '';

  notify(target: TargetRef, path: string): void {
    this.targetKey = target.key;
    this.path = path;
    this.version++;
  }
}

export const fileSaved: FileSaveSignal = new FileSaveSignal();

/** 一个远端文件浏览器（安卓 FileBrowserController + FileBrowserState）。 */
@ObservedV2
export class FileBrowser {
  readonly target: TargetRef;
  @Trace path: string = '';
  @Trace home: string = '';
  @Trace entries: FileEntryJs[] = [];
  @Trace loading: boolean = true;
  /** 加载失败的文字（'' = 没有错误） */
  @Trace error: string = '';
  @Trace sort: string = SortKey.NAME;
  @Trace descending: boolean = false;
  @Trace showHidden: boolean = false;
  /** 搜索结果（null 表示没在搜索）与搜索中标记 */
  @Trace searchResults: FileEntryJs[] | null = null;
  @Trace searching: boolean = false;
  /** 每次打开目录加一，丢掉过时的回包 */
  private seq: number = 0;

  constructor(target: TargetRef, withPrefs: boolean = true) {
    this.target = target;
    if (withPrefs) {
      // 排序与显示隐藏文件沿用上次的选择
      this.sort = filePrefs.sort;
      this.descending = filePrefs.descending;
      this.showHidden = filePrefs.showHidden;
    }
  }

  /** 当前路径拆成的面包屑：第一段是根目录「/」。 */
  get crumbs(): PathCrumb[] {
    if (this.path.length === 0) {
      return [];
    }
    const out: PathCrumb[] = [new PathCrumb('/', '/')];
    let acc = '';
    for (const part of this.path.split('/')) {
      if (part.length === 0) {
        continue;
      }
      acc += '/' + part;
      out.push(new PathCrumb(part, acc));
    }
    return out;
  }

  get canGoUp(): boolean {
    return this.path.length > 0 && this.path !== '/';
  }

  /** 排序后的可见条目：文件夹在前。 */
  get visible(): FileEntryJs[] {
    const list = this.entries.filter((e: FileEntryJs) => this.showHidden || !e.name.startsWith('.'));
    const sort = this.sort;
    const sign = this.descending ? -1 : 1;
    return list.sort((a: FileEntryJs, b: FileEntryJs) => {
      const da = a.kind === FileKind.DIR ? 0 : 1;
      const db = b.kind === FileKind.DIR ? 0 : 1;
      if (da !== db) {
        return da - db;
      }
      // 名称按自然顺序（file2 在 file10 前）；大小、时间相同时再按名称（iOS FileSort.sorted）
      let c = 0;
      if (sort === SortKey.SIZE) {
        c = a.size - b.size;
      } else if (sort === SortKey.MODIFIED) {
        c = a.modifiedAt - b.modifiedAt;
      }
      if (c === 0) {
        c = NATURAL.compare(a.name, b.name);
      }
      return c * sign;
    });
  }

  async start(): Promise<void> {
    try {
      const files = await fileClient(this.target);
      const home = await files.home();
      this.home = home;
      this.open(home);
    } catch (e) {
      this.loading = false;
      this.error = errorText(e);
    }
  }

  open(path: string): void {
    this.loading = true;
    this.error = '';
    this.searchResults = null;
    this.searching = false;
    const seq = ++this.seq;
    fileClient(this.target)
      .then((files: FileClient) => files.list(path))
      .then((list: FileEntryJs[]) => {
        if (seq !== this.seq) {
          return;
        }
        this.path = path;
        this.entries = list;
        this.loading = false;
      })
      .catch((e: Object) => {
        if (seq !== this.seq) {
          return;
        }
        this.loading = false;
        this.error = errorText(e);
      });
  }

  refresh(): void {
    if (this.path.length === 0) {
      // 连主目录都没拿到（连接失败）：从头再来
      this.loading = true;
      this.error = '';
      this.start();
      return;
    }
    this.open(this.path);
  }

  up(): void {
    const p = this.path;
    if (p === '/' || p.length === 0) {
      return;
    }
    this.open(parentOf(p));
  }

  /** 选同一个排序键时切换倒序；换键时名称正序、大小与时间默认倒序（安卓 setSort）。 */
  setSort(sort: string): void {
    if (this.sort === sort) {
      this.descending = !this.descending;
    } else {
      this.sort = sort;
      this.descending = sort !== SortKey.NAME;
    }
    this.savePrefs();
  }

  toggleHidden(): void {
    this.showHidden = !this.showHidden;
    this.savePrefs();
  }

  setDescending(on: boolean): void {
    this.descending = on;
    this.savePrefs();
  }

  private savePrefs(): void {
    filePrefs.save(this.sort, this.descending, this.showHidden);
  }

  /** 在当前目录下按名称（content 为真时按内容）搜索；空字符串收起结果。 */
  search(pattern: string, content: boolean): void {
    if (pattern.trim().length === 0) {
      this.clearSearch();
      return;
    }
    const root = this.path;
    this.searching = true;
    fileClient(this.target)
      .then((files: FileClient) => files.search(root, pattern.trim(), content))
      .then((found: FileEntryJs[]) => {
        this.searchResults = found;
        this.searching = false;
      })
      .catch((e: Object) => {
        this.searching = false;
        const msg = errorText(e);
        if (msg.length > 0) {
          app.showToast(msg, true);
        }
      });
  }

  clearSearch(): void {
    this.searchResults = null;
    this.searching = false;
  }

  private op(block: (files: FileClient) => Promise<void>): void {
    fileClient(this.target)
      .then((files: FileClient) => block(files))
      .catch((e: Object) => {
        const msg = errorText(e);
        if (msg.length > 0) {
          app.showToast(msg, true);
        }
      })
      .finally(() => this.refresh());
  }

  private child(name: string): string {
    const base = this.path.endsWith('/') ? this.path.substring(0, this.path.length - 1) : this.path;
    return base + '/' + name;
  }

  mkdir(name: string): void {
    const p = this.child(name);
    this.op((f: FileClient) => f.mkdir(p));
  }

  rename(e: FileEntryJs, newName: string): void {
    const to = parentOf(e.path) === '/' ? '/' + newName : parentOf(e.path) + '/' + newName;
    this.op((f: FileClient) => f.rename(e.path, to));
  }

  remove(e: FileEntryJs): void {
    this.op((f: FileClient) => f.remove(e.path, e.kind === FileKind.DIR));
  }

  chmod(e: FileEntryJs, mode: number): void {
    this.op((f: FileClient) => f.chmod(e.path, mode));
  }
}

/** 文本编辑器读写（安卓 FileBrowserController.readText / writeText）。 */
export async function readText(target: TargetRef, path: string): Promise<string> {
  const f = await fileClient(target);
  return await f.readText(path, MAX_EDIT_BYTES);
}

export async function writeText(target: TargetRef, path: string, text: string): Promise<void> {
  const f = await fileClient(target);
  await f.writeText(path, text);
}
