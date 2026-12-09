import { systemShare } from '@kit.ShareKit';
import { uniformTypeDescriptor } from '@kit.ArkData';
import { fileUri } from '@kit.CoreFileKit';
import { fileIo } from '@kit.CoreFileKit';
import { Want } from '@kit.AbilityKit';
import { productViewManager } from '@kit.StoreKit';
import galaxy from 'libgalaxy.so';
import { TotpAuthenticatorJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { prefs, Prefs, QUALITIES, Quality } from '../../model/Prefs';
import { terminalThemes, TerminalTheme, terminalThemeOf } from '../../model/TerminalThemes';
import { theme, Type, Metrics, PALETTES, Palette } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { Card, Row1, ToggleRow } from '../../components/Lists';
import { InlinePage } from '../../components/Bars';
import { CheckCircle, CircleGlyph, IosButton, ButtonStyle, ButtonSize } from '../../components/Controls';
import { authenticate, canAuthenticate } from '../../components/Feedback';
import { TwoFactorSection } from './TwoFactor';
import { scanLoginCode } from '../qr/QrLogin';
import { permissions, PermItem, PermStatus, CAMERA, BiometricStatus, openBiometricSettings } from './Permissions';

/*
 * 设置的二级页（安卓 ui/settings/SettingsPages.kt）：账号与安全、外观、终端、语言、远程桌面、隐私与权限、关于。
 * 行内小标题 + 返回；平板右栏里没有返回。所有面板与确认框由宿主（SettingsRoot.ets 的 SettingsSheetHost）统一弹出。
 */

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
        Row1({ title: t('login_username'), value: app.user?.username ?? '', first: true })
        Row1({ title: t('settings_display_name'), value: (app.user?.displayName ?? '').trim().length > 0 ? app.user!.displayName : '' })
        Row1({
          title: t('settings_server'),
          subtitle: app.server?.address ?? '',
          subtitleMono: true,
          subtitleLines: 1,
          value: app.server !== null ? 'v' + app.server.version : ''
        })
      }
      Card({ header: t('settings_group_sign_in') }) {
        Row1({
          title: t('settings_change_password'), icon: Lucide.keyRound, iconColor: theme.c.gray, first: true, chevron: true,
          onTap: () => this.host.changePassword()
        })
        Row1({
          title: t('settings_scan_login'), icon: Lucide.scanQrCode, iconColor: theme.c.blue, chevron: true,
          onTap: () => scanLoginCode()
        })
      }
      if (app.user !== null) {
        TwoFactorSection({
          onAdd: () => this.host.totpAdd(),
          onRemove: (a: TotpAuthenticatorJs) => this.host.totpRemove(a),
          onDisable: () => this.host.totpDisable()
        })
      }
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

/** 迷你界面的颜色（分组背景、卡片、强调色），与 Theme.ets 的浅色 / 深色同值。 */
class MiniColors {
  bg: string;
  cell: string;
  accent: string;

  constructor(bg: string, cell: string, accent: string) {
    this.bg = bg;
    this.cell = cell;
    this.accent = accent;
  }
}

function miniColors(dark: boolean): MiniColors {
  const p = PALETTES.find((x: Palette) => x.key === prefs.palette) ?? PALETTES[0];
  return dark ? new MiniColors('#000000', '#1C1C1E', p.dark) : new MiniColors('#F2F2F7', '#FFFFFF', p.light);
}

@ComponentV2
export struct AppearancePage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  /** 迷你界面：分组背景 + 两条卡片色横条 + 一条强调色短条。 */
  @Builder
  miniUi(m: MiniColors) {
    Column() {
      Column().width('100%').height(22).borderRadius(6).backgroundColor(m.cell)
      Column().width('100%').height(22).borderRadius(6).backgroundColor(m.cell).margin({ top: 7 })
      Column().width('45%').height(9).borderRadius(4.5).backgroundColor(m.accent).margin({ top: 10 })
    }
    .alignItems(HorizontalAlign.Start)
    .padding(10)
    .width('100%')
    .height('100%')
    .backgroundColor(m.bg)
  }

  /** 主题小样卡 + 标题 + 圆形勾选；跟随系统左半浅、右半深。 */
  @Builder
  themeOption(mode: string, label: string) {
    Column() {
      Stack() {
        if (mode === 'dark') {
          this.miniUi(miniColors(true))
        } else {
          this.miniUi(miniColors(false))
        }
        if (mode === 'system') {
          Row() {
            Blank().layoutWeight(1)
            Stack() {
              Column() {
                this.miniUi(miniColors(true))
              }
              .width('200%')
              .height('100%')
            }
            .layoutWeight(1)
            .height('100%')
            .clip(true)
            .alignContent(Alignment.End)
          }
          .width('100%')
          .height('100%')
        }
      }
      .width('100%')
      .height(96)
      .borderRadius(12)
      .clip(true)
      .border({ width: prefs.themeMode === mode ? 2 : 0.5, color: prefs.themeMode === mode ? theme.c.accent : theme.c.separator, radius: 12 })
      Text(label)
        .fontSize(Type.subheadline)
        .fontColor(theme.c.label)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 8 })
      CheckCircle({ checked: prefs.themeMode === mode, circleSize: 22 })
        .margin({ top: 8, bottom: 4 })
    }
    .layoutWeight(1)
    .onClick(() => app.setThemeMode(mode))
  }

  /** 配色色块：选中时外圈强调色描边并带勾。 */
  @Builder
  swatch(p: Palette) {
    Column() {
      Stack() {
        Circle().width(30).height(30).fill(theme.c.dark ? p.dark : p.light)
        if (prefs.palette === p.key) {
          Icon({
            d: Glyphs.checkmark, weight: Glyphs.checkmarkWeight, iconSize: 14,
            color: theme.c.dark && p.darkText ? '#000000' : '#FFFFFF'
          })
        }
      }
      .width(38)
      .height(38)
      .borderRadius(19)
      .border({ width: 2, color: prefs.palette === p.key ? (theme.c.dark ? p.dark : p.light) : Color.Transparent, radius: 19 })
      Text(t(p.label))
        .fontSize(Type.caption1)
        .fontColor(prefs.palette === p.key ? theme.c.label : theme.c.secondaryLabel)
        .margin({ top: 4 })
    }
    .padding(2)
    .onClick(() => app.setPalette(p.key))
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_theme') }) {
        Row({ space: 12 }) {
          this.themeOption('light', t('theme_light'))
          this.themeOption('dark', t('theme_dark'))
          this.themeOption('system', t('theme_system'))
        }
        .padding({ left: 16, right: 16, top: 16, bottom: 12 })
      }
      Card({ header: t('settings_group_accent') }) {
        Scroll() {
          Row({ space: 16 }) {
            ForEach(PALETTES, (p: Palette) => {
              this.swatch(p)
            }, (p: Palette) => p.key)
          }
          .padding(14)
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .align(Alignment.Start)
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
  /** 配色网格的宽：够三张（≥ 520）三列，否则两列 */
  @Local gridWidth: number = 0;

  private cols(): number {
    return this.gridWidth >= 520 ? 3 : 2;
  }

  /** 卡片里的示例字号：跟当前字号走（10~13 之间再小一号）。 */
  private sampleSize(): number {
    return Math.min(13, Math.max(10, prefs.terminalFontSize)) - 1;
  }

  /** 终端配色预览卡：背景、提示符、文字与 6 个常用色。 */
  @Builder
  themeCard(th: TerminalTheme) {
    Column() {
      Column() {
        Row() {
          Text('demo@web').fontSize(this.sampleSize()).fontFamily('monospace').fontWeight(FontWeight.Bold).fontColor(th.colors[2]).maxLines(1)
          Text(':~$ ').fontSize(this.sampleSize()).fontFamily('monospace').fontColor(th.colors[4]).maxLines(1)
        }
        Text('ls -la').fontSize(this.sampleSize()).fontFamily('monospace').fontColor(th.foreground)
        Row() {
          Text('docs ').fontSize(this.sampleSize()).fontFamily('monospace').fontColor(th.colors[12])
          Text('run.sh').fontSize(this.sampleSize()).fontFamily('monospace').fontColor(th.colors[10])
        }
        Row({ space: 3 }) {
          ForEach([1, 2, 3, 4, 5, 6], (i: number) => {
            Circle().width(10).height(10).fill(th.colors[i])
          }, (i: number) => String(i))
        }
        .margin({ top: 7 })
      }
      .alignItems(HorizontalAlign.Start)
      .padding(11)
      .width('100%')
      .borderRadius(16)
      .backgroundColor(th.background)
      .border({
        width: prefs.terminalTheme === th.id ? 2.5 : 0.5,
        color: prefs.terminalTheme === th.id ? theme.c.accent : theme.c.separator,
        radius: 16
      })
      Text(th.name)
        .fontSize(Type.caption1)
        .fontWeight(prefs.terminalTheme === th.id ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(prefs.terminalTheme === th.id ? theme.c.accent : theme.c.secondaryLabel)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
        .padding({ left: 2, top: 6, bottom: 2 })
    }
    .onClick(() => prefs.setTerminalTheme(th.id))
  }

  /** 按当前字号与配色显示的一行终端示例。 */
  @Builder
  sample() {
    Row() {
      Text() {
        Span('demo@web').fontColor(terminalThemeOf(prefs.terminalTheme).colors[2]).fontWeight(FontWeight.Bold)
        Span(':~$ ').fontColor(terminalThemeOf(prefs.terminalTheme).colors[4])
        Span('ls -la').fontColor(terminalThemeOf(prefs.terminalTheme).foreground)
      }
      .fontSize(prefs.terminalFontSize)
      .fontFamily('monospace')
      .lineHeight(prefs.terminalFontSize * 1.3)
      .maxLines(1)
      .textOverflow({ overflow: TextOverflow.Clip })
    }
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .width('100%')
    .borderRadius(10)
    .clip(true)
    .backgroundColor(terminalThemeOf(prefs.terminalTheme).background)
    .border({ width: 0.5, color: theme.c.separator, radius: 10 })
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
        .columnsTemplate(this.cols() === 3 ? '1fr 1fr 1fr' : '1fr 1fr')
        .columnsGap(12)
        .rowsGap(12)
        .padding(16)
        .width('100%')
        .layoutDirection(GridDirection.Row)
        .maxCount(this.cols())
        .onAreaChange((_o: Area, n: Area) => { this.gridWidth = Number(n.width) - 32; })
      }
      Card({ header: t('settings_group_font_size') }) {
        Column() {
          Row() {
            Text('A').fontSize(Type.footnote).fontColor(theme.c.secondaryLabel)
            Slider({ value: prefs.terminalFontSize, min: Prefs.FONT_MIN, max: Prefs.FONT_MAX, step: 1 })
              .selectedColor(theme.c.accent)
              .layoutWeight(1)
              .margin({ left: 10, right: 10 })
              .onChange((v: number) => prefs.setTerminalFontSize(v))
            Text('A').fontSize(Type.title3).fontColor(theme.c.secondaryLabel)
            Text(prefs.terminalFontSize + ' sp')
              .fontSize(Type.body)
              .fontColor(theme.c.secondaryLabel)
              .textAlign(TextAlign.End)
              .maxLines(1)
              .constraintSize({ minWidth: 58 })
          }
          .width('100%')
          Column() {
            this.sample()
          }
          .width('100%')
          .margin({ top: 10 })
        }
        .padding({ left: Metrics.margin, right: Metrics.margin, top: 10, bottom: 14 })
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

// ---------------- 勾选列表的一行 ----------------

/**
 * 勾选列表的一行（安卓 SettingsPages.kt 的 CheckRow）：当前项右侧强调色对勾；detail 是勾左边的次要说明（码率、帧率）；
 * icon 是强调色线描图标（不是彩色方块）。
 */
@ComponentV2
struct PickRow {
  @Param @Require title: string;
  @Param @Require selected: boolean;
  @Param detail: string = '';
  @Param icon: string = '';
  @Param first: boolean = false;
  @Event onTap: () => void = () => {};

  @Builder
  tail() {
    Row() {
      if (this.detail.length > 0) {
        Text(this.detail).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).maxLines(1).margin({ right: 12 })
      }
      Stack() {
        if (this.selected) {
          Icon({ d: Glyphs.checkmark, weight: Glyphs.checkmarkWeight, iconSize: 17, color: theme.c.accent })
        }
      }
      .width(20)
    }
  }

  build() {
    Row1({
      title: this.title,
      icon: this.icon,
      plainIcon: true,
      first: this.first,
      hasTrailing: true,
      trailing: () => { this.tail(); },
      onTap: () => this.onTap()
    })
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
      PickRow({ title: t('lang_system'), selected: prefs.language === '', first: true, onTap: () => app.setLanguage('') })
      PickRow({ title: t('lang_zh'), selected: prefs.language === 'zh-Hans', onTap: () => app.setLanguage('zh-Hans') })
      PickRow({ title: t('lang_en'), selected: prefs.language === 'en', onTap: () => app.setLanguage('en') })
    }
  }

  build() {
    InlinePage({ title: t('settings_language'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 远程桌面 ----------------

/** 画质档位的码率与帧率上限（自动按网络调整码率，只写帧率上限）。 */
function qualityDetail(q: Quality): string {
  const fps = q.fps + ' fps';
  if (q.kbps === 0) {
    return fps;
  }
  const mbps = q.kbps % 1000 === 0 ? String(q.kbps / 1000) : (q.kbps / 1000).toFixed(1);
  return mbps + ' Mbps · ' + fps;
}

@ComponentV2
export struct RemotePage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_group_default_quality') }) {
        ForEach(QUALITIES, (q: Quality, i: number) => {
          PickRow({
            title: t(q.label),
            detail: qualityDetail(q),
            selected: prefs.defaultQuality === q.key,
            first: i === 0,
            onTap: () => prefs.setDefaultQuality(q.key)
          })
        }, (q: Quality) => q.key)
      }
      Card({ header: t('settings_group_default_input'), headerInfo: t('rd_mode_info') }) {
        PickRow({
          title: t('rd_mode_mouse'), icon: Lucide.mousePointer2, selected: prefs.remoteMouseMode, first: true,
          onTap: () => prefs.setRemoteMouseMode(true)
        })
        PickRow({
          title: t('rd_mode_touch'), icon: Lucide.pointer, selected: !prefs.remoteMouseMode,
          onTap: () => prefs.setRemoteMouseMode(false)
        })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_remote_desktop'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 隐私与权限 ----------------

/** 系统权限的一行：图标、名称、i（用途），右侧是状态或按钮（允许 / 去设置）。 */
@ComponentV2
struct PermissionRow {
  @Param @Require item: PermItem;
  @Param first: boolean = false;

  private act(): void {
    permissions.request(this.item.name);
  }

  @Builder
  status() {
    if (this.item.status === PermStatus.GRANTED) {
      Row({ space: 6 }) {
        CircleGlyph({ icon: Glyphs.checkmark, glyphWeight: Glyphs.checkmarkWeight, bgColor: theme.c.green, circleSize: 18 })
        Text(t('perm_granted')).fontSize(Type.body).fontColor(theme.c.secondaryLabel)
      }
    } else if (this.item.status === PermStatus.REQUEST) {
      IosButton({ text: t('perm_allow'), buttonStyle: ButtonStyle.FILLED, buttonSize: ButtonSize.SMALL, fullWidth: 0, onTap: () => this.act() })
    } else {
      IosButton({ text: t('perm_open_settings'), buttonStyle: ButtonStyle.GRAY, buttonSize: ButtonSize.SMALL, fullWidth: 0, onTap: () => this.act() })
    }
  }

  build() {
    Row1({
      title: this.item.name === CAMERA ? t('perm_camera') : t('perm_mic'),
      icon: this.item.name === CAMERA ? Lucide.camera : Lucide.mic,
      iconColor: this.item.name === CAMERA ? theme.c.gray : theme.c.red,
      info: this.item.name === CAMERA ? t('perm_camera_info') : t('perm_mic_info'),
      first: this.first,
      hasTrailing: true,
      trailing: () => { this.status(); },
      onTap: this.item.status !== PermStatus.GRANTED ? () => this.act() : undefined
    })
  }
}

/** 面容 / 指纹一行（不用申请，显示可用 / 未设置 / 不支持；未设置时点了去系统设置录入，三端一致）。 */
@ComponentV2
struct BiometricRow {
  @Param @Require status: BiometricStatus;
  @Param first: boolean = false;

  @Builder
  trailing() {
    if (this.status === BiometricStatus.AVAILABLE) {
      Row({ space: 6 }) {
        CircleGlyph({ icon: Glyphs.checkmark, glyphWeight: Glyphs.checkmarkWeight, bgColor: theme.c.green, circleSize: 18 })
        Text(t('perm_available')).fontSize(Type.body).fontColor(theme.c.secondaryLabel)
      }
    } else {
      Text(t(this.status === BiometricStatus.NOT_ENROLLED ? 'perm_not_enrolled' : 'perm_unavailable'))
        .fontSize(Type.body)
        .fontColor(theme.c.tertiaryLabel)
    }
  }

  build() {
    Row1({
      title: t('perm_biometric'),
      icon: Lucide.fingerprint,
      iconColor: theme.c.green,
      info: t('perm_biometric_info'),
      first: this.first,
      hasTrailing: true,
      trailing: () => { this.trailing(); },
      onTap: this.status === BiometricStatus.NOT_ENROLLED ? () => openBiometricSettings() : undefined
    })
  }
}

@ComponentV2
export struct PrivacyPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;
  @Local biometric: boolean = true;

  aboutToAppear(): void {
    this.biometric = canAuthenticate();
    permissions.refresh();
  }

  // 打开应用锁前先验证一次身份，防止把自己锁在外面
  private setLock(on: boolean): void {
    if (!on) {
      prefs.setAppLock(false);
      return;
    }
    if (!canAuthenticate()) {
      app.showToast(t('app_lock_unavailable'), true);
      return;
    }
    authenticate(t('app_lock_verify')).then((ok: boolean) => {
      if (ok) {
        prefs.setAppLock(true);
      }
    });
  }

  @Builder
  content() {
    Column() {
      Card({ header: t('settings_app_lock') }) {
        ToggleRow({
          title: t('settings_app_lock'), isOn: prefs.appLock, icon: Lucide.fingerprint, iconColor: theme.c.green, first: true,
          active: this.biometric || prefs.appLock,
          info: this.biometric ? t('app_lock_info') : t('app_lock_unavailable'),
          onChange: (on: boolean) => this.setLock(on)
        })
      }
      // 面容 / 指纹一行总在（设备不支持也列出，显示「不支持」，三端一致）
      Card({ header: t('settings_permissions') }) {
        ForEach(permissions.items, (p: PermItem, i: number) => {
          PermissionRow({ item: p, first: i === 0 })
        }, (p: PermItem) => p.name + '|' + p.status)
        BiometricRow({ status: permissions.biometric, first: permissions.items.length === 0 })
      }
    }
  }

  build() {
    InlinePage({ title: t('settings_privacy_permissions'), showBack: this.showBack, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}

// ---------------- 关于 ----------------

/** 检查更新：鸿蒙版从华为应用市场安装和更新，直接打开应用市场里本应用的详情页。 */
function openAppGallery(): void {
  const ctx = app.context;
  if (ctx === null) {
    return;
  }
  const bundleName = ctx.abilityInfo.bundleName;
  const want: Want = {
    action: 'ohos.want.action.appdetail',
    uri: 'store://appgallery.huawei.com/app/detail?id=' + bundleName
  };
  ctx.startAbility(want).catch(() => {
    // 拉不起应用市场 App 时用应用内的应用市场详情页
    try {
      productViewManager.loadProduct(ctx, { parameters: { bundleName: bundleName } }, {
        onError: () => app.showToast(t('update_store_failed'), true)
      });
    } catch (e) {
      app.showToast(t('update_store_failed'), true);
    }
  });
}

@ComponentV2
export struct AboutPage {
  @Param @Require host: SettingsHost;
  @Param showBack: boolean = true;
  @Local canExportLog: boolean = false;

  aboutToAppear(): void {
    try {
      const path = galaxy.coreLogPath();
      this.canExportLog = path.length > 0 && fileIo.accessSync(path);
    } catch (e) {
      this.canExportLog = false;
    }
  }

  @Builder
  shareIcon() {
    Icon({ d: Lucide.share, iconSize: 18, color: theme.c.tertiaryLabel })
  }

  @Builder
  linkIcon() {
    Icon({ d: Lucide.externalLink, iconSize: 18, color: theme.c.tertiaryLabel })
  }

  private exportLog(): void {
    let path = '';
    try {
      path = galaxy.coreLogPath();
      if (path.length === 0 || !fileIo.accessSync(path)) {
        path = '';
      }
    } catch (e) {
      path = '';
    }
    if (path.length === 0) {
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
    new systemShare.ShareController(data).show(ctx, { previewMode: systemShare.SharePreviewMode.DEFAULT })
      .catch(() => app.showToast(t('error_generic'), true));
  }

  @Builder
  content() {
    Column() {
      Column() {
        Image($r('app.media.app_icon')).width(72).height(72).borderRadius(17)
        Text('LemonGalaxy').fontSize(Type.title2).fontWeight(FontWeight.Bold).fontColor(theme.c.label).margin({ top: 12 })
        Text(t('settings_version_fmt', app.appVersion)).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel).margin({ top: 4 })
      }
      .width('100%')
      .padding({ top: 12, bottom: 8 })
      Card({ header: t('settings_group_info') }) {
        Row1({ title: t('about_version'), value: app.appVersion, first: true })
        Row1({ title: t('about_core'), value: galaxy.coreVersion() })
        Row1({
          title: t('update_check'),
          subtitle: t('update_idle', app.appVersion),
          subtitleLines: 2,
          chevron: true,
          onTap: () => openAppGallery()
        })
      }
      Card({ header: t('settings_group_more') }) {
        if (this.canExportLog) {
          Row1({
            title: t('about_export_log'), first: true, hasTrailing: true,
            trailing: () => { this.shareIcon(); },
            onTap: () => this.exportLog()
          })
        }
        Row1({ title: t('about_licenses'), first: !this.canExportLog, chevron: true, onTap: () => this.host.open('licenses') })
        Row1({
          title: t('about_source'), hasTrailing: true,
          trailing: () => { this.linkIcon(); },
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

/** 鸿蒙版实际用到的开源组件（与安卓版的依赖不同）。 */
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
          title: l.name, subtitle: l.license, first: i === 0, titleLines: 2, subtitleLines: 1, hasTrailing: true,
          trailing: () => { this.linkIcon(); },
          onTap: () => { app.context?.openLink(l.url).catch(() => {}); }
        })
      }, (l: License) => l.name)
    }
  }

  build() {
    InlinePage({ title: t('licenses_title'), showBack: true, onBack: () => this.host.back(), content: () => { this.content(); } })
  }
}
