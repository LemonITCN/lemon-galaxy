import { curves } from '@kit.ArkUI';
import { TermSessionJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, RouteName, Tab, ResumeRequest } from '../../model/Navigator';
import { SessionItem, Sessions } from '../../model/Sessions';
import { theme, Type, Metrics } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { FloatingTabBar, TabItem } from '../../components/Bars';
import { StatusDot, CircleIconButton, IosButton, ButtonStyle } from '../../components/Controls';
import { Card, Row1 } from '../../components/Lists';
import { IosSheet, iosSheetOptions, iosMenuOptions, IosMenuList, MenuEntry, ConfirmDialog, iosAlertOptions } from '../../components/Dialogs';
import { SwipeAction, SwipeActionsRow } from '../../components/Gestures';
import { errorText } from '../../core/Core';
import { relativeTime } from '../../components/Common';
import { HostsView } from '../hosts/HostsView';
import { SettingsRoot, SettingsPageRoute, SettingsSheetHost } from '../settings/SettingsRoot';
import { RouteContent } from './Routes';

/** 安卓 IosEasing：CubicBezier(0.2, 0.85, 0.25, 1)，前进 / 返回 380ms。 */
const NAV_CURVE: ICurve = curves.cubicBezierCurve(0.2, 0.85, 0.25, 1);
const NAV_MS: number = 380;

/** 胶囊、列表里一个会话的显示（安卓 SessionView）。 */
function sessionIcon(it: SessionItem): string {
  return it.isRemote ? Lucide.monitor : Lucide.squareTerminal;
}

function sessionSubtitle(it: SessionItem): string {
  if (it.terminal === null) {
    return '';
  }
  // 安卓 SessionView：标题不是目标名时副标题显示目标名
  const target = it.terminal.targetName;
  return target !== it.title ? target : '';
}

/** 会话列表顺序与安卓一致：远程桌面在前，终端在后（各自按打开顺序）。 */
/** 平板右栏正显示着这个会话（侧栏选中态，iOS RootView sidebar）。 */
function sessionShown(it: SessionItem): boolean {
  const r = app.nav.top;
  if (r === null) {
    return false;
  }
  if (r.is(RouteName.TERMINAL)) {
    return it.terminal !== null && it.id === app.sessions.activeId;
  }
  if (r.is(RouteName.REMOTE)) {
    return it.remote !== null && it.remote.deviceId === r.deviceId;
  }
  return false;
}

/** 右栏正显示某个会话（此时侧栏的标签项不显示选中）。 */
function anySessionShown(): boolean {
  return app.sessions.items.some((it: SessionItem) => sessionShown(it));
}

function orderedSessions(): SessionItem[] {
  const items = app.sessions.items;
  return items.filter((x: SessionItem) => x.isRemote).concat(items.filter((x: SessionItem) => !x.isRemote));
}

/**
 * 主界面（安卓 ui/app/GalaxyApp.kt 的 MainRoute）。
 * - 手机：栈空时是标签首页 + 底部悬浮玻璃标签栏（上方会话胶囊）；压栈的页面整屏盖上去（前进右滑入、返回左滑出，
 *   全屏路由淡入淡出），不显示标签栏与胶囊。下层页面保持挂载（返回时状态还在）。
 * - 平板 / 横屏（app.wide：宽 ≥840，或 ≥600 且横屏）：左侧浮动圆角侧栏（<1000 紧凑只放图标）+ 380 中栏（标签首页）
 *   + 右栏（栈顶页；空时设置标签显示「账号与安全」、主机标签显示「选择一项」）。全屏路由（远程桌面、扫一扫）盖住整个窗口。
 * - 会话：Sessions 开 / 关会话时直接回调 Navigator（SessionPresenter）压栈 / 出栈；接续面板、会话列表面板、设置的面板都在这里弹。
 */
@ComponentV2
export struct MainView {
  @Local sessions: Sessions = app.sessions;
  @Local listOpen: boolean = false;
  /** 接续面板里要结束的保留会话 id（确认框） */
  @Local resumeKilling: string = '';

  @Monitor('sessions.items')
  onSessionItems(): void {
    if (app.sessions.items.length === 0) {
      this.listOpen = false;
    }
  }

  private tabs(): TabItem[] {
    return [
      new TabItem(t('nav_hosts'), Lucide.server, Lucide.serverFill),
      new TabItem(t('nav_settings'), Lucide.settings, Lucide.settingsFill),
    ];
  }

  // ---------------- 标签首页 ----------------

  @Builder
  tabContent() {
    Stack() {
      HostsView()
        .visibility(app.nav.tab === Tab.HOSTS ? Visibility.Visible : Visibility.None)
      SettingsRoot()
        .visibility(app.nav.tab === Tab.SETTINGS ? Visibility.Visible : Visibility.None)
    }
    .width('100%')
    .height('100%')
  }

  /** 标签栏上方的「会话」胶囊：只有一个会话时点了直接回去，多个时弹会话列表。 */
  @Builder
  sessionsCapsule() {
    if (app.sessions.items.length > 0) {
      Row({ space: 8 }) {
        Icon({ d: app.sessions.active !== null ? sessionIcon(app.sessions.active) : Lucide.squareTerminal, iconSize: 17, color: theme.c.onAccent, weight: 2 })
        Text(app.sessions.active?.title ?? '')
          .fontSize(Type.subheadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.onAccent)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
        if (app.sessions.items.length > 1) {
          Text(String(app.sessions.items.length))
            .fontSize(Type.caption1)
            .fontWeight(FontWeight.Bold)
            .fontColor(theme.c.onAccent)
            .padding({ left: 7, right: 7, top: 1, bottom: 1 })
            .borderRadius(10)
            .backgroundColor('#40FFFFFF')
        }
        Icon({ d: Glyphs.chevronUp, iconSize: 12, color: theme.c.onAccent, weight: Glyphs.chevronUpWeight })
      }
      .constraintSize({ maxWidth: 320 })
      .padding({ left: 16, right: 14, top: 10, bottom: 10 })
      .borderRadius(22)
      .backgroundColor(theme.c.accent)
      .shadow({ radius: 12, color: theme.c.glassShadow, offsetY: 4 })
      .margin({ left: 24, right: 24 })
      .stateStyles({ pressed: { .scale({ x: 0.96, y: 0.96 }) } })
      .animation({ duration: 150 })
      .transition(TransitionEffect.translate({ y: 40 }).combine(TransitionEffect.OPACITY).animation({ duration: 250 }))
      .accessibilityText(t('session_title'))
      .onClick(() => {
        const cur = app.sessions.active;
        if (app.sessions.items.length === 1 && cur !== null) {
          app.nav.openSession(cur.id);
        } else {
          this.listOpen = true;
        }
      })
    }
  }

  @Builder
  home() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.tabContent()
      Column({ space: 10 }) {
        this.sessionsCapsule()
        FloatingTabBar({
          items: this.tabs(),
          selected: app.nav.tab,
          onSelect: (i: number) => { app.nav.selectTab(i === 0 ? Tab.HOSTS : Tab.SETTINGS); }
        })
      }
      .padding({ bottom: 10 })
      .hitTestBehavior(HitTestMode.Transparent)
    }
    .width('100%')
    .height('100%')
  }

  // ---------------- 手机 ----------------

  /** 第 index 层（-1 为标签首页）上面是不是压着一个滑入的页面（是就左移 1/3、变淡到 0.6，照安卓转场）。 */
  private covered(index: number): boolean {
    const stack = app.nav.stack;
    const above = index + 1;
    return above < stack.length && !stack[above].fullscreen;
  }

  private indexOf(r: Route): number {
    return app.nav.stack.findIndex((x: Route) => x.uid === r.uid);
  }

  private routeTransition(r: Route): TransitionEffect {
    if (r.fullscreen) {
      return TransitionEffect.OPACITY.animation({ duration: 220 });
    }
    return TransitionEffect.translate({ x: app.windowWidth }).animation({ duration: NAV_MS, curve: NAV_CURVE });
  }

  @Builder
  phone() {
    Stack() {
      Column() {
        this.home()
      }
      .width('100%')
      .height('100%')
      .translate({ x: this.covered(-1) ? -app.windowWidth / 3 : 0 })
      .opacity(this.covered(-1) ? 0.6 : 1)
      .animation({ duration: NAV_MS, curve: NAV_CURVE })
      ForEach(app.nav.stack, (r: Route) => {
        Stack() {
          RouteContent({ route: r, showBack: true })
        }
        .width('100%')
        .height('100%')
        .backgroundColor(theme.c.groupedBackground)
        .translate({ x: this.covered(this.indexOf(r)) ? -app.windowWidth / 3 : 0 })
        .opacity(this.covered(this.indexOf(r)) ? 0.6 : 1)
        .animation({ duration: NAV_MS, curve: NAV_CURVE })
        .transition(this.routeTransition(r))
      }, (r: Route) => String(r.uid))
    }
    .width('100%')
    .height('100%')
  }

  // ---------------- 平板 ----------------

  /** 平板右栏的返回键：栈里不止一页，或编辑页 / 文件编辑 / 开源许可（安卓同规则）。 */
  private wideShowBack(r: Route): boolean {
    return app.nav.stack.length > 1 || r.is(RouteName.EDIT_ENTRY) || r.is(RouteName.FILE_EDITOR) || r.is(RouteName.LICENSES);
  }

  /** 右栏显示的页：栈里最上面一个不是全屏的路由。 */
  private paneTopUid(): number {
    const stack = app.nav.stack;
    for (let i = stack.length - 1; i >= 0; i--) {
      if (!stack[i].fullscreen) {
        return stack[i].uid;
      }
    }
    return -1;
  }

  @Builder
  sidebarSessions(compact: boolean) {
    if (app.sessions.items.length > 0) {
      if (!compact) {
        Text(t('session_title'))
          .fontSize(Type.footnote)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.secondaryLabel)
          .padding({ left: 14, top: 16, bottom: 4 })
          .width('100%')
      } else {
        Blank().height(10)
      }
      ForEach(orderedSessions(), (it: SessionItem) => {
        SidebarItem({
          label: it.title, icon: sessionIcon(it), compact: compact, selected: sessionShown(it),
          onTap: () => app.nav.openSession(it.id),
          closeLabel: t('close'),
          onClose: () => app.nav.closeSession(it.id)
        })
      }, (it: SessionItem) => it.id)
    }
  }

  @Builder
  sidebar(compact: boolean) {
    Column({ space: compact ? 6 : 2 }) {
      if (compact) {
        Image($r('app.media.app_icon')).width(32).height(32).borderRadius(8).margin({ top: 8, bottom: 8 })
      } else {
        Row({ space: 10 }) {
          Image($r('app.media.app_icon')).width(30).height(30).borderRadius(7)
          Text('LemonGalaxy').fontSize(Type.title3).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
        }
        .padding({ left: 8, top: 6, bottom: 14 })
        .width('100%')
      }
      SidebarItem({ label: t('nav_hosts'), icon: Lucide.server, iconFill: Lucide.serverFill, selected: app.nav.tab === Tab.HOSTS && !anySessionShown(), compact: compact,
        onTap: () => app.nav.selectTab(Tab.HOSTS) })
      SidebarItem({ label: t('nav_settings'), icon: Lucide.settings, iconFill: Lucide.settingsFill, selected: app.nav.tab === Tab.SETTINGS && !anySessionShown(), compact: compact,
        onTap: () => app.nav.selectTab(Tab.SETTINGS) })
      this.sidebarSessions(compact)
      Blank()
      if (app.user !== null) {
        Row({ space: 8 }) {
          StatusDot({ color: app.clientState === 'online' ? theme.c.success : theme.c.warning, iconSize: 7 })
          if (!compact) {
            Text(app.user.displayName.length > 0 ? app.user.displayName : app.user.username)
              .fontSize(Type.footnote)
              .fontColor(theme.c.secondaryLabel)
              .maxLines(1)
          }
        }
        .justifyContent(compact ? FlexAlign.Center : FlexAlign.Start)
        .padding({ left: compact ? 0 : 8, top: 6, bottom: 6 })
        .width('100%')
      }
    }
    .width(compact ? 92 : 248)
    .height('100%')
    .padding({ left: compact ? 8 : 10, right: compact ? 8 : 10, top: 12, bottom: 12 })
    .borderRadius(28)
    .backgroundColor(theme.c.cell)
    .shadow({ radius: theme.c.dark ? 0 : 12, color: theme.c.glassShadow, offsetY: 2 })
    .margin({ left: 10, top: 10, bottom: 10, right: 4 })
  }

  @Builder
  rightPane() {
    Stack() {
      if (this.paneTopUid() < 0) {
        if (app.nav.tab === Tab.SETTINGS) {
          SettingsPageRoute({ page: 'account', showBack: false })
        } else {
          Text(t('select_item')).fontSize(Type.body).fontColor(theme.c.tertiaryLabel)
        }
      }
      ForEach(app.nav.stack, (r: Route) => {
        if (!r.fullscreen) {
          Stack() {
            RouteContent({ route: r, showBack: this.wideShowBack(r) })
          }
          .width('100%')
          .height('100%')
          .backgroundColor(theme.c.groupedBackground)
          .visibility(r.uid === this.paneTopUid() ? Visibility.Visible : Visibility.Hidden)
        }
      }, (r: Route) => String(r.uid))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  tablet() {
    Stack() {
      Row() {
        this.sidebar(app.windowWidth < 1000)
        Column() {
          this.tabContent()
        }
        .width(380)
        .height('100%')
        Divider().vertical(true).strokeWidth(0.5).color(theme.c.opaqueSeparator)
        Column() {
          this.rightPane()
        }
        .layoutWeight(1)
        .height('100%')
      }
      .width('100%')
      .height('100%')
      // 全屏路由（远程桌面、扫一扫）盖住整个窗口，只在栈顶时显示
      ForEach(app.nav.stack, (r: Route) => {
        if (r.fullscreen) {
          Stack() {
            RouteContent({ route: r, showBack: true })
          }
          .width('100%')
          .height('100%')
          .backgroundColor(Color.Black)
          .visibility(app.nav.top?.uid === r.uid ? Visibility.Visible : Visibility.Hidden)
          .transition(TransitionEffect.OPACITY.animation({ duration: 220 }))
        }
      }, (r: Route) => String(r.uid))
    }
    .width('100%')
    .height('100%')
  }

  // ---------------- 面板 ----------------

  @Builder
  closeButton(id: string) {
    CircleIconButton({ icon: Glyphs.xMark, weight: Glyphs.xMarkWeight, buttonSize: 28, glyphSize: 12, onTap: () => app.nav.closeSession(id) })
      .accessibilityText(t('close'))
  }

  /** 会话列表面板（安卓 SessionsSheet）：点一项回到那个会话，右侧 × 关闭。 */
  @Builder
  sessionsSheet() {
    IosSheet({ sheetTitle: t('session_title'), onClose: () => { this.listOpen = false; }, content: () => { this.sessionsSheetBody(); } })
  }

  @Builder
  sessionsSheetBody() {
    Column() {
      if (app.sessions.items.length === 0) {
        Text(t('session_none'))
          .fontSize(Type.subheadline)
          .fontColor(theme.c.secondaryLabel)
          .padding({ left: Metrics.margin + 8, right: Metrics.margin + 8, top: 24, bottom: 24 })
          .width('100%')
      } else {
        Card({ cardBackground: theme.c.sheetCell, content: () => { this.sessionRows(); } })
      }
    }
    .width('100%')
    .padding({ top: 6, bottom: 12 })
  }

  @Builder
  sessionRows() {
    ForEach(orderedSessions(), (it: SessionItem, i: number) => {
      Row1({
        title: it.title,
        subtitle: sessionSubtitle(it),
        icon: sessionIcon(it),
        iconColor: it.isRemote ? theme.c.indigo : theme.c.green,
        selected: it.id === app.sessions.activeId,
        first: i === 0,
        hasTrailing: true,
        trailing: () => { this.closeButton(it.id); },
        onTap: () => {
          this.listOpen = false;
          app.nav.openSession(it.id);
        }
      })
    }, (it: SessionItem) => it.id)
  }

  /** 接续面板（安卓 ResumeSheetHost）：列出那台设备上保留的终端会话，点一个接续，或新开一个。 */
  @Builder
  resumeSheet() {
    IosSheet({ sheetTitle: t('terminal_resume_title'), onClose: () => { app.nav.resume = null; }, content: () => { this.resumeSheetBody(); } })
  }

  @Builder
  resumeSheetBody() {
    Column({ space: 4 }) {
      if (app.nav.resume !== null) {
        Card({
          header: t('terminal_remote_sessions', app.deviceName(app.nav.resume.deviceId)),
          headerInfo: t('terminal_sessions_info'),
          cardBackground: theme.c.sheetCell,
          content: () => { this.resumeRows(); }
        })
      }
      IosButton({
        text: t('terminal_new_session'),
        buttonStyle: ButtonStyle.TINTED,
        icon: Glyphs.plus,
        onTap: () => app.nav.resumeNew()
      })
        .padding({ left: Metrics.margin, right: Metrics.margin })
    }
    .width('100%')
    .padding({ top: 6, bottom: 12 })
    .bindContentCover(this.resumeKilling.length > 0, this.resumeKillDialog(),
      iosAlertOptions(() => { this.resumeKilling = ''; }))
  }

  /** 接续面板里左滑结束一个保留的会话（iOS RemoteSessionsSheet swipeActions），结束后从列表去掉。 */
  private killKept(sid: string): void {
    const r = app.nav.resume;
    if (r === null) {
      return;
    }
    app.sessions.killRemote(r.deviceId, sid).then(() => {
      const cur = app.nav.resume;
      if (cur !== null && cur.deviceId === r.deviceId) {
        app.nav.resume = new ResumeRequest(cur.deviceId, cur.sessions.filter((x: TermSessionJs) => x.id !== sid));
      }
    }).catch((e: Object) => {
      const msg = errorText(e);
      if (msg.length > 0) {
        app.showToast(msg, true);
      }
    });
  }

  @Builder
  resumeKillDialog() {
    ConfirmDialog({
      alertTitle: t('terminal_kill_title'),
      message: t('terminal_kill_message'),
      confirmText: t('terminal_kill'),
      destructive: true,
      onConfirm: () => {
        const sid = this.resumeKilling;
        if (sid.length > 0) {
          this.killKept(sid);
        }
      },
      onDismiss: () => { this.resumeKilling = ''; }
    })
  }

  @Builder
  attachLabel() {
    Text(t('terminal_attach')).fontSize(Type.body).fontColor(theme.c.accent)
  }

  @Builder
  resumeRows() {
    if ((app.nav.resume?.sessions ?? []).length === 0) {
      Row1({ title: t('terminal_no_remote_sessions'), titleColor: theme.c.secondaryLabel, first: true })
    }
    ForEach(app.nav.resume?.sessions ?? [], (s: TermSessionJs, i: number) => {
      SwipeActionsRow({
        trailing: [new SwipeAction(t('terminal_kill'), Lucide.power, theme.c.red, () => { this.resumeKilling = s.id; })],
        rowBackground: theme.c.sheetCell,
        content: () => { this.resumeRow(s, i); }
      })
    }, (s: TermSessionJs) => s.id)
  }

  @Builder
  resumeRow(s: TermSessionJs, i: number) {
    Row1({
      title: s.title.length > 0 ? s.title : s.id.substring(0, 8),
      subtitle: t(s.attached ? 'terminal_attached_elsewhere' : 'terminal_detached_state') + ' · ' + relativeTime(s.createdAt),
      icon: Lucide.squareTerminal,
      iconColor: theme.c.green,
      first: i === 0,
      hasTrailing: true,
      trailing: () => { this.attachLabel(); },
      onTap: () => app.nav.resumeAttach(s.id)
    })
  }

  build() {
    Stack() {
      if (app.wide) {
        this.tablet()
      } else {
        this.phone()
      }
      // 面板挂点（不占位置）
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindSheet(this.listOpen, this.sessionsSheet(), iosSheetOptions(() => { this.listOpen = false; }))
      Column()
        .width('100%')
        .height(0)
        .hitTestBehavior(HitTestMode.None)
        .bindSheet(app.nav.resume !== null, this.resumeSheet(), iosSheetOptions(() => { app.nav.resume = null; }))
      SettingsSheetHost()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }
}

/** 侧栏的一项（选中时强调色胶囊）。有 onClose 的（会话项）长按弹菜单 →「关闭」。 */
@ComponentV2
struct SidebarItem {
  @Param @Require label: string;
  @Param @Require icon: string;
  @Param iconFill: string = '';
  @Param selected: boolean = false;
  @Param compact: boolean = false;
  @Param closeLabel: string = '';
  @Event onTap: () => void = () => {};
  @Event onClose: (() => void) | undefined = undefined;

  @Builder
  menu() {
    IosMenuList({
      entries: [MenuEntry.destructiveItem(this.closeLabel, Glyphs.xMark, () => {
        if (this.onClose !== undefined) {
          this.onClose();
        }
      })],
      onClose: () => { this.getUIContext().getContextMenuController().close(); }
    })
  }

  @Builder
  item() {
    Row({ space: 12 }) {
      Icon({ d: this.icon, fillD: this.selected ? this.iconFill : '', iconSize: 20, color: this.selected ? theme.c.onAccent : theme.c.accent })
      if (!this.compact) {
        Text(this.label)
          .fontSize(Type.body)
          .fontColor(this.selected ? theme.c.onAccent : theme.c.label)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }
    }
    .justifyContent(this.compact ? FlexAlign.Center : FlexAlign.Start)
    .padding({ left: this.compact ? 0 : 14, right: this.compact ? 0 : 10 })
    .height(44)
    .width('100%')
    .borderRadius(22)
    .backgroundColor(this.selected ? theme.c.accent : Color.Transparent)
    .accessibilityText(this.label)
    .onClick(() => this.onTap())
  }

  build() {
    if (this.onClose !== undefined) {
      Column() {
        this.item()
      }
      .width('100%')
      .bindContextMenu(this.menu(), ResponseType.LongPress, iosMenuOptions(() => {}))
    } else {
      this.item()
    }
  }
}
