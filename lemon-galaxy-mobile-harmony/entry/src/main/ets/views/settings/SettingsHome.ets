import { app } from '../../model/AppModel';
import { prefs, qualityOf } from '../../model/Prefs';
import { terminalThemeOf, TerminalTheme } from '../../model/TerminalThemes';
import { theme, Type, Metrics, paletteOf } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon, IconTile, Chevron } from '../../components/Icon';
import { Card, Row1 } from '../../components/Lists';
import { LargeTitlePage } from '../../components/Bars';
import { CapsuleButton, ButtonKind, StatusDot } from '../../components/Controls';

export function themeLabel(mode: string): string {
  return mode === 'dark' ? t('theme_dark') : (mode === 'light' ? t('theme_light') : t('theme_system'));
}

export function languageLabel(lang: string): string {
  return lang === 'zh-Hans' ? t('lang_zh') : (lang === 'en' ? t('lang_en') : t('lang_system'));
}

export function aiModeLabel(m: string): string {
  switch (m) {
    case 'readOnly': return t('mode_read_only');
    case 'confirmAll': return t('mode_confirm_all');
    case 'fullTrust': return t('mode_full_trust');
    default: return t('mode_confirm_dangerous');
  }
}

/**
 * 设置首页：账号卡 + 两步验证状态卡 + 分组行（彩色图标块 + 标题 + 右侧当前值 + 箭头），页底小号应用标志。
 * 点任一行进二级页（手机压栈，平板在右栏）。
 */
@ComponentV2
export struct SettingsHome {
  @Param selected: string = '';
  @Param bottomInset: number = 0;
  @Event onOpen: (page: string) => void = (page: string) => {};
  @Event onTurnOnTotp: () => void = () => {};

  private stateText(): string {
    switch (app.clientState) {
      case 'online': return t('state_online');
      case 'connecting': return t('state_connecting');
      default: return t('state_offline');
    }
  }

  private stateColor(): string {
    switch (app.clientState) {
      case 'online': return theme.c.online;
      case 'connecting': return theme.c.orange;
      default: return theme.c.offline;
    }
  }

  @Builder
  accountCard() {
    Row({ space: 14 }) {
      Stack() {
        Text(((app.user?.displayName ?? '').length > 0 ? app.user!.displayName : (app.user?.username ?? '?')).substring(0, 1).toUpperCase())
          .fontSize(Type.title2)
          .fontWeight(FontWeight.Bold)
          .fontColor(theme.c.onAccent)
      }
      .width(64)
      .height(64)
      .borderRadius(32)
      .linearGradient({ angle: 135, colors: [['#BF' + theme.c.accent.substring(1), 0], [theme.c.accent, 1]] })
      Column({ space: 3 }) {
        Text((app.user?.displayName ?? '').length > 0 ? app.user!.displayName : (app.user?.username ?? ''))
          .fontSize(Type.title3).fontWeight(FontWeight.Medium).fontColor(theme.c.label).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 6 }) {
          Text(app.user?.username ?? '').fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).maxLines(1)
          StatusDot({ color: this.stateColor(), iconSize: 7 })
          Text(this.stateText()).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).maxLines(1)
        }
        Row({ space: 6 }) {
          Text((app.server?.name ?? '').length > 0 ? app.server!.name : (app.server?.address ?? ''))
            .fontSize(Type.footnote).fontFamily('monospace').fontColor(theme.c.secondaryLabel)
            .maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE }).flexShrink(1)
          if ((app.server?.version ?? '').length > 0) {
            Text('v' + app.server!.version).fontSize(Type.footnote).fontColor(theme.c.tertiaryLabel)
          }
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Chevron()
    }
    .padding(16)
    .constraintSize({ minHeight: 96 })
    .width('100%')
    .borderRadius(Metrics.cardRadius)
    .backgroundColor(theme.c.cell)
    .stateStyles({ pressed: { .backgroundColor(theme.c.cellPressed) } })
    .onClick(() => this.onOpen('account'))
  }

  @Builder
  totpCard() {
    Row({ space: 12 }) {
      IconTile({ d: Lucide.shieldCheck, color: app.totpOn() ? theme.c.green : theme.c.orange })
      Column({ space: 1 }) {
        Text(app.totpOn() ? t('settings_tf_card_on') : t('settings_tf_card_off'))
          .fontSize(Type.body).fontColor(theme.c.label).maxLines(2)
        if (app.totpOn() && app.totp.loaded && app.windowWidth < 380) {
          Text(t('settings_tf_authenticators', app.totp.items.length)).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (app.totpOn()) {
        if (app.totp.loaded && app.windowWidth >= 380) {
          Text(t('settings_tf_authenticators', app.totp.items.length)).fontSize(Type.body).fontColor(theme.c.secondaryLabel).maxLines(1)
        }
        Chevron()
      } else {
        CapsuleButton({ label: t('settings_tf_turn_on'), kind: ButtonKind.TINTED, small: true, full: false, onTap: () => this.onTurnOnTotp() })
      }
    }
    .padding({ left: 16, right: 14, top: 10, bottom: 10 })
    .constraintSize({ minHeight: 52 })
    .width('100%')
    .borderRadius(Metrics.cardRadius)
    .backgroundColor(theme.c.cell)
    .stateStyles({ pressed: { .backgroundColor(app.totpOn() ? theme.c.cellPressed : theme.c.cell) } })
    .onClick(() => {
      if (app.totpOn()) {
        this.onOpen('account');
      }
    })
  }

  @Builder
  appearanceValue() {
    Row({ space: 6 }) {
      Text(themeLabel(prefs.themeMode)).fontSize(Type.body).fontColor(theme.c.secondaryLabel).maxLines(1)
      Circle().width(10).height(10).fill(theme.c.dark ? paletteOf(prefs.palette).dark : paletteOf(prefs.palette).light)
    }
  }

  @Builder
  terminalValue() {
    Row({ space: 6 }) {
      Row({ space: 2 }) {
        Circle().width(3).height(3).fill(terminalThemeOf(prefs.terminalTheme).colors[1] ?? '#FF0000')
        Circle().width(3).height(3).fill(terminalThemeOf(prefs.terminalTheme).colors[2] ?? '#00FF00')
        Circle().width(3).height(3).fill(terminalThemeOf(prefs.terminalTheme).colors[4] ?? '#0000FF')
      }
      .justifyContent(FlexAlign.Center)
      .width(24)
      .height(16)
      .borderRadius(4)
      .backgroundColor(terminalThemeOf(prefs.terminalTheme).background)
      .border({ width: 0.5, color: theme.c.separator, radius: 4 })
      Text(terminalThemeOf(prefs.terminalTheme).name + ' · ' + prefs.terminalFontSize)
        .fontSize(Type.body).fontColor(theme.c.secondaryLabel).maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .constraintSize({ maxWidth: app.windowWidth < 500 ? 120 : 160 })
    }
    .constraintSize({ maxWidth: '48%' })
  }

  @Builder
  aboutValue() {
    Row({ space: 6 }) {
      Text(app.appVersion).fontSize(Type.body).fontColor(theme.c.secondaryLabel)
    }
  }

  @Builder
  content() {
    Column() {
      Column({ space: 12 }) {
        this.accountCard()
        if (app.user !== null) {
          this.totpCard()
        }
      }
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 8 })
      Card({ header: t('settings_account') }) {
        Row1({
          title: t('settings_account_security'), icon: Lucide.keyRound, iconColor: theme.c.blue, first: true, chevron: true,
          value: app.totpOn() ? t('settings_tf_value_on') : t('settings_tf_value_off'),
          selected: this.selected === 'account', onTap: () => this.onOpen('account')
        })
      }
      Card({ header: t('settings_general') }) {
        Row1({
          title: t('settings_appearance'), icon: Lucide.paintbrush, iconColor: theme.c.indigo, first: true, chevron: true,
          hasTrailing: true, trailing: () => { this.appearanceValue(); },
          selected: this.selected === 'appearance', onTap: () => this.onOpen('appearance')
        })
        Row1({
          title: t('settings_terminal'), icon: Lucide.squareTerminal, iconColor: theme.c.graphite, chevron: true,
          hasTrailing: true, trailing: () => { this.terminalValue(); },
          selected: this.selected === 'terminal', onTap: () => this.onOpen('terminal')
        })
        Row1({
          title: t('settings_language'), icon: Lucide.globe, iconColor: theme.c.teal, chevron: true,
          value: languageLabel(prefs.language),
          selected: this.selected === 'language', onTap: () => this.onOpen('language')
        })
      }
      Card({ header: t('settings_remote_ai') }) {
        Row1({
          title: t('settings_remote_desktop'), icon: Lucide.monitor, iconColor: theme.c.orange, first: true, chevron: true,
          value: t(qualityOf(prefs.defaultQuality).label) + ' · ' + (prefs.remoteMouseMode ? t('rd_mode_mouse') : t('rd_mode_touch')),
          selected: this.selected === 'remote', onTap: () => this.onOpen('remote')
        })
        Row1({
          title: t('settings_ai_assistant'), icon: Lucide.sparkles, iconColor: theme.c.purple, chevron: true,
          value: aiModeLabel(prefs.defaultAiMode),
          selected: this.selected === 'ai', onTap: () => this.onOpen('ai')
        })
      }
      Card({ header: t('settings_privacy') }) {
        Row1({
          title: t('settings_privacy_permissions'), icon: Lucide.lock, iconColor: theme.c.green, first: true, chevron: true,
          value: prefs.appLock ? t('settings_app_lock_on') : '',
          selected: this.selected === 'privacy', onTap: () => this.onOpen('privacy')
        })
      }
      Card({ header: t('settings_about') }) {
        Row1({
          title: t('settings_about_app'), icon: Lucide.info, iconColor: theme.c.gray, first: true, chevron: true,
          value: app.appVersion,
          selected: this.selected === 'about', onTap: () => this.onOpen('about')
        })
      }
      Column({ space: 6 }) {
        Image($r('app.media.app_icon')).width(28).height(28).borderRadius(7).opacity(0.9)
        Text('LemonGalaxy').fontSize(Type.footnote).fontColor(theme.c.tertiaryLabel)
      }
      .width('100%')
      .padding({ top: 28 })
    }
  }

  build() {
    LargeTitlePage({
      title: t('settings_title'),
      bottomInset: this.bottomInset,
      content: () => { this.content(); }
    })
  }
}
