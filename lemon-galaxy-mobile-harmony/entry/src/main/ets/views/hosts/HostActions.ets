import { VaultEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { HostItem, HostsData } from '../../model/Hosts';
import { shownUpgrade } from '../../model/Upgrade';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { Tag, InfoButton, StatusDot } from '../../components/Controls';
import { PlatformBadge, deviceStatusColor } from '../../components/Common';
import { Row1 } from '../../components/Lists';
import { IosSheet } from '../../components/Dialogs';
import { UpgradeCard } from './UpgradeCard';
import { HostAction, itemByKey, badgeIcon, badgeTint, subtitleFor, sshViaText } from './HostCommon';
import { WakeRow } from './WakeRow';

/*
 * 点设备弹出的详情面板（安卓 HostActions.kt HostActionsContent，手机和平板都是底部面板）与移动到文件夹面板（MoveDialog）。
 */

/** 面板里的一行操作：左侧线描图标（强调色或红色）+ 文字（安卓 SheetRow）。 */
@ComponentV2
export struct SheetRow {
  @Param @Require icon: string;
  @Param @Require text: string;
  @Param iconFill: string = '';
  @Param destructive: boolean = false;
  @Param first: boolean = false;
  @Event onTap: () => void = () => {};

  build() {
    Row1({
      title: this.text,
      icon: this.icon,
      iconFill: this.iconFill,
      plainIcon: true,
      iconTint: this.destructive ? theme.c.red : theme.c.accent,
      titleColor: this.destructive ? theme.c.red : theme.c.label,
      first: this.first,
      onTap: () => this.onTap()
    })
  }
}

/**
 * 详情面板内容：头部（图标、名称、状态）→ 标签（主机名、架构、版本、#标签）→ SSH 连接路径 → 动作方块
 * → 离线时说明与「远程开机」→ 升级卡片 → 编辑 / 收藏 / 移动 / 删除。按 itemKey 取最新数据（升级时状态会变）。
 */
@ComponentV2
export struct HostActionsContent {
  @Param @Require itemKey: string;
  @Event onAction: (a: HostAction) => void = (a: HostAction) => {};
  private item(): HostItem | null {
    return itemByKey(app.hosts.data, this.itemKey);
  }

  private tags(it: HostItem): string[] {
    const out: string[] = [];
    if (it.isDevice) {
      const d = it.device!;
      out.push(d.hostname, d.arch, 'v' + d.appVersion);
    }
    for (const tg of it.tags) {
      out.push('#' + tg);
    }
    return out.filter((s: string) => s.length > 0);
  }

  /** 设备不可达、能远程开机、且不在升级途中（升级时对方重启离线是正常的）。 */
  private showWake(it: HostItem): boolean {
    const d = it.device!;
    if (!app.hosts.data.canWake(d.id)) {
      return false;
    }
    const s = shownUpgrade(d, app.upgrades.get(d.id));
    return s === undefined || !s.running;
  }

  @Builder
  actionTile(icon: string, label: string, enabled: boolean, action: HostAction) {
    Column() {
      Icon({ d: icon, iconSize: 25, color: theme.c.accent })
      Text(label)
        .fontSize(Type.caption1)
        .fontWeight(FontWeight.Medium)
        .fontColor(theme.c.label)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
        .margin({ top: 7 })
    }
    .layoutWeight(1)
    .padding({ top: 14, bottom: 14 })
    .borderRadius(20)
    .backgroundColor(theme.c.sheetCell)
    .opacity(enabled ? 1 : 0.4)
    .stateStyles({ pressed: { .backgroundColor(enabled ? theme.c.cellPressed : theme.c.sheetCell) } })
    .onClick(() => {
      if (enabled) {
        this.onAction(action);
      }
    })
  }

  @Builder
  header(it: HostItem) {
    Row() {
      Stack({ alignContent: Alignment.BottomEnd }) {
        PlatformBadge({ icon: badgeIcon(it), tint: badgeTint(it), badgeSize: 52 })
        if (it.isDevice) {
          // 在线状态点叠在图标右下角（iOS DeviceDetailSheet）
          Stack() {
            StatusDot({ color: deviceStatusColor(it.device!.online, it.device!.lanSeen), iconSize: 11 })
          }
          .width(15)
          .height(15)
          .borderRadius(7.5)
          .backgroundColor(theme.c.sheetBackground)
          .offset({ x: 3, y: 3 })
        }
      }
      Column() {
        Text(it.title)
          .fontSize(Type.title3)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(subtitleFor(it))
          .fontSize(Type.subheadline)
          .fontFamily(it.isDevice ? undefined : 'monospace')
          .fontColor(theme.c.secondaryLabel)
          .maxLines(2)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .margin({ left: 14 })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 6, bottom: 6 })
  }

  @Builder
  tiles(it: HostItem) {
    if (it.isDevice) {
      Row({ space: 10 }) {
        if (it.hasDisplay) {
          this.actionTile(Lucide.monitor, t('action_remote_desktop'), it.reachable, HostAction.REMOTE)
        }
        this.actionTile(Lucide.squareTerminal, t('action_terminal'), it.reachable, HostAction.TERMINAL)
        this.actionTile(Lucide.folder, t('action_files'), it.reachable, HostAction.FILES)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
      if (!it.reachable) {
        Text(t('device_offline'))
          .fontSize(Type.footnote)
          .fontColor(theme.c.secondaryLabel)
          .padding({ left: 20, right: 20, top: 10, bottom: 10 })
          .width('100%')
        if (this.showWake(it)) {
          WakeRow({ deviceId: it.device!.id })
        }
      }
      // 能被控的设备一直显示升级卡片（卡片自己判断）
      UpgradeCard({ deviceId: it.device!.id })
    } else if (it.isSsh) {
      Row({ space: 10 }) {
        this.actionTile(Lucide.squareTerminal, t('action_terminal'), true, HostAction.TERMINAL)
        this.actionTile(Lucide.folder, t('action_files'), true, HostAction.FILES)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
    } else {
      Row() {
        this.actionTile(Lucide.monitor, t('action_remote_desktop'), true, HostAction.REMOTE)
        InfoButton({ text: t('rdp_info') }).margin({ left: 4 })
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
    }
  }

  @Builder
  operations(it: HostItem) {
    Column() {
      SheetRow({ icon: Lucide.pencil, text: t('edit'), first: true, onTap: () => this.onAction(HostAction.EDIT) })
      SheetRow({
        icon: Lucide.star,
        iconFill: it.favorite ? '' : Lucide.starFill,
        text: t(it.favorite ? 'action_unfavorite' : 'action_favorite'),
        onTap: () => this.onAction(HostAction.FAVORITE)
      })
      SheetRow({ icon: Lucide.folderInput, text: t('action_move'), onTap: () => this.onAction(HostAction.MOVE) })
      SheetRow({
        icon: Lucide.trash2,
        text: t(it.isDevice ? 'action_remove_device' : 'delete'),
        destructive: true,
        onTap: () => this.onAction(HostAction.DELETE)
      })
    }
    .width('100%')
    .borderRadius(Metrics.cardRadius)
    .backgroundColor(theme.c.sheetCell)
    .clip(true)
  }

  build() {
    Scroll() {
      Column() {
        if (this.item() !== null) {
          this.header(this.item()!)
          if (this.tags(this.item()!).length > 0) {
            Scroll() {
              Row({ space: 6 }) {
                ForEach(this.tags(this.item()!), (s: string) => {
                  Tag({ text: s })
                }, (s: string, i: number) => i + s)
              }
              .padding({ left: 20, right: 20, top: 6, bottom: 6 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
            .align(Alignment.Start)
          }
          if (this.item()!.isSsh) {
            Row() {
              Icon({ d: Lucide.route, iconSize: 16, color: theme.c.secondaryLabel })
              Text(t('ssh_via') + '  ' + sshViaText(app.hosts.data, this.item()!.data!))
                .fontSize(Type.footnote)
                .fontColor(theme.c.secondaryLabel)
                .margin({ left: 8 })
                .flexShrink(1)
            }
            .width('100%')
            .padding({ left: 20, right: 20, top: 6, bottom: 6 })
          }
          Blank().height(10)
          this.tiles(this.item()!)
          Blank().height(18)
          Column() {
            this.operations(this.item()!)
          }
          .width('100%')
          .padding({ left: Metrics.margin, right: Metrics.margin })
        }
      }
      .width('100%')
      .padding({ bottom: 12 })
    }
    .width('100%')
    .constraintSize({ maxHeight: app.windowHeight * 0.85 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}

/** 移动到文件夹面板里的一项（第 0 层是根目录）。 */
class FolderPick {
  id: string;
  depth: number;
  name: string;

  constructor(id: string, depth: number, name: string) {
    this.id = id;
    this.depth = depth;
    this.name = name;
  }
}

function folderPicks(data: HostsData): FolderPick[] {
  const out: FolderPick[] = [];
  const walk = (parent: string, depth: number): void => {
    if (depth > 32) {
      return;
    }
    const subs = data.folders.filter((f: VaultEntryJs) => (f.folderId ?? '') === parent).sort((a: VaultEntryJs, b: VaultEntryJs) => a.sort - b.sort);
    for (const f of subs) {
      out.push(new FolderPick(f.id, depth + 1, f.data.name ?? ''));
      walk(f.id, depth + 1);
    }
  };
  walk('', 0);
  return out;
}

/**
 * 移动到文件夹（安卓 MoveDialog）：底部面板，「根目录」+ 所有文件夹按层级缩进；当前所在打勾，excluded（自己与子孙）置灰。
 * current / onPick 里 '' 表示根目录。
 */
@ComponentV2
export struct MoveSheet {
  @Param excluded: string[] = [];
  @Param current: string = '';
  @Event onPick: (folderId: string) => void = (folderId: string) => {};
  @Event onClose: () => void = () => {};

  @Builder
  check() {
    Icon({ d: Glyphs.checkmark, iconSize: 17, weight: Glyphs.checkmarkWeight, color: theme.c.accent })
  }

  @Builder
  list() {
    Scroll() {
      Column() {
        Column() {
          Row1({
            title: t('move_root'),
            icon: Lucide.house,
            plainIcon: true,
            iconTint: theme.c.accent,
            first: true,
            hasTrailing: this.current.length === 0,
            trailing: () => { this.check(); },
            onTap: () => {
              if (this.current.length > 0) {
                this.onPick('');
              }
            }
          })
          ForEach(folderPicks(app.hosts.data), (p: FolderPick) => {
            Row1({
              title: p.name,
              icon: Lucide.folderFill,
              iconFill: Lucide.folderFill,
              plainIcon: true,
              iconTint: theme.c.accent,
              indent: Metrics.depthIndent * p.depth,
              active: this.excluded.indexOf(p.id) < 0,
              hasTrailing: this.current === p.id,
              trailing: () => { this.check(); },
              onTap: () => {
                if (this.excluded.indexOf(p.id) < 0 && this.current !== p.id) {
                  this.onPick(p.id);
                }
              }
            })
          }, (p: FolderPick) => p.id + '|' + p.depth + '|' + p.name + '|' + (this.current === p.id) + '|' + (this.excluded.indexOf(p.id) < 0))
        }
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.sheetCell)
        .clip(true)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 6, bottom: 16 })
    }
    .width('100%')
    .constraintSize({ maxHeight: 520 })
    .scrollBar(BarState.Off)
  }

  build() {
    IosSheet({
      sheetTitle: t('move_title'),
      onClose: () => this.onClose(),
      content: () => { this.list(); }
    })
  }
}
