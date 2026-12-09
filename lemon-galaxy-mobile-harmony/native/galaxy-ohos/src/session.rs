//! 会话：设备（Peer）、SSH 主机（SshPeer）、终端（Terminal）、远程画面（Display）。

use crate::client::platform_str;
use crate::decoder::Decoder;
use crate::{core_err, emit, other_err, CoreResult, JsCallback};
use galaxy_ffi as g;
use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::*;
use parking_lot::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::Instant;

fn path_kind(k: g::PathKind) -> String {
    match k {
        g::PathKind::Connecting => "connecting",
        g::PathKind::Lan => "lan",
        g::PathKind::Direct => "direct",
        g::PathKind::RelayUdp => "relayUdp",
        g::PathKind::RelayTcp => "relayTcp",
        g::PathKind::Closed => "closed",
    }
    .into()
}

#[napi(object)]
pub struct PathJs {
    /// connecting / lan / direct / relayUdp / relayTcp / closed
    pub kind: String,
    pub rtt_ms: u32,
    pub remote_addr: String,
}

fn path_js(p: g::PathInfo) -> PathJs {
    PathJs { kind: path_kind(p.kind), rtt_ms: p.rtt_ms, remote_addr: p.remote_addr }
}

#[napi(object)]
pub struct PeerInfoJs {
    pub device_id: String,
    pub hostname: String,
    pub platform: String,
    pub os_version: String,
    pub arch: String,
    pub system_user: String,
    pub shell: String,
    pub can_view: bool,
    pub can_control: bool,
    pub can_files: bool,
    pub can_terminal: bool,
    pub can_clipboard: bool,
    pub capabilities: Vec<String>,
    pub path: PathJs,
}

#[napi(object)]
pub struct DisplayInfoJs {
    pub id: u32,
    pub name: String,
    pub width: u32,
    pub height: u32,
    pub scale: f64,
    pub primary: bool,
    pub is_virtual: bool,
}

#[napi(object)]
pub struct TermSessionJs {
    pub id: String,
    pub title: String,
    pub created_at: i64,
    pub attached: bool,
}

#[napi(object)]
pub struct SshInfoJs {
    pub host_id: String,
    pub label: String,
    pub host: String,
    pub port: u32,
    pub username: String,
    pub via: String,
}

struct PeerEvents(Arc<JsCallback>);

impl g::PeerListener for PeerEvents {
    fn on_path_changed(&self, p: g::PathInfo) {
        emit(&self.0, serde_json::json!({ "type": "path", "kind": path_kind(p.kind), "rttMs": p.rtt_ms, "remoteAddr": p.remote_addr }));
    }
    fn on_closed(&self, reason: String) {
        emit(&self.0, serde_json::json!({ "type": "closed", "reason": reason }));
    }
}

/// 到一台 LemonGalaxy 设备的会话。
#[napi]
pub struct Peer {
    pub(crate) inner: Arc<g::PeerSession>,
}

impl Peer {
    pub(crate) fn wrap(inner: Arc<g::PeerSession>) -> Self {
        Self { inner }
    }
}

#[napi]
impl Peer {
    #[napi]
    pub fn info(&self) -> PeerInfoJs {
        let i = self.inner.info();
        PeerInfoJs {
            device_id: i.device_id,
            hostname: i.hostname,
            platform: platform_str(i.platform),
            os_version: i.os_version,
            arch: i.arch,
            system_user: i.system_user,
            shell: i.shell,
            can_view: i.permissions.view,
            can_control: i.permissions.control,
            can_files: i.permissions.files,
            can_terminal: i.permissions.terminal,
            can_clipboard: i.permissions.clipboard,
            capabilities: i.capabilities,
            path: path_js(i.path),
        }
    }

    #[napi]
    pub fn path(&self) -> PathJs {
        path_js(self.inner.path())
    }

    /// 路径是中转时经哪台中转节点（节点名称）；null = 经主服务器中转（或不是中转）
    #[napi]
    pub fn relay_node(&self) -> Option<String> {
        self.inner.relay_node()
    }

    #[napi]
    pub fn is_closed(&self) -> bool {
        self.inner.is_closed()
    }

    /// {"type":"path","kind":"direct","rttMs":12,"remoteAddr":"..."} / {"type":"closed","reason":"..."}
    #[napi]
    pub fn set_listener(&self, listener: JsCallback) {
        self.inner.set_listener(Arc::new(PeerEvents(Arc::new(listener))));
    }

    #[napi]
    pub fn disconnect(&self) {
        self.inner.disconnect()
    }

    #[napi]
    pub async fn list_displays(&self) -> CoreResult<Vec<DisplayInfoJs>> {
        let l = self.inner.list_displays().await.map_err(core_err)?;
        Ok(l.into_iter()
            .map(|d| DisplayInfoJs { id: d.id, name: d.name, width: d.width, height: d.height, scale: d.scale as f64, primary: d.primary, is_virtual: d.is_virtual })
            .collect())
    }

    #[napi]
    pub async fn list_terminals(&self) -> CoreResult<Vec<TermSessionJs>> {
        let l = self.inner.list_terminals().await.map_err(core_err)?;
        Ok(l.into_iter().map(|t| TermSessionJs { id: t.id, title: t.title, created_at: t.created_at, attached: t.attached }).collect())
    }

    #[napi]
    pub async fn kill_terminal(&self, session_id: String) -> CoreResult<()> {
        self.inner.kill_terminal(session_id).await.map_err(core_err)
    }

    /// 打开终端；`attach_session` 是要接续的被控端会话 id（没有则新开）。
    #[napi]
    pub async fn open_terminal(&self, cols: u32, rows: u32, attach_session: Option<String>, listener: JsCallback) -> CoreResult<Terminal> {
        let (screen, sink, state) = Terminal::prepare(cols, rows, listener);
        let opts = g::TerminalOptions {
            attach_session,
            shell: None,
            cols: cols as u16,
            rows: rows as u16,
            env: vec![g::EnvVar { name: "TERM".into(), value: "xterm-256color".into() }, g::EnvVar { name: "COLORTERM".into(), value: "truecolor".into() }],
        };
        let ch = self.inner.open_terminal(opts, sink).await.map_err(core_err)?;
        Ok(Terminal { ch, screen, state })
    }

    /// 打开一块屏幕的画面。`surface_id` 是 XComponent 的表面（XComponentController.getXComponentSurfaceId()）。
    /// 事件：{"type":"config","width":1920,"height":1080} / {"type":"firstFrame"} / {"type":"closed","reason":"..."}
    #[napi]
    pub async fn open_display(&self, display_id: u32, max_fps: u32, bitrate_kbps: u32, view_only: bool, surface_id: String, listener: JsCallback) -> CoreResult<Display> {
        let events = Arc::new(listener);
        let decoder = Decoder::new();
        let sid: u64 = surface_id.parse().unwrap_or(0);
        if !decoder.set_surface(sid) {
            return Err(other_err("画面表面不可用"));
        }
        {
            let ev = events.clone();
            decoder.set_first_frame_listener(Box::new(move || emit(&ev, serde_json::json!({ "type": "firstFrame" }))));
        }
        let shared = Arc::new(VideoShared {
            decoder: decoder.clone(),
            events: events.clone(),
            config: Mutex::new(None),
            channel: OnceLock::new(),
            last_key_req: Mutex::new(None),
            cursor: Mutex::new((0, 0, true)),
            cursor_pending: AtomicBool::new(false),
            cursor_shape: Mutex::new(None),
        });
        let mut codecs = vec![g::VideoCodec::H264];
        if crate::decoder::supports_hevc() {
            codecs.insert(0, g::VideoCodec::H265);
        }
        let opts = g::DisplayOptions { display_id, max_fps, bitrate_kbps, codecs, view_only };
        let ch = self.inner.open_display(opts, Arc::new(VideoEvents(shared.clone()))).await.map_err(core_err)?;
        let _ = shared.channel.set(ch.clone());
        Ok(Display { ch, shared })
    }

    /// 隐私屏（能力 "privacy"，要控制权限）。
    #[napi]
    pub async fn set_privacy(&self, on: bool) -> CoreResult<()> {
        self.inner.set_privacy(on).await.map_err(core_err)
    }

    /// 远端剪贴板文字（没有文字时为空）。
    #[napi]
    pub async fn clipboard_get_text(&self) -> CoreResult<Option<String>> {
        Ok(match self.inner.clipboard_get().await.map_err(core_err)? {
            Some(g::ClipboardData::Text { text }) => Some(text),
            _ => None,
        })
    }

    #[napi]
    pub async fn clipboard_set_text(&self, text: String) -> CoreResult<()> {
        self.inner.clipboard_set(g::ClipboardData::Text { text }).await.map_err(core_err)
    }
}

/// SSH 直连会话。
#[napi]
pub struct SshPeer {
    pub(crate) inner: Arc<g::SshSession>,
}

impl SshPeer {
    pub(crate) fn wrap(inner: Arc<g::SshSession>) -> Self {
        Self { inner }
    }
}

#[napi]
impl SshPeer {
    #[napi]
    pub fn info(&self) -> SshInfoJs {
        let i = self.inner.info();
        SshInfoJs { host_id: i.host_id, label: i.label, host: i.host, port: i.port as u32, username: i.username, via: i.via }
    }

    #[napi]
    pub fn is_closed(&self) -> bool {
        self.inner.is_closed()
    }

    #[napi]
    pub fn disconnect(&self) {
        self.inner.disconnect()
    }

    #[napi]
    pub async fn open_terminal(&self, cols: u32, rows: u32, listener: JsCallback) -> CoreResult<Terminal> {
        let (screen, sink, state) = Terminal::prepare(cols, rows, listener);
        let opts = g::TerminalOptions {
            attach_session: None,
            shell: None,
            cols: cols as u16,
            rows: rows as u16,
            env: vec![g::EnvVar { name: "TERM".into(), value: "xterm-256color".into() }, g::EnvVar { name: "COLORTERM".into(), value: "truecolor".into() }],
        };
        let ch = self.inner.open_terminal(opts, sink).await.map_err(core_err)?;
        Ok(Terminal { ch, screen, state })
    }
}

// ---------------- 终端 ----------------

struct TermState {
    events: Arc<JsCallback>,
    /// 已通知「有新输出」、ArkTS 还没取快照：不再重复通知（快照时清掉）
    pending: AtomicBool,
}

struct TermSink {
    screen: Arc<g::TerminalScreen>,
    state: Arc<TermState>,
}

impl g::TerminalSink for TermSink {
    fn on_output(&self, data: Vec<u8>) {
        self.screen.feed(data);
        if !self.state.pending.swap(true, Ordering::SeqCst) {
            emit(&self.state.events, serde_json::json!({ "type": "output" }));
        }
    }
    fn on_exit(&self, code: Option<i32>) {
        emit(&self.state.events, serde_json::json!({ "type": "exit", "code": code }));
    }
}

#[napi(object)]
pub struct TermSpanJs {
    pub text: String,
    pub cells: u32,
    /// 0 默认色；0x0100_00nn 调色板第 nn 号；0x0200_0000 | RRGGBB 真彩色
    pub fg: u32,
    pub bg: u32,
    /// 1 粗体、2 斜体、4 下划线、8 反色
    pub flags: u32,
}

#[napi(object)]
pub struct TermLineJs {
    pub spans: Vec<TermSpanJs>,
    pub wrapped: bool,
}

#[napi(object)]
pub struct TermStateJs {
    pub rows: u32,
    pub cols: u32,
    pub lines: Vec<TermLineJs>,
    pub cursor_row: u32,
    pub cursor_col: u32,
    pub cursor_visible: bool,
    pub title: String,
    pub alternate_screen: bool,
    pub application_cursor: bool,
    pub bracketed_paste: bool,
    /// none / press / pressRelease / buttonMotion / anyMotion
    pub mouse_mode: String,
    pub mouse_sgr: bool,
    pub scroll_offset: u32,
    pub scrollback_len: u32,
    pub bell_count: u32,
}

/// 一个终端：通道 + 内核的屏幕模型。事件：{"type":"output"}（有新输出，取 snapshot 重画）/ {"type":"exit","code":0}
#[napi]
pub struct Terminal {
    ch: Arc<g::TerminalChannel>,
    screen: Arc<g::TerminalScreen>,
    state: Arc<TermState>,
}

impl Terminal {
    fn prepare(cols: u32, rows: u32, listener: JsCallback) -> (Arc<g::TerminalScreen>, Arc<dyn g::TerminalSink>, Arc<TermState>) {
        let screen = g::TerminalScreen::new(rows as u16, cols as u16, 5000);
        let state = Arc::new(TermState { events: Arc::new(listener), pending: AtomicBool::new(false) });
        let sink: Arc<dyn g::TerminalSink> = Arc::new(TermSink { screen: screen.clone(), state: state.clone() });
        (screen, sink, state)
    }
}

#[napi]
impl Terminal {
    #[napi]
    pub fn session_id(&self) -> String {
        self.ch.session_id()
    }

    #[napi]
    pub fn title(&self) -> String {
        self.ch.title()
    }

    /// 按键与粘贴（UTF-8 文字）。
    #[napi]
    pub fn write(&self, text: String) {
        self.ch.write(text.into_bytes())
    }

    #[napi]
    pub fn write_bytes(&self, data: Uint8Array) {
        self.ch.write(data.to_vec())
    }

    #[napi]
    pub fn resize(&self, cols: u32, rows: u32) {
        self.screen.resize(rows as u16, cols as u16);
        self.ch.resize(cols as u16, rows as u16)
    }

    /// 断开但被控端保留会话（之后可以接续）。
    #[napi]
    pub fn detach(&self) {
        self.ch.detach()
    }

    #[napi]
    pub fn kill(&self) {
        self.ch.kill()
    }

    /// 当前屏幕（`scroll_offset` 为往上翻看的行数，0 为最底部）。
    #[napi]
    pub fn snapshot(&self, scroll_offset: u32) -> TermStateJs {
        self.state.pending.store(false, Ordering::SeqCst);
        let s = self.screen.state(scroll_offset);
        TermStateJs {
            rows: s.rows as u32,
            cols: s.cols as u32,
            lines: s
                .lines
                .into_iter()
                .map(|l| TermLineJs { spans: l.spans.into_iter().map(|p| TermSpanJs { text: p.text, cells: p.cells as u32, fg: p.fg, bg: p.bg, flags: p.flags as u32 }).collect(), wrapped: l.wrapped })
                .collect(),
            cursor_row: s.cursor_row as u32,
            cursor_col: s.cursor_col as u32,
            cursor_visible: s.cursor_visible,
            title: s.title,
            alternate_screen: s.alternate_screen,
            application_cursor: s.application_cursor,
            bracketed_paste: s.bracketed_paste,
            mouse_mode: match s.mouse_mode {
                g::TermMouseMode::None => "none",
                g::TermMouseMode::Press => "press",
                g::TermMouseMode::PressRelease => "pressRelease",
                g::TermMouseMode::ButtonMotion => "buttonMotion",
                g::TermMouseMode::AnyMotion => "anyMotion",
            }
            .into(),
            mouse_sgr: s.mouse_sgr,
            scroll_offset: s.scroll_offset,
            scrollback_len: s.scrollback_len,
            bell_count: s.bell_count,
        }
    }

    /// 可见区域里两点之间的文字（选中复制），行列从 0 开始，含终点。
    #[napi]
    pub fn text_between(&self, start_row: u32, start_col: u32, end_row: u32, end_col: u32) -> String {
        self.screen.text_between(start_row as u16, start_col as u16, end_row as u16, end_col as u16)
    }

    #[napi]
    pub fn text(&self) -> String {
        self.screen.text()
    }
}

// ---------------- 远程画面 ----------------

#[derive(Clone, Copy)]
struct VideoConfig {
    hevc: bool,
    width: u32,
    height: u32,
}

pub(crate) struct VideoShared {
    decoder: Arc<Decoder>,
    events: Arc<JsCallback>,
    config: Mutex<Option<VideoConfig>>,
    channel: OnceLock<Arc<g::DisplayChannel>>,
    last_key_req: Mutex<Option<Instant>>,
    /// 被控端回报的光标（画面像素、热点），开了 set_client_cursor 才有
    cursor: Mutex<(i32, i32, bool)>,
    /// 已通知「光标动了」、ArkTS 还没取：不再重复通知
    cursor_pending: AtomicBool,
    /// 被控端最新的光标形状（开了 set_cursor_shapes 才有；remote_tools.rs 取）
    pub(crate) cursor_shape: Mutex<Option<g::CursorShapeInfo>>,
}

impl VideoShared {
    /// 解码器丢了帧、要从下一个关键帧接上：向被控端要关键帧（最多 300 ms 一次）。
    fn want_keyframe(&self) {
        let mut last = self.last_key_req.lock();
        if last.map(|t| t.elapsed().as_millis() < 300).unwrap_or(false) {
            return;
        }
        *last = Some(Instant::now());
        if let Some(ch) = self.channel.get() {
            ch.request_keyframe();
        }
    }

    fn ensure_decoder(&self) -> bool {
        if self.decoder.is_running() {
            return true;
        }
        let Some(c) = *self.config.lock() else { return false };
        if !self.decoder.has_surface() {
            return false;
        }
        let ok = self.decoder.start(c.hevc, c.width, c.height);
        if ok {
            // 新解码器要从关键帧开始
            self.want_keyframe();
        }
        ok
    }
}

struct VideoEvents(Arc<VideoShared>);

impl g::VideoSink for VideoEvents {
    fn on_config(&self, codec: g::VideoCodec, width: u32, height: u32) {
        let s = &self.0;
        *s.config.lock() = Some(VideoConfig { hevc: codec == g::VideoCodec::H265, width, height });
        s.decoder.stop();
        s.ensure_decoder();
        emit(&s.events, serde_json::json!({ "type": "config", "width": width, "height": height, "codec": if codec == g::VideoCodec::H265 { "h265" } else { "h264" } }));
    }

    fn on_frame(&self, data: Vec<u8>, pts_us: u64, keyframe: bool) {
        let s = &self.0;
        if !s.ensure_decoder() {
            return;
        }
        if !s.decoder.submit(&data, pts_us, keyframe) {
            s.want_keyframe();
        }
    }

    fn on_cursor(&self, x: i32, y: i32, visible: bool) {
        *self.0.cursor.lock() = (x, y, visible);
        if !self.0.cursor_pending.swap(true, Ordering::SeqCst) {
            emit(&self.0.events, serde_json::json!({ "type": "cursor" }));
        }
    }

    fn on_cursor_shape(&self, shape: g::CursorShapeInfo) {
        let id = shape.id;
        *self.0.cursor_shape.lock() = Some(shape);
        emit(&self.0.events, serde_json::json!({ "type": "cursorShape", "id": id.to_string() }));
    }

    fn on_closed(&self, reason: String) {
        self.0.decoder.stop();
        emit(&self.0.events, serde_json::json!({ "type": "closed", "reason": reason }));
    }
}

#[napi(object)]
pub struct CursorJs {
    pub x: i32,
    pub y: i32,
    pub visible: bool,
}

/// 一路远程画面与输入。坐标一律是被控屏幕像素。
#[napi]
pub struct Display {
    pub(crate) ch: Arc<g::DisplayChannel>,
    pub(crate) shared: Arc<VideoShared>,
}

fn button(name: &str) -> g::PointerButton {
    match name {
        "right" => g::PointerButton::Right,
        "middle" => g::PointerButton::Middle,
        "back" => g::PointerButton::Back,
        "forward" => g::PointerButton::Forward,
        _ => g::PointerButton::Left,
    }
}

#[napi]
impl Display {
    #[napi]
    pub fn mouse_move(&self, x: i32, y: i32) {
        self.ch.send_input(g::InputEvent::MouseMove { x, y })
    }

    /// `button`：left / right / middle / back / forward
    #[napi]
    pub fn mouse_button(&self, button_name: String, down: bool, x: i32, y: i32) {
        self.ch.send_input(g::InputEvent::MouseButton { button: button(&button_name), down, x, y })
    }

    /// 滚轮（一格 120，与 Windows 一致；正值向上 / 向右）。
    #[napi]
    pub fn wheel(&self, dx: i32, dy: i32) {
        self.ch.send_input(g::InputEvent::Wheel { dx, dy })
    }

    /// USB HID 键码（Keyboard/Keypad Page）。
    #[napi]
    pub fn key(&self, hid_usage: u32, down: bool) {
        self.ch.send_input(g::InputEvent::Key { hid_usage, down })
    }

    /// 直接输入文字（输入法的结果）。
    #[napi]
    pub fn text(&self, text: String) {
        self.ch.send_input(g::InputEvent::Text { text })
    }

    /// 触控（被控端支持触摸注入时）：`phase` began / moved / ended / cancelled。
    #[napi]
    pub fn touch(&self, id: u32, phase: String, x: i32, y: i32) {
        let phase = match phase.as_str() {
            "began" => g::TouchPhase::Began,
            "moved" => g::TouchPhase::Moved,
            "ended" => g::TouchPhase::Ended,
            _ => g::TouchPhase::Cancelled,
        };
        self.ch.send_input(g::InputEvent::Touch { id, phase, x, y })
    }

    /// 特殊组合键：ctrlAltDel / lockScreen / altTab / winKey / taskManager / showDesktop
    #[napi]
    pub fn combo(&self, name: String) {
        let combo = match name.as_str() {
            "ctrlAltDel" => g::ComboKey::CtrlAltDel,
            "lockScreen" => g::ComboKey::LockScreen,
            "altTab" => g::ComboKey::AltTab,
            "taskManager" => g::ComboKey::TaskManager,
            "showDesktop" => g::ComboKey::ShowDesktop,
            _ => g::ComboKey::WinKey,
        };
        self.ch.send_input(g::InputEvent::SpecialCombo { combo })
    }

    #[napi]
    pub fn request_keyframe(&self) {
        self.ch.request_keyframe()
    }

    /// 主控端自己画光标（能力 "client_cursor"）：画面里不再画，位置经 {"type":"cursor"} 事件通知、cursor() 取。
    #[napi]
    pub fn set_client_cursor(&self, on: bool) {
        self.ch.set_client_cursor(on)
    }

    /// 被控端最新回报的光标位置（取了之后才会再通知下一次）。
    #[napi]
    pub fn cursor(&self) -> CursorJs {
        self.shared.cursor_pending.store(false, Ordering::SeqCst);
        let (x, y, visible) = *self.shared.cursor.lock();
        CursorJs { x, y, visible }
    }

    #[napi]
    pub fn set_bitrate(&self, kbps: u32) {
        self.ch.set_bitrate(kbps)
    }

    /// 换表面（XComponent 重建、从后台回来）；"" 或 "0" 表示表面没了，停掉解码器。
    #[napi]
    pub fn set_surface(&self, surface_id: String) -> bool {
        let sid: u64 = surface_id.parse().unwrap_or(0);
        let ok = self.shared.decoder.set_surface(sid);
        if ok && sid != 0 && self.shared.ensure_decoder() {
            self.ch.request_keyframe();
        }
        ok
    }

    #[napi]
    pub fn stop(&self) {
        self.ch.stop();
        self.shared.decoder.stop();
    }
}
