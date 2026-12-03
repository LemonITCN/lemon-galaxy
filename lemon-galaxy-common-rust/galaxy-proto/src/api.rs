//! 客户端 HTTP 接口（docs/api.md 第二部分）的请求与响应。

use crate::{AiMode, DeviceId, DeviceKind, Platform};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ErrorInfo {
    pub code: String,
    #[serde(default)]
    pub message: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ErrorBody {
    pub error: ErrorInfo,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct OkBody {
    pub ok: bool,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ServerInfoResp {
    pub server_name: String,
    pub version: String,
    #[serde(with = "crate::b64")]
    pub server_sign_pubkey: Vec<u8>,
    pub min_client_version: String,
    pub features: Vec<String>,
    pub udp_port: u16,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DeviceRegistration {
    pub device_id: DeviceId,
    #[serde(with = "crate::b64")]
    pub device_pubkey: Vec<u8>,
    pub kind: DeviceKind,
    pub platform: Platform,
    #[serde(default)]
    pub os_version: String,
    #[serde(default)]
    pub arch: String,
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub app_version: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LoginStartReq {
    pub username: String,
    #[serde(with = "crate::b64")]
    pub opaque_request: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LoginStartResp {
    pub login_id: String,
    #[serde(with = "crate::b64")]
    pub opaque_response: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LoginFinishReq {
    pub login_id: String,
    #[serde(with = "crate::b64")]
    pub opaque_finalization: Vec<u8>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub totp_code: Option<String>,
    pub device: DeviceRegistration,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UserSelf {
    pub id: u64,
    pub username: String,
    pub display_name: String,
    pub ai_enabled: bool,
    #[serde(default)]
    pub totp_enabled: bool,
}

/// 账号机密（加密后）及公钥。
#[derive(Clone, Debug, Serialize, Deserialize, Default)]
pub struct AccountMaterial {
    pub epoch: u32,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub pubkey: Option<Vec<u8>>,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub wrapped_secrets: Option<Vec<u8>>,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub nonce: Option<Vec<u8>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct LoginFinishResp {
    pub session_token: String,
    pub user: UserSelf,
    pub must_change_password: bool,
    pub account: AccountMaterial,
}

// ---------------- 扫码登录（docs/api.md 2.3） ----------------

/// 要登录的设备发起扫码登录：带上本机登记信息，换回写进二维码的票据和只有自己知道的轮询口令。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrStartReq {
    pub device: DeviceRegistration,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrStartResp {
    pub ticket: String,
    pub poll_secret: String,
    /// 有效秒数
    pub expires_in: u32,
}

/// 等结果：`known` 是上次拿到的 `version`，状态没变时服务器最多挂起 `wait_ms`（上限 25 秒）再回。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrPollReq {
    pub ticket: String,
    pub poll_secret: String,
    #[serde(default)]
    pub known: u32,
    #[serde(default)]
    pub wait_ms: u32,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrPollResp {
    pub version: u32,
    pub state: QrState,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum QrState {
    Waiting,
    /// 手机已扫到，等手机上确认
    Scanned { username: String, display_name: String },
    /// 手机已确认：会话已建好，账号密钥用二维码里的一次性密钥加密后放在 `sealed`
    Approved { result: Box<QrApproved> },
    Rejected,
    Expired,
    Failed { code: String, message: String },
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrApproved {
    pub session_token: String,
    pub user: UserSelf,
    /// 只有 epoch 与 pubkey
    pub account: AccountMaterial,
    #[serde(with = "crate::b64")]
    pub nonce: Vec<u8>,
    #[serde(with = "crate::b64")]
    pub sealed: Vec<u8>,
    /// 确认的那台手机的名字
    #[serde(default)]
    pub approver: String,
}

/// 手机扫到二维码后查看是哪台设备要登录。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrInfoResp {
    pub device: DeviceRegistration,
    pub ip: String,
    pub created_at: i64,
    pub expires_at: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct QrApproveReq {
    #[serde(with = "crate::b64")]
    pub nonce: Vec<u8>,
    #[serde(with = "crate::b64")]
    pub sealed: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PasswordStartReq {
    #[serde(with = "crate::b64")]
    pub registration_request: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PasswordStartResp {
    #[serde(with = "crate::b64")]
    pub registration_response: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PasswordFinishReq {
    #[serde(with = "crate::b64")]
    pub registration_upload: Vec<u8>,
    pub account: AccountMaterial,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CertUploadReq {
    #[serde(with = "crate::b64")]
    pub cert: Vec<u8>,
    #[serde(with = "crate::b64")]
    pub signature: Vec<u8>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ClientDevice {
    pub id: DeviceId,
    pub kind: DeviceKind,
    pub platform: Platform,
    #[serde(default)]
    pub os_version: String,
    #[serde(default)]
    pub arch: String,
    #[serde(default)]
    pub hostname: String,
    #[serde(default)]
    pub app_version: String,
    pub online: bool,
    pub last_seen_at: i64,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub cert: Option<Vec<u8>>,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub cert_signature: Option<Vec<u8>>,
    #[serde(default)]
    pub public_ip: String,
    #[serde(with = "crate::b64")]
    pub device_pubkey: Vec<u8>,
    /// 最近一次连上服务器时的公网 IP（离线设备也有），用来找同一网络里的设备
    #[serde(default)]
    pub last_ip: String,
    /// 网卡 MAC（远程开机用）
    #[serde(default)]
    pub macs: Vec<String>,
    /// 更新通道「组件/平台/架构」（如 worker/windowsxp/x86、control/macos/universal）：被控端连上信令时报上来，
    /// 老版本没报时服务器按系统推断
    #[serde(default)]
    pub update_channel: String,
    /// 服务器上有比 `app_version` 新的版本时是那个版本号（主控端在设备列表里标「可升级」），否则为空
    #[serde(default)]
    pub update_version: String,
    /// 正在进行或刚结束（10 分钟内）的升级：被控端经信令报给服务器，谁发起的都有；没有为空
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub update_state: Option<DeviceUpdateState>,
}

/// 设备的升级阶段（服务器汇总的，比端到端的 `peer::UpdateStage` 多一个「已完成」）
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum DeviceUpdateStage {
    Checking,
    Downloading,
    Installing,
    /// 已换上，正在重启（期间设备会短暂离线）
    Restarting,
    /// 以新版本重新上线
    Done,
    /// 没装上（`error` 是原因），旧版本照常运行
    Failed,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceUpdateState {
    pub stage: DeviceUpdateStage,
    /// 要升级到的版本（还没查到时为空）
    #[serde(default)]
    pub version: String,
    /// 下载的字节数（`total` 为 0 表示不知道大小）
    #[serde(default)]
    pub done: u64,
    #[serde(default)]
    pub total: u64,
    #[serde(default)]
    pub error: String,
    /// 这一轮升级开始的时间（毫秒）
    #[serde(default)]
    pub started_at: i64,
    /// 状态最近一次变化的时间（毫秒）
    #[serde(default)]
    pub updated_at: i64,
}

impl DeviceUpdateState {
    /// 还在进行中（结束的状态服务器保留 10 分钟供各端显示结果）
    pub fn running(&self) -> bool {
        !matches!(self.stage, DeviceUpdateStage::Done | DeviceUpdateStage::Failed)
    }
}

/// `POST /api/v1/devices/{id}/upgrade`：经服务器让被控端升级（不用先连上对方）
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UpgradeDeviceReq {
    /// 主控端的设备证书
    pub cert: crate::cert::SignedBlob,
    /// 主控端设备密钥签名的 `cert::UpgradeRequest`
    pub request: crate::cert::SignedBlob,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UpgradeDeviceResp {
    /// 开始升级到的版本；为空表示已是最新
    #[serde(default)]
    pub version: Option<String>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ListResp<T> {
    pub items: Vec<T>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RevocationsWire {
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub list: Option<Vec<u8>>,
    #[serde(default, skip_serializing_if = "Option::is_none", with = "crate::b64::opt")]
    pub signature: Option<Vec<u8>>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VaultItemWire {
    pub id: String,
    pub kind: String,
    #[serde(with = "crate::b64")]
    pub ciphertext: Vec<u8>,
    #[serde(with = "crate::b64")]
    pub nonce: Vec<u8>,
    pub version: i64,
    pub deleted: bool,
    pub updated_at: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VaultListResp {
    pub items: Vec<VaultItemWire>,
    pub version: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VaultPutReq {
    pub kind: String,
    #[serde(with = "crate::b64")]
    pub ciphertext: Vec<u8>,
    #[serde(with = "crate::b64")]
    pub nonce: Vec<u8>,
    pub base_version: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct VersionResp {
    pub version: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AiModelInfo {
    pub provider_id: u64,
    pub provider_name: String,
    pub id: String,
    pub name: String,
    pub vision: bool,
    pub tools: bool,
    pub context_length: u32,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AiModelsResp {
    pub enabled: bool,
    pub max_mode: AiMode,
    pub items: Vec<AiModelInfo>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TotpSetupResp {
    pub secret: String,
    pub otpauth_uri: String,
}

/// 确认添加验证器（`/auth/totp/verify`）与关闭两步验证（`/auth/totp/disable`）。
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct TotpCodeReq {
    /// verify：新验证器上的验证码；disable：任一个验证器的验证码
    pub code: String,
    /// verify：新验证器的名字（如「iPhone」）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    /// verify：已经有验证器时要带上任一个已有验证器的验证码（证明是本人）
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub current_code: Option<String>,
}

/// 两步验证的一个验证器（一台手机上的验证器 App）
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TotpAuthenticator {
    pub id: i64,
    /// 空 = 没起名（以前只有一个验证器时绑定的）
    #[serde(default)]
    pub name: String,
    pub created_at: i64,
    /// 0 = 还没用来登录过
    #[serde(default)]
    pub last_used_at: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TotpListResp {
    pub authenticators: Vec<TotpAuthenticator>,
}

/// 删掉一个验证器（`/auth/totp/remove`）：`code` 是任一个验证器的验证码。删掉最后一个即关闭两步验证。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TotpRemoveReq {
    pub id: i64,
    pub code: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct UpdateLatestResp {
    pub available: bool,
    #[serde(default)]
    pub version: String,
    /// 服务器上的下载地址（相对路径，带登录令牌访问）
    #[serde(default)]
    pub url: String,
    #[serde(default)]
    pub file_name: String,
    #[serde(default)]
    pub size: u64,
    #[serde(default)]
    pub sha256: String,
    /// 这次发布的 SHA256SUMS.txt 全文与签名（base64），客户端自己验
    #[serde(default)]
    pub sums: String,
    #[serde(default)]
    pub signature: String,
    #[serde(default)]
    pub notes: String,
}

/// 账号最近的活动（登录、连接等），`GET /account/activity?limit=`。
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct ActivityItem {
    pub at: i64,
    /// 如 user.login、connection.start、connection.end、device.register
    pub action: String,
    pub actor_name: String,
    pub target_type: String,
    pub target_id: String,
    pub target_name: String,
    pub ip: String,
    /// 原始详情（JSON 文本）
    pub detail: String,
}
