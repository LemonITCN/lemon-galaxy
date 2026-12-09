import { ErrorEvent, MessageEvents, ThreadWorkerGlobalScope, worker } from '@kit.ArkTS';
import { OnlineRecognizer, OnlineRecognizerConfig, OnlineStream } from 'sherpa_onnx';
import { VoiceMsg, VoiceTranscript } from './VoiceText';

/**
 * 语音识别 worker（与安卓 SherpaEngine + VoiceInputController 的识别线程一致）：
 * sherpa-onnx 流式 transducer（X-ASR 中英文 480 ms int8，自带标点；文件清单与 SHA-256 在 galaxy-proto 的 voice 模块）。
 * 加载约 1～2 秒、占内存约 200 MB。消息按顺序处理：模型没加载完时声音在消息队列里排着，加载完按顺序补上。
 */

const SAMPLE_RATE = 16000;
/** 模型文件名（与 galaxy-proto 的 XASR_FILES 一致） */
const ENCODER = 'encoder.int8.onnx';
const DECODER = 'decoder.onnx';
const JOINER = 'joiner.int8.onnx';
const TOKENS = 'tokens.txt';

const port: ThreadWorkerGlobalScope = worker.workerPort;

let recognizer: OnlineRecognizer | null = null;
let modelDir: string = '';
/** 当前这次按住说话 */
let sessionId: number = 0;
let stream: OnlineStream | null = null;
let transcript: VoiceTranscript = new VoiceTranscript();

function reply(m: VoiceMsg): void {
  port.postMessage(m);
}

function msg(type: string, id: number): VoiceMsg {
  const m = new VoiceMsg();
  m.type = type;
  m.id = id;
  return m;
}

function load(dir: string): OnlineRecognizer {
  const config = new OnlineRecognizerConfig();
  config.featConfig.sampleRate = SAMPLE_RATE;
  config.featConfig.featureDim = 80;
  config.modelConfig.transducer.encoder = dir + '/' + ENCODER;
  config.modelConfig.transducer.decoder = dir + '/' + DECODER;
  config.modelConfig.transducer.joiner = dir + '/' + JOINER;
  config.modelConfig.tokens = dir + '/' + TOKENS;
  // 手机大核两个够用（Mac 上实时率约 0.05），留核给视频解码
  config.modelConfig.numThreads = 2;
  config.modelConfig.provider = 'cpu';
  config.decodingMethod = 'greedy_search';
  // 停顿切句：说了话之后停 1.2 秒算一句；一句最长 20 秒
  config.enableEndpoint = true;
  config.rule1MinTrailingSilence = 2.4;
  config.rule2MinTrailingSilence = 1.2;
  config.rule3MinUtteranceLength = 20;
  // 不传资源管理器：按文件路径加载（模型是下载来的，不在 hap 里）
  return new OnlineRecognizer(config);
}

function ensureRecognizer(): OnlineRecognizer {
  if (recognizer !== null) {
    return recognizer;
  }
  if (modelDir.length === 0) {
    throw new Error('model');
  }
  const on = msg('loading', 0);
  on.on = true;
  reply(on);
  try {
    recognizer = load(modelDir);
    return recognizer;
  } finally {
    reply(msg('loading', 0));
  }
}

/** 解码已有的声音，返回当前这句的文字；到了停顿端点就定下这句、开始新的一句 */
function decode(r: OnlineRecognizer, s: OnlineStream): void {
  while (r.isReady(s)) {
    r.decode(s);
  }
  const t = r.getResult(s).text;
  if (r.isEndpoint(s)) {
    transcript.onEndpoint(t);
    r.reset(s);
  } else {
    transcript.onPartial(t);
  }
}

function publish(id: number): void {
  const m = msg('text', id);
  m.finalized = transcript.finalized;
  m.partial = transcript.partial;
  reply(m);
}

function fail(id: number, e: Object): void {
  const m = msg('error', id);
  m.message = e instanceof Error ? e.message : String(e);
  reply(m);
}

function handle(m: VoiceMsg): void {
  switch (m.type) {
    case 'load': {
      modelDir = m.dir;
      try {
        ensureRecognizer();
      } catch (e) {
        // 预加载失败不报：按住说话时再试一次，那时再报错
      }
      break;
    }
    case 'start': {
      sessionId = m.id;
      transcript.reset();
      stream = null;
      try {
        if (m.dir.length > 0) {
          modelDir = m.dir;
        }
        stream = ensureRecognizer().createStream();
      } catch (e) {
        fail(m.id, e as Object);
      }
      break;
    }
    case 'audio': {
      const r = recognizer;
      const s = stream;
      if (m.id !== sessionId || r === null || s === null || m.pcm === null) {
        break;
      }
      try {
        const pcm = new Int16Array(m.pcm);
        const f = new Float32Array(pcm.length);
        for (let i = 0; i < pcm.length; i++) {
          f[i] = pcm[i] / 32768;
        }
        s.acceptWaveform({ samples: f, sampleRate: SAMPLE_RATE });
        decode(r, s);
        publish(m.id);
      } catch (e) {
        stream = null;
        fail(m.id, e as Object);
      }
      break;
    }
    case 'finish': {
      const r = recognizer;
      const s = stream;
      if (m.id !== sessionId || r === null || s === null) {
        // 开始时就失败了（已经报过错）
        break;
      }
      try {
        // 补 0.8 秒静音再结束输入，最后几个字才吐得出来（480 ms 分块）
        s.acceptWaveform({ samples: new Float32Array(SAMPLE_RATE * 8 / 10), sampleRate: SAMPLE_RATE });
        s.inputFinished();
        while (r.isReady(s)) {
          r.decode(s);
        }
        transcript.onEndpoint(r.getResult(s).text);
        const out = msg('final', m.id);
        out.finalized = transcript.text;
        reply(out);
      } catch (e) {
        fail(m.id, e as Object);
      } finally {
        stream = null;
        transcript.reset();
      }
      break;
    }
    case 'cancel': {
      if (m.id === sessionId) {
        stream = null;
        transcript.reset();
      }
      reply(msg('final', m.id));
      break;
    }
    case 'release': {
      // 离开语音输入后释放模型占的内存（约 200 MB），下次再加载；原生对象随回收释放
      stream = null;
      recognizer = null;
      break;
    }
    default:
      break;
  }
}

port.onmessage = (e: MessageEvents): void => {
  handle(e.data as VoiceMsg);
};

port.onerror = (e: ErrorEvent): void => {
  const m = msg('error', sessionId);
  m.message = e.message;
  reply(m);
};
