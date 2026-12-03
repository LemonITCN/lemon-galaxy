import { DeviceJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { Icon, IconTile } from '../../components/Icon';
import { Card, Row1, ToggleRow } from '../../components/Lists';
import { StatusDot } from '../../components/Controls';
import { platformIcon, platformName, osText, controllable, wakeDevice } from './HostsView';
import { UpgradeCard } from './UpgradeCard';

/** 设备详情：手机上是底部面板，平板上在右栏。信息、动作方块（远程桌面 / 终端 / 远程开机）、收藏。 */
@ComponentV2
export struct DeviceDetail {
  @Param @Require deviceId: string;
  @Param inSheet: boolean = false;
  @Event onDone: () => void = () => {};

  private device(): DeviceJs | null {
    for (const d of app.devices) {
      if (d.id === this.deviceId) {
        return d;
      }
    }
    return null;
  }

  private favorite(): boolean {
    const v = app.vault;
    if (v !== null) {
      for (const m of v.deviceMetas) {
        if (m.deviceId === this.deviceId) {
          return m.favorite;
        }
      }
    }
    return false;
  }

  private alias(): string | null {
    const v = app.vault;
    if (v !== null) {
      for (const m of v.deviceMetas) {
        if (m.deviceId === this.deviceId) {
          return m.alias ?? null;
        }
      }
    }
    return null;
  }

  private setFavorite(on: boolean): void {
    const c = app.client;
    if (c === null) {
      return;
    }
    c.saveDeviceMeta(this.deviceId, this.alias(), on).then(() => app.reloadVault()).catch((e: Object) => app.showToast(errorText(e), true));
  }

  @Builder
  actionTile(icon: string, label: string, enabled: boolean, onTap: () => void) {
    Column({ space: 8 }) {
      Icon({ d: icon, iconSize: 26, color: enabled ? theme.c.accent : theme.c.tertiaryLabel, weight: 1.8 })
      Text(label).fontSize(Type.subheadline).fontWeight(FontWeight.Medium).fontColor(enabled ? theme.c.label : theme.c.tertiaryLabel).maxLines(1)
    }
    .justifyContent(FlexAlign.Center)
    .layoutWeight(1)
    .height(86)
    .borderRadius(22)
    .backgroundColor(theme.c.cell)
    .stateStyles({ pressed: { .backgroundColor(enabled ? theme.c.cellPressed : theme.c.cell) } })
    .onClick(() => {
      if (enabled) {
        onTap();
      }
    })
  }

  build() {
    Scroll() {
      Column() {
        if (this.device() !== null) {
          Column({ space: 10 }) {
            IconTile({ d: platformIcon(this.device()!.platform, this.device()!.kind), color: this.device()!.online ? theme.c.accent : theme.c.gray, iconSize: 64 })
            Text(app.deviceName(this.deviceId))
              .fontSize(Type.title2)
              .fontWeight(FontWeight.Bold)
              .fontColor(theme.c.label)
              .textAlign(TextAlign.Center)
            Row({ space: 6 }) {
              StatusDot({ color: this.device()!.online ? theme.c.online : theme.c.offline, iconSize: 8 })
              Text((this.device()!.online ? t('state_online') : t('state_offline')) + ' · ' + platformName(this.device()!.platform))
                .fontSize(Type.subheadline)
                .fontColor(theme.c.secondaryLabel)
            }
          }
          .padding({ top: this.inSheet ? 8 : 40, bottom: 18 })
          .width('100%')

          if (controllable(this.device()!)) {
            Row({ space: 12 }) {
              this.actionTile(Lucide.monitor, t('action_remote_desktop'), this.device()!.online, () => {
                this.onDone();
                app.sessions.openRemote(this.deviceId);
              })
              this.actionTile(Lucide.squareTerminal, t('action_terminal'), this.device()!.online, () => {
                this.onDone();
                app.sessions.openDeviceTerminal(this.deviceId, null);
              })
              if (!this.device()!.online && this.device()!.canWake) {
                this.actionTile(Lucide.power, t('action_wake'), true, () => { wakeDevice(this.deviceId); })
              }
            }
            .padding({ left: Metrics.margin, right: Metrics.margin })
            .width('100%')
          }

          Card({ header: '' }) {
            Row1({ title: t('qr_field_system'), value: osText(this.device()!.platform, this.device()!.osVersion), first: true })
            Row1({ title: t('field_arch'), value: this.device()!.arch })
            Row1({ title: t('about_version'), value: this.device()!.appVersion })
            Row1({ title: t('field_hostname'), value: this.device()!.hostname })
          }
          UpgradeCard({ deviceId: this.deviceId })
          Card({ header: '' }) {
            ToggleRow({
              title: t('action_favorite'),
              isOn: this.favorite(),
              icon: Lucide.star,
              iconColor: theme.c.yellow,
              first: true,
              onChange: (on: boolean) => this.setFavorite(on)
            })
          }
        }
        Blank().height(this.inSheet ? 30 : 40)
      }
      .width('100%')
    }
    .width('100%')
    .height(this.inSheet ? 'auto' : '100%')
    .scrollBar(BarState.Off)
    .align(Alignment.Top)
    .backgroundColor(theme.c.groupedBackground)
  }
}
