import { fileIo, picker, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { FileClient, Transfer } from 'libgalaxy.so';
import { errorText } from '../core/Core';
import { t } from '../core/I18n';
import { app } from './AppModel';
import { TargetRef } from './Navigator';
import { baseName, extOf, fileClient } from './Files';

/*
 * 传输队列（照安卓 app/TransferManager.kt）。内核的 download / upload 只认沙箱里的真实路径，所以：
 *  - 下载（iOS 做法）：先下到应用里的 files/Downloads（同名自动编号），完成后弹系统「保存到」导出一份；
 *    这份私有副本只为导出而留：「保存到」成功、或从列表清除后就删掉；列表不持久化，启动时清掉上次残留的；
 *  - 分享：下到 cache/shared/<id>/，完成后交给系统分享；
 *  - 上传：DocumentViewPicker / PhotoViewPicker 给的 URI 先拷进 cache/uploads/<id>/，再交给内核上传。
 */

const TAG = 'LemonGalaxy';

export enum TransferDirection {
  DOWNLOAD = 0,
  UPLOAD = 1
}

/** 安卓 TransferState（Failed 的文字放在 TransferItem.error）。 */
export enum TransferState {
  QUEUED = 0,
  RUNNING = 1,
  PAUSED = 2,
  DONE = 3,
  CANCELLED = 4,
  FAILED = 5
}

interface TransferEvent {
  type: string;
  done?: number;
  total?: number;
  error?: string | null;
}

@ObservedV2
export class TransferItem {
  readonly id: number;
  readonly direction: TransferDirection;
  readonly name: string;
  readonly remotePath: string;
  readonly targetName: string;
  readonly target: TargetRef;
  /** 本机沙箱里的文件（下载的目标 / 上传的副本） */
  readonly localPath: string;
  @Trace state: TransferState = TransferState.QUEUED;
  @Trace error: string = '';
  @Trace done: number = 0;
  @Trace total: number = 0;
  @Trace bytesPerSecond: number = 0;
  /** 已「保存到」成功：应用 Downloads 里的副本已删掉，不再提供分享 */
  @Trace exported: boolean = false;

  constructor(id: number, direction: TransferDirection, name: string, remotePath: string, target: TargetRef,
    targetName: string, localPath: string, total: number) {
    this.id = id;
    this.direction = direction;
    this.name = name;
    this.remotePath = remotePath;
    this.target = target;
    this.targetName = targetName;
    this.localPath = localPath;
    this.total = total;
  }

  get progress(): number {
    return this.total <= 0 ? 0 : Math.max(0, Math.min(1, this.done / this.total));
  }

  get finished(): boolean {
    return this.state === TransferState.DONE || this.state === TransferState.CANCELLED || this.state === TransferState.FAILED;
  }

  /** 已下载完成、本机有文件，可以交给系统分享。 */
  get shareable(): boolean {
    return this.direction === TransferDirection.DOWNLOAD && this.state === TransferState.DONE && !this.exported;
  }
}

/** 一项的运行时（内核句柄、测速、完成回调、重试）。 */
class Runner {
  handle: Transfer | null = null;
  lastAt: number = 0;
  lastDone: number = 0;
  cancelling: boolean = false;
  onSuccess: (() => Promise<void>) | null = null;
  start: () => void = () => {};
}

@ObservedV2
export class Transfers {
  /** 全部传输，新的在前 */
  @Trace items: TransferItem[] = [];
  private seq: number = 0;
  private runners: Map<number, Runner> = new Map();

  /** 进行中的个数（文件页「传输」按钮的角标、设置页「传输记录」）。 */
  get activeCount(): number {
    return this.items.filter((it: TransferItem) => !it.finished).length;
  }

  get hasFinished(): boolean {
    return this.items.some((it: TransferItem) => it.finished);
  }

  private dir(sub: string): string {
    const ctx = app.context;
    const base = sub === 'Downloads' ? (ctx?.filesDir ?? '') : (ctx?.cacheDir ?? '');
    const d = base + '/' + sub;
    try {
      if (!fileIo.accessSync(d)) {
        fileIo.mkdirSync(d, true);
      }
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'mkdir %{public}s: %{public}s', d, errorText(e));
    }
    return d;
  }

  /** 同名时自动编号：a.txt → a 2.txt → a 3.txt（iOS uniqueURL）。 */
  private uniquePath(dir: string, name: string): string {
    const first = dir + '/' + name;
    if (!fileIo.accessSync(first)) {
      return first;
    }
    const dot = name.lastIndexOf('.');
    const base = dot > 0 ? name.substring(0, dot) : name;
    const ext = dot > 0 ? name.substring(dot) : '';
    for (let i = 2; i < 1000; i++) {
      const p = `${dir}/${base} ${i}${ext}`;
      if (!fileIo.accessSync(p)) {
        return p;
      }
    }
    return first;
  }

  private hooked: boolean = false;

  private add(item: TransferItem, runner: Runner): void {
    if (!this.hooked) {
      // 第一次用到时才登记退出登录清理（模块加载时 app 可能因循环引用还没就绪）
      this.hooked = true;
      app.signOutHooks.push(() => this.reset());
    }
    this.runners.set(item.id, runner);
    this.items = [item].concat(this.items);
  }

  private find(id: number): TransferItem | undefined {
    return this.items.find((it: TransferItem) => it.id === id);
  }

  private listener(item: TransferItem, runner: Runner): (json: string) => void {
    return (json: string) => {
      const ev = JSON.parse(json) as TransferEvent;
      if (ev.type === 'progress') {
        const d = ev.done ?? 0;
        const now = Date.now();
        const dt = now - runner.lastAt;
        if (dt >= 500) {
          item.bytesPerSecond = Math.max(0, d - runner.lastDone) * 1000 / dt;
          runner.lastAt = now;
          runner.lastDone = d;
        }
        item.done = d;
        item.total = ev.total ?? item.total;
        if (item.state !== TransferState.PAUSED) {
          item.state = TransferState.RUNNING;
        }
      } else if (ev.type === 'finished') {
        runner.handle = null;
        const err = ev.error ?? '';
        item.bytesPerSecond = 0;
        if (runner.cancelling || err === 'cancelled') {
          item.state = TransferState.CANCELLED;
        } else if (err.length > 0) {
          item.error = errorText(new Error(err));
          item.state = TransferState.FAILED;
        } else {
          const after = runner.onSuccess;
          const finish = () => {
            item.done = item.total;
            item.state = TransferState.DONE;
          };
          if (after === null) {
            finish();
          } else {
            after().then(finish).catch((e: Object) => {
              item.error = errorText(e);
              item.state = TransferState.FAILED;
            });
          }
        }
      }
    };
  }

  /** 准备一次（重）开始：清状态、拿文件客户端、交给内核。 */
  private launch(item: TransferItem, runner: Runner, begin: (files: FileClient, cb: (json: string) => void) => Promise<Transfer>): void {
    runner.start = () => {
      runner.cancelling = false;
      runner.lastAt = Date.now();
      runner.lastDone = item.done;
      item.state = TransferState.QUEUED;
      item.error = '';
      item.bytesPerSecond = 0;
      fileClient(item.target)
        .then((files: FileClient) => begin(files, this.listener(item, runner)))
        .then((h: Transfer) => {
          runner.handle = h;
          if (runner.cancelling) {
            h.cancel();
          }
        })
        .catch((e: Object) => {
          item.error = errorText(e);
          item.state = TransferState.FAILED;
        });
    };
    runner.start();
  }

  /**
   * 下载到应用的 Downloads 目录（同名自动编号）；完成后 onDone（文件页据此弹「保存到」导出）。
   */
  download(target: TargetRef, targetName: string, remotePath: string, size: number,
    onDone?: (item: TransferItem) => void): TransferItem {
    const id = ++this.seq;
    const name = baseName(remotePath);
    const local = this.uniquePath(this.dir('Downloads'), name);
    const item = new TransferItem(id, TransferDirection.DOWNLOAD, name, remotePath, target, targetName, local, size);
    const runner = new Runner();
    if (onDone !== undefined) {
      runner.onSuccess = async () => {
        // 下一轮再回调：先让这一项变成「完成」
        setTimeout(() => onDone(item), 0);
      };
    }
    this.add(item, runner);
    this.launch(item, runner, async (files: FileClient, cb: (json: string) => void) => files.download(remotePath, local, cb));
    return item;
  }

  /**
   * 分享远端文件：先下载到缓存目录（传输列表里能看到进度、能取消），完成后交给系统分享（安卓 shareFile）。
   */
  share(target: TargetRef, targetName: string, remotePath: string, size: number): void {
    const id = ++this.seq;
    const name = baseName(remotePath);
    const dir = this.dir('shared/' + id);
    const local = dir + '/' + name;
    const item = new TransferItem(id, TransferDirection.DOWNLOAD, name, remotePath, target, targetName, local, size);
    const runner = new Runner();
    runner.onSuccess = async () => {
      setTimeout(() => shareLocalFile(local), 0);
    };
    this.add(item, runner);
    this.launch(item, runner, async (files: FileClient, cb: (json: string) => void) => files.download(remotePath, local, cb));
  }

  /** 上传选好的本机 URI（文件或照片）到远端目录；每个完成后 onDone。 */
  async upload(target: TargetRef, targetName: string, uris: string[], remoteDir: string, onDone: () => void): Promise<void> {
    for (const uri of uris) {
      const id = ++this.seq;
      const name = displayName(uri, id);
      const dir = remoteDir.endsWith('/') ? remoteDir.substring(0, remoteDir.length - 1) : remoteDir;
      const remote = dir + '/' + name;
      const local = this.dir('uploads/' + id) + '/' + name;
      const item = new TransferItem(id, TransferDirection.UPLOAD, name, remote, target, targetName, local, 0);
      const runner = new Runner();
      runner.onSuccess = async () => {
        try {
          fileIo.rmdirSync(parentDir(local));
        } catch (e) {
          // 删不掉缓存不影响结果
        }
        onDone();
      };
      this.add(item, runner);
      this.launch(item, runner, async (files: FileClient, cb: (json: string) => void) => {
        // 重试时副本还在就不再拷
        if (!fileIo.accessSync(local)) {
          await copyIn(uri, local);
        }
        item.total = fileIo.statSync(local).size;
        return files.upload(local, remote, cb);
      });
    }
  }

  pause(id: number): void {
    const it = this.find(id);
    const r = this.runners.get(id);
    if (it === undefined || r === undefined) {
      return;
    }
    r.handle?.pause();
    it.state = TransferState.PAUSED;
    it.bytesPerSecond = 0;
  }

  resume(id: number): void {
    const it = this.find(id);
    const r = this.runners.get(id);
    if (it === undefined || r === undefined) {
      return;
    }
    r.handle?.resume();
    r.lastAt = Date.now();
    r.lastDone = it.done;
    it.state = TransferState.RUNNING;
  }

  cancel(id: number): void {
    const it = this.find(id);
    const r = this.runners.get(id);
    if (it === undefined || r === undefined) {
      return;
    }
    r.cancelling = true;
    if (r.handle !== null) {
      r.handle.cancel();
    } else {
      it.state = TransferState.CANCELLED;
      it.bytesPerSecond = 0;
    }
  }

  retry(id: number): void {
    this.runners.get(id)?.start();
  }

  /** 清除已结束的传输；对应下载在应用 Downloads 里的副本（含取消 / 失败留下的半截文件）一起删掉。 */
  clearFinished(): void {
    const keep = this.items.filter((it: TransferItem) => !it.finished);
    for (const it of this.items) {
      if (it.finished) {
        this.runners.delete(it.id);
        this.removePrivateCopy(it);
      }
    }
    this.items = keep;
  }

  /** 退出登录 / 会话吊销：取消进行中的传输并清空列表，应用 Downloads 里的副本一起删掉。 */
  reset(): void {
    for (const it of this.items) {
      if (!it.finished) {
        this.cancel(it.id);
      }
      this.removePrivateCopy(it);
    }
    this.runners.clear();
    this.items = [];
  }

  /** 这一项的本机文件是不是应用 Downloads 里的私有下载副本（分享用的缓存副本不算）。 */
  private isPrivateCopy(it: TransferItem): boolean {
    return it.direction === TransferDirection.DOWNLOAD && it.localPath.startsWith(this.dir('Downloads') + '/');
  }

  private removePrivateCopy(it: TransferItem): void {
    if (!this.isPrivateCopy(it)) {
      return;
    }
    fileIo.unlink(it.localPath).catch(() => {
      // 已经不在了
    });
  }

  /** 「保存到」写入成功：删掉应用 Downloads 里的副本，这一项标为已保存。 */
  markExported(it: TransferItem): void {
    if (!this.isPrivateCopy(it)) {
      return;
    }
    it.exported = true;
    this.removePrivateCopy(it);
  }

  /** 启动时清掉应用 Downloads 里上次残留的文件（列表不持久化，重启后它们已没有入口）。 */
  async purgeStale(): Promise<void> {
    const d = this.dir('Downloads');
    let names: string[] = [];
    try {
      names = await fileIo.listFile(d);
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'list %{public}s: %{public}s', d, errorText(e));
      return;
    }
    for (const name of names) {
      const path = d + '/' + name;
      if (this.items.some((it: TransferItem) => it.localPath === path)) {
        continue;
      }
      try {
        if ((await fileIo.stat(path)).isDirectory()) {
          await fileIo.rmdir(path);
        } else {
          await fileIo.unlink(path);
        }
      } catch (e) {
        hilog.warn(0x4c47, TAG, 'purge %{public}s: %{public}s', name, errorText(e));
      }
    }
  }

  /** 已下载完成的文件交给系统分享。 */
  shareItem(id: number): void {
    const it = this.find(id);
    if (it !== undefined && it.shareable) {
      shareLocalFile(it.localPath);
    }
  }
}

export const transfers: Transfers = new Transfers();

// ---------------- 系统选择器、分享、拷进拷出沙箱 ----------------

function parentDir(path: string): string {
  const i = path.lastIndexOf('/');
  return i > 0 ? path.substring(0, i) : path;
}

/** URI 的文件名（最后一段，解码）；拿不到时 upload-<id>。 */
function displayName(uri: string, id: number): string {
  let s = uri;
  const q = s.indexOf('?');
  if (q >= 0) {
    s = s.substring(0, q);
  }
  let name = s.substring(s.lastIndexOf('/') + 1);
  try {
    name = decodeURIComponent(name);
  } catch (e) {
    // 保持原样
  }
  return name.length > 0 ? name : `upload-${id}`;
}

/** 把选择器给的 URI 拷进沙箱路径。 */
async function copyIn(uri: string, dest: string): Promise<void> {
  const src = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    await fileIo.copyFile(src.fd, dest);
  } finally {
    fileIo.closeSync(src);
  }
}

/** 系统文件选择器选多个文件（上传文件）。 */
export async function pickFiles(): Promise<string[]> {
  const ctx = app.context;
  if (ctx === null) {
    return [];
  }
  const p = new picker.DocumentViewPicker(ctx);
  const opts = new picker.DocumentSelectOptions();
  opts.maxSelectNumber = 100;
  return await p.select(opts);
}

/** 系统照片选择器选照片与视频（上传照片 / 视频，不需要权限）。 */
export async function pickMedia(): Promise<string[]> {
  const opts = new photoAccessHelper.PhotoSelectOptions();
  opts.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_VIDEO_TYPE;
  opts.maxSelectNumber = 100;
  const res = await new photoAccessHelper.PhotoViewPicker().select(opts);
  return res.photoUris;
}

/** 用系统「保存到」把沙箱里的文件导出一份（用户取消返回 false）。 */
export async function exportFile(localPath: string): Promise<boolean> {
  const ctx = app.context;
  if (ctx === null) {
    return false;
  }
  const opts = new picker.DocumentSaveOptions();
  opts.newFileNames = [baseName(localPath)];
  const uris = await new picker.DocumentViewPicker(ctx).save(opts);
  if (uris.length === 0) {
    return false;
  }
  const dst = fileIo.openSync(uris[0], fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
  try {
    await fileIo.copyFile(localPath, dst.fd);
  } finally {
    fileIo.closeSync(dst);
  }
  return true;
}

/** 文件类型（按扩展名，猜不到用通用文件）。 */
function utdOf(name: string): string {
  const ext = extOf(name);
  if (ext.length > 0) {
    try {
      const u = uniformTypeDescriptor.getUniformDataTypeByFilenameExtension('.' + ext);
      if (u !== undefined && u !== null && u.length > 0 && !u.startsWith('flex.')) {
        return u;
      }
    } catch (e) {
      // 猜不到
    }
  }
  return uniformTypeDescriptor.UniformDataType.FILE;
}

/** 沙箱里的文件交给系统分享。 */
export function shareLocalFile(path: string): void {
  const ctx = app.context;
  if (ctx === null) {
    return;
  }
  try {
    const data = new systemShare.SharedData({ utd: utdOf(baseName(path)), uri: fileUri.getUriFromPath(path) });
    new systemShare.ShareController(data).show(ctx, { previewMode: systemShare.SharePreviewMode.DEFAULT })
      .catch((e: Object) => app.showToast(errorText(e), true));
  } catch (e) {
    app.showToast(errorText(e), true);
  }
}

/** 下载完成后导出（失败提示）；写入成功就删掉应用里的副本，用户取消则保留，传输页仍可分享。 */
export function exportDownloaded(item: TransferItem): void {
  exportFile(item.localPath).then((ok: boolean) => {
    if (ok) {
      transfers.markExported(item);
    }
  }).catch((e: Object) => app.showToast(errorText(e) || t('error_generic'), true));
}
