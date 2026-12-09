import { FileEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, TargetRef } from '../../model/Navigator';
import {
  FileBrowser, FileKind, SortKey, PathCrumb, targetName, looksText, permString, octalOf, formatDate, parentOf,
  FileSaveSignal, fileSaved
} from '../../model/Files';
import { transfers, pickFiles, pickMedia, exportDownloaded, TransferItem } from '../../model/Transfers';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { InlineBar, GlassGroup, BarIcon, SearchField } from '../../components/Bars';
import { EmptyState, ActivityIndicator, CircleIconButton, CheckCircle } from '../../components/Controls';
import { Chevron, Icon } from '../../components/Icon';
import { formatBytes } from '../../components/Common';
import { Card, Row1, SectionHeader, SectionFooter } from '../../components/Lists';
import {
  ConfirmDialog, TextInputDialog, IosSheet, IosMenu, IosMenuItem, IosMenuDivider, IosMenuHeader,
  iosMenuOptions, iosSheetOptions, iosAlertOptions
} from '../../components/Dialogs';
import { SwipeAction, SwipeActionsRow, SwipeRowGroup } from '../../components/Gestures';
import { copyText } from '../hosts/HostCommon';
import { FileIcon, SHARE_GLYPH } from './FileCommon';

/*
 * 文件浏览（照安卓 ui/files/FilesScreens.kt FileBrowserScreen + ui/app/Routes.kt FilesRoute，路由 Route.files(target)）：
 * 顶栏 返回 + 主机名，右上 上传 / 传输（进行中个数）/ ⋯；搜索框；面包屑；文件列表（点按、长按菜单、左滑 重命名 / 删除）；
 * 操作面板、重命名 / 新建文件夹、删除确认、改权限。
 */

/** 文件条目上的操作（长按菜单、左滑、操作面板共用，安卓 FileAction）。 */
export enum FileAction {
  EDIT,
  DOWNLOAD,
  SHARE,
  COPY_PATH,
  RENAME,
  PERMISSIONS,
  DELETE
}

const ROW_RADIUS: number = 26;
/** 行分隔线从文字起点开始：16 + 36 + 12 */
const ROW_INSET: number = 64;

/** 一行文件：点按打开，长按弹菜单，左滑出「重命名」「删除」（安卓 FileRow）。 */
@ComponentV2
struct FileRow {
  @Param @Require entry: FileEntryJs;
  @Param index: number = 0;
  @Param count: number = 1;
  @Param showPath: boolean = false;
  @Param group: SwipeRowGroup | undefined = undefined;
  @Event onOpen: (e: FileEntryJs) => void = (e: FileEntryJs) => {};
  @Event onAction: (e: FileEntryJs, a: FileAction) => void = (e: FileEntryJs, a: FileAction) => {};
  @Local menu: boolean = false;

  private isDir(): boolean {
    return this.entry.kind === FileKind.DIR;
  }

  private subtitle(): string {
    if (this.showPath) {
      return this.entry.path;
    }
    const date = formatDate(this.entry.modifiedAt);
    if (this.isDir()) {
      return date;
    }
    return date.length > 0 ? formatBytes(this.entry.size) + '  ·  ' + date : formatBytes(this.entry.size);
  }

  private act(a: FileAction): void {
    this.menu = false;
    this.onAction(this.entry, a);
  }

  @Builder
  menuBuilder() {
    IosMenu() {
      FileMenuItems({ entry: this.entry, onAction: (a: FileAction) => this.act(a) })
    }
  }

  @Builder
  row() {
    Row() {
      FileIcon({ entry: this.entry })
      Column({ space: 1 }) {
        Text(this.entry.name + (this.entry.linkTarget !== null && this.entry.linkTarget !== undefined ? ' → ' + this.entry.linkTarget : ''))
          .fontSize(Type.body)
          // 隐藏文件名灰色（iOS FileRow）
          .fontColor(this.entry.name.startsWith('.') ? theme.c.secondaryLabel : theme.c.label)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .ellipsisMode(EllipsisMode.CENTER)
        if (this.subtitle().length > 0) {
          Text(this.subtitle())
            .fontSize(Type.footnote)
            .fontFamily(this.showPath ? 'monospace' : undefined)
            .fontColor(theme.c.secondaryLabel)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .ellipsisMode(this.showPath ? EllipsisMode.START : EllipsisMode.END)
        }
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      .margin({ left: 12 })
      // 右侧权限串（iOS FileRow）
      Text(permString(this.entry.kind, this.entry.mode))
        .fontSize(Type.caption2)
        .fontFamily('monospace')
        .fontColor(theme.c.tertiaryLabel)
        .maxLines(1)
        .margin({ left: 8 })
      if (this.isDir()) {
        Chevron().margin({ left: 6 })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 16, right: 14, top: 8, bottom: 8 })
    .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) }, normal: { .backgroundColor(Color.Transparent) } })
    .onClick(() => this.onOpen(this.entry))
    .gesture(LongPressGesture({ repeat: false }).onAction(() => { this.menu = true; }))
  }

  build() {
    Column() {
      Stack({ alignContent: Alignment.Top }) {
        SwipeActionsRow({
          trailing: [
            new SwipeAction(t('rename'), Lucide.pencilLine, theme.c.accent, () => this.onAction(this.entry, FileAction.RENAME)),
            new SwipeAction(t('delete'), Lucide.trash2, theme.c.red, () => this.onAction(this.entry, FileAction.DELETE))
          ],
          group: this.group,
          content: () => { this.row(); }
        })
        if (this.index > 0) {
          Divider()
            .strokeWidth(0.5)
            .color(theme.c.separator)
            .margin({ left: ROW_INSET })
            .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .borderRadius({
        topLeft: this.index === 0 ? ROW_RADIUS : 0,
        topRight: this.index === 0 ? ROW_RADIUS : 0,
        bottomLeft: this.index === this.count - 1 ? ROW_RADIUS : 0,
        bottomRight: this.index === this.count - 1 ? ROW_RADIUS : 0
      })
      .backgroundColor(theme.c.cell)
      .clip(true)
      .bindMenu(this.menu, () => { this.menuBuilder(); }, iosMenuOptions(() => { this.menu = false; }, Placement.BottomLeft))
    }
    .width('100%')
    .padding({ left: Metrics.margin, right: Metrics.margin })
  }
}

/** 长按菜单里的各项（按条目类型，安卓 FileMenuItems）。 */
@ComponentV2
struct FileMenuItems {
  @Param @Require entry: FileEntryJs;
  @Event onAction: (a: FileAction) => void = (a: FileAction) => {};

  build() {
    Column() {
      if (this.entry.kind === FileKind.FILE) {
        IosMenuItem({ text: t('files_edit'), icon: Lucide.pencil, onTap: () => this.onAction(FileAction.EDIT) })
        IosMenuItem({ text: t('files_download'), icon: Lucide.download, onTap: () => this.onAction(FileAction.DOWNLOAD) })
        IosMenuItem({ text: t('files_share'), icon: SHARE_GLYPH, onTap: () => this.onAction(FileAction.SHARE) })
      }
      IosMenuItem({ text: t('files_copy_path'), icon: Lucide.copy, onTap: () => this.onAction(FileAction.COPY_PATH) })
      IosMenuDivider()
      IosMenuItem({ text: t('rename'), icon: Lucide.pencilLine, onTap: () => this.onAction(FileAction.RENAME) })
      IosMenuItem({ text: t('files_permissions'), icon: Lucide.lock, onTap: () => this.onAction(FileAction.PERMISSIONS) })
      IosMenuDivider()
      IosMenuItem({ text: t('delete'), icon: Lucide.trash2, destructive: true, onTap: () => this.onAction(FileAction.DELETE) })
    }
    .width('100%')
  }
}

/** 文件操作面板内容：顶部名称、权限、属主与大小，下面是操作（安卓 FileMenuContent）。 */
@ComponentV2
struct FileMenuContent {
  @Param @Require entry: FileEntryJs;
  @Event onAction: (a: FileAction) => void = (a: FileAction) => {};

  private detail(): string {
    const e = this.entry;
    return permString(e.kind, e.mode) + '  ' + e.owner + ':' + e.group + (e.kind === FileKind.FILE ? '  ·  ' + formatBytes(e.size) : '');
  }

  @Builder
  fileRows() {
    Row1({ title: t('files_edit'), icon: Lucide.pencil, plainIcon: true, first: true, onTap: () => this.onAction(FileAction.EDIT) })
    Row1({ title: t('files_download'), icon: Lucide.download, plainIcon: true, onTap: () => this.onAction(FileAction.DOWNLOAD) })
    Row1({ title: t('files_share'), icon: SHARE_GLYPH, plainIcon: true, onTap: () => this.onAction(FileAction.SHARE) })
  }

  @Builder
  commonRows() {
    Row1({ title: t('files_copy_path'), icon: Lucide.copy, plainIcon: true, first: true, onTap: () => this.onAction(FileAction.COPY_PATH) })
    Row1({ title: t('rename'), icon: Lucide.pencilLine, plainIcon: true, onTap: () => this.onAction(FileAction.RENAME) })
    Row1({ title: t('files_permissions'), icon: Lucide.lock, plainIcon: true, onTap: () => this.onAction(FileAction.PERMISSIONS) })
  }

  @Builder
  deleteRow() {
    Row1({
      title: t('delete'), icon: Lucide.trash2, plainIcon: true, iconTint: theme.c.red, titleColor: theme.c.red, first: true,
      onTap: () => this.onAction(FileAction.DELETE)
    })
  }

  build() {
    Column() {
      Row() {
        FileIcon({ entry: this.entry, iconSize: 48 })
        Column({ space: 2 }) {
          Text(this.entry.name)
            .fontSize(Type.headline)
            .fontWeight(FontWeight.Medium)
            .fontColor(theme.c.label)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .ellipsisMode(EllipsisMode.CENTER)
          Text(this.detail())
            .fontSize(Type.footnote)
            .fontFamily('monospace')
            .fontColor(theme.c.secondaryLabel)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 14 })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 4, bottom: 0 })
      if (this.entry.kind === FileKind.FILE) {
        Card({ cardBackground: theme.c.sheetCell, content: () => { this.fileRows(); } })
      }
      Card({ cardBackground: theme.c.sheetCell, content: () => { this.commonRows(); } })
      Card({ cardBackground: theme.c.sheetCell, content: () => { this.deleteRow(); } })
    }
    .width('100%')
    .padding({ bottom: 20 })
  }
}

/** 改权限表单（安卓 ChmodForm）：rwx 与八进制预览、三组读写执行、八进制输入。 */
@ComponentV2
struct ChmodForm {
  @Param @Require name: string;
  @Param @Require kind: string;
  @Param @Require mode: number;
  @Param @Require octal: string;
  @Event onMode: (mode: number, octal: string) => void = (mode: number, octal: string) => {};
  private readonly columns: string[] = ['chmod_read', 'chmod_write', 'chmod_exec'];
  private readonly groups: number[] = [6, 3, 0];
  private readonly bits: number[] = [2, 1, 0];

  private groupLabel(shift: number): string {
    return shift === 6 ? t('chmod_owner') : (shift === 3 ? t('chmod_group') : t('chmod_others'));
  }

  @Builder
  preview() {
    Row() {
      Column({ space: 4 }) {
        Text(this.name)
          .fontSize(Type.footnote)
          .fontColor(theme.c.secondaryLabel)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .ellipsisMode(EllipsisMode.CENTER)
        Text(permString(this.kind, this.mode))
          .fontSize(Type.title3)
          .fontFamily('monospace')
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(octalOf(this.mode))
        .fontSize(Type.title2)
        .fontFamily('monospace')
        .fontColor(theme.c.accent)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
  }

  @Builder
  grid() {
    Column() {
      Row() {
        Blank().layoutWeight(1.2)
        ForEach(this.columns, (c: string) => {
          Text(t(c))
            .fontSize(Type.footnote)
            .fontWeight(FontWeight.Medium)
            .fontColor(theme.c.secondaryLabel)
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
        }, (c: string) => c)
      }
      .width('100%')
      .padding({ left: 16, right: 8, top: 10, bottom: 6 })
      ForEach(this.groups, (shift: number) => {
        Row() {
          Text(this.groupLabel(shift))
            .fontSize(Type.body)
            .fontColor(theme.c.label)
            .layoutWeight(1.2)
          ForEach(this.bits, (b: number) => {
            Stack() {
              CheckCircle({ checked: (this.mode & (1 << (shift + b))) !== 0, circleSize: 24 })
            }
            .layoutWeight(1)
            .height(44)
            .onClick(() => {
              const bit = 1 << (shift + b);
              const m = (this.mode & bit) !== 0 ? (this.mode & ~bit) : (this.mode | bit);
              this.onMode(m, octalOf(m));
            })
          }, (b: number) => `${shift}-${b}`)
        }
        .width('100%')
        .constraintSize({ minHeight: 48 })
        .padding({ left: 16, right: 8 })
      }, (shift: number) => String(shift))
    }
    .width('100%')
  }

  @Builder
  octalInput() {
    TextInput({ text: this.octal })
      .fontSize(Type.body)
      .fontFamily('monospace')
      .fontColor(theme.c.label)
      .textAlign(TextAlign.End)
      .type(InputType.Number)
      .backgroundColor(Color.Transparent)
      .caretColor(theme.c.accent)
      .padding(0)
      .borderRadius(0)
      .constraintSize({ minWidth: 80, maxWidth: 120 })
      .onChange((v: string) => {
        let s = '';
        for (const ch of v) {
          if (ch >= '0' && ch <= '7' && s.length < 4) {
            s += ch;
          }
        }
        const n = s.length > 0 ? parseInt(s, 8) : NaN;
        this.onMode(isNaN(n) ? this.mode : (n & 0xFFF), s);
      })
  }

  @Builder
  octalRow() {
    Row1({ title: t('chmod_octal'), first: true, hasTrailing: true, trailing: () => { this.octalInput(); } })
  }

  build() {
    Column() {
      Card({ header: t('chmod_preview'), cardBackground: theme.c.sheetCell, content: () => { this.preview(); } })
      Card({ cardBackground: theme.c.sheetCell, content: () => { this.grid(); } })
      Card({ cardBackground: theme.c.sheetCell, content: () => { this.octalRow(); } })
    }
    .width('100%')
    .padding({ bottom: 20 })
  }
}

/** 面板里放什么 */
enum SheetKind {
  NONE,
  MENU,
  CHMOD
}

/** 提示框放什么 */
enum DialogKind {
  NONE,
  RENAME,
  NEW_FOLDER,
  DELETE
}

/** Files(target)：文件浏览页（安卓 FilesRoute + FileBrowserScreen）。 */
@ComponentV2
export struct FilesRoute {
  @Param @Require route: Route;
  @Param showBack: boolean = true;
  @Local browser: FileBrowser | null = null;
  @Local query: string = '';
  @Local searchContent: boolean = false;
  @Local moreOpen: boolean = false;
  @Local swipe: SwipeRowGroup = new SwipeRowGroup();
  @Local sheetKind: SheetKind = SheetKind.NONE;
  @Local showSheet: boolean = false;
  @Local dialogKind: DialogKind = DialogKind.NONE;
  @Local showDialog: boolean = false;
  @Local subject: FileEntryJs | null = null;
  @Local chmodMode: number = 0;
  @Local chmodOctal: string = '';
  @Local saved: FileSaveSignal = fileSaved;
  private crumbScroller: Scroller = new Scroller();
  private alive: boolean = true;

  aboutToAppear(): void {
    const b = new FileBrowser(this.target());
    this.browser = b;
    b.start();
  }

  aboutToDisappear(): void {
    this.alive = false;
  }

  private target(): TargetRef {
    return this.route.target ?? TargetRef.device('');
  }

  private title(): string {
    return targetName(this.target());
  }

  /** 编辑器保存了当前目录里的文件：刷新列表（大小、时间变了） */
  @Monitor('saved.version')
  onFileSaved(): void {
    const b = this.browser;
    if (b !== null && this.saved.targetKey === this.target().key && parentOf(this.saved.path) === b.path) {
      b.refresh();
    }
  }

  /** 切换目录时面包屑滚到最后 */
  @Monitor('browser.path')
  onPath(): void {
    setTimeout(() => { this.crumbScroller.scrollEdge(Edge.End); }, 50);
  }

  // ---------------- 操作 ----------------

  private openEntry(e: FileEntryJs): void {
    const b = this.browser;
    if (b === null) {
      return;
    }
    if (e.kind === FileKind.DIR) {
      b.open(e.path);
    } else if (e.kind === FileKind.SYMLINK) {
      const lt = e.linkTarget;
      if (lt === null || lt === undefined) {
        b.open(e.path);
      } else {
        b.open(lt.startsWith('/') ? lt : (parentOf(e.path) === '/' ? '' : parentOf(e.path)) + '/' + lt);
      }
    } else if (looksText(e)) {
      app.nav.push(Route.fileEditor(this.target(), e.path));
    } else {
      this.openSheet(SheetKind.MENU, e);
    }
  }

  private openSheet(kind: SheetKind, e: FileEntryJs): void {
    this.subject = e;
    this.sheetKind = kind;
    this.showSheet = true;
  }

  private openDialog(kind: DialogKind, e: FileEntryJs | null): void {
    this.subject = e;
    this.dialogKind = kind;
    this.showDialog = true;
  }

  /** 从操作面板里选了操作：先收起面板，再做（要再弹面板 / 提示框的等收起动画走完）。 */
  private sheetAction(e: FileEntryJs, a: FileAction): void {
    this.showSheet = false;
    setTimeout(() => this.entryAction(e, a), 350);
  }

  private entryAction(e: FileEntryJs, a: FileAction): void {
    switch (a) {
      case FileAction.EDIT:
        app.nav.push(Route.fileEditor(this.target(), e.path));
        break;
      case FileAction.DOWNLOAD:
        this.download(e);
        break;
      case FileAction.SHARE:
        app.showToast(t('files_share_preparing'));
        transfers.share(this.target(), this.title(), e.path, e.size);
        break;
      case FileAction.COPY_PATH:
        copyText(e.path);
        break;
      case FileAction.RENAME:
        this.openDialog(DialogKind.RENAME, e);
        break;
      case FileAction.PERMISSIONS:
        this.chmodMode = e.mode & 0x1FF;
        this.chmodOctal = octalOf(this.chmodMode);
        this.openSheet(SheetKind.CHMOD, e);
        break;
      case FileAction.DELETE:
        this.openDialog(DialogKind.DELETE, e);
        break;
      default:
        break;
    }
  }

  /** 下载：先下到应用里（同名自动编号），完成后（还在这页时）弹系统「保存到」导出。 */
  private download(e: FileEntryJs): void {
    transfers.download(this.target(), this.title(), e.path, e.size, (item: TransferItem) => {
      if (this.alive) {
        exportDownloaded(item);
      }
    });
    app.showToast(t('files_download_started'));
  }

  private upload(photos: boolean): void {
    const pick = photos ? pickMedia() : pickFiles();
    pick.then((uris: string[]) => {
      const b = this.browser;
      if (uris.length === 0 || b === null) {
        return;
      }
      transfers.upload(this.target(), this.title(), uris, b.path, () => {
        if (this.alive) {
          this.browser?.refresh();
        }
      });
      app.showToast(t('files_upload_started'));
    }).catch((err: Object) => app.showToast(errorText(err), true));
  }

  private openTerminal(): void {
    app.nav.openTerminal(this.target(), this.title());
  }

  // ---------------- 导航栏 ----------------

  @Builder
  moreMenu() {
    IosMenu() {
      IosMenuItem({ text: t('files_upload_files'), icon: Lucide.upload, onTap: () => { this.moreOpen = false; this.upload(false); } })
      IosMenuItem({ text: t('files_upload_photos'), icon: Lucide.image, onTap: () => { this.moreOpen = false; this.upload(true); } })
      IosMenuItem({
        text: t('files_new_folder'), icon: Lucide.folderPlus,
        onTap: () => {
          this.moreOpen = false;
          setTimeout(() => this.openDialog(DialogKind.NEW_FOLDER, null), 250);
        }
      })
      IosMenuDivider()
      IosMenuHeader({ text: t('files_sort') })
      IosMenuItem({
        text: t('sort_name'), checkable: true, checked: this.browser?.sort === SortKey.NAME,
        onTap: () => { if (this.browser?.sort !== SortKey.NAME) { this.browser?.setSort(SortKey.NAME); } }
      })
      IosMenuItem({
        text: t('sort_size'), checkable: true, checked: this.browser?.sort === SortKey.SIZE,
        onTap: () => { if (this.browser?.sort !== SortKey.SIZE) { this.browser?.setSort(SortKey.SIZE); } }
      })
      IosMenuItem({
        text: t('sort_modified'), checkable: true, checked: this.browser?.sort === SortKey.MODIFIED,
        onTap: () => { if (this.browser?.sort !== SortKey.MODIFIED) { this.browser?.setSort(SortKey.MODIFIED); } }
      })
      IosMenuItem({
        text: t('sort_descending'), checkable: true, checked: this.browser?.descending ?? false,
        onTap: () => this.browser?.setDescending(!(this.browser?.descending ?? false))
      })
      IosMenuDivider()
      IosMenuItem({
        text: t('files_show_hidden'), checkable: true, checked: this.browser?.showHidden ?? false,
        onTap: () => this.browser?.toggleHidden()
      })
      IosMenuItem({
        text: t('files_search_content'), checkable: true, checked: this.searchContent,
        onTap: () => { this.searchContent = !this.searchContent; }
      })
      IosMenuDivider()
      IosMenuItem({ text: t('refresh'), icon: Lucide.rotateCw, onTap: () => { this.moreOpen = false; this.browser?.refresh(); } })
      IosMenuItem({
        text: t('files_open_terminal'), icon: Lucide.squareTerminal,
        onTap: () => { this.moreOpen = false; this.openTerminal(); }
      })
    }
  }

  @Builder
  barButtons() {
    BarIcon({ icon: Lucide.upload, onTap: () => this.upload(false) })
      .accessibilityText(t('files_upload'))
    BarIcon({
      icon: Lucide.arrowDownUp,
      badgeText: transfers.activeCount > 0 ? String(transfers.activeCount) : '',
      onTap: () => app.nav.push(Route.transfers())
    })
      .accessibilityText(t('files_transfers'))
    Column() {
      BarIcon({ icon: Lucide.ellipsis, weight: 2.2, onTap: () => { this.moreOpen = true; } })
        .accessibilityText(t('more'))
    }
    .bindMenu(this.moreOpen, () => { this.moreMenu(); }, iosMenuOptions(() => { this.moreOpen = false; }))
  }

  @Builder
  barActions() {
    GlassGroup({ content: () => { this.barButtons(); } })
  }

  // ---------------- 列表 ----------------

  @Builder
  crumbs(b: FileBrowser) {
    Scroll(this.crumbScroller) {
      Row() {
        CircleIconButton({
          icon: Lucide.arrowUp, buttonSize: 30, glyphSize: 15, tint: theme.c.accent, active: b.canGoUp,
          onTap: () => b.up()
        })
          .accessibilityText(t('files_up'))
        CircleIconButton({
          icon: Lucide.house, buttonSize: 30, glyphSize: 15, tint: theme.c.accent,
          active: b.path !== b.home && b.home.length > 0,
          onTap: () => b.open(b.home)
        })
          .accessibilityText(t('files_home'))
          .margin({ left: 6, right: 6 })
        ForEach(b.crumbs, (c: PathCrumb, i: number) => {
          Row() {
            if (i > 0) {
              Icon({ d: Glyphs.chevronRight, weight: Glyphs.chevronRightWeight, iconSize: 10, color: theme.c.tertiaryLabel })
                .margin({ left: 3, right: 3 })
            }
            Text(i === 0 ? t('files_root') : c.name)
              .fontSize(Type.subheadline)
              .fontWeight(i === b.crumbs.length - 1 ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(i === b.crumbs.length - 1 ? theme.c.label : theme.c.accent)
              .maxLines(1)
              .padding({ left: 4, right: 4, top: 4, bottom: 4 })
              .borderRadius(8)
              .onClick(() => {
                if (i !== b.crumbs.length - 1) {
                  b.open(c.path);
                }
              })
          }
        }, (c: PathCrumb, i: number) => `${i}:${c.path}:${i === b.crumbs.length - 1}`)
      }
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 10, bottom: 10 })
    }
    .width('100%')
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .align(Alignment.Start)
  }

  @Builder
  fileRow(list: FileEntryJs[], e: FileEntryJs, i: number, showPath: boolean) {
    FileRow({
      entry: e,
      index: i,
      count: list.length,
      showPath: showPath,
      group: this.swipe,
      onOpen: (x: FileEntryJs) => {
        if (showPath && x.kind === FileKind.DIR) {
          this.query = '';
        }
        this.openEntry(x);
      },
      onAction: (x: FileEntryJs, a: FileAction) => this.entryAction(x, a)
    })
  }

  /** 文件行（惰性：目录很大时不必一次排出全部行；Repeat 单独放在一个 ListItemGroup 里，不与别的 ListItem 混排）。 */
  @Builder
  rows(list: FileEntryJs[], showPath: boolean) {
    ListItemGroup() {
      Repeat<FileEntryJs>(list)
        .each((ri: RepeatItem<FileEntryJs>) => {
          ListItem() {
            this.fileRow(list, ri.item, ri.index, showPath)
          }
        })
        .key((e: FileEntryJs, i: number) => `${e.path}|${i === 0}|${i === list.length - 1}|${showPath}`)
        .virtualScroll()
    }
  }

  @Builder
  listContent(b: FileBrowser) {
    ListItem() {
      SearchField({
        value: this.query,
        placeholder: t('files_search'),
        onChange: (v: string) => {
          this.query = v;
          if (v.length === 0) {
            b.clearSearch();
          }
        },
        onSubmit: () => b.search(this.query, this.searchContent)
      })
        .padding({ left: Metrics.margin, right: Metrics.margin, top: 4 })
    }

    ListItem() {
      this.crumbs(b)
    }

    if (b.searching) {
      ListItem() {
        Row({ space: 10 }) {
          ActivityIndicator({ indicatorSize: 18 })
          Text(t('files_searching')).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding(32)
      }
    } else if (b.searchResults !== null) {
      if (b.searchResults.length === 0) {
        ListItem() {
          EmptyState({ icon: Lucide.search, title: t('search_empty') })
        }
      } else {
        ListItem() {
          SectionHeader({ text: t('files_search_results') })
        }
        this.rows(b.searchResults, true)
        ListItem() {
          SectionFooter({ text: t('files_items', b.searchResults.length) })
        }
      }
    } else if (b.loading && b.entries.length === 0) {
      ListItem() {
        Stack() {
          ActivityIndicator({ indicatorSize: 26 })
        }
        .width('100%')
        .height(240)
      }
    } else if (b.error.length > 0) {
      ListItem() {
        EmptyState({ icon: Lucide.folderX, title: b.error, actionLabel: t('retry'), onAction: () => b.refresh() })
      }
    } else if (b.visible.length === 0) {
      ListItem() {
        EmptyState({ icon: Lucide.folderOpen, title: t('files_empty') })
      }
    } else {
      this.rows(b.visible, false)
      ListItem() {
        SectionFooter({ text: t('files_items', b.visible.length) })
      }
    }
    ListItem() {
      Row().height(32)
    }
  }

  @Builder
  list(b: FileBrowser) {
    Refresh({ refreshing: b.loading && b.entries.length > 0 && b.searchResults === null }) {
      List() {
        this.listContent(b)
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .cachedCount(8)
      .onScrollIndex(() => {
        if (this.swipe.hasOpen) {
          this.swipe.closeAll();
        }
      })
    }
    .onRefreshing(() => b.refresh())
    .layoutWeight(1)
  }

  // ---------------- 面板与提示框 ----------------

  @Builder
  menuContent() {
    if (this.subject !== null) {
      FileMenuContent({ entry: this.subject, onAction: (a: FileAction) => this.sheetAction(this.subject!, a) })
    }
  }

  @Builder
  chmodContent() {
    if (this.subject !== null) {
      ChmodForm({
        name: this.subject.name,
        kind: this.subject.kind,
        mode: this.chmodMode,
        octal: this.chmodOctal,
        onMode: (m: number, o: string) => {
          this.chmodMode = m;
          this.chmodOctal = o;
        }
      })
    }
  }

  @Builder
  sheet() {
    if (this.subject !== null && this.sheetKind === SheetKind.MENU) {
      IosSheet({
        showClose: false,
        content: () => { this.menuContent(); },
        onClose: () => { this.showSheet = false; }
      })
    } else if (this.subject !== null && this.sheetKind === SheetKind.CHMOD) {
      IosSheet({
        sheetTitle: t('chmod_title'),
        hasConfirm: true,
        confirmEnabled: this.chmodOctal.length > 0,
        content: () => { this.chmodContent(); },
        onClose: () => { this.showSheet = false; },
        onConfirm: () => {
          const e = this.subject;
          this.showSheet = false;
          if (e !== null) {
            this.browser?.chmod(e, this.chmodMode);
          }
        }
      })
    }
  }

  @Builder
  dialog() {
    if (this.dialogKind === DialogKind.RENAME && this.subject !== null) {
      TextInputDialog({
        alertTitle: t('rename'),
        label: t('files_new_name'),
        initial: this.subject.name,
        validate: nameValidator,
        onConfirm: (v: string) => {
          const e = this.subject;
          if (e !== null) {
            this.browser?.rename(e, v);
          }
        },
        onDismiss: () => { this.showDialog = false; }
      })
    } else if (this.dialogKind === DialogKind.NEW_FOLDER) {
      TextInputDialog({
        alertTitle: t('files_new_folder'),
        label: t('files_new_name'),
        validate: nameValidator,
        onConfirm: (v: string) => this.browser?.mkdir(v),
        onDismiss: () => { this.showDialog = false; }
      })
    } else if (this.dialogKind === DialogKind.DELETE && this.subject !== null) {
      ConfirmDialog({
        alertTitle: t('files_delete_title', this.subject.name),
        message: t(this.subject.kind === FileKind.DIR ? 'files_delete_dir_message' : 'files_delete_file_message'),
        confirmText: t('delete'),
        destructive: true,
        onConfirm: () => {
          const e = this.subject;
          if (e !== null) {
            this.browser?.remove(e);
          }
        },
        onDismiss: () => { this.showDialog = false; }
      })
    }
  }

  build() {
    Column() {
      Column() {
        InlineBar({
          title: this.title(),
          showBack: this.showBack,
          onBack: () => { app.nav.back(); },
          actions: () => { this.barActions(); }
        })
        if (this.browser !== null) {
          this.list(this.browser)
        }
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.showSheet, this.sheet(), iosSheetOptions(() => { this.showSheet = false; }))
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
    .bindContentCover(this.showDialog, this.dialog(), iosAlertOptions(() => { this.showDialog = false; }))
    .onTouch((e: TouchEvent) => this.swipe.closeIfOutside(e))
  }
}

/** 名称不能空、不能含「/」（安卓 validate：不提示，只是不能确认）。 */
function nameValidator(v: string): string {
  return v.trim().length === 0 || v.indexOf('/') >= 0 ? ' ' : '';
}
