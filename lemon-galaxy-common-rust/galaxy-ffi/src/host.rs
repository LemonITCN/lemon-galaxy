//! 本机被控（control 客户端）。

use crate::callbacks::*;
use crate::types::*;
use crate::{rt, run, Result};
use galaxy_host::platform::{self as hp, FrameSink};
use galaxy_proto::peer as pp;
use parking_lot::Mutex;
use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::oneshot;

/// 平台层编码后把帧推给内核。
#[derive(uniffi::Object)]
pub struct EncodedFrameSink {
    inner: Arc<dyn FrameSink>,
}

#[uniffi::export]
impl EncodedFrameSink {
    pub fn push(&self, data: Vec<u8>, pts_us: u64, keyframe: bool) {
        self.inner.push(data, pts_us, keyframe);
    }
    pub fn set_resolution(&self, width: u32, height: u32) {
        self.inner.resized(width, height);
    }
    /// 光标位置（这块屏的画面像素）变了，位置变化时调用即可（约 30 次/秒以内）。
    pub fn set_cursor(&self, x: i32, y: i32, visible: bool) {
        self.inner.cursor(x, y, visible);
    }
    /// 光标形状变了（能力里报 "cursor_shape" 时实现）：开始采集后报一次当前形状，之后形状变化时再报。
    /// `rgba` 每像素 4 字节、行优先、不预乘，尺寸是这块屏的像素（最大 256×256），热点在图内。
    pub fn set_cursor_shape(&self, width: u32, height: u32, hot_x: u32, hot_y: u32, rgba: Vec<u8>) {
        let side = |v: u32| v.min(u16::MAX as u32) as u16;
        self.inner.cursor_shape(pp::CursorImage { width: side(width), height: side(height), hot_x: side(hot_x), hot_y: side(hot_y), rgba });
    }
}

/// 平台层采到系统声音后推给内核。
#[derive(uniffi::Object)]
pub struct AudioPcmSink {
    inner: Arc<dyn galaxy_host::audio::AudioSink>,
}

#[uniffi::export]
impl AudioPcmSink {
    /// `pcm` 是交错排列的 32 位浮点样本（小端），采样率与声道数随系统。
    pub fn push(&self, pcm: Vec<u8>, sample_rate: u32, channels: u32) {
        let samples: Vec<f32> = pcm.chunks_exact(4).map(|b| f32::from_le_bytes([b[0], b[1], b[2], b[3]])).collect();
        self.inner.push_pcm(&samples, sample_rate, channels.clamp(1, 64) as u16);
    }
}

/// 把原生平台层适配成内核的 HostPlatform。
struct PlatformBridge(Arc<dyn HostPlatform>);

impl hp::HostPlatform for PlatformBridge {
    fn list_displays(&self) -> Vec<pp::DisplayInfo> {
        self.0.list_displays().into_iter().map(Into::into).collect()
    }
    fn start_capture(&self, display: u32, max_fps: u32, bitrate_kbps: u32, codecs: Vec<pp::VideoCodec>, sink: Arc<dyn FrameSink>) -> std::result::Result<hp::CaptureStarted, String> {
        let s = Arc::new(EncodedFrameSink { inner: sink });
        match self.0.start_capture(display, CaptureOptions { max_fps, bitrate_kbps, codecs: codecs.into_iter().map(Into::into).collect() }, s) {
            Some(c) => Ok(hp::CaptureStarted { width: c.width, height: c.height, codec: c.codec.into() }),
            None => Err("对方 Mac 无法开始截屏：多半是还没有允许 LemonGalaxy 录制屏幕。请在那台 Mac 上打开 LemonGalaxy 的「系统权限」，开启「屏幕录制」".into()),
        }
    }
    fn stop_capture(&self, display: u32) {
        self.0.stop_capture(display)
    }
    fn request_keyframe(&self, display: u32) {
        self.0.request_keyframe(display)
    }
    fn set_bitrate(&self, display: u32, kbps: u32) {
        self.0.set_bitrate(display, kbps)
    }
    fn inject(&self, display: u32, ev: pp::InputEvent) {
        self.0.inject(display, ev.into())
    }
    fn screenshot(&self, display: u32, max_w: u32, max_h: u32) -> Option<pp::ImageData> {
        self.0.screenshot(display, max_w, max_h).map(Into::into)
    }
    fn ui_tree(&self, display: u32, max_nodes: u32) -> Option<String> {
        self.0.ui_tree(display, max_nodes)
    }
    fn computer_use(&self, request: &str) -> Option<(String, Option<pp::ImageData>)> {
        self.0.computer_use(request.to_string()).map(|r| (r.text, r.image.map(Into::into)))
    }
    fn clipboard_get(&self) -> Option<pp::ClipboardData> {
        self.0.clipboard_get().map(Into::into)
    }
    fn clipboard_set(&self, d: pp::ClipboardData) {
        self.0.clipboard_set(d.into())
    }
    fn clipboard_set_offer(&self, offer: pp::ClipOffer, source: Arc<dyn galaxy_host::clipoffer::ClipSource>) -> std::result::Result<(), String> {
        match self.0.clipboard_set_offer((&offer).into(), Arc::new(ClipSource { inner: source })) {
            None => Ok(()),
            Some(e) => Err(e),
        }
    }
    fn set_privacy(&self, on: bool) -> bool {
        self.0.set_privacy(on)
    }
    fn set_cursor_in_video(&self, display: u32, show: bool) {
        self.0.set_cursor_in_video(display, show)
    }
    fn start_audio(&self, sink: Arc<dyn galaxy_host::audio::AudioSink>) -> std::result::Result<(), String> {
        if self.0.start_audio(Arc::new(AudioPcmSink { inner: sink })) {
            Ok(())
        } else {
            Err("对方 Mac 无法采集声音：系统声音也需要「屏幕录制」授权。请在那台 Mac 上打开 LemonGalaxy 的「系统权限」开启".into())
        }
    }
    fn stop_audio(&self) {
        self.0.stop_audio()
    }
    fn capabilities(&self) -> Vec<String> {
        self.0.capabilities()
    }
    fn virtual_display_max(&self) -> u32 {
        self.0.virtual_display_max()
    }
    fn add_virtual_display(&self, width: u32, height: u32, refresh: u32) -> std::result::Result<pp::DisplayInfo, String> {
        let r = self.0.add_virtual_display(width, height, refresh);
        match (r.display, r.error) {
            (Some(d), _) => Ok(pp::DisplayInfo { is_virtual: true, ..d.into() }),
            (None, e) => Err(e.filter(|e| !e.is_empty()).unwrap_or_else(|| "加虚拟屏失败".into())),
        }
    }
    fn remove_virtual_display(&self, id: u32) -> std::result::Result<(), String> {
        match self.0.remove_virtual_display(id) {
            None => Ok(()),
            Some(e) => Err(e),
        }
    }
    fn virtual_display_ids(&self) -> Vec<u32> {
        self.0.virtual_display_ids()
    }
    fn needs_headless_display(&self) -> bool {
        self.0.needs_headless_display()
    }
}

struct EventsBridge {
    listener: Arc<dyn HostListener>,
    pending: Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>>,
    host: std::sync::Weak<galaxy_host::HostService>,
}

impl galaxy_host::HostEvents for EventsBridge {
    fn on_status(&self, s: &galaxy_host::HostStatus) {
        let mut st = convert_status(s);
        if let Some(h) = self.host.upgrade() {
            st.accounts = accounts_of(&h);
        }
        self.listener.on_status(st);
    }
    fn ask_assist(&self, from_user: String, from_device: String) -> futures::future::BoxFuture<'static, bool> {
        let id = uuid::Uuid::new_v4().simple().to_string();
        let (tx, rx) = oneshot::channel();
        self.pending.lock().insert(id.clone(), tx);
        self.listener.on_assist_request(id, from_user, from_device);
        Box::pin(async move { rx.await.unwrap_or(false) })
    }
    fn on_session_started(&self, s: &galaxy_host::service::SessionInfo) {
        self.listener.on_session_started(s.clone().into());
    }
    fn on_session_ended(&self, id: &str) {
        self.listener.on_session_ended(id.to_string());
    }
    fn on_ai_activity(&self, session: &str, desc: &str) {
        self.listener.on_ai_activity(session.to_string(), desc.to_string());
    }
}

fn convert_status(s: &galaxy_host::HostStatus) -> HostStatus {
    HostStatus {
        online: s.online,
        remote_enabled: s.remote_enabled,
        device_id: s.device_id.clone(),
        public_ip: s.public_ip.clone(),
        accounts: vec![],
        sessions: s.sessions.iter().cloned().map(Into::into).collect(),
        assist: s.assist.clone().map(|(d, c)| AssistInfo { device_code: d, code: c }),
    }
}

#[derive(uniffi::Object)]
pub struct HostService {
    pub(crate) inner: Arc<galaxy_host::HostService>,
    pending: Arc<Mutex<HashMap<String, oneshot::Sender<bool>>>>,
}

impl HostService {
    pub(crate) fn wrap(inner: Arc<galaxy_host::HostService>) -> Arc<Self> {
        Arc::new(Self { inner, pending: Default::default() })
    }
}

#[uniffi::export]
impl HostService {
    pub fn status(&self) -> HostStatus {
        let mut st = convert_status(&self.inner.status());
        st.accounts = self.accounts();
        st
    }

    pub fn set_platform(&self, platform: Arc<dyn HostPlatform>) {
        self.inner.set_platform(Arc::new(PlatformBridge(platform)));
    }

    /// 远程看过桌面的会话都结束后自动锁屏（默认关）。
    pub fn set_lock_on_end(&self, on: bool) {
        self.inner.set_lock_on_end(on);
    }

    pub fn lock_on_end(&self) -> bool {
        self.inner.lock_on_end()
    }

    /// 无头兜底屏设置（与命令行 `lemon-galaxy-worker headless-display` 相同）：本机没有亮着的显示器时，
    /// 主控打开屏幕列表就自动加一块虚拟屏，最后一个会话结束 10 秒后删掉。
    /// 返回 "" = 默认（1920x1080@60）、"off" = 关闭、"宽x高@刷新率" = 自定义。
    pub fn headless_display(&self) -> String {
        // 手改 host.json 写错的值内核当作关闭，这里同样显示为关闭
        normalize_headless(&self.inner.state().headless_display).unwrap_or_else(|| "off".into())
    }

    /// 改无头兜底屏设置：""（或 "default"）、"off"、"宽x高[@刷新率]"。写法不对或分辨率不支持时返回 false，设置不变。
    pub fn set_headless_display(&self, value: String) -> bool {
        match normalize_headless(&value) {
            Some(v) => {
                self.inner.set_headless_display(&v);
                true
            }
            None => false,
        }
    }

    pub fn set_listener(&self, listener: Arc<dyn HostListener>) {
        self.inner.set_events(Arc::new(EventsBridge { listener, pending: self.pending.clone(), host: Arc::downgrade(&self.inner) }));
    }

    pub fn accounts(&self) -> Vec<HostAccount> {
        accounts_of(&self.inner)
    }

    /// 断开一个会话（status().sessions 里的 id）。
    pub fn disconnect_session(&self, id: String) -> bool {
        self.inner.disconnect_session(&id)
    }

    /// 修改某账号在本机的权限（只能在本机修改）。
    pub fn update_account_policy(&self, user_id: u64, policy: HostPolicy) {
        self.inner.update_policy(user_id, policy.into());
    }

    pub fn set_remote_enabled(&self, enabled: bool) {
        self.inner.set_remote_enabled(enabled);
    }

    pub fn disconnect_all(&self) {
        self.inner.disconnect_all();
    }

    pub fn stop_ai(&self) {
        self.inner.stop_ai();
    }

    /// 开启临时协助，等到服务器分配设备码后返回。
    pub async fn start_assist(&self) -> Result<AssistInfo> {
        let h = self.inner.clone();
        run(async move {
            let code = h.start_assist();
            for _ in 0..100 {
                if let Some((d, c)) = h.status().assist {
                    return Ok(AssistInfo { device_code: d, code: c });
                }
                tokio::time::sleep(std::time::Duration::from_millis(100)).await;
            }
            let _ = code;
            Err(crate::GalaxyError::Network { detail: "连不上服务器，无法开启临时协助".into() })
        })
        .await
    }

    pub fn stop_assist(&self) {
        let h = self.inner.clone();
        rt().spawn(async move { h.stop_assist() });
    }

    /// 自定义验证码（8 到 16 位字母数字），None 为每次随机。
    pub fn set_assist_code(&self, code: Option<String>) {
        self.inner.set_assist_code(code);
    }

    pub fn respond_assist(&self, request_id: String, allow: bool) {
        if let Some(tx) = self.pending.lock().remove(&request_id) {
            let _ = tx.send(allow);
        }
    }

    pub fn recent_events(&self, limit: u32) -> Vec<HostEvent> {
        self.inner.recent_events(limit as usize).into_iter().map(Into::into).collect()
    }
}

/// 无头兜底屏设置的规范写法：默认为 ""，关闭为 "off"，自定义为 "宽x高@刷新率"；写法不对或分辨率不支持为 None。
fn normalize_headless(v: &str) -> Option<String> {
    let t = v.trim().to_ascii_lowercase();
    if t.is_empty() || t == "default" {
        return Some(String::new());
    }
    // 关闭的几种写法与内核 parse_headless_display 一致
    if matches!(t.as_str(), "off" | "no" | "false" | "0") {
        return Some("off".into());
    }
    galaxy_host::accounts::parse_headless_display(&t).map(|(w, h, hz)| format!("{w}x{h}@{hz}"))
}

#[cfg(test)]
mod headless_tests {
    use super::normalize_headless as n;
    #[test]
    fn normalize() {
        assert_eq!(n("").as_deref(), Some(""));
        assert_eq!(n(" Default ").as_deref(), Some(""));
        assert_eq!(n("OFF").as_deref(), Some("off"));
        assert_eq!(n("2560x1440").as_deref(), Some("2560x1440@60"));
        assert_eq!(n("3840X2160@30").as_deref(), Some("3840x2160@30"));
        assert_eq!(n("100x100"), None);
        assert_eq!(n("abc"), None);
    }
}

fn accounts_of(h: &galaxy_host::HostService) -> Vec<HostAccount> {
    h.state()
        .accounts
        .into_iter()
        .map(|a| HostAccount {
            user_id: a.user_id,
            username: a.username,
            display_name: a.display_name,
            status: match a.status {
                galaxy_host::AccountStatus::Active => AccountStatus::Active,
                galaxy_host::AccountStatus::NeedsRelogin => AccountStatus::NeedsRelogin,
            },
            policy: a.policy.into(),
        })
        .collect()
}

/// 主控端剪贴板文件清单的内容来源（被控端平台层粘贴时用）。
#[derive(uniffi::Object)]
pub struct ClipSource {
    inner: Arc<dyn galaxy_host::clipoffer::ClipSource>,
}

#[uniffi::export]
impl ClipSource {
    /// 打开清单第 `index` 项（文件）从 `offset` 读到末尾。会阻塞到主控端应答：在后台线程里调用。
    pub fn open(&self, index: u32, offset: u64) -> Result<Arc<crate::session::ClipReader>> {
        let (size, r) = self.inner.open(index, offset).map_err(|detail| crate::GalaxyError::Other { detail })?;
        Ok(crate::session::ClipReader::new(size, r))
    }
}
