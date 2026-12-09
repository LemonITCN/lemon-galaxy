//! 远端声音：内核收 Opus、解码成 48 kHz 立体声交错 f32（每段 20 毫秒），这里用 OHAudio 播放。
//!
//! 内核在 Linux 系平台（OpenHarmony 的 target_os 也是 linux）的 DevicePlayer 是空实现，所以 galaxy-ffi 的
//! start_audio 在鸿蒙上一定报「这个平台不支持播放声音」。要把解码后的数据交给这里，内核得加一个不经 uniffi 的入口
//! `PeerSession::start_audio_with(Arc<dyn PcmOutput>)`；本 crate 默认打开 `host-audio` 特性。
//! 没打开时 Peer.startAudio 直接报错，界面按「不支持声音」处理。
//!
//! 播放与桌面端 cpal 版（galaxy-client playback.rs）同一套缓冲策略：先攒 40 毫秒再出声；断流时输出静音并重新攒；
//! 积压超过 250 毫秒时丢掉旧的只留 80 毫秒，延迟不累积。OHAudio 直接按 48 kHz 双声道 f32 打开，不用自己重采样。

// 内核还没交出声音数据时，OHAudio 播放器只编译不使用
#![cfg_attr(not(feature = "host-audio"), allow(dead_code))]

use crate::session::Peer;
use crate::{other_err, CoreResult};
use napi_derive_ohos::napi;
use parking_lot::Mutex;
use std::collections::VecDeque;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

const SAMPLE_RATE: usize = 48_000;
const PREBUFFER: usize = SAMPLE_RATE * 2 * 40 / 1000;
const MAX_BUFFER: usize = SAMPLE_RATE * 2 * 250 / 1000;
const KEEP_AFTER_TRIM: usize = SAMPLE_RATE * 2 * 80 / 1000;

// ---------------- OHAudio（libohaudio.so，API 12 起的写数据回调） ----------------

#[repr(C)]
struct OHAudioStreamBuilder {
    _p: [u8; 0],
}
#[repr(C)]
struct OHAudioRenderer {
    _p: [u8; 0],
}

const AUDIOSTREAM_SUCCESS: i32 = 0;
const AUDIOSTREAM_TYPE_RENDERER: i32 = 1;
const AUDIOSTREAM_SAMPLE_F32LE: i32 = 4;
const AUDIOSTREAM_ENCODING_TYPE_RAW: i32 = 0;
const AUDIOSTREAM_USAGE_MUSIC: i32 = 1;
const AUDIOSTREAM_LATENCY_MODE_NORMAL: i32 = 0;
const AUDIO_DATA_CALLBACK_RESULT_VALID: i32 = 0;

type WriteDataCb = unsafe extern "C" fn(*mut OHAudioRenderer, *mut c_void, *mut c_void, i32) -> i32;

#[link(name = "ohaudio")]
extern "C" {
    fn OH_AudioStreamBuilder_Create(builder: *mut *mut OHAudioStreamBuilder, kind: i32) -> i32;
    fn OH_AudioStreamBuilder_Destroy(builder: *mut OHAudioStreamBuilder) -> i32;
    fn OH_AudioStreamBuilder_SetSamplingRate(builder: *mut OHAudioStreamBuilder, rate: i32) -> i32;
    fn OH_AudioStreamBuilder_SetChannelCount(builder: *mut OHAudioStreamBuilder, channels: i32) -> i32;
    fn OH_AudioStreamBuilder_SetSampleFormat(builder: *mut OHAudioStreamBuilder, format: i32) -> i32;
    fn OH_AudioStreamBuilder_SetEncodingType(builder: *mut OHAudioStreamBuilder, encoding: i32) -> i32;
    fn OH_AudioStreamBuilder_SetRendererInfo(builder: *mut OHAudioStreamBuilder, usage: i32) -> i32;
    fn OH_AudioStreamBuilder_SetLatencyMode(builder: *mut OHAudioStreamBuilder, mode: i32) -> i32;
    fn OH_AudioStreamBuilder_SetRendererWriteDataCallback(builder: *mut OHAudioStreamBuilder, cb: WriteDataCb, user: *mut c_void) -> i32;
    fn OH_AudioStreamBuilder_GenerateRenderer(builder: *mut OHAudioStreamBuilder, renderer: *mut *mut OHAudioRenderer) -> i32;
    fn OH_AudioRenderer_Start(renderer: *mut OHAudioRenderer) -> i32;
    fn OH_AudioRenderer_Stop(renderer: *mut OHAudioRenderer) -> i32;
    fn OH_AudioRenderer_Release(renderer: *mut OHAudioRenderer) -> i32;
}

struct Ring {
    buf: VecDeque<f32>,
    playing: bool,
}

/// 声卡回调与内核解码线程共用的状态（作为 userData 交给 OHAudio，渲染器释放后才放掉）。
struct State {
    ring: Mutex<Ring>,
    gain: AtomicU32,
    muted: AtomicBool,
}

impl State {
    fn write(&self, pcm: &[f32]) {
        let mut r = self.ring.lock();
        r.buf.extend(pcm.iter().copied());
        if r.buf.len() > MAX_BUFFER {
            let extra = r.buf.len() - KEEP_AFTER_TRIM;
            r.buf.drain(..extra & !1);
        }
    }

    /// 填满声卡要的一段（交错 f32）：不够预缓冲或断流时填静音。
    fn fill(&self, out: &mut [f32]) {
        let g = if self.muted.load(Ordering::Relaxed) { 0.0 } else { f32::from_bits(self.gain.load(Ordering::Relaxed)) };
        let mut r = self.ring.lock();
        if !r.playing && r.buf.len() >= PREBUFFER {
            r.playing = true;
        }
        let mut i = 0;
        if r.playing {
            while i < out.len() {
                match r.buf.pop_front() {
                    Some(v) => out[i] = v * g,
                    None => {
                        // 断流：剩下的静音，重新攒缓冲
                        r.playing = false;
                        break;
                    }
                }
                i += 1;
            }
        }
        out[i..].fill(0.0);
    }
}

unsafe extern "C" fn on_write_data(_r: *mut OHAudioRenderer, user: *mut c_void, data: *mut c_void, len: i32) -> i32 {
    if user.is_null() || data.is_null() || len <= 0 {
        return AUDIO_DATA_CALLBACK_RESULT_VALID;
    }
    let state = &*(user as *const State);
    let out = std::slice::from_raw_parts_mut(data as *mut f32, len as usize / 4);
    state.fill(out);
    AUDIO_DATA_CALLBACK_RESULT_VALID
}

struct RendererPtr(*mut OHAudioRenderer);
// OHAudio 的渲染器可以在任意线程上停止与释放
unsafe impl Send for RendererPtr {}

/// 一个 OHAudio 输出流（48 kHz 立体声 f32）。
pub(crate) struct OhAudioOut {
    state: Arc<State>,
    /// 交给 OHAudio 的 userData（Arc::into_raw），释放渲染器后才还原放掉
    user: *const State,
    renderer: Mutex<Option<RendererPtr>>,
}

unsafe impl Send for OhAudioOut {}
unsafe impl Sync for OhAudioOut {}

impl OhAudioOut {
    pub(crate) fn start(volume: f32) -> Result<Arc<Self>, String> {
        let state = Arc::new(State {
            ring: Mutex::new(Ring { buf: VecDeque::with_capacity(MAX_BUFFER + 4096), playing: false }),
            gain: AtomicU32::new(volume.clamp(0.0, 1.0).to_bits()),
            muted: AtomicBool::new(false),
        });
        let user = Arc::into_raw(state.clone());
        let renderer = unsafe { open_renderer(user as *mut c_void) };
        match renderer {
            Ok(r) => Ok(Arc::new(Self { state, user, renderer: Mutex::new(Some(RendererPtr(r))) })),
            Err(e) => {
                unsafe { drop(Arc::from_raw(user)) };
                Err(e)
            }
        }
    }

    pub(crate) fn write(&self, pcm: &[f32]) {
        self.state.write(pcm)
    }

    pub(crate) fn set_volume(&self, v: f32) {
        self.state.gain.store(v.clamp(0.0, 1.0).to_bits(), Ordering::Relaxed);
    }

    pub(crate) fn set_muted(&self, m: bool) {
        self.state.muted.store(m, Ordering::Relaxed);
    }

    pub(crate) fn is_open(&self) -> bool {
        self.renderer.lock().is_some()
    }

    /// 停止并释放渲染器（可重复调用）。
    pub(crate) fn stop(&self) {
        if let Some(RendererPtr(r)) = self.renderer.lock().take() {
            unsafe {
                OH_AudioRenderer_Stop(r);
                OH_AudioRenderer_Release(r);
            }
        }
    }
}

impl Drop for OhAudioOut {
    fn drop(&mut self) {
        self.stop();
        // 渲染器已释放，回调不会再用 userData
        unsafe { drop(Arc::from_raw(self.user)) };
    }
}

unsafe fn open_renderer(user: *mut c_void) -> Result<*mut OHAudioRenderer, String> {
    let mut b: *mut OHAudioStreamBuilder = std::ptr::null_mut();
    let rc = OH_AudioStreamBuilder_Create(&mut b, AUDIOSTREAM_TYPE_RENDERER);
    if rc != AUDIOSTREAM_SUCCESS || b.is_null() {
        return Err(format!("无法创建声音输出（{rc}）"));
    }
    OH_AudioStreamBuilder_SetSamplingRate(b, SAMPLE_RATE as i32);
    OH_AudioStreamBuilder_SetChannelCount(b, 2);
    OH_AudioStreamBuilder_SetSampleFormat(b, AUDIOSTREAM_SAMPLE_F32LE);
    OH_AudioStreamBuilder_SetEncodingType(b, AUDIOSTREAM_ENCODING_TYPE_RAW);
    OH_AudioStreamBuilder_SetRendererInfo(b, AUDIOSTREAM_USAGE_MUSIC);
    OH_AudioStreamBuilder_SetLatencyMode(b, AUDIOSTREAM_LATENCY_MODE_NORMAL);
    let rc = OH_AudioStreamBuilder_SetRendererWriteDataCallback(b, on_write_data, user);
    if rc != AUDIOSTREAM_SUCCESS {
        OH_AudioStreamBuilder_Destroy(b);
        return Err(format!("无法设置声音输出回调（{rc}）"));
    }
    let mut r: *mut OHAudioRenderer = std::ptr::null_mut();
    let rc = OH_AudioStreamBuilder_GenerateRenderer(b, &mut r);
    OH_AudioStreamBuilder_Destroy(b);
    if rc != AUDIOSTREAM_SUCCESS || r.is_null() {
        return Err(format!("无法打开声音输出设备（{rc}）"));
    }
    let rc = OH_AudioRenderer_Start(r);
    if rc != AUDIOSTREAM_SUCCESS {
        OH_AudioRenderer_Release(r);
        return Err(format!("无法开始播放（{rc}）"));
    }
    Ok(r)
}

// ---------------- 导出 ----------------

#[cfg(feature = "host-audio")]
struct PcmSink(Arc<OhAudioOut>);

#[cfg(feature = "host-audio")]
impl galaxy_ffi::PcmOutput for PcmSink {
    fn write(&self, pcm: &[f32]) {
        self.0.write(pcm)
    }
}

/// 正在播放的远端声音。
#[napi]
pub struct AudioPlayback {
    out: Arc<OhAudioOut>,
    #[cfg(feature = "host-audio")]
    ch: Arc<galaxy_ffi::HostAudio>,
}

#[napi]
impl AudioPlayback {
    /// 0..1
    #[napi]
    pub fn set_volume(&self, volume: f64) {
        self.out.set_volume(volume as f32)
    }

    #[napi]
    pub fn set_muted(&self, muted: bool) {
        self.out.set_muted(muted)
    }

    #[napi]
    pub fn is_active(&self) -> bool {
        #[cfg(feature = "host-audio")]
        if !self.ch.is_active() {
            return false;
        }
        self.out.is_open()
    }

    /// 停止收听并关闭输出。
    #[napi]
    pub fn stop(&self) {
        #[cfg(feature = "host-audio")]
        self.ch.stop();
        self.out.stop();
    }
}

#[napi]
impl Peer {
    /// 开始收听被控端的系统声音（能力 "audio"，要听声音权限），用 OHAudio 播放。`volume` 0..1。
    /// 录像时 withAudio 为真会把正在收听的声音一起录进去。
    #[napi]
    pub async fn start_audio(&self, volume: f64) -> CoreResult<AudioPlayback> {
        #[cfg(feature = "host-audio")]
        {
            let out = OhAudioOut::start(volume as f32).map_err(other_err)?;
            let ch = match self.inner.start_audio_with(Arc::new(PcmSink(out.clone()))).await {
                Ok(ch) => ch,
                Err(e) => {
                    out.stop();
                    return Err(crate::core_err(e));
                }
            };
            Ok(AudioPlayback { out, ch })
        }
        #[cfg(not(feature = "host-audio"))]
        {
            let _ = (&self.inner, volume);
            Err(other_err("这个版本的内核还不能把声音交给鸿蒙播放"))
        }
    }
}
