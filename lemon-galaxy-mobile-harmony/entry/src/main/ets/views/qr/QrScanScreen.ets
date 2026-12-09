import { customScan, scanBarcode, scanCore } from '@kit.ScanKit';
import { abilityAccessCtrl, ApplicationStateChangeCallback } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { app } from '../../model/AppModel';
import { prefs } from '../../model/Prefs';
import { theme, Type } from '../../theme/Theme';
import { Lucide, Glyphs } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { Icon } from '../../components/Icon';
import { GlassButton } from '../../components/Bars';
import { ActivityIndicator, CircleGlyph, IosButton } from '../../components/Controls';
import { permissions, CAMERA } from '../settings/Permissions';

/** 扫码页的相机权限状态（安卓 CameraAccess）。 */
export enum CameraAccess {
  /** 还没结果（系统权限框正显示） */
  PENDING = 0,
  GRANTED = 1,
  DENIED = 2
}

/** 取景框边长：竖屏为宽的 68%，横屏为高的 55%（下方要留出提示文字），最大 280。框略偏上。 */
function frameSide(w: number, h: number): number {
  return Math.min(w > h ? h * 0.55 : Math.min(w, h) * 0.68, 280);
}

function frameTop(w: number, h: number): number {
  return Math.max((h - frameSide(w, h)) / 2 - 32, 72);
}

/**
 * 扫一扫（安卓 QrScanScreen + CameraPreview）：全屏相机 + 取景框 + 玻璃返回键。
 * 相机用 ScanKit 自定义界面扫码（customScan），需要相机权限：打开时申请，被拒绝显示说明和「去设置开启」，回到前台重新检查。
 * 解出文字回调 onDecoded（可能连续多次，调用方自己去重）。message 是临时提示（显示在取景框下方）；
 * lookingUp 时扫到了登录二维码、正在向服务器读取，取景框里转圈。title / hint 默认是扫码登录的文字。
 */
@ComponentV2
export struct QrScanner {
  @Param title: string = '';
  @Param hint: string = '';
  @Param message: string = '';
  @Param lookingUp: boolean = false;
  @Event onBack: () => void = () => {};
  @Event onDecoded: (text: string) => void = (text: string) => {};
  @Local access: CameraAccess = CameraAccess.PENDING;
  @Local cameraError: boolean = false;
  @Local w: number = 0;
  @Local h: number = 0;
  @Local sweep: boolean = false;
  private xc: XComponentController = new XComponentController();
  private surfaceId: string = '';
  private running: boolean = false;
  private foreground: boolean = true;
  private disposed: boolean = false;
  private rescanTimer: number = -1;
  private stateCb: ApplicationStateChangeCallback | null = null;
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));

  aboutToAppear(): void {
    if (permissions.granted(CAMERA)) {
      this.access = CameraAccess.GRANTED;
    } else {
      this.askCamera();
    }
    const ctx = app.context;
    if (ctx !== null) {
      const cb: ApplicationStateChangeCallback = {
        onApplicationForeground: () => this.onForeground(),
        onApplicationBackground: () => this.onBackground()
      };
      try {
        ctx.getApplicationContext().on('applicationStateChange', cb);
        this.stateCb = cb;
      } catch (e) {
        this.stateCb = null;
      }
    }
  }

  aboutToDisappear(): void {
    this.disposed = true;
    const cb = this.stateCb;
    if (cb !== null) {
      try {
        app.context?.getApplicationContext().off('applicationStateChange', cb);
      } catch (e) {
        // 已经注销
      }
    }
    this.stopCamera();
  }

  private askCamera(): void {
    const ctx = app.context;
    if (ctx === null) {
      this.access = CameraAccess.DENIED;
      return;
    }
    abilityAccessCtrl.createAtManager().requestPermissionsFromUser(ctx, [CAMERA]).then((r) => {
      prefs.setCameraAsked(true);
      permissions.refresh();
      this.access = r.authResults.length > 0 && r.authResults[0] === 0 ? CameraAccess.GRANTED : CameraAccess.DENIED;
      this.maybeStart();
    }).catch(() => {
      prefs.setCameraAsked(true);
      this.access = CameraAccess.DENIED;
    });
  }

  private openSettings(): void {
    permissions.request(CAMERA).then((ok: boolean) => {
      if (ok && !this.disposed) {
        this.access = CameraAccess.GRANTED;
        this.maybeStart();
      }
    });
  }

  // 从系统设置回来（或权限在后台被收回）时重新检查
  private onForeground(): void {
    this.foreground = true;
    if (permissions.granted(CAMERA)) {
      this.access = CameraAccess.GRANTED;
      this.maybeStart();
    } else if (this.access === CameraAccess.GRANTED) {
      this.access = CameraAccess.DENIED;
    }
  }

  private onBackground(): void {
    this.foreground = false;
    this.stopCamera();
  }

  /** 预览画面尺寸：按 16:9 盖满整个页面（多出的部分裁掉，画面不变形）。 */
  private previewW(): number {
    if (this.w <= 0 || this.h <= 0) {
      return 0;
    }
    if (this.h >= this.w) {
      return this.h / this.w > 16 / 9 ? this.h * 9 / 16 : this.w;
    }
    return this.w / this.h > 16 / 9 ? this.w : this.h * 16 / 9;
  }

  private previewH(): number {
    if (this.w <= 0 || this.h <= 0) {
      return 0;
    }
    if (this.h >= this.w) {
      return this.h / this.w > 16 / 9 ? this.h : this.w * 16 / 9;
    }
    return this.w / this.h > 16 / 9 ? this.w * 9 / 16 : this.h;
  }

  private maybeStart(): void {
    if (this.running || this.disposed || !this.foreground || this.access !== CameraAccess.GRANTED ||
      this.surfaceId.length === 0 || this.previewW() <= 0) {
      return;
    }
    const opts: scanBarcode.ScanOptions = { scanTypes: [scanCore.ScanType.QR_CODE], enableMultiMode: false, enableAlbum: false };
    try {
      customScan.init(opts);
      const view: customScan.ViewControl = {
        width: this.previewW(),
        height: this.previewH(),
        surfaceId: this.surfaceId
      };
      this.running = true;
      this.cameraError = false;
      customScan.start(view, (err: BusinessError, results: Array<scanBarcode.ScanResult>) => {
        if (!this.running || this.disposed) {
          return;
        }
        if (err) {
          this.cameraError = true;
          return;
        }
        if (results !== undefined && results.length > 0) {
          this.onDecoded(results[0].originalValue);
        }
        // 接着扫（对着同一个码会再次回调，调用方去重）
        clearTimeout(this.rescanTimer);
        this.rescanTimer = setTimeout(() => {
          if (this.running && !this.disposed) {
            try {
              customScan.rescan();
            } catch (e) {
              this.cameraError = true;
            }
          }
        }, 400);
      });
    } catch (e) {
      this.running = false;
      this.cameraError = true;
    }
  }

  private stopCamera(): void {
    clearTimeout(this.rescanTimer);
    if (!this.running) {
      return;
    }
    this.running = false;
    customScan.stop().then(() => customScan.release()).catch(() => {
      customScan.release().catch(() => {});
    });
  }

  /** 尺寸变了（转屏）：按新尺寸重开相机。 */
  private resized(w: number, h: number): void {
    if (Math.abs(w - this.w) < 1 && Math.abs(h - this.h) < 1) {
      return;
    }
    this.w = w;
    this.h = h;
    this.draw();
    if (this.running) {
      this.stopCamera();
      setTimeout(() => this.maybeStart(), 300);
    } else {
      this.maybeStart();
    }
  }

  private roundRect(c: CanvasRenderingContext2D, x: number, y: number, s: number, r: number): void {
    c.beginPath();
    c.moveTo(x + r, y);
    c.arcTo(x + s, y, x + s, y + s, r);
    c.arcTo(x + s, y + s, x, y + s, r);
    c.arcTo(x, y + s, x, y, r);
    c.arcTo(x, y, x + s, y, r);
    c.closePath();
  }

  /** 遮罩（取景框外半透明黑）+ 四角；读取中框里再压暗。 */
  private draw(): void {
    const c = this.canvas;
    const w = this.w;
    const h = this.h;
    if (w <= 0 || h <= 0) {
      return;
    }
    const side = frameSide(w, h);
    const left = (w - side) / 2;
    const top = frameTop(w, h);
    const radius = 28;
    c.clearRect(0, 0, w, h);
    c.globalCompositeOperation = 'source-over';
    c.fillStyle = 'rgba(0,0,0,0.5)';
    c.fillRect(0, 0, w, h);
    c.globalCompositeOperation = 'destination-out';
    this.roundRect(c, left, top, side, radius);
    c.fillStyle = '#000000';
    c.fill();
    c.globalCompositeOperation = 'source-over';
    if (this.lookingUp) {
      this.roundRect(c, left, top, side, radius);
      c.fillStyle = 'rgba(0,0,0,0.55)';
      c.fill();
    }
    const len = 34;
    c.strokeStyle = '#FFFFFF';
    c.lineWidth = 4.5;
    c.lineCap = 'round';
    const corner = (x: number, y: number, dx: number, dy: number) => {
      c.beginPath();
      c.moveTo(x, y + dy * len);
      c.lineTo(x, y + dy * radius);
      c.quadraticCurveTo(x, y, x + dx * radius, y);
      c.lineTo(x + dx * len, y);
      c.stroke();
    };
    corner(left, top, 1, 1);
    corner(left + side, top, -1, 1);
    corner(left, top + side, 1, -1);
    corner(left + side, top + side, -1, -1);
  }

  @Monitor('lookingUp')
  onLookingUp(): void {
    this.draw();
  }

  @Builder
  viewfinder() {
    Stack({ alignContent: Alignment.TopStart }) {
      Canvas(this.canvas)
        .width('100%')
        .height('100%')
        .onReady(() => this.draw())
        .hitTestBehavior(HitTestMode.None)
      if (this.w > 0) {
        if (!this.lookingUp) {
          // 扫描线：取景框里从上到下循环扫
          Row()
            .width(frameSide(this.w, this.h) - 32)
            .height(2)
            .borderRadius(1)
            .linearGradient({
              direction: GradientDirection.Right,
              colors: [['#00000000', 0], [theme.c.accentOnDark, 0.5], ['#00000000', 1]]
            })
            .position({
              x: (this.w - frameSide(this.w, this.h)) / 2 + 16,
              y: frameTop(this.w, this.h) + 16
            })
            .translate({ y: this.sweep ? frameSide(this.w, this.h) - 32 : 0 })
            .animation({ duration: 2200, curve: Curve.Linear, iterations: -1, playMode: PlayMode.Normal })
            .onAppear(() => { this.sweep = true; })
            .onDisAppear(() => { this.sweep = false; })
        } else {
          Stack() {
            ActivityIndicator({ indicatorSize: 30, color: Color.White })
          }
          .width(frameSide(this.w, this.h))
          .height(frameSide(this.w, this.h))
          .position({ x: (this.w - frameSide(this.w, this.h)) / 2, y: frameTop(this.w, this.h) })
        }
        Column({ space: 16 }) {
          Text(this.lookingUp ? t('qr_checking') : (this.hint.length > 0 ? this.hint : t('qr_scan_hint')))
            .fontSize(Type.subheadline)
            .fontColor('#E0FFFFFF')
            .textAlign(TextAlign.Center)
            .constraintSize({ maxWidth: 320 })
          if (this.message.length > 0 || this.cameraError) {
            Row({ space: 10 }) {
              CircleGlyph({ icon: Glyphs.exclamation, glyphWeight: Glyphs.exclamationWeight, bgColor: '#FF4245', circleSize: 20 })
              Text(this.cameraError ? t('qr_camera_failed') : this.message)
                .fontSize(Type.subheadline)
                .fontColor(Color.White)
                .flexShrink(1)
            }
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .constraintSize({ maxWidth: 340 })
            .borderRadius(22)
            .backgroundColor(theme.c.glassDark)
            .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
            .border({ width: 0.8, color: '#47FFFFFF', radius: 22 })
          }
        }
        .width('100%')
        .padding({ left: 32, right: 32 })
        .position({ x: 0, y: frameTop(this.w, this.h) + frameSide(this.w, this.h) + 24 })
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  denied() {
    Column() {
      Icon({ d: Lucide.cameraOff, iconSize: 52, color: '#B3FFFFFF' })
      Text(t('qr_camera_denied_title'))
        .fontSize(Type.title3)
        .fontWeight(FontWeight.Medium)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .margin({ top: 18 })
      Text(t('qr_camera_denied_body'))
        .fontSize(Type.subheadline)
        .fontColor('#BFFFFFFF')
        .textAlign(TextAlign.Center)
        .constraintSize({ maxWidth: 320 })
        .margin({ top: 8 })
      Column() {
        IosButton({ text: t('qr_camera_open_settings'), onTap: () => this.openSettings() })
      }
      .constraintSize({ maxWidth: 280 })
      .width('100%')
      .margin({ top: 26 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 40, right: 40 })
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.access === CameraAccess.GRANTED) {
        Stack() {
          if (this.w > 0) {
            XComponent({ id: 'lg_qr_scan', type: XComponentType.SURFACE, controller: this.xc })
              .width(this.previewW())
              .height(this.previewH())
              .onLoad(() => {
                this.surfaceId = this.xc.getXComponentSurfaceId();
                this.maybeStart();
              })
              .onDestroy(() => {
                this.surfaceId = '';
                this.stopCamera();
              })
          }
        }
        .width('100%')
        .height('100%')
        .clip(true)
        this.viewfinder()
      } else if (this.access === CameraAccess.DENIED) {
        this.denied()
      }
      Stack() {
        Text(this.title.length > 0 ? this.title : t('qr_scan_title'))
          .fontSize(Type.headline)
          .fontWeight(FontWeight.Medium)
          .fontColor(Color.White)
          .maxLines(1)
          .padding({ left: 64, right: 64 })
        Row() {
          GlassButton({
            icon: Glyphs.chevronLeft, weight: Glyphs.chevronLeftWeight, glyphSize: 20, dark: true, tint: Color.White,
            onTap: () => this.onBack()
          })
            .accessibilityText(t('back'))
          Blank()
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Color.Black)
    .onAreaChange((_o: Area, n: Area) => this.resized(Number(n.width), Number(n.height)))
  }
}
