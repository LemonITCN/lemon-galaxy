import { audio } from '@kit.AudioKit';

/**
 * 话筒采集：16 kHz 单声道 S16LE，来源 VOICE_RECOGNITION（与安卓 AudioSource.VOICE_RECOGNITION 一致）。
 * 系统每次回调一小段（约 20 ms），这里攒够 100 ms 一块再交出去（与安卓每次读 100 ms 一致），顺带算音量。
 */
export class MicCapture {
  static readonly SAMPLE_RATE: number = 16000;
  /** 100 ms 一块的字节数（16 位单声道） */
  private static readonly CHUNK_BYTES: number = MicCapture.SAMPLE_RATE / 10 * 2;

  private capturer: audio.AudioCapturer | null = null;
  private pending: Uint8Array = new Uint8Array(MicCapture.CHUNK_BYTES);
  private filled: number = 0;
  private stopped: boolean = false;

  /**
   * onChunk：一块 PCM（新的 ArrayBuffer，可直接转给 worker）与这块的音量（0～1）。
   * 打开、启动失败时抛错。
   */
  async start(onChunk: (pcm: ArrayBuffer, level: number) => void): Promise<void> {
    const options: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      }
    };
    const c = await audio.createAudioCapturer(options);
    if (this.stopped) {
      await c.release();
      return;
    }
    this.capturer = c;
    c.on('readData', (buf: ArrayBuffer) => {
      if (this.stopped) {
        return;
      }
      const src = new Uint8Array(buf);
      let off = 0;
      while (off < src.length) {
        const n = Math.min(src.length - off, MicCapture.CHUNK_BYTES - this.filled);
        this.pending.set(src.subarray(off, off + n), this.filled);
        this.filled += n;
        off += n;
        if (this.filled === MicCapture.CHUNK_BYTES) {
          const out = this.pending.buffer.slice(0);
          this.filled = 0;
          onChunk(out, MicCapture.rms(new Int16Array(out)));
        }
      }
    });
    await c.start();
  }

  /** 停止并释放；没攒满的尾巴交出去（最后几个字在里面） */
  async stop(onTail?: (pcm: ArrayBuffer) => void): Promise<void> {
    if (this.stopped) {
      return;
    }
    this.stopped = true;
    const c = this.capturer;
    this.capturer = null;
    if (this.filled > 0 && onTail !== undefined) {
      onTail(this.pending.buffer.slice(0, this.filled - this.filled % 2));
    }
    this.filled = 0;
    if (c === null) {
      return;
    }
    try {
      c.off('readData');
      if (c.state === audio.AudioState.STATE_RUNNING) {
        await c.stop();
      }
    } catch (e) {
      // 停不下来也要释放
    }
    try {
      await c.release();
    } catch (e) {
      // 已释放
    }
  }

  /** 音量 0～1：-50 dB 以下当安静，-10 dB 以上当满（与 iOS、安卓一致） */
  static rms(pcm: Int16Array): number {
    if (pcm.length === 0) {
      return 0;
    }
    let sum = 0;
    for (let i = 0; i < pcm.length; i++) {
      const v = pcm[i] / 32768;
      sum += v * v;
    }
    const db = 20 * Math.log10(Math.max(Math.sqrt(sum / pcm.length), 1e-6));
    return Math.min(1, Math.max(0, (db + 50) / 40));
  }
}
