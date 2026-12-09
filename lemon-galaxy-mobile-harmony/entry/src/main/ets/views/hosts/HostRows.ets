import { VaultEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { HostItem, VaultType } from '../../model/Hosts';
import { upgradeBadge, shownUpgrade, Badge } from '../../model/Upgrade';
import { theme, Type, Metrics, withAlpha } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { StatusDot } from '../../components/Controls';
import { PlatformBadge, deviceStatusColor } from '../../components/Common';
import { MenuEntry, IosMenuList, iosMenuOptions } from '../../components/Dialogs';
import { SwipeAction, SwipeActionsRow, SwipeRowGroup } from '../../components/Gestures';
import { HostAction, FolderAction, itemByKey, badgeIcon, badgeTint, subtitleFor, folderTint, sshViaText } from './HostCommon';

/*
 * 主机树的两种行（照安卓 HostsScreen.kt 的 FolderRow / HostRowWithMenu / ItemRow）。
 * 行按 key 从 app.hosts.data 取最新数据（数据变了自己重画），ForEach 的键只含结构（深度、展开、数量、路径）。
 */

/** 条目的长按菜单（安卓 ItemMenuItems）：连接类操作在上，编辑 / 移动 / 收藏 / 删除在下。 */
export function itemMenuEntries(item: HostItem, onAction: (a: HostAction) => void): MenuEntry[] {
  const out: MenuEntry[] = [];
  if (item.isDevice) {
    if (item.reachable) {
      if (item.hasDisplay) {
        out.push(MenuEntry.item(t('action_remote_desktop'), Lucide.monitor, () => onAction(HostAction.REMOTE)));
      }
      out.push(MenuEntry.item(t('action_terminal'), Lucide.squareTerminal, () => onAction(HostAction.TERMINAL)));
      out.push(MenuEntry.item(t('action_files'), Lucide.folder, () => onAction(HostAction.FILES)));
    } else if (app.hosts.data.canWake(item.device!.id)) {
      out.push(MenuEntry.item(t('action_wake'), Lucide.power, () => onAction(HostAction.WAKE)));
    }
  } else if (item.isSsh) {
    out.push(MenuEntry.item(t('action_terminal'), Lucide.squareTerminal, () => onAction(HostAction.TERMINAL)));
    out.push(MenuEntry.item(t('action_files'), Lucide.folder, () => onAction(HostAction.FILES)));
  } else {
    out.push(MenuEntry.item(t('action_remote_desktop'), Lucide.monitor, () => onAction(HostAction.REMOTE)));
  }
  out.push(MenuEntry.divider());
  out.push(MenuEntry.item(t('edit'), Lucide.pencil, () => onAction(HostAction.EDIT)));
  out.push(MenuEntry.item(t('action_move'), Lucide.folderInput, () => onAction(HostAction.MOVE)));
  const fav = MenuEntry.item(t(item.favorite ? 'action_unfavorite' : 'action_favorite'), Lucide.star, () => onAction(HostAction.FAVORITE));
  if (!item.favorite) {
    fav.iconFill = Lucide.starFill;
  }
  out.push(fav);
  out.push(MenuEntry.divider());
  out.push(MenuEntry.destructiveItem(t(item.isDevice ? 'action_remove_device' : 'delete'), Lucide.trash2, () => onAction(HostAction.DELETE)));
  return out;
}

/** 文件夹行：点按展开收起（箭头转 90°），长按菜单：重命名、新建子文件夹、在此新建 SSH 主机、移动 ｜ 删除。 */
@ComponentV2
export struct FolderRowView {
  @Param @Require folderId: string;
  @Param depth: number = 0;
  @Param expanded: boolean = false;
  @Param count: number = 0;
  @Param first: boolean = false;
  @Event onToggle: (expanded: boolean) => void = (expanded: boolean) => {};
  @Event onMenu: (a: FolderAction) => void = (a: FolderAction) => {};
  @Local menu: boolean = false;

  private folder(): VaultEntryJs | null {
    const e = app.hosts.data.entry(this.folderId);
    return e !== null && e.data.type === VaultType.FOLDER ? e : null;
  }

  private entries(): MenuEntry[] {
    return [
      MenuEntry.item(t('folder_rename'), Lucide.pencil, () => this.onMenu(FolderAction.RENAME)),
      MenuEntry.item(t('folder_new'), Lucide.folderPlus, () => this.onMenu(FolderAction.NEW_SUBFOLDER)),
      MenuEntry.item(t('folder_new_ssh_here'), Lucide.squareTerminal, () => this.onMenu(FolderAction.NEW_SSH)),
      MenuEntry.item(t('action_move'), Lucide.folderInput, () => this.onMenu(FolderAction.MOVE)),
      MenuEntry.divider(),
      MenuEntry.destructiveItem(t('delete'), Lucide.trash2, () => this.onMenu(FolderAction.DELETE))
    ];
  }

  @Builder
  menuBuilder() {
    IosMenuList({ entries: this.entries(), onClose: () => { this.menu = false; } })
  }

  build() {
    Column() {
      if (this.folder() !== null) {
        Stack({ alignContent: Alignment.Top }) {
          Row() {
            Icon({ d: Glyphs.chevronRight, iconSize: 12, weight: Glyphs.chevronRightWeight, color: theme.c.tertiaryLabel })
              .rotate({ angle: this.expanded ? 90 : 0 })
              .animation({ duration: 200, curve: Curve.EaseOut })
            Icon({
              d: this.expanded ? Lucide.folderOpenFill : Lucide.folderFill,
              fillD: this.expanded ? Lucide.folderOpenFill : Lucide.folderFill,
              weight: 0,
              iconSize: 22,
              color: folderTint(this.folder()!.data.color)
            })
              .margin({ left: 10, right: 10 })
            Text(this.folder()!.data.name ?? '')
              .fontSize(Type.headline)
              .fontWeight(FontWeight.Medium)
              .fontColor(theme.c.label)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
            Text(String(this.count))
              .fontSize(Type.footnote)
              .fontColor(theme.c.tertiaryLabel)
          }
          .width('100%')
          .constraintSize({ minHeight: 46 })
          .padding({ left: Metrics.margin + Metrics.depthIndent * this.depth, right: Metrics.margin })
          if (!this.first) {
            Divider()
              .strokeWidth(0.5)
              .color(theme.c.separator)
              .margin({ left: Metrics.margin + Metrics.depthIndent * this.depth })
          }
        }
        .width('100%')
        .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) } })
        .onClick(() => this.onToggle(!this.expanded))
        .gesture(LongPressGesture({ repeat: false }).onAction(() => { this.menu = true; }))
      }
    }
    .width('100%')
    .bindMenu(this.menu, () => { this.menuBuilder(); }, iosMenuOptions(() => { this.menu = false; }, Placement.BottomLeft))
  }
}

/**
 * 条目行 + 长按菜单 + 左滑露出收藏 / 编辑（安卓 HostRowWithMenu + ItemRow）：
 * 图标块 + 标题（收藏星、升级标记）+ 状态行 + 所在文件夹（搜索时）+ 右侧标签；不可达的设备整行变淡；平板上正打开的那台高亮。
 */
@ComponentV2
export struct HostItemRow {
  @Param @Require itemKey: string;
  @Param depth: number = 0;
  @Param path: string = '';
  @Param first: boolean = false;
  @Param group: SwipeRowGroup | undefined = undefined;
  @Event onTap: () => void = () => {};
  @Event onAction: (a: HostAction) => void = (a: HostAction) => {};
  @Local menu: boolean = false;

  private item(): HostItem | null {
    return itemByKey(app.hosts.data, this.itemKey);
  }

  private badge(it: HostItem): Badge | null {
    if (!it.isDevice) {
      return null;
    }
    const d = it.device!;
    return upgradeBadge(d, shownUpgrade(d, app.upgrades.get(d.id)));
  }

  /** 平板右栏正打开的条目（终端 / 文件 / 远程）。 */
  private selected(): boolean {
    if (!app.wide) {
      return false;
    }
    const r = app.nav.top;
    if (r === null) {
      return false;
    }
    if (r.target !== null) {
      return (r.target.isDevice ? 'device:' : 'ssh:') + r.target.id === this.itemKey;
    }
    return r.deviceId.length > 0 && 'device:' + r.deviceId === this.itemKey;
  }

  private swipeActions(it: HostItem): SwipeAction[] {
    return [
      new SwipeAction(t(it.favorite ? 'action_unfavorite' : 'action_favorite'), Lucide.star, theme.c.orange,
        () => this.onAction(HostAction.FAVORITE), it.favorite ? '' : Lucide.starFill),
      new SwipeAction(t('edit'), Lucide.pencil, theme.c.accent, () => this.onAction(HostAction.EDIT))
    ];
  }

  @Builder
  menuBuilder() {
    if (this.item() !== null) {
      IosMenuList({ entries: itemMenuEntries(this.item()!, (a: HostAction) => this.onAction(a)), onClose: () => { this.menu = false; } })
    }
  }

  @Builder
  badgeView(b: Badge) {
    Text(b.text)
      .fontSize(Type.caption2)
      .fontWeight(FontWeight.Medium)
      .fontColor(b.tone === 'green' ? theme.c.green : (b.tone === 'red' ? theme.c.red : theme.c.accent))
      .padding({ left: 6, right: 6, top: 1, bottom: 1 })
      .borderRadius(100)
      .backgroundColor(withAlpha(b.tone === 'green' ? theme.c.green : (b.tone === 'red' ? theme.c.red : theme.c.accent),
        theme.c.dark ? 0.22 : 0.13))
      .maxLines(1)
      .margin({ left: 6 })
  }

  @Builder
  rowContent(it: HostItem) {
    Row() {
      Row() {
        PlatformBadge({ icon: badgeIcon(it), tint: badgeTint(it) })
        Column() {
          Row() {
            Text(it.title)
              .fontSize(Type.body)
              .fontWeight(FontWeight.Medium)
              .fontColor(theme.c.label)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
            if (it.favorite) {
              Icon({ d: Lucide.starFill, fillD: Lucide.starFill, weight: 0, iconSize: 12, color: theme.c.orange })
                .margin({ left: 5 })
            }
            if (this.badge(it) !== null) {
              this.badgeView(this.badge(it)!)
            }
          }
          Row() {
            if (it.isDevice) {
              StatusDot({ color: deviceStatusColor(it.device!.online, it.device!.lanSeen), iconSize: 6 })
                .margin({ right: 5 })
            }
            Text(subtitleFor(it))
              .fontSize(Type.footnote)
              .fontFamily(it.isDevice ? undefined : 'monospace')
              .fontColor(theme.c.secondaryLabel)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .flexShrink(1)
          }
          .margin({ top: 2 })
          if (it.isSsh && it.data !== null) {
            // 连接路径：直连 / 经设备 X / 经 SSH 主机 Y（iOS HostsView 行内同一行）
            Row() {
              Icon({ d: Lucide.gitBranch, iconSize: 11, color: theme.c.tertiaryLabel })
              Text(sshViaText(app.hosts.data, it.data!))
                .fontSize(Type.caption2)
                .fontColor(theme.c.tertiaryLabel)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 4 })
                .flexShrink(1)
            }
            .margin({ top: 1 })
          }
          if (this.path.length > 0) {
            Row() {
              Icon({ d: Lucide.folder, iconSize: 11, color: theme.c.tertiaryLabel })
              Text(this.path)
                .fontSize(Type.caption2)
                .fontColor(theme.c.tertiaryLabel)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .margin({ left: 4 })
                .flexShrink(1)
            }
            .margin({ top: 1 })
          }
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        .margin({ left: 12 })
      }
      .layoutWeight(1)
      .opacity(it.isDevice && !it.reachable ? 0.55 : 1)
      if (it.tags.length > 0) {
        Text(it.tags.slice(0, 2).join(' · '))
          .fontSize(Type.caption2)
          .fontColor(theme.c.tertiaryLabel)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 84 })
          .margin({ left: 8 })
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 60 })
    .padding({ left: Metrics.margin + Metrics.depthIndent * this.depth, right: Metrics.margin, top: 9, bottom: 9 })
    .backgroundColor(this.selected() ? withAlpha(theme.c.accent, theme.c.dark ? 0.22 : 0.12) : Color.Transparent)
    .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) } })
    .onClick(() => this.onTap())
    .gesture(LongPressGesture({ repeat: false }).onAction(() => { this.menu = true; }))
  }

  build() {
    Column() {
      if (this.item() !== null) {
        Stack({ alignContent: Alignment.Top }) {
          SwipeActionsRow({
            trailing: this.swipeActions(this.item()!),
            group: this.group,
            content: () => { this.rowContent(this.item()!); }
          })
          if (!this.first) {
            Divider()
              .strokeWidth(0.5)
              .color(theme.c.separator)
              .margin({ left: Metrics.margin + Metrics.depthIndent * this.depth + 34 + 12 })
              .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
      }
    }
    .width('100%')
    .bindMenu(this.menu, () => { this.menuBuilder(); }, iosMenuOptions(() => { this.menu = false; }, Placement.BottomLeft))
  }
}
