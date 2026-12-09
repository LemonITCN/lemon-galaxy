import { ComponentContent, PromptAction, UIContext } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { theme } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { app } from '../../model/AppModel';
import { Icon } from '../../components/Icon';
import { ActivityIndicator } from '../../components/Controls';
import { formatBytes } from '../../components/Common';
import { voiceInput, VoiceFailure, VoiceFailureKind, VoicePhase } from '../../model/voice/VoiceInput';
import { VoiceText } from '../../model/voice/VoiceText';

/** 深色玻璃上的配色（与远程桌面浮层、安卓 DockColors 一致） */
class Dock {
  static readonly glass: string = '#B8202022';
  static readonly rim: string = '#33FFFFFF';
  static readonly dim: string = '#99FFFFFF';
  static readonly danger: string = '#FF4245';
  static accent(): string {
    return theme.c.accentOnDark;
  }
  static onAccent(): string {
    return theme.c.onAccentOnDark;
  }
}

function haptic(ms: number): void {
  try {
    vibrator.startVibration({ type: 'time', duration: ms }, { id: 0, usage: 'touch' }).catch(() => {});
  } catch (e) {
    // 没有马达
  }
}

/**
 * 按住说话的手势与流程（悬浮话筒与终端语音面板共用，与安卓 VoicePad 的 press / release 一致）：
 * 按下立即有反馈（震动 + 高亮），不等录音、模型加载；第一次用时先申请麦克风权限、下载模型；上滑超过 50vp 松手取消。
 */
@ObservedV2
class VoiceHold {
  /** 手指按在话筒上（权限询问、录音开始之前也算）：立刻高亮 */
  @Trace pressed: boolean = false;
  /** 上滑超过阈值：松手取消 */
  @Trace cancelArmed: boolean = false;
  private startY: number = 0;

  /** onNotice(标题, 说明)：权限、下载、识别失败等提示 */
  press(windowY: number, onNotice: (title: string, detail: string) => void): void {
    this.pressed = true;
    this.cancelArmed = false;
    this.startY = windowY;
    haptic(12);
    if (!voiceInput.micGranted()) {
      voiceInput.requestMic().then((ok: boolean) => {
        if (!ok) {
          onNotice(t('rd_voice_mic_denied'), t('rd_voice_open_settings'));
        }
      });
      return;
    }
    if (!voiceInput.modelReady()) {
      // 第一次用：下模型（进度在气泡里），这一下不录音；下好后提示可以说了
      voiceInput.downloadModel((err: string | null) => {
        if (err === null) {
          onNotice(t('rd_voice_downloaded'), '');
        } else {
          onNotice(t('rd_voice_download_failed'), err);
        }
      });
      return;
    }
    try {
      voiceInput.begin();
    } catch (e) {
      VoiceHold.report(e as Error, onNotice);
    }
  }

  move(windowY: number): void {
    const armed = VoiceText.cancelArmed(windowY - this.startY);
    if (armed !== this.cancelArmed && voiceInput.phase === VoicePhase.LISTENING) {
      this.cancelArmed = armed;
      haptic(8);
    }
  }

  /** 松手：取消或拿整段文字；onText 只在识别出文字时调用 */
  release(onText: (text: string) => void, onEmpty: () => void, onNotice: (title: string, detail: string) => void): void {
    this.pressed = false;
    const cancel = this.cancelArmed;
    this.cancelArmed = false;
    if (voiceInput.phase !== VoicePhase.LISTENING) {
      return;
    }
    if (cancel) {
      voiceInput.cancel();
      return;
    }
    voiceInput.finish().then((text: string) => {
      if (text.length === 0) {
        onEmpty();
      } else {
        haptic(20);
        onText(text);
      }
    }).catch((e: Error) => VoiceHold.report(e, onNotice));
  }

  static report(e: Error, onNotice: (title: string, detail: string) => void): void {
    if (e instanceof VoiceFailure && e.kind === VoiceFailureKind.MIC) {
      onNotice(t('rd_voice_mic_denied'), t('rd_voice_open_settings'));
    } else {
      onNotice(t('rd_voice_failed'), e.message ?? '');
    }
  }
}

/** 按住说话的话筒键：说话时外框随音量放大，上滑变红叉，松手收尾时转圈 */
@ComponentV2
struct MicKey {
  @Param @Require hold: VoiceHold;
  @Param keySize: number = 44;
  @Param radius: number = 15;
  @Param idleBg: ResourceColor = Color.Transparent;
  @Param idleTint: ResourceColor = Color.White;
  @Event onDown: (windowY: number) => void = (y: number) => {};
  @Event onUp: () => void = () => {};

  build() {
    Stack() {
      if (voiceInput.phase === VoicePhase.LISTENING && !this.hold.cancelArmed) {
        Column()
          .width('100%')
          .height('100%')
          .borderRadius(this.radius + 2)
          .border({ width: 2, color: theme.c.alpha(Dock.accent(), 0.55) })
          .scale({ x: 1 + voiceInput.level * 0.25, y: 1 + voiceInput.level * 0.25 })
      }
      Column()
        .width('100%')
        .height('100%')
        .borderRadius(this.radius)
        .backgroundColor(this.hold.cancelArmed ? Dock.danger : (this.lit() ? Dock.accent() : this.idleBg))
      if (voiceInput.phase === VoicePhase.FINISHING) {
        ActivityIndicator({ indicatorSize: 20, color: this.lit() ? Dock.onAccent() : this.idleTint })
      } else if (this.hold.cancelArmed) {
        Icon({ d: Lucide.x, iconSize: 22, weight: 2.2, color: Color.White })
      } else {
        Icon({
          d: Lucide.mic, fillD: Lucide.micFill, iconSize: 22, weight: 2,
          color: this.lit() ? Dock.onAccent() : this.idleTint
        })
      }
    }
    .width('100%')
    .height(this.keySize)
    .accessibilityText(t('rd_voice_hold'))
    .onTouch((e: TouchEvent) => {
      const p = e.changedTouches.length > 0 ? e.changedTouches[0] : (e.touches.length > 0 ? e.touches[0] : undefined);
      if (p === undefined) {
        return;
      }
      if (e.type === TouchType.Down) {
        this.onDown(p.windowY);
      } else if (e.type === TouchType.Move) {
        this.hold.move(p.windowY);
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        this.onUp();
      }
      e.stopPropagation();
    })
  }

  private lit(): boolean {
    return this.hold.pressed || voiceInput.phase === VoicePhase.LISTENING;
  }
}

/** 话筒旁边的气泡：识别中的文字（定下来的白色、还在变的灰色），或下载 / 加载模型的进度 */
@ComponentV2
export struct VoiceBubble {
  @Param cancelArmed: boolean = false;
  /** 深色玻璃（悬浮话筒）还是跟随主题（终端面板） */
  @Param glass: boolean = true;

  build() {
    Column({ space: 6 }) {
      if (voiceInput.downloading) {
        Text(t('rd_voice_downloading', this.pct(),
          formatBytes(voiceInput.downloadDone) + ' / ' + formatBytes(voiceInput.downloadTotal)))
          .fontSize(15)
          .fontColor(this.fg(0.85))
        Stack({ alignContent: Alignment.Start }) {
          Column().width(this.pct() + '%').height(3).backgroundColor(this.accent())
        }
        .width('100%')
        .height(3)
        .borderRadius(1.5)
        .clip(true)
        .backgroundColor(this.fg(0.15))
      } else if (voiceInput.text.length === 0) {
        Text(voiceInput.loading ? t('rd_voice_preparing')
          : (voiceInput.phase === VoicePhase.FINISHING ? t('rd_voice_recognizing') : t('rd_voice_listening')))
          .fontSize(15)
          .fontColor(this.fg(0.6))
      } else {
        Text() {
          Span(voiceInput.finalized).fontColor(this.fg(1))
          Span(this.gap()).fontColor(this.fg(1))
          Span(voiceInput.partial).fontColor(this.fg(0.6))
        }
        .fontSize(17)
        .maxLines(6)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (voiceInput.phase === VoicePhase.LISTENING) {
        Text(this.cancelArmed ? t('rd_voice_release_cancel') : t('rd_voice_release_done'))
          .fontSize(12)
          .fontColor(this.cancelArmed ? Dock.danger : (this.glass ? Dock.dim : theme.c.secondaryLabel))
      }
    }
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .borderRadius(16)
    .backgroundColor(this.glass ? Dock.glass : theme.c.sheetCell)
    .backgroundBlurStyle(this.glass ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE, { colorMode: ThemeColorMode.DARK })
    .border({ width: this.glass ? 0.5 : 0, color: Dock.rim })
  }

  private fg(a: number): string {
    return this.glass ? theme.c.alpha('#FFFFFF', a) : theme.c.alpha(theme.c.label, a);
  }

  private accent(): string {
    return this.glass ? Dock.accent() : theme.c.accent;
  }

  private pct(): number {
    const total = voiceInput.downloadTotal;
    return total > 0 ? Math.floor(voiceInput.downloadDone * 100 / total) : 0;
  }

  /** 定下来的与还在变的之间要不要补空格（英文单词之间） */
  private gap(): string {
    const f = voiceInput.finalized;
    const p = voiceInput.partial;
    if (f.length === 0 || p.length === 0) {
      return '';
    }
    const joined = VoiceText.join(f, p);
    return joined.substring(f.length, joined.length - p.length);
  }
}

/** 确认卡片：可编辑的识别结果，「取消」丢掉、「发送」交出去 */
@ComponentV2
struct DraftCard {
  @Param @Require text: string;
  @Param glass: boolean = true;
  @Event onChange: (v: string) => void = (v: string) => {};
  @Event onCancel: () => void = () => {};
  @Event onSend: () => void = () => {};

  build() {
    Column({ space: 10 }) {
      TextArea({ text: this.text })
        .fontSize(17)
        .fontColor(this.glass ? Color.White : theme.c.label)
        .caretColor(this.glass ? Dock.accent() : theme.c.accent)
        .backgroundColor(this.glass ? '#14FFFFFF' : theme.c.tertiaryFill)
        .borderRadius(12)
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .constraintSize({ minHeight: 64, maxHeight: 120 })
        .accessibilityText(t('rd_voice_draft'))
        .onChange((v: string) => this.onChange(v))
      Row() {
        Text(t('cancel'))
          .fontSize(15)
          .fontColor(this.glass ? Color.White : theme.c.label)
          .height(36)
          .padding({ left: 16, right: 16 })
          .borderRadius(18)
          .backgroundColor(this.glass ? '#1FFFFFFF' : theme.c.tertiaryFill)
          .onClick(() => this.onCancel())
        Blank()
        Text(t('rd_voice_send'))
          .fontSize(15)
          .fontWeight(600)
          .fontColor(this.glass ? Dock.onAccent() : theme.c.onAccent)
          .height(36)
          .padding({ left: 22, right: 22 })
          .borderRadius(18)
          .backgroundColor(theme.c.alpha(this.glass ? Dock.accent() : theme.c.accent, this.text.trim().length === 0 ? 0.4 : 1))
          .enabled(this.text.trim().length > 0)
          .onClick(() => this.onSend())
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(20)
    .backgroundColor(this.glass ? Dock.glass : theme.c.sheetCell)
    .backgroundBlurStyle(this.glass ? BlurStyle.COMPONENT_THICK : BlurStyle.NONE, { colorMode: ThemeColorMode.DARK })
    .border({ width: this.glass ? 0.5 : 0, color: Dock.rim })
  }
}

const PAD_W = 52;
const HANDLE_H = 26;
const KEY_H = 56;
const PAD_H = HANDLE_H + KEY_H + 8;

/**
 * 远程桌面的悬浮语音输入（与安卓 / iOS 的 VoicePad 一致）：不弹系统键盘也能往被控机打字。
 * 常驻一个悬浮话筒（竖条，上面把手拖动换位置，整块区域都能放），按住话筒说话（本机识别），上滑取消。
 * 识别结果先进区域上方的确认卡片，可以改字、再按住话筒接着说，点「发送」才交给 onSend。
 *
 * 铺满父容器（areaW × areaH，单位 vp）叠在画面上；空白处不拦触摸（hitTestBehavior Transparent）。
 * fx / fy：竖条左上角在区域里的比例位置（安卓默认 1、0.8）；拖完把手调 onMoved(fx, fy)，由调用方存设置。
 * 显示时预加载模型、消失时释放（约 200 MB）。
 */
@ComponentV2
export struct VoicePad {
  @Param fx: number = 1;
  @Param fy: number = 0.8;
  @Param @Require areaW: number;
  @Param @Require areaH: number;
  /** 截图用：打开时就显示这段待确认的文字 */
  @Param initialDraft: string | null = null;
  @Event onMoved: (fx: number, fy: number) => void = (x: number, y: number) => {};
  /** 点「发送」：把这段文字输入到被控机（Text 事件） */
  @Event onSend: (text: string) => void = (s: string) => {};
  /** 提示（标题、说明，说明可能为空），安卓 onNotice */
  @Event onNotice: (title: string, detail: string) => void = (a: string, b: string) => {};
  @Local pos: number[] = [1, 0.8];
  @Local draft: string | null = null;
  @Local hold: VoiceHold = new VoiceHold();
  private dragStart: number[] = [0, 0];

  aboutToAppear(): void {
    this.pos = [this.fx, this.fy];
    this.draft = this.initialDraft;
    voiceInput.preload();
  }

  aboutToDisappear(): void {
    voiceInput.release();
  }

  private maxX(): number {
    return Math.max(0, this.areaW - PAD_W);
  }

  private maxY(): number {
    return Math.max(0, this.areaH - PAD_H);
  }

  private press(windowY: number): void {
    // 说话前收起编辑键盘，免得挡住画面
    this.getUIContext().getFocusController().clearFocus();
    this.hold.press(windowY, (a: string, b: string) => this.onNotice(a, b));
  }

  private release(): void {
    this.hold.release(
      (text: string) => {
        // 卡片已经打开：接在后面
        this.draft = VoiceText.appendDraft(this.draft, text);
      },
      () => {
        if (this.draft === null) {
          this.onNotice(t('rd_voice_empty'), '');
        }
      },
      (a: string, b: string) => this.onNotice(a, b));
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (this.showBubble()) {
        VoiceBubble({ cancelArmed: this.hold.cancelArmed, glass: true })
          .width(this.bubbleW())
          .position({ x: this.bubbleX(), y: this.pos[1] * this.maxY() })
      }
      Column() {
        Stack() {
          Icon({ d: Lucide.gripHorizontal, iconSize: 18, color: Dock.dim })
        }
        .width('100%')
        .height(HANDLE_H)
        .accessibilityText(t('rd_voice_pad_move'))
        .gesture(
          PanGesture({ distance: 1 })
            .onActionStart(() => {
              this.dragStart = [this.pos[0], this.pos[1]];
            })
            .onActionUpdate((e: GestureEvent) => {
              const mx = this.maxX();
              const my = this.maxY();
              const nx = mx > 0 ? Math.min(mx, Math.max(0, this.dragStart[0] * mx + e.offsetX)) / mx : 0;
              const ny = my > 0 ? Math.min(my, Math.max(0, this.dragStart[1] * my + e.offsetY)) / my : 0;
              this.pos = [nx, ny];
            })
            .onActionEnd(() => this.onMoved(this.pos[0], this.pos[1]))
            .onActionCancel(() => this.onMoved(this.pos[0], this.pos[1]))
        )
        MicKey({
          hold: this.hold,
          keySize: KEY_H,
          onDown: (y: number) => this.press(y),
          onUp: () => this.release()
        })
          .padding(4)
      }
      .width(PAD_W)
      .height(PAD_H)
      .borderRadius(20)
      .backgroundColor(Dock.glass)
      .backgroundBlurStyle(BlurStyle.COMPONENT_THICK, { colorMode: ThemeColorMode.DARK })
      .border({ width: 0.5, color: Dock.rim })
      .position({ x: this.pos[0] * this.maxX(), y: this.pos[1] * this.maxY() })

      if (this.draft !== null) {
        Row() {
          DraftCard({
            text: this.draft,
            glass: true,
            onChange: (v: string) => { this.draft = v; },
            onCancel: () => {
              this.getUIContext().getFocusController().clearFocus();
              this.draft = null;
            },
            onSend: () => {
              const d = this.draft;
              if (d !== null && d.trim().length > 0) {
                this.getUIContext().getFocusController().clearFocus();
                this.draft = null;
                this.onSend(d);
                haptic(12);
              }
            }
          })
            .constraintSize({ maxWidth: 440 })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ left: 12, right: 12 })
        .position({ x: 0, y: 12 })
        .hitTestBehavior(HitTestMode.Transparent)
      }
    }
    .width(this.areaW)
    .height(this.areaH)
    .hitTestBehavior(HitTestMode.Transparent)
  }

  private showBubble(): boolean {
    return voiceInput.phase !== VoicePhase.IDLE || voiceInput.downloading || (this.hold.pressed && voiceInput.loading);
  }

  /** 宽 280，放不下时缩到话筒以外的宽度（至少 120） */
  private bubbleW(): number {
    return Math.min(280, Math.max(120, this.areaW - PAD_W - 20));
  }

  /** 气泡放在话筒靠区域中间的一侧，与话筒顶部对齐 */
  private bubbleX(): number {
    const x = this.pos[0] * this.maxX();
    if (this.pos[0] < 0.5) {
      return x + PAD_W + 10;
    }
    return Math.max(0, x - 10 - this.bubbleW());
  }
}

// ---------------- 终端：弹出式语音面板 ----------------

/**
 * 终端用的语音面板（弹在底部）：按住话筒说话，结果进可编辑的文字框，可再按住接着说，点「发送」交给 onText 后关闭。
 * 提示（没权限、下载失败等）显示在面板里。一般不直接用，调 openVoiceSheet()。
 */
@ComponentV2
export struct VoiceSheet {
  @Event onText: (text: string) => void = (s: string) => {};
  @Event onClose: () => void = () => {};
  @Local draft: string = '';
  @Local notice: string = '';
  @Local hold: VoiceHold = new VoiceHold();

  aboutToAppear(): void {
    voiceInput.preload();
  }

  aboutToDisappear(): void {
    if (voiceInput.phase !== VoicePhase.IDLE) {
      voiceInput.cancel();
    }
    voiceInput.release();
  }

  private setNotice(a: string, b: string): void {
    this.notice = b.length > 0 ? a + '：' + b : a;
  }

  build() {
    Column({ space: 14 }) {
      Row() {
        Text(t('terminal_voice'))
          .fontSize(17)
          .fontWeight(600)
          .fontColor(theme.c.label)
        Blank()
        Stack() {
          Icon({ d: Lucide.x, iconSize: 16, weight: 2.4, color: theme.c.secondaryLabel })
        }
        .width(30)
        .height(30)
        .borderRadius(15)
        .backgroundColor(theme.c.tertiaryFill)
        .accessibilityText(t('cancel'))
        .onClick(() => this.onClose())
      }
      .width('100%')

      if (this.showBubble()) {
        VoiceBubble({ cancelArmed: this.hold.cancelArmed, glass: false })
          .width('100%')
      } else if (this.draft.length > 0) {
        DraftCard({
          text: this.draft,
          glass: false,
          onChange: (v: string) => { this.draft = v; },
          onCancel: () => this.onClose(),
          onSend: () => {
            const d = this.draft;
            if (d.trim().length > 0) {
              this.onText(d);
              this.onClose();
            }
          }
        })
      } else if (this.notice.length > 0) {
        Text(this.notice)
          .fontSize(13)
          .fontColor(theme.c.secondaryLabel)
          .width('100%')
          .textAlign(TextAlign.Center)
      }

      Column({ space: 8 }) {
        MicKey({
          hold: this.hold,
          keySize: 72,
          radius: 36,
          idleBg: theme.c.accent,
          idleTint: theme.c.onAccent,
          onDown: (y: number) => {
            this.notice = '';
            this.hold.press(y, (a: string, b: string) => this.setNotice(a, b));
          },
          onUp: () => this.hold.release(
            (text: string) => { this.draft = VoiceText.appendDraft(this.draft, text); },
            () => {
              if (this.draft.length === 0) {
                this.setNotice(t('rd_voice_empty'), '');
              }
            },
            (a: string, b: string) => this.setNotice(a, b))
        })
          .width(72)
        Text(voiceInput.phase === VoicePhase.LISTENING ? '' : t('rd_voice_hold'))
          .fontSize(12)
          .fontColor(theme.c.secondaryLabel)
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 20 })
    .borderRadius(24)
    .backgroundColor(theme.c.sheetBackground)
  }

  private showBubble(): boolean {
    return voiceInput.phase !== VoicePhase.IDLE || voiceInput.downloading || (this.hold.pressed && voiceInput.loading);
  }
}

class VoiceSheetArgs {
  onText: (text: string) => void;
  onClose: () => void;

  constructor(onText: (text: string) => void, onClose: () => void) {
    this.onText = onText;
    this.onClose = onClose;
  }
}

@Builder
function voiceSheetBuilder(a: VoiceSheetArgs) {
  Column() {
    VoiceSheet({ onText: a.onText, onClose: a.onClose })
  }
  .width('100%')
  .padding({ left: 8, right: 8, bottom: 8 })
  .constraintSize({ maxWidth: 480 })
}

/**
 * 弹出语音面板（终端用）：识别结果点「发送」后交给 onText。uiContext 不传时用主窗口的。
 * 不支持语音输入（voiceInput.supported() 为假）时什么都不做。
 */
export function openVoiceSheet(onText: (text: string) => void, uiContext?: UIContext): void {
  if (!voiceInput.supported()) {
    return;
  }
  let ctx: UIContext | undefined = uiContext;
  if (ctx === undefined) {
    const w = app.window;
    if (w === null) {
      return;
    }
    ctx = w.getUIContext();
  }
  const ui: UIContext = ctx;
  const prompt: PromptAction = ui.getPromptAction();
  let content: ComponentContent<VoiceSheetArgs> | null = null;
  let closed = false;
  const close = () => {
    if (closed || content === null) {
      return;
    }
    closed = true;
    const c = content;
    prompt.closeCustomDialog(c).finally(() => c.dispose());
  };
  content = new ComponentContent(ui, wrapBuilder(voiceSheetBuilder), new VoiceSheetArgs(onText, close));
  prompt.openCustomDialog(content, {
    alignment: DialogAlignment.Bottom,
    autoCancel: true,
    maskColor: theme.c.scrim,
    onWillDismiss: (a: DismissDialogAction) => close()
  }).catch(() => {
    closed = true;
  });
}
