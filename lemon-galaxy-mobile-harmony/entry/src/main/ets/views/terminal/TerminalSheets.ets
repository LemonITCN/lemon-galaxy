import { TermSessionJs } from 'libgalaxy.so';
import { TerminalSession, SessionState } from '../../model/Sessions';
import { theme, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { SearchField } from '../../components/Bars';
import {
  ActivityIndicator, CircleIconButton, EmptyState, IosButton, ButtonStyle, ButtonSize, InfoButton, StatusDot
} from '../../components/Controls';
import { Row1, SectionHeader } from '../../components/Lists';
import { ConfirmDialog, iosAlertOptions } from '../../components/Dialogs';
import { SwipeAction, SwipeActionsRow } from '../../components/Gestures';
import { relativeTime } from '../../components/Common';
import { SnippetItem } from './TerminalData';

/** 标签状态点的颜色（安卓 statusColor）：已连接绿、连接中黄、其余灰。 */
export function tabStatusColor(s: SessionState): string {
  if (s === SessionState.OPEN) {
    return theme.c.online;
  }
  if (s === SessionState.CONNECTING) {
    return theme.c.warning;
  }
  return theme.c.offline;
}

/** 片段面板内容（安卓 SnippetsContent）：可搜索；每项「插入」（只放进命令行）或 ▶「执行」（回车）。 */
@ComponentV2
export struct SnippetsPanel {
  @Param snippets: SnippetItem[] = [];
  @Event onInsert: (s: SnippetItem) => void = (s: SnippetItem) => {};
  @Event onRun: (s: SnippetItem) => void = (s: SnippetItem) => {};
  @Local query: string = '';

  private shown(): SnippetItem[] {
    return this.snippets.filter((s: SnippetItem) => s.matches(this.query));
  }

  @Builder
  actions(s: SnippetItem) {
    Row({ space: 6 }) {
      IosButton({
        text: t('snippets_insert'),
        buttonStyle: ButtonStyle.GRAY,
        buttonSize: ButtonSize.MINI,
        fullWidth: 0,
        onTap: () => this.onInsert(s)
      })
      CircleIconButton({
        icon: Lucide.playFill,
        filled: true,
        weight: 0,
        buttonSize: 28,
        glyphSize: 12,
        tint: theme.c.onAccent,
        bgColor: theme.c.accent,
        onTap: () => this.onRun(s)
      })
        .accessibilityText(t('snippets_run'))
    }
  }

  build() {
    Column() {
      Column() {
        SearchField({
          value: this.query,
          placeholder: t('snippets_search'),
          onChange: (v: string) => { this.query = v; }
        })
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
      Blank().height(14)
      if (this.shown().length === 0) {
        EmptyState({ icon: Lucide.code, title: t(this.snippets.length === 0 ? 'snippets_empty' : 'search_empty') })
      } else {
        Scroll() {
          Column() {
            ForEach(this.shown(), (s: SnippetItem, i: number) => {
              Row1({
                title: s.label,
                subtitle: s.command,
                subtitleMono: true,
                subtitleLines: 2,
                first: i === 0,
                hasTrailing: true,
                trailing: () => { this.actions(s); }
              })
            }, (s: SnippetItem) => s.id)
          }
          .width('100%')
          .backgroundColor(theme.c.sheetCell)
          .borderRadius(Metrics.cardRadius)
          .clip(true)
        }
        .constraintSize({ maxHeight: 440 })
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .padding({ left: Metrics.margin, right: Metrics.margin, bottom: 8 })
      }
    }
    .width('100%')
    .padding({ bottom: 12 })
  }
}

/**
 * 会话面板内容（安卓 SessionsPanel）：本机打开的标签（点选）+「X 上保留的会话」（id · 在别处已连接 / 已分离，
 * × 结束需确认、「接续」）+「新会话」。
 */
@ComponentV2
export struct SessionsPanel {
  @Param tabs: TerminalSession[] = [];
  @Param activeId: string = '';
  /** 被控端会话一节的标题（SSH 标签为空，不显示这一节） */
  @Param remoteTitle: string = '';
  /** null = 正在查 */
  @Param remote: TermSessionJs[] | null = null;
  @Param openRemoteIds: string[] = [];
  @Event onSelect: (id: string) => void = (id: string) => {};
  @Event onAttachSession: (sid: string) => void = (sid: string) => {};
  @Event onKillRemote: (sid: string) => void = (sid: string) => {};
  @Event onNew: () => void = () => {};
  @Local killing: TermSessionJs | null = null;

  private remoteShown(): TermSessionJs[] {
    return (this.remote ?? []).filter((r: TermSessionJs) => this.openRemoteIds.indexOf(r.id) < 0);
  }

  @Builder
  dot(color: ResourceColor) {
    Stack() {
      StatusDot({ color: color, iconSize: 8 })
    }
    .width(30)
    .height(30)
    .borderRadius(15)
    .backgroundColor(theme.c.tertiaryFill)
  }

  @Builder
  check() {
    Icon({ d: Glyphs.checkmark, iconSize: 16, weight: Glyphs.checkmarkWeight, color: theme.c.accent })
  }

  @Builder
  remoteActions(r: TermSessionJs) {
    Row({ space: 8 }) {
      CircleIconButton({
        icon: Glyphs.xMark,
        weight: Glyphs.xMarkWeight,
        buttonSize: 28,
        glyphSize: 11,
        tint: theme.c.red,
        onTap: () => { this.killing = r; }
      })
        .accessibilityText(t('terminal_kill'))
      IosButton({
        text: t('terminal_attach'),
        buttonStyle: ButtonStyle.GRAY,
        buttonSize: ButtonSize.MINI,
        fullWidth: 0,
        onTap: () => this.onAttachSession(r.id)
      })
    }
  }

  @Builder
  remoteRow(r: TermSessionJs, i: number) {
    Row1({
      title: r.title,
      // 状态 · 创建时间（iOS RemoteSessionsSheet）
      subtitle: r.id + '  ·  ' + t(r.attached ? 'terminal_attached_elsewhere' : 'terminal_detached_state')
        + '  ·  ' + relativeTime(r.createdAt),
      subtitleMono: true,
      hasLeading: true,
      leadingWidth: 30,
      leading: () => { this.dot(r.attached ? theme.c.warning : theme.c.offline); },
      first: i === 0,
      hasTrailing: true,
      trailing: () => { this.remoteActions(r); },
      onTap: () => this.onAttachSession(r.id)
    })
  }

  @Builder
  infoTrailing() {
    InfoButton({ text: t('terminal_sessions_info'), iconSize: 15 })
  }

  @Builder
  killDialog() {
    ConfirmDialog({
      alertTitle: t('terminal_kill_title'),
      message: t('terminal_kill_message'),
      confirmText: t('terminal_kill'),
      destructive: true,
      onConfirm: () => {
        const r = this.killing;
        if (r !== null) {
          this.onKillRemote(r.id);
        }
      },
      onDismiss: () => { this.killing = null; }
    })
  }

  build() {
    Scroll() {
      Column() {
        SectionHeader({ text: '', trailing: () => { this.infoTrailing(); } })
        Column() {
        Column() {
          ForEach(this.tabs, (s: TerminalSession, i: number) => {
            Row1({
              title: s.title.trim().length > 0 ? s.title : s.targetName,
              subtitle: s.targetName,
              hasLeading: true,
              leadingWidth: 30,
              leading: () => { this.dot(tabStatusColor(s.state)); },
              selected: s.id === this.activeId,
              first: i === 0,
              hasTrailing: s.id === this.activeId,
              trailing: () => { this.check(); },
              onTap: () => this.onSelect(s.id)
            })
          }, (s: TerminalSession) => s.id)
        }
        .width('100%')
        .backgroundColor(theme.c.sheetCell)
        .borderRadius(Metrics.cardRadius)
        .clip(true)
        }
        .width('100%')
        .padding({ left: Metrics.margin, right: Metrics.margin })
        if (this.remoteTitle.length > 0) {
          SectionHeader({ text: this.remoteTitle })
          Column() {
          Column() {
            if (this.remote === null) {
              Stack() {
                ActivityIndicator({ indicatorSize: 20 })
              }
              .width('100%')
              .padding(18)
            } else if (this.remoteShown().length === 0) {
              Row1({ title: t('terminal_no_remote_sessions'), titleColor: theme.c.secondaryLabel, first: true })
            } else {
              ForEach(this.remoteShown(), (r: TermSessionJs, i: number) => {
                // 左滑也能结束（iOS RemoteSessionsSheet swipeActions）
                SwipeActionsRow({
                  trailing: [new SwipeAction(t('terminal_kill'), Lucide.power, theme.c.red, () => { this.killing = r; })],
                  rowBackground: theme.c.sheetCell,
                  content: () => { this.remoteRow(r, i); }
                })
              }, (r: TermSessionJs) => r.id)
            }
          }
          .width('100%')
          .backgroundColor(theme.c.sheetCell)
          .borderRadius(Metrics.cardRadius)
          .clip(true)
          }
          .width('100%')
          .padding({ left: Metrics.margin, right: Metrics.margin })
        }
        Column() {
          IosButton({
            text: t('terminal_new_session'),
            icon: Glyphs.plus,
            buttonStyle: ButtonStyle.GRAY,
            onTap: () => this.onNew()
          })
        }
        .width('100%')
        .padding({ left: Metrics.margin, right: Metrics.margin, top: 20, bottom: 16 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .bindContentCover(this.killing !== null, this.killDialog(), iosAlertOptions(() => { this.killing = null; }))
    }
    .constraintSize({ maxHeight: 560 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }
}
