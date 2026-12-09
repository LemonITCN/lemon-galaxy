import { DeviceJs, Peer, VaultDataJs, VaultEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { EntryKind, Route, RouteName, TargetRef, VaultKind } from '../../model/Navigator';
import { HostItem, HostTree, TreeRow, VaultType, copyEntry } from '../../model/Hosts';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { LargeTitlePage, GlassGroup, BarIcon, SearchField } from '../../components/Bars';
import { StatusDot, EmptyState, FilterPill, InfoButton, ActivityIndicator } from '../../components/Controls';
import {
  ConfirmDialog, IosSheet, MenuEntry, IosMenuList, iosMenuOptions, iosSheetOptions, iosAlertOptions
} from '../../components/Dialogs';
import { SwipeRowGroup } from '../../components/Gestures';
import { scanLoginCode } from '../qr/QrLogin';
import { HostAction, FolderAction, itemByKey, openHostAction, wakeDevice } from './HostCommon';
import { FolderRowView, HostItemRow } from './HostRows';
import { HostActionsContent, MoveSheet } from './HostActions';
import { FolderDialog } from './FolderDialog';
import { AssistSheet, AssistStage, AssistState } from './AssistSheet';

export { wakeDevice } from './HostCommon';

// ---------------- 旧导出（别的页面还在用） ----------------

/** 设备的平台图标。 */
export function platformIcon(platform: string, kind: string): string {
  if (kind === 'mobile' || platform === 'android' || platform === 'ios' || platform === 'harmonyos') {
    return Lucide.smartphone;
  }
  if (platform === 'macos') {
    return Lucide.laptop;
  }
  if (platform === 'linux') {
    return Lucide.server;
  }
  return Lucide.monitor;
}

/** 设备的系统描述：系统版本里已经带了系统名就不再重复。 */
export function osText(platform: string, osVersion: string): string {
  const name = platformName(platform);
  if (osVersion.length === 0) {
    return name;
  }
  return osVersion.toLowerCase().indexOf(name.toLowerCase()) >= 0 ? osVersion : name + ' ' + osVersion;
}

export function platformName(p: string): string {
  switch (p) {
    case 'macos': return 'macOS';
    case 'windows': return 'Windows';
    case 'linux': return 'Linux';
    case 'android': return 'Android';
    case 'ios': return 'iOS';
    case 'harmonyos': return 'HarmonyOS';
    default: return p;
  }
}

/** 能远程控制的设备（被控端、带本机被控的 Mac 主控端）；手机与本机不能。 */
export function controllable(d: DeviceJs): boolean {
  if (d.isSelf || d.kind === 'mobile') {
    return false;
  }
  return d.kind === 'worker' || d.platform === 'macos' || d.platform === 'windows';
}

// ---------------- 页面 ----------------

/** 删除确认的内容（条目 / 文件夹）。 */
class ConfirmSpec {
  title: string;
  message: string;
  confirmText: string;
  action: () => void;

  constructor(title: string, message: string, confirmText: string, action: () => void) {
    this.title = title;
    this.message = message;
    this.confirmText = confirmText;
    this.action = action;
  }
}

/** 面板切换的间隔：关掉一个面板 / 提示框后再弹下一个（ArkUI 同时只稳妥地放一个模态层）。 */
const SWITCH_MS: number = 380;

/**
 * 设备与主机页（照安卓 ui/hosts/HostsScreen.kt + ui/app/Tabs.kt HostsTab）：
 * 大标题（右侧账号连接状态）+ 右上「+」「⋯」玻璃按钮组 + 搜索 + 筛选胶囊（全部 / ★收藏 / #标签）+ 主机树（文件夹可多级、
 * 展开收起；设备 / SSH / RDP 混排；筛选或搜索时平铺并标出所在文件夹）+ 状态说明 i；下拉刷新。
 * 点设备弹详情底部面板（手机、平板都是）；点 SSH 直接开终端；点 RDP 提示鸿蒙暂不支持。
 * 左滑：收藏 / 编辑；长按菜单：连接类操作、编辑、移动、收藏、删除。
 */
@ComponentV2
export struct HostsView {
  @Local query: string = '';
  @Local tag: string = '';
  @Local favoritesOnly: boolean = false;
  @Local addOpen: boolean = false;
  @Local moreOpen: boolean = false;
  /** 详情面板 */
  @Local sheetKey: string = '';
  @Local showSheet: boolean = false;
  /** 移动：条目 key 或 'folder:<id>' */
  @Local moveKey: string = '';
  @Local showMove: boolean = false;
  /** 删除确认 */
  @Local confirm: ConfirmSpec | null = null;
  @Local showConfirm: boolean = false;
  /** 文件夹对话框：重命名的文件夹 id（'' 新建）与新建时的父文件夹 */
  @Local folderRenaming: string = '';
  @Local folderParent: string = '';
  @Local showFolder: boolean = false;
  /** 临时协助 */
  @Local assist: AssistState = new AssistState(AssistStage.IDLE);
  @Local showAssist: boolean = false;
  /** 第几次设备码连接：关掉面板时加一，之后才连上的那次直接断开、不登记（iOS AssistConnectView 关闭即取消） */
  private assistGen: number = 0;
  @Local swipe: SwipeRowGroup = new SwipeRowGroup();

  aboutToAppear(): void {
    app.client?.setLanDiscovery(true);
  }

  aboutToDisappear(): void {
    app.client?.setLanDiscovery(false);
  }

  private filtered(): boolean {
    return this.query.trim().length > 0 || this.tag.length > 0 || this.favoritesOnly;
  }

  private rows(): TreeRow[] {
    return HostTree.rows(app.hosts.data, this.query, this.tag, this.favoritesOnly);
  }

  /** 先关掉正开着的面板，再做下一步（弹别的面板 / 提示框）。 */
  private afterSheet(next: () => void): void {
    if (this.showSheet) {
      this.showSheet = false;
      setTimeout(next, SWITCH_MS);
    } else {
      next();
    }
  }

  // ---------------- 操作 ----------------

  private onItem(key: string): void {
    const item = itemByKey(app.hosts.data, key);
    if (item === null) {
      return;
    }
    if (item.isDevice) {
      this.sheetKey = key;
      this.showSheet = true;
    } else {
      // SSH / RDP 一点即连
      openHostAction(item, item.isSsh ? HostAction.TERMINAL : HostAction.REMOTE);
    }
  }

  /** 长按菜单、左滑、详情面板共用。 */
  private onItemAction(key: string, a: HostAction): void {
    const item = itemByKey(app.hosts.data, key);
    if (item === null) {
      return;
    }
    // 升级就地显示进度，面板不关
    if (a === HostAction.UPGRADE) {
      openHostAction(item, a);
      return;
    }
    switch (a) {
      // 要弹面板 / 提示框的：等详情面板收起再弹
      case HostAction.MOVE:
        this.afterSheet(() => {
          this.moveKey = key;
          this.showMove = true;
        });
        break;
      case HostAction.DELETE:
        this.afterSheet(() => this.askDeleteItem(item));
        break;
      case HostAction.WAKE:
        this.showSheet = false;
        if (item.isDevice) {
          wakeDevice(item.device!.id);
        }
        break;
      default:
        this.showSheet = false;
        openHostAction(item, a);
        break;
    }
  }

  private askDeleteItem(item: HostItem): void {
    const isDevice = item.isDevice;
    const label = t(isDevice ? 'action_remove_device' : 'delete');
    this.confirm = new ConfirmSpec(label,
      isDevice ? t('remove_device_message', item.title) : t('delete_item_message', item.title), label, () => {
        if (item.isDevice) {
          app.hosts.removeDevice(item.device!.id);
        } else if (item.entry !== null) {
          app.hosts.delete(item.entry.id);
        }
      });
    this.showConfirm = true;
  }

  private onFolderMenu(folderId: string, a: FolderAction): void {
    const f = app.hosts.data.entry(folderId);
    if (f === null) {
      return;
    }
    switch (a) {
      case FolderAction.RENAME:
        this.openFolderDialog(folderId, '');
        break;
      case FolderAction.NEW_SUBFOLDER:
        this.openFolderDialog('', folderId);
        break;
      case FolderAction.NEW_SSH:
        app.nav.push(Route.editEntry(EntryKind.SSH, null, folderId));
        break;
      case FolderAction.MOVE:
        this.moveKey = 'folder:' + folderId;
        this.showMove = true;
        break;
      case FolderAction.DELETE:
        this.confirm = new ConfirmSpec(t('delete'), t('folder_delete_message', f.data.name ?? ''), t('delete'),
          () => app.hosts.delete(folderId));
        this.showConfirm = true;
        break;
      default:
        break;
    }
  }

  private openFolderDialog(renaming: string, parent: string): void {
    this.folderRenaming = renaming;
    this.folderParent = parent;
    this.showFolder = true;
  }

  private saveFolder(name: string, color: string): void {
    const c: string | null = color.length > 0 ? color : null;
    if (this.folderRenaming.length > 0) {
      const old = app.hosts.data.entry(this.folderRenaming);
      if (old !== null) {
        const e = copyEntry(old);
        e.data.name = name;
        e.data.color = c;
        app.hosts.save(e);
      }
    } else {
      const d: VaultDataJs = { type: VaultType.FOLDER, name: name, color: c, expanded: true };
      app.hosts.saveData(null, this.folderParent.length > 0 ? this.folderParent : null, d);
    }
  }

  private onAdd(kind: string): void {
    switch (kind) {
      case 'folder':
        this.openFolderDialog('', '');
        break;
      case 'ssh':
        app.nav.push(Route.editEntry(EntryKind.SSH, null, null));
        break;
      case 'rdp':
        app.nav.push(Route.editEntry(EntryKind.RDP, null, null));
        break;
      case 'assist':
        this.assist = new AssistState(AssistStage.IDLE);
        this.showAssist = true;
        break;
      default:
        break;
    }
  }

  private openVault(kind: VaultKind): void {
    const r = Route.vault(kind);
    const top = app.nav.top;
    if (top !== null && top.is(RouteName.VAULT)) {
      app.nav.replace(r);
    } else {
      app.nav.push(r);
    }
  }

  private connectAssist(code: string, verify: string): void {
    const c = app.client;
    if (c === null) {
      return;
    }
    this.assist = new AssistState(AssistStage.WAITING);
    const gen = ++this.assistGen;
    c.connectAssist(code, verify).then((p: Peer) => {
      if (gen !== this.assistGen) {
        p.disconnect();
        return;
      }
      const id = app.registerAssist(p);
      const d = app.hosts.data.device(id);
      const hasDisplay = d === null ? true : HostItem.ofDevice(d, null).hasDisplay;
      this.assist = new AssistState(AssistStage.CONNECTED, '', id, d?.hostname ?? id, hasDisplay);
    }).catch((e: Object) => {
      if (gen !== this.assistGen) {
        return;
      }
      const msg = errorText(e);
      this.assist = msg.length === 0 ? new AssistState(AssistStage.IDLE) : new AssistState(AssistStage.FAILED, msg);
    });
  }

  private openAssist(a: HostAction): void {
    const s = this.assist;
    if (s.stage !== AssistStage.CONNECTED) {
      return;
    }
    this.showAssist = false;
    const target = TargetRef.device(s.deviceId);
    setTimeout(() => {
      switch (a) {
        case HostAction.REMOTE:
          app.nav.openRemote(s.deviceId);
          break;
        case HostAction.TERMINAL:
          app.nav.openTerminal(target, s.name);
          break;
        case HostAction.FILES:
          app.nav.push(Route.files(target));
          break;
        default:
          break;
      }
    }, SWITCH_MS);
  }

  // ---------------- 导航栏 ----------------

  /** 大标题旁的账号连接状态：在线只是一个绿点，其余带文字。 */
  @Builder
  connectionState() {
    Row() {
      if (app.clientState === 'online') {
        StatusDot({ color: theme.c.success, iconSize: 8 })
      } else if (app.clientState === 'connecting') {
        ActivityIndicator({ indicatorSize: 14 })
      } else if (app.clientState === 'offline') {
        StatusDot({ color: theme.c.warning, iconSize: 8 })
      } else {
        StatusDot({ color: theme.c.offline, iconSize: 8 })
      }
      if (app.clientState !== 'online') {
        Text(t(app.clientState === 'connecting' ? 'state_connecting' : (app.clientState === 'offline' ? 'state_offline' : 'state_logged_out')))
          .fontSize(Type.footnote)
          .fontColor(theme.c.secondaryLabel)
          .margin({ left: 6 })
      }
    }
    .padding({ left: 2 })
  }

  private addEntries(): MenuEntry[] {
    return [
      MenuEntry.item(t('add_ssh'), Lucide.squareTerminal, () => this.onAdd('ssh')),
      MenuEntry.item(t('add_rdp'), Lucide.monitor, () => this.onAdd('rdp')),
      MenuEntry.item(t('add_folder'), Lucide.folderPlus, () => this.onAdd('folder')),
      MenuEntry.divider(),
      // 凭据、片段在各自页面（「更多」里）右上角添加
      MenuEntry.item(t('add_assist'), Lucide.link, () => this.onAdd('assist')),
      // 扫码确认别的设备登录（系统扫码界面）
      MenuEntry.item(t('add_scan_login'), Lucide.scanQrCode, () => scanLoginCode())
    ];
  }

  private moreEntries(): MenuEntry[] {
    return [
      MenuEntry.item(t('hosts_section_credentials'), Lucide.keyRound, () => this.openVault(VaultKind.CREDENTIALS)),
      MenuEntry.item(t('hosts_section_snippets'), Lucide.code, () => this.openVault(VaultKind.SNIPPETS)),
      MenuEntry.item(t('hosts_section_known'), Lucide.shieldCheck, () => this.openVault(VaultKind.KNOWN_HOSTS))
    ];
  }

  @Builder
  addMenu() {
    IosMenuList({ entries: this.addEntries(), onClose: () => { this.addOpen = false; } })
  }

  @Builder
  moreMenu() {
    IosMenuList({ entries: this.moreEntries(), onClose: () => { this.moreOpen = false; } })
  }

  @Builder
  barButtons() {
    Row() {
      Stack() {
        BarIcon({ icon: Glyphs.plus, weight: Glyphs.plusWeight, onTap: () => { this.addOpen = true; } })
          .accessibilityText(t('hosts_add'))
      }
      .bindMenu(this.addOpen, () => { this.addMenu(); }, iosMenuOptions(() => { this.addOpen = false; }))
      Stack() {
        BarIcon({ icon: Lucide.ellipsis, weight: 2.2, onTap: () => { this.moreOpen = true; } })
          .accessibilityText(t('more'))
      }
      .bindMenu(this.moreOpen, () => { this.moreMenu(); }, iosMenuOptions(() => { this.moreOpen = false; }))
    }
  }

  @Builder
  actions() {
    GlassGroup({ content: () => { this.barButtons(); } })
  }

  // ---------------- 列表 ----------------

  @Builder
  searchAndFilters() {
    Column() {
      SearchField({
        value: this.query,
        placeholder: t('hosts_search'),
        onChange: (v: string) => { this.query = v; }
      })
        .padding({ left: Metrics.margin, right: Metrics.margin, bottom: 12 })
      Scroll() {
        Row({ space: 8 }) {
          FilterPill({
            text: t('hosts_filter_all'),
            selected: !this.favoritesOnly && this.tag.length === 0,
            onTap: () => {
              this.favoritesOnly = false;
              this.tag = '';
            }
          })
          FilterPill({
            text: t('hosts_filter_favorites'),
            selected: this.favoritesOnly,
            icon: Lucide.starFill,
            iconFill: Lucide.starFill,
            iconTint: theme.c.orange,
            onTap: () => { this.favoritesOnly = !this.favoritesOnly; }
          })
          ForEach(HostTree.allTags(app.hosts.data), (tg: string) => {
            FilterPill({
              text: '#' + tg,
              selected: this.tag === tg,
              onTap: () => { this.tag = this.tag === tg ? '' : tg; }
            })
          }, (tg: string) => tg + '|' + (this.tag === tg))
        }
        .padding({ left: Metrics.margin, right: Metrics.margin, bottom: 14 })
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .width('100%')
      .align(Alignment.Start)
    }
    .width('100%')
  }

  @Builder
  tree() {
    if (this.rows().length === 0) {
      EmptyState({
        icon: this.filtered() ? Lucide.search : Lucide.server,
        title: t(this.filtered() ? 'search_empty' : 'hosts_empty')
      })
    } else {
      Column() {
        Column() {
          ForEach(this.rows(), (row: TreeRow, i: number) => {
            if (row.folder !== null) {
              FolderRowView({
                folderId: row.folder.id,
                depth: row.depth,
                expanded: row.expanded,
                count: row.count,
                first: i === 0,
                onToggle: (expanded: boolean) => {
                  const f = app.hosts.data.entry(row.folder!.id);
                  if (f !== null) {
                    app.hosts.setFolderExpanded(f, expanded);
                  }
                },
                onMenu: (a: FolderAction) => this.onFolderMenu(row.folder!.id, a)
              })
            } else {
              HostItemRow({
                itemKey: row.item!.key,
                depth: row.depth,
                path: row.path,
                first: i === 0,
                group: this.swipe,
                onTap: () => this.onItem(row.item!.key),
                onAction: (a: HostAction) => this.onItemAction(row.item!.key, a)
              })
            }
          }, (row: TreeRow, i: number) => `${row.key}|${row.depth}|${row.expanded}|${row.count}|${row.path}|${i === 0}`)
        }
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.cell)
        .clip(true)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
      Row() {
        InfoButton({ text: t('status_info'), iconSize: 15 })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding({ right: Metrics.margin + 8 })
    }
  }

  // ---------------- 面板与提示框 ----------------

  @Builder
  itemSheet() {
    IosSheet({
      showClose: false,
      onClose: () => { this.showSheet = false; },
      content: () => { this.itemSheetBody(); }
    })
  }

  @Builder
  itemSheetBody() {
    HostActionsContent({ itemKey: this.sheetKey, onAction: (a: HostAction) => this.onItemAction(this.sheetKey, a) })
  }

  private moveExcluded(): string[] {
    if (this.moveKey.startsWith('folder:')) {
      return Array.from(HostTree.descendants(app.hosts.data, this.moveKey.substring(7)));
    }
    return [];
  }

  private moveCurrent(): string {
    if (this.moveKey.startsWith('folder:')) {
      return app.hosts.data.entry(this.moveKey.substring(7))?.folderId ?? '';
    }
    return itemByKey(app.hosts.data, this.moveKey)?.folderId ?? '';
  }

  private pickMove(folderId: string): void {
    const target: string | null = folderId.length > 0 ? folderId : null;
    if (this.moveKey.startsWith('folder:')) {
      const f: VaultEntryJs | null = app.hosts.data.entry(this.moveKey.substring(7));
      if (f !== null) {
        app.hosts.moveFolder(f, target);
      }
    } else {
      const item = itemByKey(app.hosts.data, this.moveKey);
      if (item !== null) {
        app.hosts.move(item, target);
      }
    }
    this.showMove = false;
  }

  @Builder
  moveSheet() {
    MoveSheet({
      excluded: this.moveExcluded(),
      current: this.moveCurrent(),
      onPick: (id: string) => this.pickMove(id),
      onClose: () => { this.showMove = false; }
    })
  }

  @Builder
  assistSheet() {
    AssistSheet({
      state: this.assist,
      onConnect: (code: string, verify: string) => this.connectAssist(code, verify),
      onOpen: (a: HostAction) => this.openAssist(a),
      onClose: () => { this.closeAssist(); }
    })
  }

  /** 关掉设备码面板：正在等对方允许的那次连接作废（内核没有取消接口，连上了也立即断开）。 */
  private closeAssist(): void {
    this.showAssist = false;
    if (this.assist.stage === AssistStage.WAITING) {
      this.assistGen++;
      this.assist = new AssistState(AssistStage.IDLE);
    }
  }

  @Builder
  confirmDialog() {
    if (this.confirm !== null) {
      ConfirmDialog({
        alertTitle: this.confirm.title,
        message: this.confirm.message,
        confirmText: this.confirm.confirmText,
        destructive: true,
        onConfirm: () => {
          const c = this.confirm;
          if (c !== null) {
            c.action();
          }
        },
        onDismiss: () => { this.showConfirm = false; }
      })
    }
  }

  private folderOld(): VaultEntryJs | null {
    return this.folderRenaming.length > 0 ? app.hosts.data.entry(this.folderRenaming) : null;
  }

  @Builder
  folderDialog() {
    FolderDialog({
      alertTitle: t(this.folderRenaming.length > 0 ? 'folder_rename' : 'folder_new'),
      initialName: this.folderOld()?.data.name ?? '',
      initialColor: this.folderOld()?.data.color ?? '',
      onConfirm: (name: string, color: string) => this.saveFolder(name, color),
      onDismiss: () => { this.showFolder = false; }
    })
  }

  @Builder
  page() {
    LargeTitlePage({
      title: t('hosts_title'),
      bottomInset: app.wide ? 0 : 90,
      refreshable: true,
      refreshing: app.hosts.refreshing,
      onRefresh: () => { app.hosts.refresh(); },
      onScroll: (y: number) => {
        if (this.swipe.hasOpen) {
          this.swipe.closeAll();
        }
      },
      titleTrailing: () => { this.connectionState(); },
      actions: () => { this.actions(); },
      belowTitle: () => { this.searchAndFilters(); },
      content: () => { this.tree(); }
    })
  }

  build() {
    // 一个组件上 bindSheet / bindContentCover 各只能挂一个：套几层分别挂
    Column() {
      Column() {
        Column() {
          Column() {
            Column() {
              this.page()
            }
            .width('100%')
            .height('100%')
            .bindContentCover(this.showFolder, this.folderDialog(), iosAlertOptions(() => { this.showFolder = false; }))
          }
          .width('100%')
          .height('100%')
          .bindContentCover(this.showConfirm, this.confirmDialog(), iosAlertOptions(() => { this.showConfirm = false; }))
        }
        .width('100%')
        .height('100%')
        .bindSheet(this.showAssist, this.assistSheet(), iosSheetOptions(() => { this.closeAssist(); }))
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.showMove, this.moveSheet(), iosSheetOptions(() => { this.showMove = false; }))
    }
    .width('100%')
    .height('100%')
    .bindSheet(this.showSheet, this.itemSheet(), iosSheetOptions(() => { this.showSheet = false; }))
    .onTouch((e: TouchEvent) => this.swipe.closeIfOutside(e))
  }
}
