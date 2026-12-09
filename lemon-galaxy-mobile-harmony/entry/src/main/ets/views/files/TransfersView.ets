import { app } from '../../model/AppModel';
import { transfers, TransferItem, TransferDirection, TransferState } from '../../model/Transfers';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { LargeTitlePage, BarTextButton } from '../../components/Bars';
import { EmptyState, CircleIconButton, CircleGlyph, ProgressBar } from '../../components/Controls';
import { EntryAvatar, formatBytes } from '../../components/Common';
import { SHARE_GLYPH } from './FileCommon';

/*
 * Transfers：全部上传下载（照安卓 TransfersScreen + TransferRow，新的在上）：暂停 / 继续 / 取消 / 重试 / 分享下载好的文件；
 * 右上「清除已结束」。入口：文件页右上「传输」、设置首页「传输记录」。
 */

/** 一条传输：方向图标、名称、状态与进度，右侧按钮（安卓 TransferRow）。 */
@ComponentV2
struct TransferRow {
  @Param @Require item: TransferItem;
  @Param first: boolean = false;

  private status(): string {
    const it = this.item;
    switch (it.state) {
      case TransferState.QUEUED:
        return t('transfer_queued');
      case TransferState.RUNNING:
        return formatBytes(it.done) + ' / ' + formatBytes(it.total)
          + (it.bytesPerSecond > 0 ? '  ·  ' + formatBytes(Math.round(it.bytesPerSecond)) + '/s' : '');
      case TransferState.PAUSED:
        return t('transfer_paused') + '  ·  ' + formatBytes(it.done) + ' / ' + formatBytes(it.total);
      case TransferState.DONE:
        return t(it.exported ? 'transfer_saved' : 'transfer_done') + '  ·  ' + formatBytes(it.total);
      case TransferState.CANCELLED:
        return t('transfer_cancelled');
      default:
        return t('transfer_failed', it.error);
    }
  }

  private line(): string {
    const dir = t(this.item.direction === TransferDirection.DOWNLOAD ? 'transfer_from' : 'transfer_to', this.item.targetName);
    return this.status() + '  ·  ' + dir;
  }

  @Builder
  buttons() {
    Row({ space: 8 }) {
      if (this.item.state === TransferState.RUNNING || this.item.state === TransferState.QUEUED) {
        CircleIconButton({
          icon: Lucide.pauseFill, filled: true, weight: 0, buttonSize: 30, glyphSize: 13, tint: theme.c.label,
          onTap: () => transfers.pause(this.item.id)
        })
          .accessibilityText(t('transfer_pause'))
        CircleIconButton({
          icon: Glyphs.xMark, weight: Glyphs.xMarkWeight, buttonSize: 30, glyphSize: 12, tint: theme.c.label,
          onTap: () => transfers.cancel(this.item.id)
        })
          .accessibilityText(t('transfer_cancel'))
      } else if (this.item.state === TransferState.PAUSED) {
        CircleIconButton({
          icon: Lucide.playFill, filled: true, weight: 0, buttonSize: 30, glyphSize: 13, tint: theme.c.accent,
          onTap: () => transfers.resume(this.item.id)
        })
          .accessibilityText(t('transfer_resume'))
        CircleIconButton({
          icon: Glyphs.xMark, weight: Glyphs.xMarkWeight, buttonSize: 30, glyphSize: 12, tint: theme.c.label,
          onTap: () => transfers.cancel(this.item.id)
        })
          .accessibilityText(t('transfer_cancel'))
      } else if (this.item.state === TransferState.FAILED || this.item.state === TransferState.CANCELLED) {
        CircleIconButton({
          icon: Lucide.rotateCw, buttonSize: 30, glyphSize: 15, tint: theme.c.accent,
          onTap: () => transfers.retry(this.item.id)
        })
          .accessibilityText(t('transfer_retry'))
      } else if (this.item.shareable) {
        CircleIconButton({
          icon: SHARE_GLYPH, buttonSize: 30, glyphSize: 16, tint: theme.c.accent,
          onTap: () => transfers.shareItem(this.item.id)
        })
          .accessibilityText(t('files_share'))
      } else {
        CircleGlyph({ icon: Glyphs.checkmark, bgColor: theme.c.green, circleSize: 22 })
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Row() {
        EntryAvatar({
          icon: this.item.direction === TransferDirection.DOWNLOAD ? Lucide.download : Lucide.upload,
          tint: this.item.direction === TransferDirection.DOWNLOAD ? theme.c.accent : theme.c.green,
          avatarSize: 36
        })
        Column() {
          Text(this.item.name)
            .fontSize(Type.body)
            .fontColor(theme.c.label)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .ellipsisMode(EllipsisMode.CENTER)
          Text(this.line())
            .fontSize(Type.footnote)
            .fontColor(this.item.state === TransferState.FAILED ? theme.c.red : theme.c.secondaryLabel)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.item.finished) {
            ProgressBar({
              progress: this.item.progress,
              color: this.item.state === TransferState.PAUSED ? theme.c.gray : theme.c.accent
            })
              .margin({ top: 7 })
          }
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        .margin({ left: 12, right: 10 })
        this.buttons()
      }
      .width('100%')
      .constraintSize({ minHeight: 58 })
      .padding({ left: 16, right: 12, top: 9, bottom: 9 })
      if (!this.first) {
        Divider()
          .strokeWidth(0.5)
          .color(theme.c.separator)
          .margin({ left: 16 + 36 + 12 })
      }
    }
    .width('100%')
  }
}

@ComponentV2
export struct TransfersRoute {
  @Param showBack: boolean = true;

  @Builder
  actions() {
    if (transfers.hasFinished) {
      BarTextButton({ text: t('transfer_clear_finished'), onTap: () => transfers.clearFinished() })
    }
  }

  @Builder
  rows() {
    ForEach(transfers.items, (it: TransferItem, i: number) => {
      TransferRow({ item: it, first: i === 0 })
    }, (it: TransferItem, i: number) => `${it.id}|${i === 0}`)
  }

  @Builder
  content() {
    if (transfers.items.length === 0) {
      EmptyState({ icon: Lucide.arrowDownUp, title: t('transfers_empty') })
    } else {
      Column() {
        Column() {
          this.rows()
        }
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.cell)
        .clip(true)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
    }
  }

  build() {
    LargeTitlePage({
      title: t('files_transfers'),
      onBack: this.showBack ? () => { app.nav.back(); } : undefined,
      actions: () => { this.actions(); },
      content: () => { this.content(); }
    })
  }
}
