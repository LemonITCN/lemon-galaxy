import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileUri } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import galaxy from 'libgalaxy.so';
import { TotpAuthenticatorJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { prefs, Prefs, QUALITIES, Quality, AI_MODES } from '../../model/Prefs';
import { terminalThemes, TerminalTheme, terminalThemeOf } from '../../model/TerminalThemes';
import { theme, Type, Metrics, PALETTES, Palette } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { Card, Row1, ToggleRow, CheckRow } from '../../components/Lists';
import { InlinePage } from '../../components/Bars';
import { authenticate, canAuthenticate } from '../../components/Feedback';
import { TwoFactorSection } from './TwoFactor';
import { aiModeLabel } from './SettingsHome';
import { scanLoginCode } from '../qr/QrLogin';

/** 二级页的统一回调（设置宿主实现）。 */
export interface SettingsHost {
  back(): void;
  open(page: string): void;
  changePassword(): void;
  totpAdd(): void;
  totpRemove(a: TotpAuthenticatorJs): void;
  totpDisable(): void;
  logout(): void;
}

// ---------------- 账号与安全 ----------------

@ComponentV2
export struct AccountPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  aboutToAppear(): void {
    app.refreshTotp();
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_account') }) {
        Row1({ title: t('settings_username'), value: app.user?.username ?? '', first: true })
        Row1({ title: t('settings_display_name'), value: app.user?.displayName ?? '' })
        Row1({
          title: t('settings_server'),
          subtitle: app.server?.address ?? '',
          subtitleMono: true,
          value: (app.server?.version ?? '').length > 0 ? 'v' + app.server!.version : ''
        })
      }
      Card({ header: t('settings_group_sign_in') }) {
        Row1({ title: t('settings_change_password'), icon: Lucide.keyRound, iconColor: theme.c.gray, first: true, chevron: true, onTap: () => this.host.changePassword() })
        Row1({ title: t('settings_scan_login'), icon: Lucide.scanQrCode, iconColor: theme.c.blue, chevron: true, onTap: () => scanLoginCode() })
      }
      TwoFactorSection({
        onAdd: () => this.host.totpAdd(),
        onRemove: (a: TotpAuthenticatorJs) => this.host.totpRemove(a),
        onDisable: () => this.host.totpDisable()
      })
      Card({ header: '' }) {
        Row1({ title: t('settings_logout'), titleColor: theme.c.red, titleCenter: true, first: true, onTap: () => this.host.logout() })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_account_security'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 外观 ----------------

@ComponentV2
export struct AppearancePage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  themeCard(mode: string, label: string) {
    Column({ space: 8 }) {
      Stack() {
        Row() {
          Column({ space: 6 }) {
            Column().width('100%').height(14).borderRadius(5).backgroundColor('#FFFFFF')
            Column().width('100%').height(14).borderRadius(5).backgroundColor('#FFFFFF')
            Column().width('45%').height(7).borderRadius(3).backgroundColor(theme.c.accent)
          }
          .alignItems(HorizontalAlign.Start)
          .padding(9)
          .width(mode === 'system' ? '50%' : '100%')
          .height('100%')
          .backgroundColor(mode === 'dark' ? '#000000' : '#F2F2F7')
          .visibility(mode === 'dark' ? Visibility.None : Visibility.Visible)
          if (mode !== 'light') {
            Column({ space: 6 }) {
              Column().width('100%').height(14).borderRadius(5).backgroundColor('#2C2C2E')
              Column().width('100%').height(14).borderRadius(5).backgroundColor('#2C2C2E')
              Column().width('45%').height(7).borderRadius(3).backgroundColor(mode === 'system' ? '#00000000' : theme.c.accent)
            }
            .alignItems(HorizontalAlign.Start)
            .padding(9)
            .layoutWeight(1)
            .height('100%')
            .backgroundColor('#000000')
          }
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height(84)
      .borderRadius(12)
      .clip(true)
      .border({ width: prefs.themeMode === mode ? 2 : 0.5, color: prefs.themeMode === mode ? theme.c.accent : theme.c.separator })
      Text(label).fontSize(Type.subheadline).fontColor(theme.c.label)
      Stack() {
        if (prefs.themeMode === mode) {
          Icon({ d: 'M20 6 9 17l-5-5', iconSize: 13, weight: 3, color: theme.c.onAccent })
        }
      }
      .width(22)
      .height(22)
      .borderRadius(11)
      .backgroundColor(prefs.themeMode === mode ? theme.c.accent : Color.Transparent)
      .border({ width: prefs.themeMode === mode ? 0 : 1.5, color: theme.c.gray2, radius: 11 })
    }
    .layoutWeight(1)
    .onClick(() => app.setThemeMode(mode))
  }

  @Builder
  swatch(p: Palette) {
    Column({ space: 5 }) {
      Stack() {
        Circle().width(30).height(30).fill(theme.c.dark ? p.dark : p.light)
        if (prefs.palette === p.key) {
          Icon({ d: 'M20 6 9 17l-5-5', iconSize: 14, weight: 3, color: theme.c.dark && p.darkText ? '#000000' : '#FFFFFF' })
        }
      }
      .width(38)
      .height(38)
      .borderRadius(19)
      .border({ width: 2, color: prefs.palette === p.key ? (theme.c.dark ? p.dark : p.light) : Color.Transparent })
      Text(t(p.label)).fontSize(Type.caption1).fontColor(prefs.palette === p.key ? theme.c.label : theme.c.secondaryLabel)
    }
    .onClick(() => app.setPalette(p.key))
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_theme') }) {
        Row({ space: 12 }) {
          this.themeCard('light', t('theme_light'))
          this.themeCard('dark', t('theme_dark'))
          this.themeCard('system', t('theme_system'))
        }
        .padding(16)
      }
      Card({ header: t('settings_group_accent') }) {
        Row({ space: 16 }) {
          ForEach(PALETTES, (p: Palette) => {
            this.swatch(p)
          }, (p: Palette) => p.key)
        }
        .padding(16)
        .width('100%')
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_appearance'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 终端 ----------------

@ComponentV2
export struct TerminalPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  themeCard(th: TerminalTheme) {
    Column({ space: 6 }) {
      Column({ space: 1 }) {
        Row() {
          Text('demo@web').fontSize(11).fontFamily('monospace').fontWeight(FontWeight.Bold).fontColor(th.colors[2])
          Text(':~$ ').fontSize(11).fontFamily('monospace').fontColor(th.colors[4])
        }
        Text('ls -la').fontSize(11).fontFamily('monospace').fontColor(th.foreground)
        Row() {
          Text('docs ').fontSize(11).fontFamily('monospace').fontColor(th.colors[12])
          Text('run.sh').fontSize(11).fontFamily('monospace').fontColor(th.colors[10])
        }
        Row({ space: 3 }) {
          ForEach([1, 2, 3, 4, 5, 6], (i: number) => {
            Circle().width(10).height(10).fill(th.colors[i])
          }, (i: number) => String(i))
        }
        .margin({ top: 6 })
      }
      .alignItems(HorizontalAlign.Start)
      .padding(11)
      .width('100%')
      .borderRadius(16)
      .backgroundColor(th.background)
      .border({ width: prefs.terminalTheme === th.id ? 2.5 : 0.5, color: prefs.terminalTheme === th.id ? theme.c.accent : theme.c.separator })
      Text(th.name)
        .fontSize(Type.caption1)
        .fontWeight(prefs.terminalTheme === th.id ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(prefs.terminalTheme === th.id ? theme.c.accent : theme.c.secondaryLabel)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: 2 })
    }
    .onClick(() => prefs.setTerminalTheme(th.id))
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_group_terminal_colors') }) {
        Grid() {
          ForEach(terminalThemes(), (th: TerminalTheme) => {
            GridItem() {
              this.themeCard(th)
            }
          }, (th: TerminalTheme) => th.id)
        }
        .columnsTemplate(app.wide ? '1fr 1fr 1fr' : '1fr 1fr')
        .columnsGap(12)
        .rowsGap(14)
        .padding(14)
        .width('100%')
        .layoutDirection(GridDirection.Row)
        .maxCount(app.wide ? 3 : 2)
      }
      Card({ header: t('settings_group_font_size') }) {
        Column({ space: 10 }) {
          Row({ space: 10 }) {
            Text('A').fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
            Slider({ value: prefs.terminalFontSize, min: Prefs.FONT_MIN, max: Prefs.FONT_MAX, step: 1 })
              .selectedColor(theme.c.accent)
              .layoutWeight(1)
              .onChange((v: number) => prefs.setTerminalFontSize(v))
            Text('A').fontSize(Type.title3).fontColor(theme.c.secondaryLabel)
            Text(prefs.terminalFontSize + ' vp').fontSize(Type.body).fontColor(theme.c.secondaryLabel).width(56).textAlign(TextAlign.End)
          }
          Row() {
            Text('demo@web:~$ ls -la')
              .fontSize(prefs.terminalFontSize)
              .fontFamily('monospace')
              .fontColor(terminalThemeOf(prefs.terminalTheme).foreground)
              .maxLines(1)
          }
          .padding({ left: 12, right: 12, top: 10, bottom: 10 })
          .width('100%')
          .borderRadius(10)
          .backgroundColor(terminalThemeOf(prefs.terminalTheme).background)
        }
        .padding(16)
      }
      Card({ header: t('settings_group_input') }) {
        ToggleRow({ title: t('terminal_input_box'), isOn: prefs.terminalInputBox, first: true, onChange: (on: boolean) => prefs.setTerminalInputBox(on) })
        ToggleRow({ title: t('settings_ask_resume'), isOn: prefs.askResumeTerminal, onChange: (on: boolean) => prefs.setAskResumeTerminal(on) })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_terminal'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 语言 ----------------

@ComponentV2
export struct LanguagePage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  content() {
    Card({ header: '' }) {
      CheckRow({ title: t('lang_system'), checked: prefs.language === '', first: true, onTap: () => app.setLanguage('') })
      CheckRow({ title: '简体中文', checked: prefs.language === 'zh-Hans', onTap: () => app.setLanguage('zh-Hans') })
      CheckRow({ title: 'English', checked: prefs.language === 'en', onTap: () => app.setLanguage('en') })
    }
  }

  build() {
    InlinePage({ title: t('settings_language'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 远程桌面 ----------------

@ComponentV2
export struct RemotePage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_group_default_quality') }) {
        ForEach(QUALITIES, (q: Quality, i: number) => {
          CheckRow({
            title: t(q.label),
            value: q.kbps > 0 ? (q.kbps / 1000) + ' Mbps · ' + q.fps + ' fps' : q.fps + ' fps',
            checked: prefs.defaultQuality === q.key,
            first: i === 0,
            onTap: () => prefs.setDefaultQuality(q.key)
          })
        }, (q: Quality) => q.key)
      }
      Card({ header: t('settings_group_default_input'), headerInfo: t('rd_mode_info') }) {
        CheckRow({
          title: t('rd_mode_mouse'), icon: Lucide.mousePointer2, iconColor: theme.c.orange, checked: prefs.remoteMouseMode, first: true,
          onTap: () => prefs.setRemoteMouseMode(true)
        })
        CheckRow({
          title: t('rd_mode_touch'), icon: Lucide.hand, iconColor: theme.c.blue, checked: !prefs.remoteMouseMode,
          onTap: () => prefs.setRemoteMouseMode(false)
        })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_remote_desktop'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- AI 助手 ----------------

@ComponentV2
export struct AiPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  content() {
    Card({ header: t('settings_group_default_ai_mode'), headerInfo: t('ai_mode_info') }) {
      ForEach(AI_MODES, (m: string, i: number) => {
        CheckRow({ title: aiModeLabel(m), checked: prefs.defaultAiMode === m, first: i === 0, onTap: () => prefs.setDefaultAiMode(m) })
      }, (m: string) => m)
    }
  }

  build() {
    InlinePage({ title: t('settings_ai_assistant'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 隐私与权限 ----------------

@ComponentV2
export struct PrivacyPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  private setLock(on: boolean): void {
    if (!on) {
      prefs.setAppLock(false);
      return;
    }
    if (!canAuthenticate()) {
      app.showToast(t('app_lock_unavailable'), true);
      return;
    }
    // 打开前先验证一次，避免把自己锁在外面
    authenticate(t('app_lock_verify')).then((ok: boolean) => {
      if (ok) {
        prefs.setAppLock(true);
      }
    });
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_app_lock'), footer: t('settings_harmony_no_perms') }) {
        ToggleRow({
          title: t('settings_app_lock'), isOn: prefs.appLock, icon: Lucide.fingerprint, iconColor: theme.c.green, first: true,
          info: t('app_lock_info'),
          onChange: (on: boolean) => this.setLock(on)
        })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_privacy_permissions'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 关于 ----------------

@ComponentV2
export struct AboutPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  shareIcon() {
    Icon({ d: Lucide.share, iconSize: 18, color: theme.c.tertiaryLabel })
  }

  @Builder
  linkIcon() {
    Icon({ d: Lucide.externalLink, iconSize: 18, color: theme.c.tertiaryLabel })
  }

  private exportLog(): void {
    const path = galaxy.coreLogPath();
    if (path.length === 0 || !fileIo.accessSync(path)) {
      app.showToast(t('error_generic'), true);
      return;
    }
    const ctx = app.context;
    if (ctx === null) {
      return;
    }
    const data = new systemShare.SharedData({
      utd: uniformTypeDescriptor.UniformDataType.PLAIN_TEXT,
      uri: fileUri.getUriFromPath(path)
    });
    new systemShare.ShareController(data).show(ctx, { previewMode: systemShare.SharePreviewMode.DEFAULT }).catch(() => {});
  }

  @Builder
  content() {
    Column() {
      Column({ space: 8 }) {
        Image($r('app.media.app_icon')).width(72).height(72).borderRadius(17)
        Text('LemonGalaxy').fontSize(Type.title2).fontWeight(FontWeight.Bold).fontColor(theme.c.label)
        Text(t('settings_version_fmt', app.appVersion)).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
      }
      .width('100%')
      .padding({ top: 16, bottom: 4 })
      Card({ header: t('settings_group_info') }) {
        Row1({ title: t('about_version'), value: app.appVersion, first: true })
        Row1({ title: t('about_core'), value: galaxy.coreVersion() })
      }
      Card({ header: t('settings_group_more') }) {
        Row1({
          title: t('about_export_log'), first: true, hasTrailing: true,
          trailing: () => { this.shareIcon() },
          onTap: () => this.exportLog()
        })
        Row1({ title: t('about_licenses'), chevron: true, onTap: () => this.host.open('licenses') })
        Row1({
          title: t('about_source'), hasTrailing: true,
          trailing: () => { this.linkIcon() },
          onTap: () => { app.context?.openLink('https://github.com/LemonITCN/lemon-galaxy').catch(() => {}); }
        })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_about_app'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

class License {
  name: string;
  license: string;
  url: string;

  constructor(name: string, license: string, url: string) {
    this.name = name;
    this.license = license;
    this.url = url;
  }
}

const LICENSES: License[] = [
  new License('napi-ohos (ohos-rs)', 'MIT License', 'https://github.com/ohos-rs/ohos-rs'),
  new License('UniFFI', 'Mozilla Public License 2.0', 'https://github.com/mozilla/uniffi-rs'),
  new License('Lucide Icons', 'ISC License', 'https://lucide.dev'),
  new License('vt100', 'MIT License', 'https://github.com/doy/vt100-rust'),
  new License('LemonGalaxy', 'MIT License', 'https://github.com/LemonITCN/lemon-galaxy'),
];

@ComponentV2
export struct LicensesPage {
  @Param @Require host: SettingsHost;

  @Builder
  linkIcon() {
    Icon({ d: Lucide.externalLink, iconSize: 18, color: theme.c.tertiaryLabel })
  }

  @Builder
  content() {
    Card({ header: '', footer: t('licenses_harmony_core') }) {
      ForEach(LICENSES, (l: License, i: number) => {
        Row1({
          title: l.name, subtitle: l.license, first: i === 0, titleLines: 2, hasTrailing: true,
          trailing: () => { this.linkIcon() },
          onTap: () => { app.context?.openLink(l.url).catch(() => {}); }
        })
      }, (l: License) => l.name)
    }
  }

  build() {
    InlinePage({ title: t('licenses_title'), showBack: true, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}
