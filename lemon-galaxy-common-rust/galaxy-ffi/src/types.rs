//! 导出给原生界面的记录与枚举（与 docs/ffi.md 对应）。

use galaxy_proto as p;

// ---------------- 基础枚举 ----------------

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum Platform {
    Macos,
    Windows,
    Linux,
    Android,
    Ios,
    Harmonyos,
}

impl From<p::Platform> for Platform {
    fn from(x: p::Platform) -> Self {
        match x {
            p::Platform::Macos => Self::Macos,
            p::Platform::Windows => Self::Windows,
            p::Platform::Linux => Self::Linux,
            p::Platform::Android => Self::Android,
            p::Platform::Ios => Self::Ios,
            p::Platform::Harmonyos => Self::Harmonyos,
        }
    }
}
impl From<Platform> for p::Platform {
    fn from(x: Platform) -> Self {
        match x {
            Platform::Macos => Self::Macos,
            Platform::Windows => Self::Windows,
            Platform::Linux => Self::Linux,
            Platform::Android => Self::Android,
            Platform::Ios => Self::Ios,
            Platform::Harmonyos => Self::Harmonyos,
        }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceKind {
    Control,
    Worker,
    Mobile,
}

impl From<p::DeviceKind> for DeviceKind {
    fn from(x: p::DeviceKind) -> Self {
        match x {
            p::DeviceKind::Control => Self::Control,
            p::DeviceKind::Worker => Self::Worker,
            p::DeviceKind::Mobile => Self::Mobile,
        }
    }
}
impl From<DeviceKind> for p::DeviceKind {
    fn from(x: DeviceKind) -> Self {
        match x {
            DeviceKind::Control => Self::Control,
            DeviceKind::Worker => Self::Worker,
            DeviceKind::Mobile => Self::Mobile,
        }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum AiMode {
    Off,
    ReadOnly,
    ConfirmAll,
    ConfirmDangerous,
    FullTrust,
}

impl From<p::AiMode> for AiMode {
    fn from(x: p::AiMode) -> Self {
        match x {
            p::AiMode::Off => Self::Off,
            p::AiMode::ReadOnly => Self::ReadOnly,
            p::AiMode::ConfirmAll => Self::ConfirmAll,
            p::AiMode::ConfirmDangerous => Self::ConfirmDangerous,
            p::AiMode::FullTrust => Self::FullTrust,
        }
    }
}
impl From<AiMode> for p::AiMode {
    fn from(x: AiMode) -> Self {
        match x {
            AiMode::Off => Self::Off,
            AiMode::ReadOnly => Self::ReadOnly,
            AiMode::ConfirmAll => Self::ConfirmAll,
            AiMode::ConfirmDangerous => Self::ConfirmDangerous,
            AiMode::FullTrust => Self::FullTrust,
        }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum PathKind {
    Connecting,
    Lan,
    Direct,
    RelayUdp,
    RelayTcp,
    Closed,
}

impl From<p::PathKind> for PathKind {
    fn from(x: p::PathKind) -> Self {
        match x {
            p::PathKind::Connecting => Self::Connecting,
            p::PathKind::Lan => Self::Lan,
            p::PathKind::Direct => Self::Direct,
            p::PathKind::RelayUdp => Self::RelayUdp,
            p::PathKind::RelayTcp => Self::RelayTcp,
            p::PathKind::Closed => Self::Closed,
        }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum ClientState {
    LoggedOut,
    Connecting,
    Online,
    Offline,
}

/// 扫码登录：要显示的二维码
#[derive(uniffi::Record, Clone, Debug)]
pub struct QrCodeImage {
    /// 画进二维码的文字
    pub text: String,
    /// 点阵边长（不含四周留白，画的时候四周留 4 格）
    pub size: u32,
    /// size×size 个格子，按行排列，1 = 深色
    pub modules: Vec<u8>,
    /// 有效秒数
    pub expires_in: u32,
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq)]
pub enum QrLoginState {
    Waiting,
    /// 手机已扫到，等手机上确认
    Scanned { username: String, display_name: String },
    /// 被控端：手机已确认，等本机确认（qr_login_finish）后才登录
    Approved { username: String, display_name: String, approver: String },
    /// 已登录
    Done { username: String, display_name: String, approver: String },
    Expired,
    Rejected,
    Failed { message: String },
}

/// 手机扫到的登录请求
#[derive(uniffi::Record, Clone, Debug)]
pub struct QrScanInfo {
    pub device_name: String,
    /// control / worker / mobile
    pub device_kind: String,
    pub platform: String,
    pub os_version: String,
    pub app_version: String,
    /// 服务器看到的对方公网 IP
    pub ip: String,
    pub expires_at_ms: i64,
    /// 确认后对方能远程控制那台设备（被控端、带本机被控的主控端）
    pub grants_control: bool,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum LoginResult {
    Success,
    NeedTotp,
    MustChangePassword,
}

// ---------------- 账号与设备 ----------------

#[derive(uniffi::Record, Clone, Debug)]
pub struct ComputerUseReply {
    pub text: String,
    pub image: Option<ImageData>,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct CoreConfig {
    pub data_dir: String,
    pub cache_dir: String,
    pub log_level: String,
    pub platform: Platform,
    pub device_kind: DeviceKind,
    pub app_version: String,
    pub os_version: String,
    pub hostname: String,
    pub locale: String,
    /// control 客户端是否在进程内跑本机被控（Mac 是；Windows 主控端由系统服务被控，设为 false）
    #[uniffi(default = true)]
    pub host_enabled: bool,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct UserInfo {
    pub id: u64,
    pub username: String,
    pub display_name: String,
    pub ai_enabled: bool,
    pub totp_enabled: bool,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ServerInfo {
    pub address: String,
    pub name: String,
    pub version: String,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct DeviceInfo {
    pub id: String,
    pub kind: DeviceKind,
    pub platform: Platform,
    pub hostname: String,
    pub os_version: String,
    pub arch: String,
    pub app_version: String,
    pub online: bool,
    pub lan_seen: bool,
    pub last_seen_at: i64,
    pub is_self: bool,
    /// 服务器上有比 `app_version` 新的版本时是那个版本号（设备列表标「可升级」、详情里可「升级被控端」），否则为空
    #[uniffi(default = "")]
    pub update_version: String,
    /// 正在进行或刚结束（10 分钟内）的升级：被控端经服务器报的，谁发起的都有（本机点的、别的主控端点的、被控端自己定时更新的），
    /// 关掉页面、重开程序都还在。没有为空
    #[uniffi(default = None)]
    pub update_state: Option<DeviceUpdateInfo>,
}

/// 设备升级的阶段
#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum DeviceUpdateStage {
    Checking,
    Downloading,
    Installing,
    /// 已换上，正在重启（期间设备短暂离线）
    Restarting,
    /// 以新版本重新上线
    Done,
    /// 没装上（`error` 是原因），旧版本照常运行
    Failed,
}

/// App 报给内核的自己的升级进度（`report_update_progress`）
#[derive(uniffi::Record, Clone, Debug)]
pub struct AppUpdateProgress {
    pub stage: DeviceUpdateStage,
    pub version: String,
    pub done: u64,
    pub total: u64,
    pub error: String,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct DeviceUpdateInfo {
    pub stage: DeviceUpdateStage,
    /// 要升级到的版本（还没查到时为空）
    pub version: String,
    /// 已下载 / 总字节数（`total` 为 0 表示不知道大小）
    pub done: u64,
    pub total: u64,
    pub error: String,
    pub started_at_ms: i64,
    pub updated_at_ms: i64,
    /// 下载速度（字节 / 秒，还算不出来时 0）与估计剩余秒数（不知道时 0）
    pub speed_bps: u64,
    pub eta_secs: u32,
    /// 给界面直接显示的一行（已按界面语言）：「正在下载 3.2 / 8.0 MB（40%，1.2 MB/s）」「已升级到 x」「没装上：原因」等
    pub text: String,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct TotpSetup {
    pub secret: String,
    pub otpauth_uri: String,
}

/// 两步验证的一个验证器（一台手机上的验证器 App）。一个账号可以有多个，登录时任一个的验证码都认。
#[derive(uniffi::Record, Clone, Debug)]
pub struct TotpAuthenticator {
    pub id: i64,
    /// 空 = 没起名（界面显示「验证器」）
    pub name: String,
    pub created_at_ms: i64,
    /// 0 = 还没用来登录过
    pub last_used_at_ms: i64,
}

// ---------------- 加密库 ----------------

#[derive(uniffi::Enum, Clone, Debug, PartialEq)]
pub enum SshAuth {
    Password { password: Option<String> },
    PrivateKey { credential_id: String },
    Agent,
    Interactive,
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq)]
pub enum VaultData {
    Folder { name: String, color: Option<String>, expanded: bool },
    DeviceMeta { device_id: String, alias: Option<String>, tags: Vec<String>, note: String, favorite: bool },
    SshHost { label: String, host: String, port: u16, username: String, auth: SshAuth, jump_device_id: Option<String>, jump_host_id: Option<String>, tags: Vec<String>, note: String, favorite: bool, terminal_theme: Option<String> },
    RdpHost { label: String, host: String, port: u16, username: String, password: Option<String>, domain: Option<String>, jump_device_id: Option<String>, tags: Vec<String>, note: String, favorite: bool },
    Credential { label: String, username: String, password: Option<String>, private_key: Option<String>, passphrase: Option<String> },
    Snippet { label: String, command: String, tags: Vec<String> },
    KnownHost { host: String, port: u16, key_type: String, fingerprint: String },
    Preferences { json: String },
    /// 端口映射规则（经由设备或 SSH 主机，恰好一个有值；local_port 为 0 时自动选）
    PortForward { label: String, via_device_id: Option<String>, via_ssh_host_id: Option<String>, local_port: u16, remote_host: String, remote_port: u16, auto_start: bool, note: String },
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct VaultEntry {
    pub id: String,
    pub folder_id: Option<String>,
    pub sort: i64,
    pub data: VaultData,
    pub updated_at: i64,
}

use galaxy_client::vault as v;

impl From<v::SshAuth> for SshAuth {
    fn from(x: v::SshAuth) -> Self {
        match x {
            v::SshAuth::Password { password } => Self::Password { password },
            v::SshAuth::PrivateKey { credential_id } => Self::PrivateKey { credential_id },
            v::SshAuth::Agent => Self::Agent,
            v::SshAuth::Interactive => Self::Interactive,
        }
    }
}
impl From<SshAuth> for v::SshAuth {
    fn from(x: SshAuth) -> Self {
        match x {
            SshAuth::Password { password } => Self::Password { password },
            SshAuth::PrivateKey { credential_id } => Self::PrivateKey { credential_id },
            SshAuth::Agent => Self::Agent,
            SshAuth::Interactive => Self::Interactive,
        }
    }
}

impl From<v::VaultData> for VaultData {
    fn from(x: v::VaultData) -> Self {
        use v::VaultData as V;
        match x {
            V::Folder { name, color, expanded } => Self::Folder { name, color, expanded },
            V::DeviceMeta { device_id, alias, tags, note, favorite } => Self::DeviceMeta { device_id, alias, tags, note, favorite },
            V::SshHost { label, host, port, username, auth, jump_device_id, jump_host_id, tags, note, favorite, terminal_theme } => {
                Self::SshHost { label, host, port, username, auth: auth.into(), jump_device_id, jump_host_id, tags, note, favorite, terminal_theme }
            }
            V::RdpHost { label, host, port, username, password, domain, jump_device_id, tags, note, favorite } => Self::RdpHost { label, host, port, username, password, domain, jump_device_id, tags, note, favorite },
            V::Credential { label, username, password, private_key, passphrase } => Self::Credential { label, username, password, private_key, passphrase },
            V::Snippet { label, command, tags } => Self::Snippet { label, command, tags },
            V::KnownHost { host, port, key_type, fingerprint } => Self::KnownHost { host, port, key_type, fingerprint },
            V::Preferences { json } => Self::Preferences { json },
            V::PortForward { label, via_device_id, via_ssh_host_id, local_port, remote_host, remote_port, auto_start, note } => {
                Self::PortForward { label, via_device_id, via_ssh_host_id, local_port, remote_host, remote_port, auto_start, note }
            }
        }
    }
}
impl From<VaultData> for v::VaultData {
    fn from(x: VaultData) -> Self {
        use VaultData as V;
        match x {
            V::Folder { name, color, expanded } => Self::Folder { name, color, expanded },
            V::DeviceMeta { device_id, alias, tags, note, favorite } => Self::DeviceMeta { device_id, alias, tags, note, favorite },
            V::SshHost { label, host, port, username, auth, jump_device_id, jump_host_id, tags, note, favorite, terminal_theme } => {
                Self::SshHost { label, host, port, username, auth: auth.into(), jump_device_id, jump_host_id, tags, note, favorite, terminal_theme }
            }
            V::RdpHost { label, host, port, username, password, domain, jump_device_id, tags, note, favorite } => Self::RdpHost { label, host, port, username, password, domain, jump_device_id, tags, note, favorite },
            V::Credential { label, username, password, private_key, passphrase } => Self::Credential { label, username, password, private_key, passphrase },
            V::Snippet { label, command, tags } => Self::Snippet { label, command, tags },
            V::KnownHost { host, port, key_type, fingerprint } => Self::KnownHost { host, port, key_type, fingerprint },
            V::Preferences { json } => Self::Preferences { json },
            V::PortForward { label, via_device_id, via_ssh_host_id, local_port, remote_host, remote_port, auto_start, note } => {
                Self::PortForward { label, via_device_id, via_ssh_host_id, local_port, remote_host, remote_port, auto_start, note }
            }
        }
    }
}

impl From<v::VaultEntry> for VaultEntry {
    fn from(e: v::VaultEntry) -> Self {
        Self { id: e.id, folder_id: e.folder_id, sort: e.sort, data: e.data.into(), updated_at: e.updated_at }
    }
}

// ---------------- 会话 ----------------

#[derive(uniffi::Record, Clone, Debug)]
pub struct Permissions {
    pub view: bool,
    pub control: bool,
    pub files: bool,
    pub terminal: bool,
    pub clipboard: bool,
    pub audio: bool,
    pub ai_cap: AiMode,
}

impl From<p::Permissions> for Permissions {
    fn from(x: p::Permissions) -> Self {
        Self { view: x.view, control: x.control, files: x.files, terminal: x.terminal, clipboard: x.clipboard, audio: x.audio, ai_cap: x.ai_cap.into() }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct PathInfo {
    pub kind: PathKind,
    pub rtt_ms: u32,
    pub remote_addr: String,
}

impl From<galaxy_net::PathInfo> for PathInfo {
    fn from(x: galaxy_net::PathInfo) -> Self {
        Self { kind: x.kind.into(), rtt_ms: x.rtt_ms, remote_addr: x.remote }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct PeerInfo {
    pub device_id: String,
    pub hostname: String,
    pub platform: Platform,
    pub os_version: String,
    pub arch: String,
    pub system_user: String,
    pub shell: String,
    pub permissions: Permissions,
    pub capabilities: Vec<String>,
    pub path: PathInfo,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct EnvVar {
    pub name: String,
    pub value: String,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct TerminalOptions {
    pub attach_session: Option<String>,
    pub shell: Option<String>,
    pub cols: u16,
    pub rows: u16,
    pub env: Vec<EnvVar>,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct TerminalSessionInfo {
    pub id: String,
    pub title: String,
    pub created_at: i64,
    pub attached: bool,
}

impl From<p::peer::TerminalSessionInfo> for TerminalSessionInfo {
    fn from(x: p::peer::TerminalSessionInfo) -> Self {
        Self { id: x.id, title: x.title, created_at: x.created_at, attached: x.attached }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum FileKind {
    File,
    Dir,
    Symlink,
    Other,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct FileEntry {
    pub name: String,
    pub path: String,
    pub kind: FileKind,
    pub size: u64,
    pub mode: u32,
    pub modified_at: i64,
    pub owner: String,
    pub group: String,
    pub link_target: Option<String>,
}

impl From<p::peer::FileEntry> for FileEntry {
    fn from(x: p::peer::FileEntry) -> Self {
        Self {
            name: x.name,
            path: x.path,
            kind: match x.kind {
                p::peer::FileKind::File => FileKind::File,
                p::peer::FileKind::Dir => FileKind::Dir,
                p::peer::FileKind::Symlink => FileKind::Symlink,
                p::peer::FileKind::Other => FileKind::Other,
            },
            size: x.size,
            mode: x.mode,
            modified_at: x.modified_at,
            owner: x.owner,
            group: x.group,
            link_target: x.link_target,
        }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ExecRequest {
    pub command: String,
    pub shell: Option<String>,
    pub cwd: Option<String>,
    pub timeout_ms: u64,
    pub max_output: u64,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ExecResult {
    pub code: Option<i32>,
    pub stdout: String,
    pub stderr: String,
    pub timed_out: bool,
    pub truncated: bool,
    pub duration_ms: u64,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum VideoCodec {
    H264,
    H265,
}

impl From<p::peer::VideoCodec> for VideoCodec {
    fn from(x: p::peer::VideoCodec) -> Self {
        match x {
            p::peer::VideoCodec::H264 => Self::H264,
            p::peer::VideoCodec::H265 => Self::H265,
        }
    }
}
impl From<VideoCodec> for p::peer::VideoCodec {
    fn from(x: VideoCodec) -> Self {
        match x {
            VideoCodec::H264 => Self::H264,
            VideoCodec::H265 => Self::H265,
        }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct DisplayInfo {
    pub id: u32,
    pub name: String,
    pub width: u32,
    pub height: u32,
    pub scale: f32,
    pub primary: bool,
    pub is_virtual: bool,
}

impl From<p::peer::DisplayInfo> for DisplayInfo {
    fn from(x: p::peer::DisplayInfo) -> Self {
        Self { id: x.id, name: x.name, width: x.width, height: x.height, scale: x.scale, primary: x.primary, is_virtual: x.is_virtual }
    }
}
impl From<DisplayInfo> for p::peer::DisplayInfo {
    fn from(x: DisplayInfo) -> Self {
        Self { id: x.id, name: x.name, width: x.width, height: x.height, scale: x.scale, primary: x.primary, is_virtual: x.is_virtual }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct DisplayOptions {
    pub display_id: u32,
    pub max_fps: u32,
    pub bitrate_kbps: u32,
    pub codecs: Vec<VideoCodec>,
    pub view_only: bool,
}

/// 远端光标形状（docs/protocol.md 8.3.1）：RGBA（每像素 4 字节，行优先，不预乘），尺寸是被控端屏幕像素，
/// 主控端按这块屏的 `DisplayInfo.scale` 换成本机大小。`id` 是形状指纹，同一形状 id 相同，界面可按 id 缓存做好的光标。
#[derive(uniffi::Record, Clone, Debug)]
pub struct CursorShapeInfo {
    pub id: u64,
    pub width: u32,
    pub height: u32,
    pub hot_x: u32,
    pub hot_y: u32,
    pub rgba: Vec<u8>,
}

impl CursorShapeInfo {
    pub(crate) fn from_image(id: u64, img: &p::peer::CursorImage) -> Self {
        Self { id, width: img.width as u32, height: img.height as u32, hot_x: img.hot_x as u32, hot_y: img.hot_y as u32, rgba: img.rgba.clone() }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ImageData {
    pub mime: String,
    pub data: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

impl From<p::peer::ImageData> for ImageData {
    fn from(x: p::peer::ImageData) -> Self {
        Self { mime: x.mime, data: x.data, width: x.width, height: x.height }
    }
}
impl From<ImageData> for p::peer::ImageData {
    fn from(x: ImageData) -> Self {
        Self { mime: x.mime, data: x.data, width: x.width, height: x.height }
    }
}

#[derive(uniffi::Enum, Clone, Debug)]
pub enum ClipboardData {
    Text { text: String },
    Image { image: ImageData },
    Files { paths: Vec<String> },
}

impl From<p::peer::ClipboardData> for ClipboardData {
    fn from(x: p::peer::ClipboardData) -> Self {
        match x {
            p::peer::ClipboardData::Text(t) => Self::Text { text: t },
            p::peer::ClipboardData::Image(i) => Self::Image { image: i.into() },
            p::peer::ClipboardData::Files(f) => Self::Files { paths: f },
        }
    }
}
impl From<ClipboardData> for p::peer::ClipboardData {
    fn from(x: ClipboardData) -> Self {
        match x {
            ClipboardData::Text { text } => Self::Text(text),
            ClipboardData::Image { image } => Self::Image(image.into()),
            ClipboardData::Files { paths } => Self::Files(paths),
        }
    }
}

/// 剪贴板文件清单的一项（docs/protocol.md 8.4.1）：`path` 是 '/' 分隔的相对路径，顶层项没有 '/'，文件夹排在内容前面。
#[derive(uniffi::Record, Clone, Debug)]
pub struct ClipOfferEntry {
    pub path: String,
    pub is_dir: bool,
    pub size: u64,
    /// 修改时间（Unix 秒，不知道时为 0）
    pub mtime: i64,
}

/// 剪贴板文件清单：复制时只交换这个，粘贴时才按项读内容。
#[derive(uniffi::Record, Clone, Debug)]
pub struct ClipOfferInfo {
    pub id: u64,
    pub entries: Vec<ClipOfferEntry>,
    pub total_bytes: u64,
}

impl From<&p::peer::ClipOffer> for ClipOfferInfo {
    fn from(o: &p::peer::ClipOffer) -> Self {
        Self {
            id: o.id,
            total_bytes: o.total_bytes(),
            entries: o.entries.iter().map(|e| ClipOfferEntry { path: e.path.clone(), is_dir: e.is_dir, size: e.size, mtime: e.mtime }).collect(),
        }
    }
}

/// 鼠标按键（避免与 InputEvent 的变体同名）。
#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum PointerButton {
    Left,
    Right,
    Middle,
    Back,
    Forward,
}

/// 特殊组合键（避免与 InputEvent 的变体同名）。
#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum ComboKey {
    CtrlAltDel,
    LockScreen,
    AltTab,
    WinKey,
    TaskManager,
    ShowDesktop,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum TouchPhase {
    Began,
    Moved,
    Ended,
    Cancelled,
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq)]
pub enum InputEvent {
    MouseMove { x: i32, y: i32 },
    MouseButton { button: PointerButton, down: bool, x: i32, y: i32 },
    Wheel { dx: i32, dy: i32 },
    Key { hid_usage: u32, down: bool },
    Text { text: String },
    Touch { id: u32, phase: TouchPhase, x: i32, y: i32 },
    SpecialCombo { combo: ComboKey },
}

impl From<InputEvent> for p::peer::InputEvent {
    fn from(x: InputEvent) -> Self {
        use p::peer::InputEvent as I;
        match x {
            InputEvent::MouseMove { x, y } => I::MouseMove { x, y },
            InputEvent::MouseButton { button, down, x, y } => I::MouseButton {
                button: match button {
                    PointerButton::Left => p::peer::MouseButton::Left,
                    PointerButton::Right => p::peer::MouseButton::Right,
                    PointerButton::Middle => p::peer::MouseButton::Middle,
                    PointerButton::Back => p::peer::MouseButton::Back,
                    PointerButton::Forward => p::peer::MouseButton::Forward,
                },
                down,
                x,
                y,
            },
            InputEvent::Wheel { dx, dy } => I::Wheel { dx, dy },
            InputEvent::Key { hid_usage, down } => I::Key { hid_usage, down },
            InputEvent::Text { text } => I::Text { text },
            InputEvent::Touch { id, phase, x, y } => I::Touch {
                id,
                phase: match phase {
                    TouchPhase::Began => p::peer::TouchPhase::Began,
                    TouchPhase::Moved => p::peer::TouchPhase::Moved,
                    TouchPhase::Ended => p::peer::TouchPhase::Ended,
                    TouchPhase::Cancelled => p::peer::TouchPhase::Cancelled,
                },
                x,
                y,
            },
            InputEvent::SpecialCombo { combo } => I::SpecialCombo(match combo {
                ComboKey::CtrlAltDel => p::peer::SpecialCombo::CtrlAltDel,
                ComboKey::LockScreen => p::peer::SpecialCombo::LockScreen,
                ComboKey::AltTab => p::peer::SpecialCombo::AltTab,
                ComboKey::WinKey => p::peer::SpecialCombo::WinKey,
                ComboKey::TaskManager => p::peer::SpecialCombo::TaskManager,
                ComboKey::ShowDesktop => p::peer::SpecialCombo::ShowDesktop,
            }),
        }
    }
}

impl From<p::peer::InputEvent> for InputEvent {
    fn from(x: p::peer::InputEvent) -> Self {
        use p::peer::InputEvent as I;
        match x {
            I::MouseMove { x, y } => Self::MouseMove { x, y },
            I::MouseButton { button, down, x, y } => Self::MouseButton {
                button: match button {
                    p::peer::MouseButton::Left => PointerButton::Left,
                    p::peer::MouseButton::Right => PointerButton::Right,
                    p::peer::MouseButton::Middle => PointerButton::Middle,
                    p::peer::MouseButton::Back => PointerButton::Back,
                    p::peer::MouseButton::Forward => PointerButton::Forward,
                },
                down,
                x,
                y,
            },
            I::Wheel { dx, dy } => Self::Wheel { dx, dy },
            I::Key { hid_usage, down } => Self::Key { hid_usage, down },
            I::Text { text } => Self::Text { text },
            I::Touch { id, phase, x, y } => Self::Touch {
                id,
                phase: match phase {
                    p::peer::TouchPhase::Began => TouchPhase::Began,
                    p::peer::TouchPhase::Moved => TouchPhase::Moved,
                    p::peer::TouchPhase::Ended => TouchPhase::Ended,
                    p::peer::TouchPhase::Cancelled => TouchPhase::Cancelled,
                },
                x,
                y,
            },
            I::SpecialCombo(c) => Self::SpecialCombo {
                combo: match c {
                    p::peer::SpecialCombo::CtrlAltDel => ComboKey::CtrlAltDel,
                    p::peer::SpecialCombo::LockScreen => ComboKey::LockScreen,
                    p::peer::SpecialCombo::AltTab => ComboKey::AltTab,
                    p::peer::SpecialCombo::WinKey => ComboKey::WinKey,
                    p::peer::SpecialCombo::TaskManager => ComboKey::TaskManager,
                    p::peer::SpecialCombo::ShowDesktop => ComboKey::ShowDesktop,
                },
            },
        }
    }
}

// ---------------- AI ----------------

#[derive(uniffi::Record, Clone, Debug)]
pub struct AiModel {
    pub provider_id: u64,
    pub provider_name: String,
    pub id: String,
    pub name: String,
    pub vision: bool,
    pub tools: bool,
    pub context_length: u32,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct AiModels {
    pub enabled: bool,
    pub max_mode: AiMode,
    pub items: Vec<AiModel>,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub enum AgentTargetKind {
    Device,
    SshHost,
}

#[derive(uniffi::Record, Clone, Debug, serde::Serialize, serde::Deserialize)]
pub struct AgentTarget {
    pub kind: AgentTargetKind,
    pub id: String,
}

#[derive(uniffi::Record, Clone, Debug, serde::Serialize, serde::Deserialize)]
pub struct ConversationConfig {
    pub provider_id: u64,
    pub model_id: String,
    pub targets: Vec<AgentTarget>,
    pub mode: AiMode,
    pub plan_first: bool,
    /// 完全信任的时限（分钟），None 为不限
    pub trust_minutes: Option<u32>,
    pub title: Option<String>,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ConversationSummary {
    pub id: String,
    pub title: String,
    pub model_id: String,
    pub target_names: Vec<String>,
    pub updated_at: i64,
    /// 创建时的配置（模型、目标、档位）；老记录没有
    pub config: Option<ConversationConfig>,
}

#[derive(uniffi::Enum, Clone, Debug, PartialEq)]
pub enum ApprovalDecision {
    AllowOnce,
    AllowSimilar,
    Deny { reason: Option<String> },
    EditAndRun { command: String },
}

impl From<ApprovalDecision> for galaxy_agent::agent::ApprovalDecision {
    fn from(x: ApprovalDecision) -> Self {
        match x {
            ApprovalDecision::AllowOnce => Self::AllowOnce,
            ApprovalDecision::AllowSimilar => Self::AllowSimilar,
            ApprovalDecision::Deny { reason } => Self::Deny { reason },
            ApprovalDecision::EditAndRun { command } => Self::EditAndRun { command },
        }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum RiskLevel {
    Read,
    Normal,
    Dangerous,
    Unknown,
    Forbidden,
}

impl From<galaxy_agent::risk::Risk> for RiskLevel {
    fn from(x: galaxy_agent::risk::Risk) -> Self {
        use galaxy_agent::risk::Risk as R;
        match x {
            R::Read => Self::Read,
            R::Normal => Self::Normal,
            R::Dangerous => Self::Dangerous,
            R::Unknown => Self::Unknown,
            R::Forbidden => Self::Forbidden,
        }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ToolCallView {
    pub call_id: String,
    pub tool: String,
    pub target_id: String,
    pub target_name: String,
    pub summary: String,
    pub detail: String,
    pub risk: RiskLevel,
    pub risk_reasons: Vec<String>,
    pub model_reason: String,
    pub image: Option<ImageData>,
}

impl From<galaxy_agent::agent::ToolCallView> for ToolCallView {
    fn from(x: galaxy_agent::agent::ToolCallView) -> Self {
        Self {
            call_id: x.call_id,
            tool: x.tool,
            target_id: x.target_id,
            target_name: x.target_name,
            summary: x.summary,
            detail: x.detail,
            risk: x.risk.into(),
            risk_reasons: x.risk_reasons,
            model_reason: x.model_reason,
            image: x.image.map(Into::into),
        }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct ToolResultView {
    pub ok: bool,
    pub summary: String,
    pub output: String,
    pub image: Option<ImageData>,
    pub denied: bool,
}

impl From<galaxy_agent::agent::ToolResultView> for ToolResultView {
    fn from(x: galaxy_agent::agent::ToolResultView) -> Self {
        Self { ok: x.ok, summary: x.summary, output: x.output, image: x.image.map(Into::into), denied: x.denied }
    }
}

#[derive(uniffi::Enum, Clone, Debug)]
pub enum AgentEvent {
    AssistantDelta { message_id: String, text: String },
    AssistantDone { message_id: String },
    Thinking { message_id: String, text: String },
    ToolProposed { call: ToolCallView, needs_approval: bool },
    ToolStarted { call_id: String },
    ToolOutput { call_id: String, text: String },
    ToolFinished { call_id: String, result: ToolResultView },
    AskUser { question_id: String, question: String, options: Vec<String> },
    SecretRequested { request_id: String, prompt: String, target_id: String },
    Usage { prompt_tokens: u64, completion_tokens: u64 },
    Status { running: bool, step: u32 },
    ModeChanged { mode: AiMode, effective: AiMode, until_ms: Option<i64> },
    Error { message: String },
}

impl From<galaxy_agent::agent::AgentEvent> for AgentEvent {
    fn from(e: galaxy_agent::agent::AgentEvent) -> Self {
        use galaxy_agent::agent::AgentEvent as E;
        match e {
            E::AssistantDelta { message_id, text } => Self::AssistantDelta { message_id, text },
            E::AssistantDone { message_id } => Self::AssistantDone { message_id },
            E::Thinking { message_id, text } => Self::Thinking { message_id, text },
            E::ToolProposed { call, needs_approval } => Self::ToolProposed { call: call.into(), needs_approval },
            E::ToolStarted { call_id } => Self::ToolStarted { call_id },
            E::ToolOutput { call_id, text } => Self::ToolOutput { call_id, text },
            E::ToolFinished { call_id, result } => Self::ToolFinished { call_id, result: result.into() },
            E::AskUser { question_id, question, options } => Self::AskUser { question_id, question, options },
            E::SecretRequested { request_id, prompt, target_id } => Self::SecretRequested { request_id, prompt, target_id },
            E::Usage { prompt_tokens, completion_tokens } => Self::Usage { prompt_tokens, completion_tokens },
            E::Status { running, step } => Self::Status { running, step },
            E::ModeChanged { mode, effective, until_ms } => Self::ModeChanged { mode: mode.into(), effective: effective.into(), until_ms },
            E::Error { message } => Self::Error { message },
        }
    }
}

#[derive(uniffi::Enum, Clone, Debug)]
pub enum AgentMessage {
    User { text: String, refs: Vec<ContextRef> },
    Assistant { id: String, text: String, thinking: String },
    Tool { call: ToolCallView, result: Option<ToolResultView> },
}

impl From<galaxy_agent::agent::AgentMessage> for AgentMessage {
    fn from(m: galaxy_agent::agent::AgentMessage) -> Self {
        use galaxy_agent::agent::AgentMessage as M;
        match m {
            M::User { text, refs } => Self::User { text, refs: refs.into_iter().map(Into::into).collect() },
            M::Assistant { id, text, thinking } => Self::Assistant { id, text, thinking },
            M::Tool { call, result } => Self::Tool { call: call.into(), result: result.map(Into::into) },
        }
    }
}

/// 聊天时引用的资源。
#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum ContextRefKind {
    Device,
    SshHost,
    /// 设备或 SSH 主机上的文件（内容随消息带给模型，最多 256 KB）
    File,
    /// 设备或 SSH 主机上的目录（列表随消息带给模型，模型可再读其中文件）
    Folder,
    Snippet,
    PortForward,
    /// 最近的连接与登录记录
    Activity,
}

#[derive(uniffi::Record, Clone, Debug, PartialEq)]
pub struct ContextRef {
    pub kind: ContextRefKind,
    /// 文件、文件夹所在的设备 ID 或 SSH 主机条目 ID；其他种类留空
    pub target_id: String,
    /// 设备 ID / SSH 主机条目 ID / 片段条目 ID / 端口映射条目 ID；文件与文件夹是路径；连接记录留空
    pub id: String,
    /// 显示名（界面上的标签）
    pub label: String,
}

impl ContextRefKind {
    pub(crate) fn as_str(self) -> &'static str {
        match self {
            Self::Device => "device",
            Self::SshHost => "ssh_host",
            Self::File => "file",
            Self::Folder => "folder",
            Self::Snippet => "snippet",
            Self::PortForward => "port_forward",
            Self::Activity => "activity",
        }
    }
    pub(crate) fn parse(s: &str) -> Self {
        match s {
            "ssh_host" => Self::SshHost,
            "file" => Self::File,
            "folder" => Self::Folder,
            "snippet" => Self::Snippet,
            "port_forward" => Self::PortForward,
            "activity" => Self::Activity,
            _ => Self::Device,
        }
    }
}

impl From<galaxy_agent::agent::RefView> for ContextRef {
    fn from(r: galaxy_agent::agent::RefView) -> Self {
        Self { kind: ContextRefKind::parse(&r.kind), target_id: r.target_id, id: r.id, label: r.label }
    }
}
impl From<ContextRef> for galaxy_agent::agent::RefView {
    fn from(r: ContextRef) -> Self {
        Self { kind: r.kind.as_str().into(), target_id: r.target_id, id: r.id, label: r.label }
    }
}

/// 账号最近的活动（登录、连接等）。
#[derive(uniffi::Record, Clone, Debug)]
pub struct ActivityItem {
    pub at: i64,
    /// 如 user.login、connection.start、connection.end、device.register
    pub action: String,
    pub actor_name: String,
    pub target_type: String,
    pub target_id: String,
    pub target_name: String,
    pub ip: String,
    pub detail: String,
}

impl From<galaxy_proto::api::ActivityItem> for ActivityItem {
    fn from(a: galaxy_proto::api::ActivityItem) -> Self {
        Self { at: a.at, action: a.action, actor_name: a.actor_name, target_type: a.target_type, target_id: a.target_id, target_name: a.target_name, ip: a.ip, detail: a.detail }
    }
}

// ---------------- 本机被控 ----------------

#[derive(uniffi::Record, Clone, Debug)]
pub struct HostPolicy {
    pub system_user: String,
    pub view: bool,
    pub control: bool,
    pub files: bool,
    pub terminal: bool,
    pub clipboard: bool,
    pub audio: bool,
    pub ai_cap: AiMode,
    pub notify: bool,
}

impl From<galaxy_host::HostPolicy> for HostPolicy {
    fn from(x: galaxy_host::HostPolicy) -> Self {
        Self { system_user: x.system_user, view: x.view, control: x.control, files: x.files, terminal: x.terminal, clipboard: x.clipboard, audio: x.audio, ai_cap: x.ai_cap.into(), notify: x.notify }
    }
}
impl From<HostPolicy> for galaxy_host::HostPolicy {
    fn from(x: HostPolicy) -> Self {
        Self { system_user: x.system_user, view: x.view, control: x.control, files: x.files, terminal: x.terminal, clipboard: x.clipboard, audio: x.audio, ai_cap: x.ai_cap.into(), notify: x.notify }
    }
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum AccountStatus {
    Active,
    NeedsRelogin,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct HostAccount {
    pub user_id: u64,
    pub username: String,
    pub display_name: String,
    pub status: AccountStatus,
    pub policy: HostPolicy,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum ConnMode {
    Control,
    Assist,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct HostSessionInfo {
    pub id: String,
    pub from_user: String,
    pub from_device: String,
    pub mode: ConnMode,
    pub path: PathKind,
    pub started_at: i64,
    pub ai_active: bool,
    /// 连进来的账号（临时协助时为空）
    #[uniffi(default = None)]
    pub account_id: Option<u64>,
}

impl From<galaxy_host::service::SessionInfo> for HostSessionInfo {
    fn from(x: galaxy_host::service::SessionInfo) -> Self {
        Self {
            id: x.id,
            from_user: x.from_user,
            from_device: x.from_device,
            mode: match x.mode {
                p::ConnMode::Control => ConnMode::Control,
                p::ConnMode::Assist => ConnMode::Assist,
            },
            path: x.path.into(),
            started_at: x.started_at,
            ai_active: x.ai_active,
            account_id: x.account,
        }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct AssistInfo {
    pub device_code: String,
    pub code: String,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct HostStatus {
    pub online: bool,
    pub remote_enabled: bool,
    pub device_id: String,
    pub public_ip: String,
    pub accounts: Vec<HostAccount>,
    pub sessions: Vec<HostSessionInfo>,
    pub assist: Option<AssistInfo>,
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct HostEvent {
    pub at: i64,
    pub session: String,
    pub user: String,
    /// connect / disconnect / terminal / file / exec / display / forward / ai / reject / ai_denied
    pub kind: String,
    pub detail: String,
    pub ai: bool,
    pub level: EventLevel,
}

#[derive(uniffi::Enum, Clone, Copy, Debug, PartialEq, Eq)]
pub enum EventLevel {
    Info,
    /// 被拒绝的连接、被拦下的 AI 操作等，界面应醒目标出
    Warning,
}

impl From<galaxy_host::service::HostLogEvent> for HostEvent {
    fn from(x: galaxy_host::service::HostLogEvent) -> Self {
        let level = if matches!(x.kind.as_str(), "reject" | "ai_denied" | "auth_failed") { EventLevel::Warning } else { EventLevel::Info };
        Self { at: x.at, session: x.session, user: x.user, kind: x.kind, detail: x.detail, ai: x.ai, level }
    }
}

#[derive(uniffi::Record, Clone, Debug)]
pub struct CaptureOptions {
    pub max_fps: u32,
    pub bitrate_kbps: u32,
    pub codecs: Vec<VideoCodec>,
}

/// 新版本信息（已验过发布签名，文件在签名的清单里）。
#[derive(uniffi::Record, Clone, Debug)]
pub struct UpdateInfo {
    pub version: String,
    pub file_name: String,
    pub size: u64,
    pub sha256: String,
    /// 服务器上的下载路径（交给 download_update）
    pub url: String,
    pub notes: String,
}

impl From<galaxy_client::update::UpdateInfo> for UpdateInfo {
    fn from(i: galaxy_client::update::UpdateInfo) -> Self {
        Self { version: i.version, file_name: i.file_name, size: i.size, sha256: i.sha256, url: i.url, notes: i.notes }
    }
}

/// 打开 RDP 主机用的地址：直连时就是主机本身；经设备转发时是本机 127.0.0.1 上的临时端口。
#[derive(uniffi::Record, Clone, Debug)]
pub struct RdpTarget {
    pub label: String,
    /// 远程桌面客户端要连的地址与端口
    pub host: String,
    pub port: u16,
    pub username: String,
    pub domain: Option<String>,
    /// 加密库里保存的密码（界面决定是否交给系统客户端，如 Windows 的 cmdkey）
    pub password: Option<String>,
    /// 经设备转发时为真；用完调 close_rdp 关掉转发
    pub forwarded: bool,
    /// 用于 close_rdp
    pub forward_id: String,
}
