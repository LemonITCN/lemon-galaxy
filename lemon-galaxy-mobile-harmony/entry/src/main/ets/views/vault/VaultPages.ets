import { VaultEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { EntryKind, Route, VaultKind } from '../../model/Navigator';
import { VaultType } from '../../model/Hosts';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { LargeTitlePage, GlassGroup, BarIcon, SearchField } from '../../components/Bars';
import { EmptyState, InfoButton } from '../../components/Controls';
import { PlatformBadge } from '../../components/Common';
import { Row1 } from '../../components/Lists';
import { ConfirmDialog, MenuEntry, IosMenuList, iosMenuOptions, iosAlertOptions } from '../../components/Dialogs';
import { SwipeAction, SwipeActionsRow, SwipeRowGroup } from '../../components/Gestures';
import { copyText } from '../hosts/HostCommon';

/*
 * 凭据 / 片段 / 已知主机页（照安卓 HostsScreen.kt VaultScreen + Tabs.kt VaultRoute，路由 Route.vault(kind)）：
 * 大标题 + 返回 + 搜索；凭据、片段右上「+」添加；左滑删除（已知主机为「忘记」）；片段长按菜单：复制、编辑；底部 i 说明。
 */

function str(v: string | null | undefined): string {
  return v ?? '';
}

function typeOf(kind: VaultKind): string {
  switch (kind) {
    case VaultKind.SNIPPETS: return VaultType.SNIPPET;
    case VaultKind.KNOWN_HOSTS: return VaultType.KNOWN_HOST;
    default: return VaultType.CREDENTIAL;
  }
}

/** 搜索（多词都要匹配，安卓 matches）。 */
function matches(e: VaultEntryJs, q: string): boolean {
  const query = q.trim().toLowerCase();
  if (query.length === 0) {
    return true;
  }
  const d = e.data;
  let text = '';
  if (d.type === VaultType.CREDENTIAL) {
    text = str(d.label) + ' ' + str(d.username);
  } else if (d.type === VaultType.SNIPPET) {
    text = str(d.label) + ' ' + str(d.command) + ' ' + (d.tags ?? []).join(' ');
  } else if (d.type === VaultType.KNOWN_HOST) {
    text = str(d.host) + ' ' + str(d.fingerprint);
  }
  text = text.toLowerCase();
  return query.split(' ').every((p: string) => text.indexOf(p) >= 0);
}

/** 列表里的一行（左滑删除，片段可长按）。按 id 从 app.hosts.data 取最新内容。 */
@ComponentV2
struct VaultEntryRow {
  @Param @Require entryId: string;
  @Param first: boolean = false;
  @Param group: SwipeRowGroup | undefined = undefined;
  @Event onDelete: () => void = () => {};
  @Local menu: boolean = false;

  private entry(): VaultEntryJs | null {
    return app.hosts.data.entry(this.entryId);
  }

  private edit(kind: EntryKind): void {
    app.nav.push(Route.editEntry(kind, this.entryId, null));
  }

  private entries(): MenuEntry[] {
    const e = this.entry();
    return [
      MenuEntry.item(t('copy'), Lucide.copy, () => copyText(str(e?.data.command))),
      MenuEntry.item(t('edit'), Lucide.pencil, () => this.edit(EntryKind.SNIPPET))
    ];
  }

  @Builder
  menuBuilder() {
    IosMenuList({ entries: this.entries(), onClose: () => { this.menu = false; } })
  }

  @Builder
  badge(icon: string, tint: string) {
    PlatformBadge({ icon: icon, tint: tint })
  }

  @Builder
  tagsText(s: string) {
    Text(s).fontSize(Type.caption2).fontColor(theme.c.tertiaryLabel).maxLines(1)
  }

  private credentialSubtitle(e: VaultEntryJs): string {
    const d = e.data;
    const parts: string[] = [];
    if (str(d.username).length > 0) {
      parts.push(str(d.username));
    }
    if (d.privateKey !== undefined && d.privateKey !== null) {
      parts.push(t('credential_has_key'));
    }
    if (d.password !== undefined && d.password !== null) {
      parts.push(t('credential_has_password'));
    }
    return parts.join(' · ');
  }

  @Builder
  row(e: VaultEntryJs) {
    if (e.data.type === VaultType.CREDENTIAL) {
      Row1({
        title: str(e.data.label),
        subtitle: this.credentialSubtitle(e),
        hasLeading: true,
        leading: () => { this.badge(e.data.privateKey !== undefined && e.data.privateKey !== null ? Lucide.keyRound : Lucide.lock, theme.c.orange); },
        leadingWidth: 34,
        minHeight: 60,
        first: true,
        onTap: () => this.edit(EntryKind.CREDENTIAL)
      })
    } else if (e.data.type === VaultType.SNIPPET) {
      Row1({
        title: str(e.data.label),
        subtitle: str(e.data.command),
        subtitleMono: true,
        subtitleLines: 3,
        hasLeading: true,
        leading: () => { this.badge(Lucide.code, theme.c.purple); },
        leadingWidth: 34,
        minHeight: 60,
        first: true,
        hasTrailing: (e.data.tags ?? []).length > 0,
        trailing: () => { this.tagsText((e.data.tags ?? []).join(' · ')); },
        onTap: () => this.edit(EntryKind.SNIPPET),
        onLongPress: () => { this.menu = true; }
      })
    } else {
      Row1({
        title: (e.data.port ?? 22) === 22 ? str(e.data.host) : str(e.data.host) + ':' + (e.data.port ?? 22),
        subtitle: str(e.data.keyType) + '\n' + str(e.data.fingerprint),
        subtitleMono: true,
        subtitleCopyable: true,
        subtitleLines: 3,
        hasLeading: true,
        leading: () => { this.badge(Lucide.shieldCheck, theme.c.green); },
        leadingWidth: 34,
        minHeight: 60,
        first: true
      })
    }
  }

  build() {
    Column() {
      if (this.entry() !== null) {
        Stack({ alignContent: Alignment.Top }) {
          SwipeActionsRow({
            trailing: [new SwipeAction(t(this.entry()!.data.type === VaultType.KNOWN_HOST ? 'known_hosts_forget' : 'delete'),
              Lucide.trash2, theme.c.red, () => this.onDelete())],
            group: this.group,
            content: () => { this.row(this.entry()!); }
          })
          if (!this.first) {
            Divider()
              .strokeWidth(0.5)
              .color(theme.c.separator)
              .margin({ left: Metrics.margin + 34 + 12 })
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

/** Vault(kind) 路由页。 */
@ComponentV2
export struct VaultRoute {
  @Param @Require route: Route;
  @Param showBack: boolean = true;
  @Local query: string = '';
  @Local deleteId: string = '';
  @Local showDelete: boolean = false;
  @Local swipe: SwipeRowGroup = new SwipeRowGroup();

  private kind(): VaultKind {
    return this.route.vaultKind;
  }

  private title(): string {
    switch (this.kind()) {
      case VaultKind.SNIPPETS: return t('hosts_section_snippets');
      case VaultKind.KNOWN_HOSTS: return t('hosts_section_known');
      default: return t('hosts_section_credentials');
    }
  }

  private list(): VaultEntryJs[] {
    return app.hosts.data.ofType(typeOf(this.kind())).filter((e: VaultEntryJs) => matches(e, this.query));
  }

  private emptyIcon(): string {
    switch (this.kind()) {
      case VaultKind.SNIPPETS: return Lucide.code;
      case VaultKind.KNOWN_HOSTS: return Lucide.shieldCheck;
      default: return Lucide.keyRound;
    }
  }

  private emptyText(): string {
    if (this.query.trim().length > 0) {
      return t('search_empty');
    }
    switch (this.kind()) {
      case VaultKind.SNIPPETS: return t('snippets_empty');
      case VaultKind.KNOWN_HOSTS: return t('known_hosts_empty');
      default: return t('credentials_empty');
    }
  }

  private info(): string {
    switch (this.kind()) {
      case VaultKind.SNIPPETS: return t('snippets_info');
      case VaultKind.KNOWN_HOSTS: return t('known_hosts_info');
      default: return t('credentials_info');
    }
  }

  @Builder
  addButton() {
    BarIcon({
      icon: Glyphs.plus,
      weight: Glyphs.plusWeight,
      onTap: () => app.nav.push(Route.editEntry(this.kind() === VaultKind.SNIPPETS ? EntryKind.SNIPPET : EntryKind.CREDENTIAL, null, null))
    })
      .accessibilityText(t(this.kind() === VaultKind.SNIPPETS ? 'add_snippet' : 'add_credential'))
  }

  @Builder
  actions() {
    if (this.kind() !== VaultKind.KNOWN_HOSTS) {
      GlassGroup({ content: () => { this.addButton(); } })
    }
  }

  @Builder
  search() {
    SearchField({ value: this.query, placeholder: t('search'), onChange: (v: string) => { this.query = v; } })
      .padding({ left: Metrics.margin, right: Metrics.margin, bottom: 12 })
  }

  @Builder
  content() {
    if (this.list().length === 0) {
      EmptyState({ icon: this.emptyIcon(), title: this.emptyText() })
    } else {
      Column() {
        Column() {
          ForEach(this.list(), (e: VaultEntryJs, i: number) => {
            VaultEntryRow({
              entryId: e.id,
              first: i === 0,
              group: this.swipe,
              onDelete: () => {
                this.deleteId = e.id;
                this.showDelete = true;
              }
            })
          }, (e: VaultEntryJs, i: number) => e.id + '|' + (i === 0))
        }
        .width('100%')
        .borderRadius(Metrics.cardRadius)
        .backgroundColor(theme.c.cell)
        .clip(true)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin })
      Row() {
        InfoButton({ text: this.info(), iconSize: 15 })
      }
      .width('100%')
      .justifyContent(FlexAlign.End)
      .padding({ right: Metrics.margin + 8 })
    }
  }

  private deleting(): VaultEntryJs | null {
    return this.deleteId.length > 0 ? app.hosts.data.entry(this.deleteId) : null;
  }

  private deleteLabel(e: VaultEntryJs): string {
    if (e.data.type === VaultType.KNOWN_HOST) {
      return str(e.data.host);
    }
    return str(e.data.label);
  }

  @Builder
  confirmDialog() {
    if (this.deleting() !== null) {
      ConfirmDialog({
        alertTitle: t(this.deleting()!.data.type === VaultType.KNOWN_HOST ? 'known_hosts_forget' : 'delete'),
        message: this.deleting()!.data.type === VaultType.KNOWN_HOST
          ? t('known_hosts_forget_message', this.deleteLabel(this.deleting()!))
          : t('delete_item_message', this.deleteLabel(this.deleting()!)),
        confirmText: t(this.deleting()!.data.type === VaultType.KNOWN_HOST ? 'known_hosts_forget' : 'delete'),
        destructive: true,
        onConfirm: () => app.hosts.delete(this.deleteId),
        onDismiss: () => { this.showDelete = false; }
      })
    }
  }

  build() {
    Column() {
      LargeTitlePage({
        title: this.title(),
        onBack: this.showBack ? () => { app.nav.back(); } : undefined,
        // 下拉刷新（iOS VaultSections .refreshable）
        refreshable: true,
        refreshing: app.hosts.refreshing,
        onRefresh: () => { app.hosts.refresh(); },
        onScroll: (y: number) => {
          if (this.swipe.hasOpen) {
            this.swipe.closeAll();
          }
        },
        actions: () => { this.actions(); },
        belowTitle: () => { this.search(); },
        content: () => { this.content(); }
      })
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.showDelete, this.confirmDialog(), iosAlertOptions(() => { this.showDelete = false; }))
    .onTouch((e: TouchEvent) => this.swipe.closeIfOutside(e))
  }
}
