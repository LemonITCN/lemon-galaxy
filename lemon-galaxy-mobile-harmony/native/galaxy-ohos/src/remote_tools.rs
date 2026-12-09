//! 远程桌面工具面板用到的内核接口（照安卓 RemoteDesktopController）：
//! 虚拟屏（加 / 删；列表就是 listDisplays 里 isVirtual 为真的）、剪贴板图片收发、远端光标形状、录像；
//! 另有加密库端口映射条目的启动（startPortForward）与语音输入模型的下载（voiceModel*）。
//! 声音（startAudio + OHAudio 播放）在 audio.rs。ArkTS 侧类型见 index.d.ts「A4 远程工具与声音」一段。

use crate::client::Client;
use crate::prompt::JsPrompt;
use crate::session::{Display, DisplayInfoJs, Peer};
use crate::{core_err, emit, CoreResult, JsCallback};
use galaxy_ffi as g;
use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::*;
use parking_lot::Mutex;
use std::sync::Arc;
use std::time::{Duration, Instant};

fn display_js(d: g::DisplayInfo) -> DisplayInfoJs {
    DisplayInfoJs { id: d.id, name: d.name, width: d.width, height: d.height, scale: d.scale as f64, primary: d.primary, is_virtual: d.is_virtual }
}

#[napi(object)]
pub struct ImageJs {
    /// image/png、image/jpeg 等
    pub mime: String,
    /// 编码后的图片文件内容（不是像素）
    pub data: Uint8Array,
    pub width: u32,
    pub height: u32,
}

/// 远端剪贴板内容。kind：text（看 text）/ image（看 image）/ files（看 paths，是被控端上的路径）。
#[napi(object)]
pub struct ClipboardJs {
    pub kind: String,
    pub text: Option<String>,
    pub image: Option<ImageJs>,
    pub paths: Option<Vec<String>>,
}

#[napi]
impl Peer {
    /// 最多能在被控端加几块虚拟屏（能力 "virtual_display"）；不支持或没有控制权限时为 0。
    #[napi]
    pub fn virtual_display_max(&self) -> u32 {
        self.inner.virtual_display_max()
    }

    /// 在被控端加一块虚拟屏（扩展桌面），返回它的屏幕信息（isVirtual 为真），之后用它的 id 调 openDisplay。
    /// `refresh` 为 0 时 60 Hz。虚拟屏属于本会话，断开时被控端自动删掉。要控制权限。
    #[napi]
    pub async fn add_virtual_display(&self, width: u32, height: u32, refresh: u32) -> CoreResult<DisplayInfoJs> {
        Ok(display_js(self.inner.add_virtual_display(width, height, refresh).await.map_err(core_err)?))
    }

    /// 删掉本会话加的虚拟屏。
    #[napi]
    pub async fn remove_virtual_display(&self, display_id: u32) -> CoreResult<()> {
        self.inner.remove_virtual_display(display_id).await.map_err(core_err)
    }

    /// 远端剪贴板（文字 / 图片 / 文件路径）；空时为 null。只要文字可以继续用 clipboardGetText。
    #[napi]
    pub async fn clipboard_get(&self) -> CoreResult<Option<ClipboardJs>> {
        Ok(self.inner.clipboard_get().await.map_err(core_err)?.map(|d| match d {
            g::ClipboardData::Text { text } => ClipboardJs { kind: "text".into(), text: Some(text), image: None, paths: None },
            g::ClipboardData::Image { image } => ClipboardJs {
                kind: "image".into(),
                text: None,
                image: Some(ImageJs { mime: image.mime, data: Uint8Array::new(image.data), width: image.width, height: image.height }),
                paths: None,
            },
            g::ClipboardData::Files { paths } => ClipboardJs { kind: "files".into(), text: None, image: None, paths: Some(paths) },
        }))
    }

    /// 把一张图片放进远端剪贴板。`data` 是图片文件内容（PNG / JPEG），`mime` 如 image/png；宽高不知道时填 0。
    #[napi]
    pub async fn clipboard_set_image(&self, mime: String, data: Uint8Array, width: u32, height: u32) -> CoreResult<()> {
        let image = g::ImageData { mime, data: data.to_vec(), width, height };
        self.inner.clipboard_set(g::ClipboardData::Image { image }).await.map_err(core_err)
    }
}

/// 远端光标形状：RGBA 像素（不预乘，逐行），热点为像素坐标。同一个 id 的形状不变，可以按 id 缓存。
#[napi(object)]
pub struct CursorShapeJs {
    /// 形状编号（u64，按字符串给）
    pub id: String,
    pub width: u32,
    pub height: u32,
    pub hot_x: u32,
    pub hot_y: u32,
    pub rgba: Uint8Array,
}

#[napi(object)]
pub struct RecordingInfoJs {
    /// 写出的文件（录像中途分辨率变了会分成几个文件）
    pub paths: Vec<String>,
    pub duration_ms: f64,
    pub bytes: f64,
}

#[napi]
impl Display {
    /// 要远端光标形状（能力 "cursor_shape"）：打开后先来一次当前形状，之后形状变了再来，
    /// 每次发 {"type":"cursorShape","id":"..."} 事件，用 cursorShape() 取。一般与 setClientCursor(true) 一起开。
    #[napi]
    pub fn set_cursor_shapes(&self, on: bool) {
        if !on {
            *self.shared.cursor_shape.lock() = None;
        }
        self.ch.set_cursor_shapes(on)
    }

    /// 最新的远端光标形状；还没收到时为 null。
    #[napi]
    pub fn cursor_shape(&self) -> Option<CursorShapeJs> {
        self.shared.cursor_shape.lock().as_ref().map(|s| CursorShapeJs {
            id: s.id.to_string(),
            width: s.width,
            height: s.height,
            hot_x: s.hot_x,
            hot_y: s.hot_y,
            rgba: Uint8Array::new(s.rgba.clone()),
        })
    }

    /// 开始录像到 `path`（应用沙箱里的 .mp4；分片 MP4，画面原样写入不重新编码）。
    /// `withAudio` 为真时正在收听的声音（startAudio）也一起录。从下一个关键帧开始写。
    /// 注意：内核录像只认 H.264，画面是 H.265 时录不了（与安卓相同）。
    #[napi]
    pub async fn start_recording(&self, path: String, with_audio: bool) -> CoreResult<()> {
        self.ch.start_recording(path, with_audio).await.map_err(core_err)
    }

    /// 停止录像，返回写出的文件；没在录时报错。stop() 关画面时内核也会顺带结束录像，但不返回信息。
    #[napi]
    pub fn stop_recording(&self) -> CoreResult<RecordingInfoJs> {
        let r = self.ch.stop_recording().map_err(core_err)?;
        Ok(RecordingInfoJs { paths: r.paths, duration_ms: r.duration_ms as f64, bytes: r.bytes as f64 })
    }

    #[napi]
    pub fn is_recording(&self) -> bool {
        self.ch.is_recording()
    }
}

// ---------------- 端口映射 ----------------

/// 一条正在运行的端口映射（本机 127.0.0.1:localPort → 目标）。stop() 前一直有效。
#[napi]
pub struct PortForward {
    inner: Arc<g::PortForward>,
}

#[napi]
impl PortForward {
    /// 实际监听的本机端口（规则里填 0 时由系统分配）。
    #[napi]
    pub fn local_port(&self) -> u32 {
        self.inner.local_port() as u32
    }

    #[napi]
    pub fn stop(&self) {
        self.inner.stop()
    }
}

#[napi]
impl Client {
    /// 按加密库里的端口映射条目（type portForward）开启映射：经由设备时连上设备转发，经由 SSH 主机时做本地转发。
    /// 经 SSH 要密码 / 确认主机密钥时走 setPromptHandler 的询问（`title` 是弹框标题）。
    #[napi]
    pub async fn start_port_forward(&self, entry_id: String, title: String) -> CoreResult<PortForward> {
        let inner = self.inner.start_port_forward(entry_id, Arc::new(JsPrompt { title })).await.map_err(core_err)?;
        Ok(PortForward { inner })
    }

    // ---------------- 语音输入模型（识别在 ArkTS 侧用 sherpa-onnx 做） ----------------

    /// 语音输入用的模型 ID；模型文件放在 `<数据目录>/<模型 ID>/` 下（encoder.int8.onnx、decoder.onnx、joiner.int8.onnx、tokens.txt）。
    #[napi]
    pub fn voice_model_id(&self) -> String {
        self.inner.voice_model_id()
    }

    /// 整个模型的字节数（第一次下载前提示用）。
    #[napi]
    pub fn voice_model_size(&self) -> f64 {
        self.inner.voice_model_size() as f64
    }

    /// `dir` 里的模型是否已下好（只看标记与文件大小，很快）。
    #[napi]
    pub fn voice_model_ready(&self, dir: String) -> bool {
        self.inner.voice_model_ready(dir)
    }

    /// 把语音模型下到 `dir`：先自己的服务器、取不到再官网，逐个文件核对 SHA-256，可断点续传。立即返回。
    /// 事件：{"type":"progress","done":n,"total":n}（最多 100 ms 一次）/ {"type":"finished","error":null|"..."}
    #[napi]
    pub fn download_voice_model(&self, dir: String, listener: JsCallback) {
        self.inner.download_voice_model(dir, Arc::new(Progress { cb: Arc::new(listener), last: Mutex::new(None) }))
    }
}

/// 下载进度：最多 100 ms 通知一次（下完那一下一定通知）。
struct Progress {
    cb: Arc<JsCallback>,
    last: Mutex<Option<Instant>>,
}

impl g::TransferListener for Progress {
    fn on_progress(&self, done: u64, total: u64) {
        {
            let mut last = self.last.lock();
            if last.is_some_and(|t| t.elapsed() < Duration::from_millis(100)) && done < total {
                return;
            }
            *last = Some(Instant::now());
        }
        emit(&self.cb, serde_json::json!({ "type": "progress", "done": done, "total": total }));
    }

    fn on_finished(&self, error: Option<String>) {
        emit(&self.cb, serde_json::json!({ "type": "finished", "error": error }));
    }
}
