//! 远程画面硬件解码：鸿蒙 AVCodec 视频解码器直接画到 XComponent 的表面（不经过 ArkTS）。
//! 做法与 LemonLink 鸿蒙端（C++，已实测）相同：首个关键帧的参数集作为 CODEC_DATA 先送，
//! 解码器跟不上（20 ms 内拿不到输入缓冲）就丢帧并等下一个关键帧，输出缓冲一到就按当前时间送显。

use parking_lot::Mutex;
use std::collections::VecDeque;
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar};
use std::time::Duration;

#[repr(C)]
pub struct OHAVCodec {
    _p: [u8; 0],
}
#[repr(C)]
pub struct OHAVFormat {
    _p: [u8; 0],
}
#[repr(C)]
pub struct OHAVBuffer {
    _p: [u8; 0],
}
#[repr(C)]
pub struct OHAVCapability {
    _p: [u8; 0],
}
#[repr(C)]
pub struct OHNativeWindow {
    _p: [u8; 0],
}

#[repr(C)]
#[derive(Default, Clone, Copy)]
struct BufferAttr {
    pts: i64,
    size: i32,
    offset: i32,
    flags: u32,
}

type OnError = unsafe extern "C" fn(*mut OHAVCodec, i32, *mut c_void);
type OnStreamChanged = unsafe extern "C" fn(*mut OHAVCodec, *mut OHAVFormat, *mut c_void);
type OnBuffer = unsafe extern "C" fn(*mut OHAVCodec, u32, *mut OHAVBuffer, *mut c_void);

#[repr(C)]
struct Callback {
    on_error: OnError,
    on_stream_changed: OnStreamChanged,
    on_need_input: OnBuffer,
    on_new_output: OnBuffer,
}

const AV_ERR_OK: i32 = 0;
const HARDWARE: i32 = 0;
const AV_PIXEL_FORMAT_NV12: i32 = 2;
const FLAG_NONE: u32 = 0;
const FLAG_EOS: u32 = 1;
const FLAG_SYNC: u32 = 1 << 1;
const FLAG_CODEC_DATA: u32 = 1 << 3;

#[link(name = "native_media_core")]
#[link(name = "native_media_codecbase")]
#[link(name = "native_media_vdec")]
#[link(name = "native_window")]
extern "C" {
    static OH_MD_KEY_WIDTH: *const c_char;
    static OH_MD_KEY_HEIGHT: *const c_char;
    static OH_MD_KEY_PIXEL_FORMAT: *const c_char;
    static OH_MD_KEY_FRAME_RATE: *const c_char;
    static OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY: *const c_char;

    fn OH_AVCodec_GetCapabilityByCategory(mime: *const c_char, is_encoder: bool, category: i32) -> *mut OHAVCapability;
    fn OH_AVCapability_GetName(cap: *mut OHAVCapability) -> *const c_char;
    fn OH_VideoDecoder_CreateByName(name: *const c_char) -> *mut OHAVCodec;
    fn OH_VideoDecoder_CreateByMime(mime: *const c_char) -> *mut OHAVCodec;
    fn OH_VideoDecoder_RegisterCallback(codec: *mut OHAVCodec, cb: Callback, user: *mut c_void) -> i32;
    fn OH_VideoDecoder_Configure(codec: *mut OHAVCodec, format: *mut OHAVFormat) -> i32;
    fn OH_VideoDecoder_SetSurface(codec: *mut OHAVCodec, window: *mut OHNativeWindow) -> i32;
    fn OH_VideoDecoder_Prepare(codec: *mut OHAVCodec) -> i32;
    fn OH_VideoDecoder_Start(codec: *mut OHAVCodec) -> i32;
    fn OH_VideoDecoder_Stop(codec: *mut OHAVCodec) -> i32;
    fn OH_VideoDecoder_Destroy(codec: *mut OHAVCodec) -> i32;
    fn OH_VideoDecoder_PushInputBuffer(codec: *mut OHAVCodec, index: u32) -> i32;
    fn OH_VideoDecoder_RenderOutputBufferAtTime(codec: *mut OHAVCodec, index: u32, ts_ns: i64) -> i32;
    fn OH_VideoDecoder_FreeOutputBuffer(codec: *mut OHAVCodec, index: u32) -> i32;

    fn OH_AVFormat_Create() -> *mut OHAVFormat;
    fn OH_AVFormat_Destroy(f: *mut OHAVFormat);
    fn OH_AVFormat_SetIntValue(f: *mut OHAVFormat, key: *const c_char, v: i32) -> bool;
    fn OH_AVFormat_SetDoubleValue(f: *mut OHAVFormat, key: *const c_char, v: f64) -> bool;

    fn OH_AVBuffer_GetAddr(b: *mut OHAVBuffer) -> *mut u8;
    fn OH_AVBuffer_GetCapacity(b: *mut OHAVBuffer) -> i32;
    fn OH_AVBuffer_SetBufferAttr(b: *mut OHAVBuffer, attr: *const BufferAttr) -> i32;
    fn OH_AVBuffer_GetBufferAttr(b: *mut OHAVBuffer, attr: *mut BufferAttr) -> i32;

    fn OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface_id: u64, window: *mut *mut OHNativeWindow) -> i32;
    fn OH_NativeWindow_DestroyNativeWindow(window: *mut OHNativeWindow);
}

fn now_ns() -> i64 {
    let mut ts = libc_timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { clock_gettime(1, &mut ts) };
    ts.tv_sec * 1_000_000_000 + ts.tv_nsec
}

#[repr(C)]
struct libc_timespec {
    tv_sec: i64,
    tv_nsec: i64,
}
extern "C" {
    fn clock_gettime(clk: i32, ts: *mut libc_timespec) -> i32;
}

/// 解码器能不能解 H.265（有硬件解码器才报给被控端）。
pub fn supports_hevc() -> bool {
    let mime = CString::new("video/hevc").unwrap();
    unsafe { !OH_AVCodec_GetCapabilityByCategory(mime.as_ptr(), false, HARDWARE).is_null() }
}

struct Slot {
    index: u32,
    buffer: *mut OHAVBuffer,
}
unsafe impl Send for Slot {}

/// 回调里用的共享状态（userData 指向它，生命周期跟着 Decoder）。
struct Shared {
    running: AtomicBool,
    inputs: std::sync::Mutex<VecDeque<Slot>>,
    cv: Condvar,
    /// 第一帧画出来时通知界面（隐藏「正在连接」）
    first_frame: AtomicBool,
    on_first_frame: Mutex<Option<Box<dyn Fn() + Send + Sync>>>,
}

struct Running {
    codec: *mut OHAVCodec,
    hevc: bool,
    waiting_keyframe: bool,
    config_queued: bool,
}
unsafe impl Send for Running {}

/// 一路画面的解码器。表面（surface id）由 ArkTS 的 XComponentController 给；画面配置变了就重建。
pub struct Decoder {
    shared: Arc<Shared>,
    state: Mutex<Option<Running>>,
    window: Mutex<WindowHandle>,
}

struct WindowHandle(*mut OHNativeWindow);
unsafe impl Send for WindowHandle {}

impl Decoder {
    pub fn new() -> Arc<Self> {
        Arc::new(Self {
            shared: Arc::new(Shared {
                running: AtomicBool::new(false),
                inputs: std::sync::Mutex::new(VecDeque::new()),
                cv: Condvar::new(),
                first_frame: AtomicBool::new(false),
                on_first_frame: Mutex::new(None),
            }),
            state: Mutex::new(None),
            window: Mutex::new(WindowHandle(std::ptr::null_mut())),
        })
    }

    pub fn set_first_frame_listener(&self, f: Box<dyn Fn() + Send + Sync>) {
        *self.shared.on_first_frame.lock() = Some(f);
    }

    /// 换表面（XComponent 重建、切到后台再回来）。`surface_id` 为 0 表示没有表面，解码器停掉。
    pub fn set_surface(&self, surface_id: u64) -> bool {
        self.stop();
        let mut w = self.window.lock();
        if !w.0.is_null() {
            unsafe { OH_NativeWindow_DestroyNativeWindow(w.0) };
            w.0 = std::ptr::null_mut();
        }
        if surface_id == 0 {
            return true;
        }
        let mut win: *mut OHNativeWindow = std::ptr::null_mut();
        let r = unsafe { OH_NativeWindow_CreateNativeWindowFromSurfaceId(surface_id, &mut win) };
        if r != 0 || win.is_null() {
            crate::log::warn(&format!("从表面 {surface_id} 建窗口失败：{r}"));
            return false;
        }
        w.0 = win;
        true
    }

    pub fn has_surface(&self) -> bool {
        !self.window.lock().0.is_null()
    }

    /// 按画面配置（编码、宽高）启动解码器；已在跑的先停掉。
    pub fn start(&self, hevc: bool, width: u32, height: u32) -> bool {
        self.stop();
        let window = self.window.lock().0;
        if window.is_null() {
            return false;
        }
        let mime = CString::new(if hevc { "video/hevc" } else { "video/avc" }).unwrap();
        let codec = unsafe { self.create(&mime, width, height, true) }.or_else(|| unsafe { self.create(&mime, width, height, false) });
        let Some(codec) = codec else {
            crate::log::warn("创建解码器失败");
            return false;
        };
        unsafe {
            if OH_VideoDecoder_SetSurface(codec, window) != AV_ERR_OK || OH_VideoDecoder_Prepare(codec) != AV_ERR_OK {
                crate::log::warn("解码器设置表面或准备失败");
                OH_VideoDecoder_Destroy(codec);
                return false;
            }
        }
        self.shared.inputs.lock().unwrap().clear();
        self.shared.running.store(true, Ordering::SeqCst);
        if unsafe { OH_VideoDecoder_Start(codec) } != AV_ERR_OK {
            crate::log::warn("解码器启动失败");
            self.shared.running.store(false, Ordering::SeqCst);
            unsafe { OH_VideoDecoder_Destroy(codec) };
            return false;
        }
        *self.state.lock() = Some(Running { codec, hevc, waiting_keyframe: true, config_queued: false });
        crate::log::info(&format!("解码器已启动 {}x{} {}", width, height, if hevc { "h265" } else { "h264" }));
        true
    }

    unsafe fn create(&self, mime: &CString, width: u32, height: u32, low_latency: bool) -> Option<*mut OHAVCodec> {
        let cap = OH_AVCodec_GetCapabilityByCategory(mime.as_ptr(), false, HARDWARE);
        let name = if cap.is_null() { std::ptr::null() } else { OH_AVCapability_GetName(cap) };
        let codec = if name.is_null() { OH_VideoDecoder_CreateByMime(mime.as_ptr()) } else { OH_VideoDecoder_CreateByName(name) };
        if codec.is_null() {
            return None;
        }
        let cb = Callback { on_error, on_stream_changed, on_need_input, on_new_output };
        OH_VideoDecoder_RegisterCallback(codec, cb, Arc::as_ptr(&self.shared) as *mut c_void);
        let f = OH_AVFormat_Create();
        OH_AVFormat_SetIntValue(f, OH_MD_KEY_WIDTH, width as i32);
        OH_AVFormat_SetIntValue(f, OH_MD_KEY_HEIGHT, height as i32);
        OH_AVFormat_SetIntValue(f, OH_MD_KEY_PIXEL_FORMAT, AV_PIXEL_FORMAT_NV12);
        OH_AVFormat_SetDoubleValue(f, OH_MD_KEY_FRAME_RATE, 60.0);
        if low_latency {
            OH_AVFormat_SetIntValue(f, OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY, 1);
        }
        let r = OH_VideoDecoder_Configure(codec, f);
        OH_AVFormat_Destroy(f);
        if r != AV_ERR_OK {
            let n = if name.is_null() { String::new() } else { CStr::from_ptr(name).to_string_lossy().to_string() };
            crate::log::warn(&format!("解码器 {n} 配置失败（低延迟 {low_latency}）：{r}"));
            OH_VideoDecoder_Destroy(codec);
            return None;
        }
        Some(codec)
    }

    pub fn stop(&self) {
        let r = self.state.lock().take();
        self.shared.running.store(false, Ordering::SeqCst);
        self.shared.inputs.lock().unwrap().clear();
        self.shared.cv.notify_all();
        if let Some(r) = r {
            unsafe {
                OH_VideoDecoder_Stop(r.codec);
                OH_VideoDecoder_Destroy(r.codec);
            }
        }
    }

    pub fn is_running(&self) -> bool {
        self.state.lock().is_some()
    }

    /// 送一帧（Annex B）。返回 false 表示丢了、需要关键帧。
    pub fn submit(&self, data: &[u8], pts_us: u64, keyframe: bool) -> bool {
        let mut st = self.state.lock();
        let Some(r) = st.as_mut() else { return true };
        if r.waiting_keyframe && !keyframe {
            return false;
        }
        let mut data = data;
        if !r.config_queued {
            if !keyframe {
                return false;
            }
            let n = param_sets_len(data, r.hevc);
            if n == 0 {
                return false;
            }
            // 解码器刚启动、输入缓冲还没给过来：第一帧多等一会儿（否则丢掉要等下一个关键帧）
            if !self.queue_wait(r.codec, &data[..n], 0, FLAG_CODEC_DATA, 500) {
                return false;
            }
            r.config_queued = true;
            data = &data[n..];
            if data.is_empty() {
                return true;
            }
        }
        let wait = if r.waiting_keyframe { 300 } else { 20 };
        if !self.queue_wait(r.codec, data, pts_us as i64, if keyframe { FLAG_SYNC } else { FLAG_NONE }, wait) {
            r.waiting_keyframe = true;
            return false;
        }
        if keyframe {
            r.waiting_keyframe = false;
        }
        true
    }

    fn queue_wait(&self, codec: *mut OHAVCodec, data: &[u8], pts: i64, flags: u32, wait_ms: u64) -> bool {
        let slot = {
            let g = self.shared.inputs.lock().unwrap();
            let (mut g, _) = self.shared.cv.wait_timeout_while(g, Duration::from_millis(wait_ms), |q| q.is_empty() && self.shared.running.load(Ordering::SeqCst)).unwrap();
            match g.pop_front() {
                Some(s) => s,
                None => return false,
            }
        };
        unsafe {
            let addr = OH_AVBuffer_GetAddr(slot.buffer);
            let cap = OH_AVBuffer_GetCapacity(slot.buffer);
            let mut attr = BufferAttr { pts, size: 0, offset: 0, flags: FLAG_NONE };
            if addr.is_null() || cap < 0 || (cap as usize) < data.len() {
                crate::log::warn(&format!("一帧 {} 字节超过输入缓冲 {}", data.len(), cap));
                OH_AVBuffer_SetBufferAttr(slot.buffer, &attr);
                OH_VideoDecoder_PushInputBuffer(codec, slot.index);
                return false;
            }
            std::ptr::copy_nonoverlapping(data.as_ptr(), addr, data.len());
            attr.size = data.len() as i32;
            attr.flags = flags;
            OH_AVBuffer_SetBufferAttr(slot.buffer, &attr);
            OH_VideoDecoder_PushInputBuffer(codec, slot.index) == AV_ERR_OK
        }
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        self.stop();
        let w = self.window.lock().0;
        if !w.is_null() {
            unsafe { OH_NativeWindow_DestroyNativeWindow(w) };
        }
    }
}

unsafe extern "C" fn on_error(_codec: *mut OHAVCodec, code: i32, _user: *mut c_void) {
    crate::log::warn(&format!("解码器出错：{code}"));
}

unsafe extern "C" fn on_stream_changed(_codec: *mut OHAVCodec, _format: *mut OHAVFormat, _user: *mut c_void) {}

unsafe extern "C" fn on_need_input(_codec: *mut OHAVCodec, index: u32, buffer: *mut OHAVBuffer, user: *mut c_void) {
    let s = &*(user as *const Shared);
    if !s.running.load(Ordering::SeqCst) {
        return;
    }
    s.inputs.lock().unwrap().push_back(Slot { index, buffer });
    s.cv.notify_one();
}

unsafe extern "C" fn on_new_output(codec: *mut OHAVCodec, index: u32, buffer: *mut OHAVBuffer, user: *mut c_void) {
    let s = &*(user as *const Shared);
    let mut attr = BufferAttr::default();
    OH_AVBuffer_GetBufferAttr(buffer, &mut attr);
    if attr.flags & FLAG_EOS != 0 || !s.running.load(Ordering::SeqCst) {
        OH_VideoDecoder_FreeOutputBuffer(codec, index);
        return;
    }
    // 不按被控端的时间戳排期：拿到就在下一个垂直同步送显
    OH_VideoDecoder_RenderOutputBufferAtTime(codec, index, now_ns());
    if !s.first_frame.swap(true, Ordering::SeqCst) {
        if let Some(f) = s.on_first_frame.lock().as_ref() {
            f();
        }
    }
}

/// 起始码位置与长度。
fn find_start_code(d: &[u8], from: usize) -> (usize, usize) {
    let mut i = from;
    while i + 3 <= d.len() {
        if d[i] == 0 && d[i + 1] == 0 {
            if d[i + 2] == 1 {
                return (i, 3);
            }
            if i + 4 <= d.len() && d[i + 2] == 0 && d[i + 3] == 1 {
                return (i, 4);
            }
        }
        i += 1;
    }
    (d.len(), 0)
}

/// 开头的参数集（H.264 SPS/PPS，H.265 VPS/SPS/PPS）一共多长。
pub fn param_sets_len(d: &[u8], hevc: bool) -> usize {
    let (mut pos, mut len) = find_start_code(d, 0);
    while pos < d.len() {
        let nal = pos + len;
        if nal >= d.len() {
            return d.len();
        }
        let h = d[nal];
        let t = if hevc { (h >> 1) & 0x3f } else { h & 0x1f };
        let is_ps = if hevc { (32..=34).contains(&t) } else { t == 7 || t == 8 };
        if !is_ps {
            return pos;
        }
        let (np, nl) = find_start_code(d, nal);
        pos = np;
        len = nl;
    }
    d.len()
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn param_sets() {
        let d = [0, 0, 0, 1, 0x67, 1, 2, 0, 0, 1, 0x68, 3, 0, 0, 0, 1, 0x65, 9, 9];
        assert_eq!(param_sets_len(&d, false), 12);
        let p = [0, 0, 0, 1, 0x65, 9];
        assert_eq!(param_sets_len(&p, false), 0);
    }
}
