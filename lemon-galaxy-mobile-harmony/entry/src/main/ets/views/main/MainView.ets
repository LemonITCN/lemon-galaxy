import { app, Tab } from '../../model/AppModel';
import { SessionItem } from '../../model/Sessions';
import { theme, Type } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { FloatingTabBar, TabItem } from '../../components/Bars';
import { StatusDot } from '../../components/Controls';
import { HostsView } from '../hosts/HostsView';
import { SettingsRoot } from '../settings/SettingsRoot';
import { SessionsView } from '../main/SessionsView';

/**
 * 主界面。手机：标签页内容 + 底部悬浮玻璃标签栏（上方是会话胶囊）；
 * 平板 / 横屏宽窗口：左侧浮动圆角侧栏（标签项、会话分组、底部账号与在线点）+ 右侧分栏内容。
 * 会话（远程桌面、终端）是全屏层，收起后在后台保持。
 */
@ComponentV2
export struct MainView {
  private tabs(): TabItem[] {
    return [
      new TabItem(t('nav_hosts'), Lucide.server, Lucide.serverFill),
      new TabItem(t('nav_settings'), Lucide.settings, Lucide.settingsFill),
    ];
  }

  @Builder
  tabContent() {
    Stack() {
      HostsView()
        .visibility(app.tab === Tab.HOSTS ? Visibility.Visible : Visibility.None)
      SettingsRoot()
        .visibility(app.tab === Tab.SETTINGS ? Visibility.Visible : Visibility.None)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  sessionsCapsule() {
    if (app.sessions.items.length > 0 && !app.sessions.shown) {
      Row({ space: 8 }) {
        Icon({ d: app.sessions.active?.isRemote ? Lucide.monitor : Lucide.squareTerminal, iconSize: 17, color: theme.c.onAccent, weight: 2 })
        Text(app.sessions.active?.title ?? '')
          .fontSize(Type.subheadline)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.onAccent)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 200 })
        if (app.sessions.items.length > 1) {
          Text(String(app.sessions.items.length))
            .fontSize(Type.caption1)
            .fontWeight(FontWeight.Bold)
            .fontColor(theme.c.onAccent)
            .padding({ left: 6, right: 6, top: 1, bottom: 1 })
            .borderRadius(8)
            .backgroundColor('#40FFFFFF')
        }
        Icon({ d: Lucide.chevronUp, iconSize: 14, color: theme.c.onAccent, weight: 2.4 })
      }
      .padding({ left: 18, right: 18, top: 11, bottom: 11 })
      .borderRadius(22)
      .backgroundColor(theme.c.accent)
      .shadow({ radius: 14, color: theme.c.glassShadow, offsetY: 4 })
      .transition(TransitionEffect.translate({ y: 40 }).combine(TransitionEffect.OPACITY).animation({ duration: 250 }))
      .onClick(() => { app.sessions.shown = true; })
    }
  }

  @Builder
  phone() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.tabContent()
      if (!app.hideTabBar) {
        Column({ space: 10 }) {
          this.sessionsCapsule()
          FloatingTabBar({
            items: this.tabs(),
            selected: app.tab,
            onSelect: (i: number) => { app.tab = i; }
          })
        }
        .padding({ bottom: 10 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  sidebar(compact: boolean) {
    Column({ space: compact ? 6 : 2 }) {
      if (compact) {
        Image($r('app.media.app_icon')).width(32).height(32).borderRadius(8).margin({ top: 8, bottom: 12 })
      } else {
        Row({ space: 10 }) {
          Image($r('app.media.app_icon')).width(30).height(30).borderRadius(7)
          Text('LemonGalaxy').fontSize(Type.title3).fontWeight(FontWeight.Medium).fontColor(theme.c.label)
        }
        .padding({ left: 8, top: 6, bottom: 14 })
        .width('100%')
      }
      SidebarItem({ label: t('nav_hosts'), icon: Lucide.server, iconFill: Lucide.serverFill, selected: !app.sessions.shown && app.tab === Tab.HOSTS, compact: compact, onTap: () => {
        app.tab = Tab.HOSTS;
        app.sessions.shown = false;
      } })
      SidebarItem({ label: t('nav_settings'), icon: Lucide.settings, iconFill: Lucide.settingsFill, selected: !app.sessions.shown && app.tab === Tab.SETTINGS, compact: compact, onTap: () => {
        app.tab = Tab.SETTINGS;
        app.sessions.shown = false;
      } })
      if (app.sessions.items.length > 0) {
        if (!compact) {
          Text(t('session_title'))
            .fontSize(Type.footnote)
            .fontColor(theme.c.secondaryLabel)
            .padding({ left: 14, top: 18, bottom: 6 })
            .width('100%')
        } else {
          Divider().strokeWidth(0.5).color(theme.c.separator).margin({ top: 8, bottom: 8 })
        }
        ForEach(app.sessions.items, (it: SessionItem) => {
          SidebarItem({
            label: it.title, icon: it.isRemote ? Lucide.monitor : Lucide.squareTerminal, iconFill: '',
            selected: app.sessions.shown && app.sessions.activeId === it.id, compact: compact,
            onTap: () => app.sessions.show(it.id), onLongPress: () => app.sessions.close(it.id)
          })
        }, (it: SessionItem) => it.id)
      }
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
        .padding({ left: compact ? 0 : 14, bottom: 6 })
        .width('100%')
      }
    }
    .width(compact ? 76 : 248)
    .height('100%')
    .padding({ left: compact ? 8 : 10, right: compact ? 8 : 10, top: 12, bottom: 12 })
    .borderRadius(28)
    .backgroundColor(theme.c.cell)
    .shadow({ radius: theme.c.dark ? 0 : 12, color: theme.c.glassShadow, offsetY: 2 })
    .margin({ left: 10, top: 10, bottom: 10, right: 4 })
  }

  @Builder
  tablet() {
    Row() {
      this.sidebar(app.windowWidth < 1000)
      Stack() {
        this.tabContent()
      }
      .layoutWeight(1)
      .height('100%')
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack() {
      if (app.wide) {
        this.tablet()
      } else {
        this.phone()
      }
      if (app.sessions.shown && app.sessions.items.length > 0) {
        SessionsView()
          .transition(TransitionEffect.translate({ y: 80 }).combine(TransitionEffect.OPACITY).animation({ duration: 260 }))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }
}

/** 侧栏的一项（选中时强调色胶囊）。长按会话项关闭会话。 */
@ComponentV2
struct SidebarItem {
  @Param @Require label: string;
  @Param @Require icon: string;
  @Param iconFill: string = '';
  @Param selected: boolean = false;
  @Param compact: boolean = false;
  @Event onTap: () => void = () => {};
  @Event onLongPress: (() => void) | undefined = undefined;

  build() {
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
    .onClick(() => this.onTap())
    .gesture(LongPressGesture().onAction(() => {
      if (this.onLongPress !== undefined) {
        this.onLongPress();
      }
    }))
  }
}
