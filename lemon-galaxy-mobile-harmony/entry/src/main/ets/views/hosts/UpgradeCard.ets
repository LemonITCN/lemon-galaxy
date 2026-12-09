import { DeviceJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon, IconTile } from '../../components/Icon';
import { CapsuleButton, ButtonKind, InfoButton } from '../../components/Controls';
import { SectionHeader } from '../../components/Lists';
import {
  LocalUpgrade, UpStage, upgradable, shownUpgrade, upgradeStep, upgradeLine, upgradeProgress, canStartUpgrade
} from '../../model/Upgrade';

/**
 * 设备详情里的「升级被控端」卡片（有新版本、或有升级状态时出现）：进行中显示四步（下载 → 安装 → 重启 → 以新版本上线）、
 * 一行进度文字与下载进度条；完成 / 失败各一行；按钮在进行中（不管谁发起的）不可用，失败后变「重试」。
 */
@ComponentV2
export struct UpgradeCard {
  @Param @Require deviceId: string;

  private device(): DeviceJs | null {
    for (const d of app.devices) {
      if (d.id === this.deviceId) {
        return d;
      }
    }
    return null;
  }

  private shown(): LocalUpgrade | undefined {
    const d = this.device();
    return d === null ? undefined : shownUpgrade(d, app.upgrades.get(this.deviceId));
  }

  private visible(): boolean {
    const d = this.device();
    // 能被控的设备一直显示（「检查更新」由对方自己去查，不靠服务器镜像到的版本）
    return d !== null && upgradable(d);
  }

  @Builder
  step(index: number, label: string, current: number) {
    Row({ space: 6 }) {
      Stack() {
        if (index < current) {
          Icon({ d: 'M20 6 9 17l-5-5', iconSize: 11, weight: 3.2, color: theme.c.onAccent })
        }
      }
      .width(18)
      .height(18)
      .borderRadius(9)
      .backgroundColor(index < current ? theme.c.accent : Color.Transparent)
      .border({ width: index < current ? 0 : 1.5, color: index === current ? theme.c.accent : theme.c.gray2, radius: 9 })
      Text(label)
        .fontSize(Type.footnote)
        .fontWeight(index === current ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(index === current ? theme.c.label : theme.c.secondaryLabel)
        .maxLines(1)
    }
  }

  build() {
    if (this.visible()) {
      Column() {
        SectionHeader({ text: t('about_version') })
        Column() {
        Column({ space: 12 }) {
          Row({ space: 12 }) {
            IconTile({ d: Lucide.arrowUp, color: theme.c.accent })
            Column({ space: 2 }) {
              Text(this.device()!.updateVersion.length > 0 ? t('upgrade_new_version', this.device()!.updateVersion) : t('update_idle', this.device()!.appVersion))
                .fontSize(Type.body).fontColor(theme.c.label)
              if (this.device()!.updateVersion.length > 0) {
                Text(t('update_idle', this.device()!.appVersion))
                  .fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
              }
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            InfoButton({ text: t('upgrade_info') })
          }
          if (this.shown() !== undefined && this.shown()!.running) {
            Row({ space: 14 }) {
              this.step(0, t('upgrade_step_download'), upgradeStep(this.device()!, this.shown()))
              this.step(1, t('upgrade_step_install'), upgradeStep(this.device()!, this.shown()))
              this.step(2, t('upgrade_step_restart'), upgradeStep(this.device()!, this.shown()))
              this.step(3, t('upgrade_step_online'), upgradeStep(this.device()!, this.shown()))
            }
            .width('100%')
            Text(upgradeLine(this.device()!, this.shown()!))
              .fontSize(Type.footnote).fontColor(theme.c.secondaryLabel).width('100%')
            if (upgradeProgress(this.device()!) >= 0) {
              Progress({ value: upgradeProgress(this.device()!) * 100, total: 100, type: ProgressType.Linear })
                .color(theme.c.accent)
                .backgroundColor(theme.c.tertiaryFill)
                .width('100%')
            }
          } else if (this.shown() !== undefined && this.shown()!.stage === UpStage.DONE) {
            Row({ space: 8 }) {
              Icon({ d: Lucide.circleCheck, iconSize: 18, color: theme.c.green })
              Text(this.shown()!.alreadyLatest ? t('upgrade_latest') : t('upgrade_done', this.shown()!.version))
                .fontSize(Type.subheadline).fontColor(theme.c.label).layoutWeight(1)
            }
            .width('100%')
          } else if (this.shown() !== undefined && this.shown()!.stage === UpStage.FAILED) {
            Row({ space: 8 }) {
              Icon({ d: Lucide.triangleAlert, iconSize: 18, color: theme.c.orange })
              Text(t('upgrade_failed_reason', this.shown()!.error))
                .fontSize(Type.subheadline).fontColor(theme.c.label).layoutWeight(1)
            }
            .width('100%')
          }
          CapsuleButton({
            label: this.shown() !== undefined && this.shown()!.stage === UpStage.FAILED ? t('retry') : t('upgrade_action'),
            kind: ButtonKind.TINTED,
            loading: this.shown() !== undefined && this.shown()!.stage === UpStage.REQUESTING,
            active: canStartUpgrade(this.device()!, app.upgrades.get(this.deviceId)),
            onTap: () => app.startUpgrade(this.deviceId)
          })
          if (!this.device()!.online) {
            Text(t('upgrade_need_online')).fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
          }
        }
        .alignItems(HorizontalAlign.Start)
        .padding(16)
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.sheetCell)
        }
        .width('100%')
        .padding({ left: Metrics.margin, right: Metrics.margin })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
  }
}
