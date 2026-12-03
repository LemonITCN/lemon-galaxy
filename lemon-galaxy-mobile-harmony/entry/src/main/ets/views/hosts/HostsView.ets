import { DeviceJs, SshHostJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { Icon, IconTile } from '../../components/Icon';
import { LargeTitlePage, GlassButton } from '../../components/Bars';
import { Card, Row1 } from '../../components/Lists';
import { Chip, StatusDot, EmptyState } from '../../components/Controls';
import { DeviceDetail } from './DeviceDetail';
import { scanLoginCode } from '../qr/QrLogin';
import { upgradeBadge, shownUpgrade, Badge } from '../../model/Upgrade';

/** 设备的平台图标。 */
export function platformIcon(platform: string, kind: string): string {
  if (kind === 'mobile' || platform === 'android' || platform === 'ios' || platform === 'harmonyos') {
    return Lucide.smartphone;
  }
  if (platform === 'macos') {
    return Lucide.laptop;
  }
  if (platform === 'linux' && kind === 'worker') {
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

@ComponentV2
export struct HostsView {
  @Local query: string = '';
  @Local favoritesOnly: boolean = false;
  @Local refreshing: boolean = false;
  @Local sheetDevice: string = '';
  @Local showSheet: boolean = false;
  @Local detailDevice: string = '';

  aboutToAppear(): void {
    app.client?.setLanDiscovery(true);
  }

  aboutToDisappear(): void {
    app.client?.setLanDiscovery(false);
  }

  private favorite(id: string): boolean {
    const v = app.vault;
    if (v === null) {
      return false;
    }
    for (const m of v.deviceMetas) {
      if (m.deviceId === id) {
        return m.favorite;
      }
    }
    return false;
  }

  private matches(text: string): boolean {
    const q = this.query.trim().toLowerCase();
    return q.length === 0 || text.toLowerCase().indexOf(q) >= 0;
  }

  private devices(): DeviceJs[] {
    const list = app.devices.filter((d: DeviceJs) => !d.isSelf
      && (!this.favoritesOnly || this.favorite(d.id))
      && this.matches(app.deviceName(d.id) + ' ' + d.hostname + ' ' + d.osVersion));
    // 在线的在前，再按名字
    list.sort((a: DeviceJs, b: DeviceJs) => {
      if (a.online !== b.online) {
        return a.online ? -1 : 1;
      }
      return app.deviceName(a.id).localeCompare(app.deviceName(b.id));
    });
    return list;
  }

  private sshHosts(): SshHostJs[] {
    const v = app.vault;
    if (v === null) {
      return [];
    }
    const list = v.sshHosts.filter((h: SshHostJs) => (!this.favoritesOnly || h.favorite)
      && this.matches(h.label + ' ' + h.host + ' ' + h.username + ' ' + h.tags.join(' ')));
    list.sort((a: SshHostJs, b: SshHostJs) => (a.label.length > 0 ? a.label : a.host).localeCompare(b.label.length > 0 ? b.label : b.host));
    return list;
  }

  private openDevice(d: DeviceJs): void {
    if (app.wide) {
      this.detailDevice = d.id;
    } else {
      this.sheetDevice = d.id;
      this.showSheet = true;
    }
  }

  private async refresh(): Promise<void> {
    this.refreshing = true;
    await app.refreshDevices();
    app.reloadVault();
    this.refreshing = false;
  }

  @Builder
  actions() {
    Row({ space: 10 }) {
      GlassButton({ icon: Lucide.scanQrCode, onTap: () => scanLoginCode() })
    }
  }

  @Builder
  searchAndFilters() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Icon({ d: Lucide.search, iconSize: 17, color: theme.c.secondaryLabel })
        TextInput({ text: this.query, placeholder: t('hosts_search') })
          .fontSize(Type.body)
          .fontColor(theme.c.label)
          .placeholderColor(theme.c.secondaryLabel)
          .backgroundColor(Color.Transparent)
          .padding(0)
          .layoutWeight(1)
          .height(38)
          .onChange((v: string) => { this.query = v; })
        if (this.query.length > 0) {
          Icon({ d: Lucide.circleX, iconSize: 17, color: theme.c.tertiaryLabel })
            .onClick(() => { this.query = ''; })
        }
      }
      .padding({ left: 12, right: 10 })
      .height(40)
      .borderRadius(20)
      .backgroundColor(theme.c.tertiaryFill)
      Row({ space: 8 }) {
        Chip({ label: t('hosts_filter_all'), selected: !this.favoritesOnly, onTap: () => { this.favoritesOnly = false; } })
        Chip({ label: t('hosts_filter_favorites'), selected: this.favoritesOnly, onTap: () => { this.favoritesOnly = true; } })
      }
      .width('100%')
    }
    .padding({ left: Metrics.margin, right: Metrics.margin, top: 8 })
  }

  @Builder
  deviceRow(d: DeviceJs, first: boolean) {
    Row1({
      title: app.deviceName(d.id),
      subtitle: (d.online ? t('state_online') : t('state_offline')) + ' · ' + osText(d.platform, d.osVersion),
      first: first,
      chevron: true,
      selected: app.wide && this.detailDevice === d.id,
      hasLeading: true,
      leading: () => {
        this.deviceTile(d);
      },
      hasTrailing: this.favorite(d.id) || this.badge(d) !== null,
      trailing: () => {
        this.deviceTrailing(d)
      },
      onTap: () => this.openDevice(d)
    })
      .opacity(d.online ? 1 : 0.55)
  }

  private badge(d: DeviceJs): Badge | null {
    return upgradeBadge(d, shownUpgrade(d, app.upgrades.get(d.id)));
  }

  /** 设备行右侧：升级小标记（可升级 / 升级中 40% / 正在重启 / 已升级 / 升级失败）与收藏星。 */
  @Builder
  deviceTrailing(d: DeviceJs) {
    Row({ space: 6 }) {
      if (this.badge(d) !== null) {
        Text(this.badge(d)!.text)
          .fontSize(Type.caption1)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.badge(d)!.tone === 'green' ? theme.c.green : (this.badge(d)!.tone === 'red' ? theme.c.red : theme.c.accent))
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .borderRadius(9)
          .backgroundColor(theme.c.tertiaryFill)
          .maxLines(1)
      }
      if (this.favorite(d.id)) {
        Icon({ d: Lucide.star, fillD: Lucide.starFill, iconSize: 16, color: theme.c.yellow })
      }
    }
  }

  @Builder
  deviceTile(d: DeviceJs) {
    Stack({ alignContent: Alignment.BottomEnd }) {
      IconTile({ d: platformIcon(d.platform, d.kind), color: d.online ? theme.c.accent : theme.c.gray, iconSize: 36 })
      StatusDot({ color: d.online ? theme.c.online : theme.c.offline, iconSize: 10 })
        .border({ width: 2, color: theme.c.cell, radius: 6 })
        .margin({ right: -3, bottom: -3 })
    }
  }

  @Builder
  sshTile() {
    IconTile({ d: Lucide.squareTerminal, color: theme.c.green, iconSize: 36 })
  }

  @Builder
  star() {
    Icon({ d: Lucide.star, fillD: Lucide.starFill, iconSize: 16, color: theme.c.yellow })
  }

  @Builder
  sshRow(h: SshHostJs, first: boolean) {
    Row1({
      title: h.label.length > 0 ? h.label : h.host,
      subtitle: h.username + '@' + h.host + (h.port !== 22 ? ':' + h.port : ''),
      subtitleMono: true,
      first: first,
      hasLeading: true,
      leading: () => {
        this.sshTile()
      },
      hasTrailing: h.favorite,
      trailing: () => {
        this.star()
      },
      onTap: () => app.sessions.openSshTerminal(h.id, h.label.length > 0 ? h.label : h.host)
    })
  }

  @Builder
  list() {
    Column() {
      if (this.devices().length > 0) {
        Card({ header: t('kind_device') }) {
          ForEach(this.devices(), (d: DeviceJs, i: number) => {
            this.deviceRow(d, i === 0)
          }, (d: DeviceJs) => d.id + d.online + app.deviceName(d.id) + this.favorite(d.id) + (this.detailDevice === d.id)
            + (this.badge(d)?.text ?? ''))
        }
      }
      if (this.sshHosts().length > 0) {
        Card({ header: t('kind_ssh') }) {
          ForEach(this.sshHosts(), (h: SshHostJs, i: number) => {
            this.sshRow(h, i === 0)
          }, (h: SshHostJs) => h.id + h.label + h.favorite)
        }
      }
      if (this.devices().length === 0 && this.sshHosts().length === 0) {
        EmptyState({
          icon: Lucide.server,
          title: this.query.length > 0 || this.favoritesOnly ? t('search_empty') : t('hosts_empty')
        })
          .margin({ top: 40 })
      }
    }
  }

  @Builder
  page() {
    Refresh({ refreshing: this.refreshing }) {
      LargeTitlePage({
        title: t('hosts_title'),
        bottomInset: app.wide ? 0 : 90,
        actions: () => { this.actions(); },
        belowTitle: () => { this.searchAndFilters(); },
        content: () => { this.list(); }
      })
    }
    .onRefreshing(() => { this.refresh(); })
  }

  @Builder
  sheet() {
    Column() {
      DeviceDetail({ deviceId: this.sheetDevice, inSheet: true, onDone: () => { this.showSheet = false; } })
    }
    .width('100%')
  }

  build() {
    if (app.wide) {
      Row() {
        Column() {
          this.page()
        }
        .width(380)
        .height('100%')
        Divider().vertical(true).strokeWidth(0.5).color(theme.c.opaqueSeparator)
        Column() {
          if (this.detailDevice.length > 0) {
            DeviceDetail({ deviceId: this.detailDevice, inSheet: false, onDone: () => {} })
          } else {
            Text(t('select_item')).fontSize(Type.body).fontColor(theme.c.tertiaryLabel)
          }
        }
        .layoutWeight(1)
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .backgroundColor(theme.c.groupedBackground)
      }
      .width('100%')
      .height('100%')
    } else {
      Column() {
        this.page()
      }
      .width('100%')
      .height('100%')
      .bindSheet(this.showSheet, this.sheet(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        backgroundColor: theme.c.groupedBackground,
        onDisappear: () => { this.showSheet = false; }
      })
    }
  }
}

/** 远程开机。 */
export async function wakeDevice(id: string): Promise<void> {
  const c = app.client;
  if (c === null) {
    return;
  }
  try {
    const via = await c.wakeDevice(id);
    const name = via.length > 0 ? via[0] : '';
    app.showToast(name.length === 0 ? t('wake_sent_local') : t('wake_sent_via', name));
  } catch (e) {
    app.showToast(t('wake_failed', errorText(e)), true);
  }
}
