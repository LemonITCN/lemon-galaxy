/**
 * 语音输入里与界面、引擎无关的纯逻辑（与安卓 app/voice/VoiceText.kt 一致）：
 * 识别结果分段拼接、确认卡片追加、上滑取消的判定。识别 worker 与界面都用。
 */
export class VoiceText {
  /** 上滑超过这么多 vp 后松手算取消（与 iOS 的 50pt、安卓 50dp 一致） */
  static readonly CANCEL_SLIDE_VP: number = 50;

  /** 手指从按下处往上移了 dyVp（向上为负）时是否进入「松开取消」 */
  static cancelArmed(dyVp: number): boolean {
    return dyVp < -VoiceText.CANCEL_SLIDE_VP;
  }

  /** 一段识别结果整理一下：去掉首尾空白，连续空白合成一个，全角标点、汉字两侧的空白去掉（模型在「，」后面带空格） */
  static clean(raw: string): string {
    return raw.trim()
      .replace(new RegExp('\\s+', 'g'), ' ')
      .replace(new RegExp('([，。？！、；：）」』])\\s+', 'g'), '$1')
      .replace(new RegExp('\\s+(?=[，。？！、；：（「『])', 'g'), '');
  }

  /** 两段接起来：两边紧挨着的都是拉丁字母或数字（英文单词）时中间补一个空格，中文、标点不补 */
  static join(a: string, b: string): string {
    const x = a.trimEnd();
    const y = b.trimStart();
    if (x.length === 0) {
      return y;
    }
    if (y.length === 0) {
      return x;
    }
    const l = x.charAt(x.length - 1);
    const r = y.charAt(0);
    const space = (VoiceText.isLatin(l) || ',.!?;:'.includes(l)) && VoiceText.isLatin(r);
    return space ? x + ' ' + y : x + y;
  }

  /** 确认卡片开着时再说一段：接在后面 */
  static appendDraft(draft: string | null, text: string): string {
    return VoiceText.join(draft ?? '', text);
  }

  private static isLatin(c: string): boolean {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9');
  }
}

/**
 * 一次按住说话期间的文字：已经定下来的（端点检测切出的整句）+ 还在变的尾巴。
 * 只在识别 worker 里用。
 */
export class VoiceTranscript {
  finalized: string = '';
  partial: string = '';

  get text(): string {
    return VoiceText.join(this.finalized, this.partial);
  }

  /** 当前这句的识别中结果（每次解码后整句覆盖） */
  onPartial(t: string): void {
    this.partial = VoiceText.clean(t);
  }

  /** 端点（停顿）：这一句定下来，接到前面 */
  onEndpoint(t: string): void {
    this.finalized = VoiceText.join(this.finalized, VoiceText.clean(t));
    this.partial = '';
  }

  reset(): void {
    this.finalized = '';
    this.partial = '';
  }
}

/** 主线程与识别 worker 之间的消息（JSON 可序列化的普通对象） */
export class VoiceMsg {
  /** load / start / audio / finish / cancel / release（发往 worker）；loading / text / final / error（发回主线程） */
  type: string = '';
  /** 第几次按住说话（旧会话的消息直接丢掉） */
  id: number = 0;
  /** load：模型目录 */
  dir: string = '';
  /** audio：16 kHz 单声道 S16LE 原始字节 */
  pcm: ArrayBuffer | null = null;
  /** loading：是否正在加载模型 */
  on: boolean = false;
  /** text：已经定下的；final：整段结果 */
  finalized: string = '';
  /** text：还在变的尾巴 */
  partial: string = '';
  /** error：错误信息 */
  message: string = '';
}
