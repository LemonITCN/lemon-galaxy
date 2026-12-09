import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { ErrorEvent, MessageEvents, worker } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { app } from '../AppModel';
import { prefs } from '../Prefs';
import { MicCapture } from './MicCapture';
import { VoiceMsg, VoiceText } from './VoiceText';

const TAG = 'VoiceInput';
const MIC: Permissions = 'ohos.permission.MICROPHONE';

export enum VoicePhase {
  IDLE = 0,
  LISTENING = 1,
  FINISHING = 2
}

export enum VoiceFailureKind {
  /** 没有麦克风权限 */
  MIC = 0,
  /** 模型还没下载 */
  MODEL = 1,
  /** 录音失败 */
  AUDIO = 2,
  /** 识别器失败 */
  RECOGNIZER = 3
}

/** 语音输入失败（与安卓 VoiceInputController.Failure 一致） */
export class VoiceFailure extends Error {
  kind: VoiceFailureKind;

  constructor(kind: VoiceFailureKind, message: string) {
    super(message);
    this.kind = kind;
  }
}

interface DownloadEvent {
  type: string;
  done?: number;
  total?: number;
  error?: string | null;
}

/** 一次按住说话 */
class Session {
  id: number;
  capture: MicCapture = new MicCapture();
  /** 已经让 worker 收尾（松手、或录音中途失败） */
  finishing: boolean = false;
  cancelled: boolean = false;
  recordError: string = '';
  settled: boolean = false;
  result: Promise<string>;
  private resolveFn: (t: string) => void = () => {};
  private rejectFn: (e: VoiceFailure) => void = () => {};

  constructor(id: number) {
    this.id = id;
    this.result = new Promise<string>((resolve, reject) => {
      this.resolveFn = resolve;
      this.rejectFn = reject;
    });
    // 没人等结果时（取消、出错）不报未处理的拒绝
    this.result.catch(() => {});
  }

  resolve(t: string): void {
    if (!this.settled) {
      this.settled = true;
      this.resolveFn(t);
    }
  }

  reject(e: VoiceFailure): void {
    if (!this.settled) {
      this.settled = true;
      this.rejectFn(e);
    }
  }
}

/**
 * 语音输入：全部在本机识别（sherpa-onnx 流式中英文模型，自带标点），不经过任何云接口、不收费。
 * 与安卓 VoiceInputController 同一套流程：模型约 170 MB，第一次用时由内核下载（先自己的服务器、再官网，逐个文件核对 SHA-256），
 * 放在 filesDir/voice-models/<模型 ID>。
 *
 * 用法：按下 begin()（立刻开始录音；识别器还没加载好时声音先排队，加载完按顺序补上），
 * 松手 finish() 拿整段文字，上滑 cancel() 丢掉。界面读 phase、finalized、partial、level、loading、download* 等状态。
 *
 * 线程：话筒回调在主线程（只攒块、算音量）→ 识别 worker（加载模型、喂声音、解码，见 VoiceWorker.ets）→ 消息回主线程更新状态。
 */
@ObservedV2
export class VoiceInputController {
  @Trace phase: VoicePhase = VoicePhase.IDLE;
  /** 已经定下来的文字（停顿切出的整句） */
  @Trace finalized: string = '';
  /** 还在变的尾巴 */
  @Trace partial: string = '';
  /** 输入音量 0～1（话筒外框随它放大） */
  @Trace level: number = 0;
  /** 正在加载模型到内存（第一次按住说话、或刚下载完） */
  @Trace loading: boolean = false;
  /** 正在下载模型 */
  @Trace downloading: boolean = false;
  @Trace downloadDone: number = 0;
  @Trace downloadTotal: number = 0;

  private worker: worker.ThreadWorker | null = null;
  private session: Session | null = null;
  private nextId: number = 1;
  private downloadWaiters: ((err: string | null) => void)[] = [];
  private supportedCache: boolean | null = null;

  get text(): string {
    return VoiceText.join(this.finalized, this.partial);
  }

  /** 这台设备能不能用语音输入（识别库只打了 arm64-v8a；内核没起来时下不了模型）。不支持时界面不显示话筒。 */
  supported(): boolean {
    if (app.client === null || app.context === null) {
      return false;
    }
    if (this.supportedCache === null) {
      let ok = false;
      try {
        ok = deviceInfo.abiList.split(',').map((s: string) => s.trim()).includes('arm64-v8a');
      } catch (e) {
        ok = false;
      }
      this.supportedCache = ok;
    }
    return this.supportedCache;
  }

  modelDir(): string {
    const ctx = app.context;
    const c = app.client;
    if (ctx === null || c === null) {
      return '';
    }
    return ctx.filesDir + '/voice-models/' + c.voiceModelId();
  }

  modelSize(): number {
    const c = app.client;
    return c === null ? 0 : c.voiceModelSize();
  }

  // ---------------- 权限 ----------------

  micGranted(): boolean {
    const ctx = app.context;
    if (ctx === null) {
      return false;
    }
    try {
      const st = abilityAccessCtrl.createAtManager().checkAccessTokenSync(ctx.applicationInfo.accessTokenId, MIC);
      return st === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
    } catch (e) {
      return false;
    }
  }

  /** 申请麦克风权限；之前拒绝过（系统不再弹框）时改弹系统的权限设置框。返回最终是否允许。 */
  async requestMic(): Promise<boolean> {
    const ctx: common.UIAbilityContext | null = app.context;
    if (ctx === null) {
      return false;
    }
    const at = abilityAccessCtrl.createAtManager();
    try {
      const r = await at.requestPermissionsFromUser(ctx, [MIC]);
      // 设置 - 系统权限页据此区分「可直接申请」与「只能去设置里开」（安卓 onMicAsked）
      prefs.setMicAsked(true);
      if (r.authResults.length > 0 && r.authResults[0] === 0) {
        return true;
      }
      // 用户之前拒绝过：系统不弹框直接返回拒绝（dialogShownResults 为 false），再走一次设置框
      const shown = r.dialogShownResults !== undefined && r.dialogShownResults.length > 0 && r.dialogShownResults[0];
      if (!shown) {
        const s = await at.requestPermissionOnSetting(ctx, [MIC]);
        return s.length > 0 && s[0] === abilityAccessCtrl.GrantStatus.PERMISSION_GRANTED;
      }
      return false;
    } catch (e) {
      hilog.warn(0x4c47, TAG, 'request mic failed');
      return this.micGranted();
    }
  }

  modelReady(): boolean {
    const c = app.client;
    const dir = this.modelDir();
    if (c === null || dir.length === 0) {
      return false;
    }
    try {
      return c.voiceModelReady(dir);
    } catch (e) {
      return false;
    }
  }

  // ---------------- 模型 ----------------

  /** 下载模型（已在下就只登记回调）；onDone 的参数为错误信息，成功为 null。 */
  downloadModel(onDone: (err: string | null) => void): void {
    if (this.modelReady()) {
      onDone(null);
      return;
    }
    this.downloadWaiters.push(onDone);
    if (this.downloading) {
      return;
    }
    const c = app.client;
    const dir = this.modelDir();
    if (c === null || dir.length === 0) {
      this.finishDownload('no storage');
      return;
    }
    this.downloading = true;
    this.downloadDone = 0;
    this.downloadTotal = this.modelSize();
    try {
      c.downloadVoiceModel(dir, (json: string) => {
        let ev: DownloadEvent;
        try {
          ev = JSON.parse(json) as DownloadEvent;
        } catch (e) {
          return;
        }
        if (ev.type === 'progress') {
          if (this.downloading) {
            this.downloadDone = ev.done ?? 0;
            this.downloadTotal = ev.total ?? this.downloadTotal;
          }
        } else if (ev.type === 'finished') {
          this.finishDownload(ev.error ?? null);
        }
      });
    } catch (e) {
      this.finishDownload(e instanceof Error ? e.message : String(e));
    }
  }

  private finishDownload(error: string | null): void {
    this.downloading = false;
    const w = this.downloadWaiters;
    this.downloadWaiters = [];
    for (const f of w) {
      f(error);
    }
    if (error === null) {
      this.preload();
    }
  }

  /** 话筒显示时预先把模型加载进内存，第一次按住说话不用等（模型还没下就什么都不做）。 */
  preload(): void {
    if (!this.supported() || !this.modelReady()) {
      return;
    }
    const m = new VoiceMsg();
    m.type = 'load';
    m.dir = this.modelDir();
    this.post(m);
  }

  /** 离开语音输入后释放模型占的内存（约 200 MB）：整个 worker 结束掉，下次再加载 */
  release(): void {
    if (this.phase !== VoicePhase.IDLE || this.worker === null) {
      return;
    }
    const w = this.worker;
    this.worker = null;
    this.loading = false;
    try {
      w.terminate();
    } catch (e) {
      // 已结束
    }
  }

  // ---------------- 按住说话 ----------------

  /** 按下：开始录音、让 worker 准备识别器。没有权限或模型时抛 VoiceFailure（调用方先检查、先申请）。 */
  begin(): void {
    if (this.phase !== VoicePhase.IDLE) {
      return;
    }
    if (!this.micGranted()) {
      throw new VoiceFailure(VoiceFailureKind.MIC, 'mic');
    }
    if (!this.modelReady()) {
      throw new VoiceFailure(VoiceFailureKind.MODEL, 'model');
    }
    this.finalized = '';
    this.partial = '';
    this.level = 0;
    const s = new Session(this.nextId++);
    this.session = s;
    this.phase = VoicePhase.LISTENING;
    const start = new VoiceMsg();
    start.type = 'start';
    start.id = s.id;
    start.dir = this.modelDir();
    this.post(start);
    s.capture.start((pcm: ArrayBuffer, level: number) => {
      if (this.session !== s || s.finishing) {
        return;
      }
      this.level = level;
      this.postAudio(s, pcm);
    }).catch((e: Error) => {
      if (s.finishing) {
        return;
      }
      hilog.warn(0x4c47, TAG, 'record failed: %{public}s', e.message);
      s.recordError = e.message ?? 'record failed';
      // 录不了音：让 worker 收尾，已经识别出的照常给出
      this.endCapture(s);
    });
  }

  /** 松手：停止录音，等识别器把最后一段定下来，返回整段文字（已整理）。 */
  async finish(): Promise<string> {
    const s = this.session;
    if (s === null || this.phase !== VoicePhase.LISTENING) {
      return '';
    }
    this.phase = VoicePhase.FINISHING;
    this.endCapture(s);
    try {
      return await s.result;
    } finally {
      this.reset(s);
    }
  }

  /** 上滑取消：丢掉这段 */
  cancel(): void {
    const s = this.session;
    if (s === null || this.phase === VoicePhase.IDLE) {
      return;
    }
    this.phase = VoicePhase.FINISHING;
    s.cancelled = true;
    s.finishing = true;
    s.capture.stop();
    const m = new VoiceMsg();
    m.type = 'cancel';
    m.id = s.id;
    this.post(m);
    s.resolve('');
    this.reset(s);
  }

  /** 停止录音（尾巴送进去）并让 worker 补静音、出最后结果 */
  private endCapture(s: Session): void {
    if (s.finishing) {
      return;
    }
    s.finishing = true;
    s.capture.stop((tail: ArrayBuffer) => this.postAudio(s, tail)).finally(() => {
      if (s.cancelled) {
        return;
      }
      const m = new VoiceMsg();
      m.type = 'finish';
      m.id = s.id;
      this.post(m);
    });
  }

  private postAudio(s: Session, pcm: ArrayBuffer): void {
    if (pcm.byteLength === 0) {
      return;
    }
    const m = new VoiceMsg();
    m.type = 'audio';
    m.id = s.id;
    m.pcm = pcm;
    this.post(m, [pcm]);
  }

  private reset(s: Session): void {
    if (this.session !== s) {
      return;
    }
    this.session = null;
    this.phase = VoicePhase.IDLE;
    this.level = 0;
    this.finalized = '';
    this.partial = '';
  }

  // ---------------- worker ----------------

  private post(m: VoiceMsg, transfer?: ArrayBuffer[]): void {
    const w = this.ensureWorker();
    if (w === null) {
      const s = this.session;
      if (s !== null) {
        s.capture.stop();
        s.reject(new VoiceFailure(VoiceFailureKind.RECOGNIZER, 'worker'));
      }
      return;
    }
    if (transfer !== undefined) {
      w.postMessage(m, transfer);
    } else {
      w.postMessage(m);
    }
  }

  private ensureWorker(): worker.ThreadWorker | null {
    if (this.worker !== null) {
      return this.worker;
    }
    try {
      const w = new worker.ThreadWorker('entry/ets/model/voice/VoiceWorker.ets');
      w.onmessage = (e: MessageEvents) => this.onWorker(e.data as VoiceMsg);
      w.onerror = (e: ErrorEvent) => this.onWorkerCrash(w, e.message);
      this.worker = w;
      return w;
    } catch (e) {
      hilog.error(0x4c47, TAG, 'worker start failed');
      return null;
    }
  }

  /** worker 自己挂了（比如识别库加载失败）：这次报错，下次重开 */
  private onWorkerCrash(w: worker.ThreadWorker, message: string): void {
    hilog.error(0x4c47, TAG, 'worker error: %{public}s', message);
    if (this.worker === w) {
      this.worker = null;
      this.loading = false;
      try {
        w.terminate();
      } catch (e) {
        // 已结束
      }
    }
    const s = this.session;
    if (s !== null) {
      s.capture.stop();
      s.reject(new VoiceFailure(VoiceFailureKind.RECOGNIZER, message));
      if (this.phase === VoicePhase.LISTENING) {
        // 还按着：松手时 finish() 拿到错误；先把录音停掉
        s.finishing = true;
      }
    }
  }

  private onWorker(m: VoiceMsg): void {
    if (m.type === 'loading') {
      this.loading = m.on;
      return;
    }
    const s = this.session;
    if (s === null || s.id !== m.id) {
      return;
    }
    switch (m.type) {
      case 'text':
        if (!s.cancelled) {
          this.finalized = m.finalized;
          this.partial = m.partial;
        }
        break;
      case 'final': {
        const text = m.finalized;
        this.finalized = text;
        this.partial = '';
        if (text.length === 0 && s.recordError.length > 0) {
          s.reject(new VoiceFailure(VoiceFailureKind.AUDIO, s.recordError));
        } else {
          s.resolve(text);
        }
        break;
      }
      case 'error':
        hilog.warn(0x4c47, TAG, 'recognizer failed: %{public}s', m.message);
        // 录音可能还在：停下
        s.capture.stop();
        s.finishing = true;
        s.reject(new VoiceFailure(m.message === 'model' ? VoiceFailureKind.MODEL : VoiceFailureKind.RECOGNIZER, m.message));
        break;
      default:
        break;
    }
  }
}

/** 全应用共用一个（终端与远程桌面都用它；模型只加载一份） */
export const voiceInput: VoiceInputController = new VoiceInputController();
