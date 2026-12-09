import { vibrator } from '@kit.SensorServiceKit';
import { QrScanJs, UserJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { Route, RouteName } from '../../model/Navigator';
import { theme, Type, Metrics, withAlpha } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { normalizedLoginCode } from '../../core/Links';
import { Icon } from '../../components/Icon';
import { InlineBar } from '../../components/Bars';
import { Card } from '../../components/Lists';
import { ActivityIndicator, CircleGlyph, IosButton, ButtonStyle, InfoButton } from '../../components/Controls';
import { deviceKindIcon, COMPUTER_ICON } from '../../components/Common';
import { QrScanner } from './QrScanScreen';
import { qr, QrPhase } from './QrController';

const RETRY_MS: number = 4000;

/** 扫码成功 / 不是登录码 / 读取失败时震一下（iOS QrLoginFlow 的通知类触感）；不支持预设效果时短震。 */
function noticeHaptic(effectId: string): void {
  try {
    if (vibrator.isSupportEffectSync(effectId)) {
      vibrator.startVibration({ type: 'preset', effectId: effectId, count: 1 }, { id: 0, usage: 'notification' }).catch(() => {});
    } else {
      vibrator.startVibration({ type: 'time', duration: effectId === 'haptic.notice.success' ? 25 : 60 },
        { id: 0, usage: 'notification' }).catch(() => {});
    }
  } catch (e) {
    // 没有马达
  }
}

/**
 * 扫一扫路由（安卓 QrScanRoute）：扫到登录二维码就在相机上转圈读取（qrScan），读到了进确认页；
 * 读取失败（过期、别的服务器、网络）与别的码（「不是 LemonGalaxy 的登录二维码」）一样在扫码页提示，接着扫。
 */
@ComponentV2
export struct QrScanRoute {
  @Local message: string = '';
  @Local lookingUp: string = '';
  /** 码本身有问题的（原因文字）：再对准只重复提示、不再问服务器 */
  private badCodes: Map<string, string> = new Map();
  /** 网络等问题：过一会儿才允许再扫同一个码 */
  private retryAt: Map<string, number> = new Map();
  private navigated: boolean = false;
  private token: number = -1;
  private hideTimer: number = -1;

  aboutToDisappear(): void {
    clearTimeout(this.hideTimer);
    // 读取中按了返回：告诉控制器离开（结果晚到时替用户取消，那台设备不会一直停在「已扫码」）
    if (!this.navigated && this.token >= 0) {
      qr.leave(this.token);
    }
  }

  /** 提示显示一会儿就收起，期间接着扫（对着同一个码会再次出现）。 */
  private show(text: string): void {
    this.message = text;
    clearTimeout(this.hideTimer);
    this.hideTimer = setTimeout(() => { this.message = ''; }, 2500);
  }

  private decoded(text: string): void {
    if (this.lookingUp.length > 0 || this.navigated) {
      return;
    }
    const code = normalizedLoginCode(text);
    if (code === null) {
      if (this.message.length === 0) {
        this.show(t('qr_scan_not_ours'));
        noticeHaptic('haptic.notice.warning');
      }
      return;
    }
    const bad = this.badCodes.get(code);
    if (bad !== undefined) {
      if (this.message.length === 0) {
        this.show(bad);
      }
      return;
    }
    if ((this.retryAt.get(code) ?? 0) > Date.now()) {
      return;
    }
    this.message = '';
    noticeHaptic('haptic.notice.success');
    this.lookingUp = code;
    this.token = qr.inspect(code, () => this.result(code));
  }

  // 读取结果：成功进确认页；失败在扫码页提示，接着扫
  private result(code: string): void {
    const token = this.token;
    if (qr.phase === QrPhase.READY) {
      this.navigated = true;
      if (app.nav.top?.is(RouteName.QR_SCAN) ?? false) {
        app.nav.replace(Route.qrConfirm());
      } else {
        app.nav.push(Route.qrConfirm());
      }
      return;
    }
    const p = qr.problem;
    const text = p?.text ?? '';
    if (p !== null && p.badCode) {
      this.badCodes.set(code, text);
    } else {
      this.retryAt.set(code, Date.now() + RETRY_MS);
    }
    this.show(text);
    noticeHaptic('haptic.notice.fail');
    this.lookingUp = '';
    qr.leave(token);
  }

  build() {
    QrScanner({
      message: this.message,
      lookingUp: this.lookingUp.length > 0,
      onBack: () => { app.nav.back(); },
      onDecoded: (text: string) => this.decoded(text)
    })
  }
}

function platformName(p: string): string {
  switch (p.toLowerCase()) {
    case 'windows': return 'Windows';
    case 'macos': return 'macOS';
    case 'linux': return 'Linux';
    case 'android': return 'Android';
    case 'ios': return 'iOS';
    case 'harmonyos': return 'HarmonyOS';
    default: return p;
  }
}

function kindLabel(kind: string): string {
  switch (kind.toLowerCase()) {
    case 'control': return t('qr_kind_control');
    case 'worker': return t('qr_kind_worker');
    case 'mobile': return t('qr_kind_mobile');
    default: return '';
  }
}

function deviceIcon(info: QrScanJs): string {
  const p = info.platform.toLowerCase();
  const k = info.deviceKind.toLowerCase();
  const known = ['windows', 'macos', 'linux', 'android', 'ios', 'harmonyos'].includes(p);
  if (k === 'mobile') {
    return Lucide.smartphone;
  }
  return known ? deviceKindIcon(k.length > 0 ? k : 'worker', p) : COMPUTER_ICON;
}

function accountText(u: UserJs): string {
  if (u.displayName.trim().length === 0 || u.displayName === u.username) {
    return u.username;
  }
  return t('qr_account_format', u.displayName, u.username);
}

class DetailItem {
  label: string;
  value: string;
  mono: boolean;

  constructor(label: string, value: string, mono: boolean) {
    this.label = label;
    this.value = value;
    this.mono = mono;
  }
}

/**
 * 扫码登录确认页（安卓 QrConfirmRoute + QrConfirmScreen）：是哪台设备要登录（设备、系统与版本、应用版本、对方 IP、当前账号），
 * 「确认登录」「取消」；查询中显示进度；出错时显示原因与「重新扫码」。确认 / 取消后提示并返回；离开页面（返回键）等同取消。
 */
@ComponentV2
export struct QrConfirmRoute {
  @Param showBack: boolean = true;
  @Param @Require route: Route;
  @Local h: number = 0;
  private done: boolean = false;
  private offBack: (() => void) | null = null;

  aboutToAppear(): void {
    // 安卓 BackHandler：返回等同取消，确认进行中不能退
    this.offBack = app.nav.onBack(this.route, () => { this.cancel(); return true; });
  }

  aboutToDisappear(): void {
    this.offBack?.();
    this.offBack = null;
    if (this.done) {
      return;
    }
    if (qr.phase === QrPhase.READY) {
      app.showToast(t('qr_cancelled'));
    }
    qr.leave();
  }

  private close(): void {
    if (app.nav.top?.is(RouteName.QR_CONFIRM) ?? false) {
      app.nav.pop();
    }
  }

  private cancel(): void {
    if (qr.phase === QrPhase.APPROVING) {
      return;
    }
    if (qr.phase === QrPhase.READY) {
      app.showToast(t('qr_cancelled'));
    }
    this.done = true;
    qr.leave();
    this.close();
  }

  private approve(): void {
    qr.approve(() => {
      noticeHaptic('haptic.notice.success');
      this.done = true;
      app.showToast(t('qr_approved'));
      this.close();
    });
  }

  private rescan(): void {
    this.done = true;
    qr.leave();
    app.nav.replace(Route.qrScan());
  }

  private rows(info: QrScanJs): DetailItem[] {
    const out: DetailItem[] = [
      new DetailItem(t('qr_field_system'), info.osVersion, false),
      new DetailItem(t('qr_field_app_version'), info.appVersion, true),
      new DetailItem(t('qr_field_ip'), info.ip, true),
    ];
    const u = app.user;
    if (u !== null) {
      out.push(new DetailItem(t('qr_field_account'), accountText(u), false));
    }
    return out.filter((d: DetailItem) => d.value.trim().length > 0);
  }

  @Builder
  detailRow(d: DetailItem, first: boolean) {
    Stack({ alignContent: Alignment.Top }) {
      Row({ space: 16 }) {
        Text(d.label).fontSize(Type.body).fontColor(theme.c.label)
        Text(d.value)
          .fontSize(Type.body)
          .fontColor(theme.c.secondaryLabel)
          .fontFamily(d.mono ? 'monospace' : undefined)
          .textAlign(TextAlign.End)
          .layoutWeight(1)
      }
      .alignItems(VerticalAlign.Top)
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 13, bottom: 13 })
      if (!first) {
        Divider().strokeWidth(0.5).color(theme.c.separator).margin({ left: Metrics.margin })
      }
    }
    .width('100%')
  }

  @Builder
  notice(grantsControl: boolean) {
    Row({ space: 10 }) {
      Icon({ d: grantsControl ? Lucide.shieldUser : Lucide.info, iconSize: 20, color: grantsControl ? theme.c.orange : theme.c.secondaryLabel })
      Text(grantsControl ? t('qr_grants_control') : t('qr_grants_login'))
        .fontSize(Type.subheadline)
        .fontColor(theme.c.label)
        .layoutWeight(1)
      InfoButton({ text: t('qr_confirm_info'), iconSize: 17 })
        .margin({ top: -4, right: -6 })
    }
    .alignItems(VerticalAlign.Top)
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .borderRadius(20)
    .backgroundColor(grantsControl ? withAlpha(theme.c.orange, theme.c.dark ? 0.2 : 0.12) : theme.c.cell)
  }

  @Builder
  details(info: QrScanJs) {
    Column() {
      Stack() {
        Icon({ d: deviceIcon(info), iconSize: 46, color: theme.c.accent })
      }
      .width(88)
      .height(88)
      .borderRadius(24)
      .backgroundColor(withAlpha(theme.c.accent, theme.c.dark ? 0.22 : 0.13))
      .margin({ top: 20 })
      Text(info.deviceName)
        .fontSize(Type.title2)
        .fontWeight(FontWeight.Bold)
        .fontColor(theme.c.label)
        .textAlign(TextAlign.Center)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .padding({ left: 20, right: 20 })
        .margin({ top: 16 })
      Text([kindLabel(info.deviceKind), platformName(info.platform)].filter((s: string) => s.trim().length > 0).join(' · '))
        .fontSize(Type.subheadline)
        .fontColor(theme.c.secondaryLabel)
        .margin({ top: 4 })
      Column() {
        Card({ header: '' }) {
          ForEach(this.rows(info), (d: DetailItem, i: number) => {
            this.detailRow(d, i === 0)
          }, (d: DetailItem) => d.label)
        }
      }
      .width('100%')
      .margin({ top: 4 })
      Column() {
        this.notice(info.grantsControl)
      }
      .width('100%')
      .padding({ left: Metrics.margin, right: Metrics.margin, top: 28 })
      Blank().height(16)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  buttons(approving: boolean) {
    Column({ space: 10 }) {
      IosButton({ text: t('qr_approve'), loading: approving, onTap: () => this.approve() })
      IosButton({ text: t('cancel'), buttonStyle: ButtonStyle.NEUTRAL, active: !approving, onTap: () => this.cancel() })
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 16 })
  }

  @Builder
  request(info: QrScanJs, approving: boolean) {
    // 矮屏（手机横放）按钮跟在内容后面一起滚动，保证先看到设备信息与说明；其余情况按钮固定在底部
    if (this.h >= 560) {
      Column() {
        Scroll() {
          this.details(info)
        }
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
        this.buttons(approving)
      }
      .width('100%')
      .height('100%')
    } else {
      Scroll() {
        Column() {
          this.details(info)
          this.buttons(approving)
        }
        .width('100%')
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
  }

  @Builder
  failed(message: string) {
    Column() {
      Column() {
        CircleGlyph({ icon: Glyphs.exclamation, glyphWeight: Glyphs.exclamationWeight, bgColor: theme.c.red, circleSize: 56, iconScale: 0.5 })
        Text(t('qr_failed_title'))
          .fontSize(Type.title3)
          .fontWeight(FontWeight.Medium)
          .fontColor(theme.c.label)
          .margin({ top: 18 })
        if (message.trim().length > 0) {
          Text(message)
            .fontSize(Type.subheadline)
            .fontColor(theme.c.secondaryLabel)
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
        }
      }
      .layoutWeight(1)
      .width('100%')
      .padding({ left: 32, right: 32 })
      .justifyContent(FlexAlign.Center)
      Column({ space: 10 }) {
        IosButton({ text: t('qr_rescan'), onTap: () => this.rescan() })
        IosButton({ text: t('back'), buttonStyle: ButtonStyle.PLAIN, onTap: () => this.cancel() })
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 8, bottom: 16 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  body() {
    if (qr.phase === QrPhase.CHECKING) {
      Column({ space: 16 }) {
        ActivityIndicator({ indicatorSize: 28 })
        Text(t('qr_checking')).fontSize(Type.subheadline).fontColor(theme.c.secondaryLabel)
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
    } else if ((qr.phase === QrPhase.READY || qr.phase === QrPhase.APPROVING) && qr.info !== null) {
      this.request(qr.info, qr.phase === QrPhase.APPROVING)
    } else if (qr.phase === QrPhase.FAILED) {
      this.failed(qr.problem?.text ?? '')
    }
  }

  build() {
    Column() {
      InlineBar({ title: t('qr_confirm_title'), showBack: true, onBack: () => this.cancel() })
      Stack({ alignContent: Alignment.Top }) {
        Column() {
          this.body()
        }
        .width('100%')
        .height('100%')
        .constraintSize({ maxWidth: 520 })
      }
      .layoutWeight(1)
      .width('100%')
      .onAreaChange((_o: Area, n: Area) => { this.h = Number(n.height); })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(theme.c.groupedBackground)
  }
}
