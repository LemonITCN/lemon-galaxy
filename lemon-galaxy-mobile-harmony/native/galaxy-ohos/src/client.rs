//! 账号与设备：GalaxyClient 的 ArkTS 包装。

use crate::prompt::JsPrompt;
use crate::session::{Peer, SshPeer};
use crate::store::FileStore;
use crate::{core_err, emit, other_err, CoreResult, JsCallback};
use galaxy_ffi as g;
use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::*;
use std::sync::Arc;

pub(crate) fn platform_str(p: g::Platform) -> String {
    match p {
        g::Platform::Macos => "macos",
        g::Platform::Windows => "windows",
        g::Platform::Linux => "linux",
        g::Platform::Android => "android",
        g::Platform::Ios => "ios",
        g::Platform::Harmonyos => "harmonyos",
    }
    .into()
}

fn kind_str(k: g::DeviceKind) -> String {
    match k {
        g::DeviceKind::Control => "control",
        g::DeviceKind::Worker => "worker",
        g::DeviceKind::Mobile => "mobile",
    }
    .into()
}

fn state_str(s: g::ClientState) -> String {
    match s {
        g::ClientState::LoggedOut => "loggedOut",
        g::ClientState::Connecting => "connecting",
        g::ClientState::Online => "online",
        g::ClientState::Offline => "offline",
    }
    .into()
}

#[napi(object)]
pub struct UserJs {
    pub id: f64,
    pub username: String,
    pub display_name: String,
    pub ai_enabled: bool,
    pub totp_enabled: bool,
}

#[napi(object)]
pub struct ServerJs {
    pub address: String,
    pub name: String,
    pub version: String,
}

#[napi(object)]
pub struct DeviceJs {
    pub id: String,
    /// control / worker / mobile
    pub kind: String,
    /// macos / windows / linux / android / ios / harmonyos
    pub platform: String,
    pub hostname: String,
    pub os_version: String,
    pub arch: String,
    pub app_version: String,
    pub online: bool,
    pub lan_seen: bool,
    pub last_seen_at: i64,
    pub is_self: bool,
    pub update_version: String,
    pub update_state: Option<DeviceUpdateJs>,
    pub can_wake: bool,
}

/// 被控端经服务器报的升级状态（谁发起的都有，关页面、重开程序都还在）。
#[napi(object)]
pub struct DeviceUpdateJs {
    /// checking / downloading / installing / restarting / done / failed
    pub stage: String,
    pub version: String,
    pub done: f64,
    pub total: f64,
    pub error: String,
    pub speed_bps: f64,
    pub eta_secs: u32,
    /// 内核按界面语言给好的一行文字
    pub text: String,
}

fn update_js(u: g::DeviceUpdateInfo) -> DeviceUpdateJs {
    DeviceUpdateJs {
        stage: match u.stage {
            g::DeviceUpdateStage::Checking => "checking",
            g::DeviceUpdateStage::Downloading => "downloading",
            g::DeviceUpdateStage::Installing => "installing",
            g::DeviceUpdateStage::Restarting => "restarting",
            g::DeviceUpdateStage::Done => "done",
            g::DeviceUpdateStage::Failed => "failed",
        }
        .into(),
        version: u.version,
        done: u.done as f64,
        total: u.total as f64,
        error: u.error,
        speed_bps: u.speed_bps as f64,
        eta_secs: u.eta_secs,
        text: u.text,
    }
}

struct UpgradeEvents(Arc<JsCallback>);

impl g::UpgradeListener for UpgradeEvents {
    fn on_started(&self, version: String) {
        emit(&self.0, serde_json::json!({ "type": "started", "version": version }));
    }
    fn on_progress(&self, text: String) {
        emit(&self.0, serde_json::json!({ "type": "progress", "text": text }));
    }
    fn on_offline(&self) {
        emit(&self.0, serde_json::json!({ "type": "offline" }));
    }
    fn on_finished(&self, version: Option<String>, error: Option<String>) {
        emit(&self.0, serde_json::json!({ "type": "finished", "version": version, "error": error }));
    }
}

#[napi(object)]
pub struct FolderJs {
    pub id: String,
    pub parent_id: Option<String>,
    pub name: String,
    pub color: Option<String>,
    pub sort: i64,
}

#[napi(object)]
pub struct SshHostJs {
    pub id: String,
    pub folder_id: Option<String>,
    pub label: String,
    pub host: String,
    pub port: u32,
    pub username: String,
    pub tags: Vec<String>,
    pub note: String,
    pub favorite: bool,
    /// 经由 LemonGalaxy 设备或另一台 SSH 主机连过去
    pub jump_device_id: Option<String>,
    pub jump_host_id: Option<String>,
    pub sort: i64,
}

#[napi(object)]
pub struct DeviceMetaJs {
    pub entry_id: String,
    pub device_id: String,
    pub folder_id: Option<String>,
    pub alias: Option<String>,
    pub tags: Vec<String>,
    pub note: String,
    pub favorite: bool,
}

#[napi(object)]
pub struct VaultJs {
    pub folders: Vec<FolderJs>,
    pub ssh_hosts: Vec<SshHostJs>,
    pub device_metas: Vec<DeviceMetaJs>,
}

#[napi(object)]
pub struct TotpSetupJs {
    pub secret: String,
    pub otpauth_uri: String,
}

#[napi(object)]
pub struct TotpAuthenticatorJs {
    pub id: i64,
    pub name: String,
    pub created_at_ms: i64,
    pub last_used_at_ms: i64,
}

#[napi(object)]
pub struct QrScanJs {
    pub device_name: String,
    pub device_kind: String,
    pub platform: String,
    pub os_version: String,
    pub app_version: String,
    pub ip: String,
    pub expires_at_ms: i64,
    pub grants_control: bool,
}

struct Listener(Arc<JsCallback>);

impl g::ClientListener for Listener {
    fn on_state(&self, state: g::ClientState) {
        emit(&self.0, serde_json::json!({ "type": "state", "state": state_str(state) }));
    }
    fn on_devices_changed(&self) {
        emit(&self.0, serde_json::json!({ "type": "devices" }));
    }
    fn on_vault_changed(&self) {
        emit(&self.0, serde_json::json!({ "type": "vault" }));
    }
    fn on_session_revoked(&self) {
        emit(&self.0, serde_json::json!({ "type": "revoked" }));
    }
}

/// 一个账号的客户端（应用里只建一个）。
#[napi]
pub struct Client {
    inner: Arc<g::GalaxyClient>,
}

#[napi]
impl Client {
    /// `store_dir` 放加密存储的目录（el2 沙箱），`store_key` 32 字节（ArkTS 从关键资产存储取）。
    /// `listener` 收 {"type":"state","state":"online"} / {"type":"devices"} / {"type":"vault"} / {"type":"revoked"}。
    #[napi(constructor)]
    pub fn new(store_dir: String, store_key: Uint8Array, listener: JsCallback) -> Result<Self> {
        let store = FileStore::new(store_dir, &store_key).map_err(other_err)?;
        let inner = g::GalaxyClient::new(Arc::new(store), Arc::new(Listener(Arc::new(listener))));
        Ok(Self { inner })
    }

    #[napi]
    pub fn device_id(&self) -> String {
        self.inner.device_id()
    }

    /// loggedOut / connecting / online / offline
    #[napi]
    pub fn state(&self) -> String {
        state_str(self.inner.state())
    }

    #[napi]
    pub fn current_user(&self) -> Option<UserJs> {
        self.inner.current_user().map(|u| UserJs { id: u.id as f64, username: u.username, display_name: u.display_name, ai_enabled: u.ai_enabled, totp_enabled: u.totp_enabled })
    }

    #[napi]
    pub fn server(&self) -> Option<ServerJs> {
        self.inner.server().map(|s| ServerJs { address: s.address, name: s.name, version: s.version })
    }

    /// 启动时恢复登录（离线也能显示缓存的设备与加密库）。
    #[napi]
    pub fn restore(&self) -> bool {
        self.inner.restore()
    }

    /// 返回 success / needTotp / mustChangePassword。
    #[napi]
    pub async fn login(&self, server: String, username: String, password: String, totp: Option<String>) -> CoreResult<String> {
        let r = self.inner.login(server, username, password, totp).await.map_err(core_err)?;
        Ok(match r {
            g::LoginResult::Success => "success",
            g::LoginResult::NeedTotp => "needTotp",
            g::LoginResult::MustChangePassword => "mustChangePassword",
        }
        .into())
    }

    #[napi]
    pub async fn complete_first_login(&self, new_password: String) -> CoreResult<()> {
        self.inner.complete_first_login(new_password).await.map_err(core_err)
    }

    #[napi]
    pub async fn change_password(&self, old_password: String, new_password: String, totp: Option<String>) -> CoreResult<()> {
        self.inner.change_password(old_password, new_password, totp).await.map_err(core_err)
    }

    #[napi]
    pub async fn logout(&self) -> CoreResult<()> {
        self.inner.logout().await.map_err(core_err)
    }

    #[napi]
    pub async fn totp_setup(&self) -> CoreResult<TotpSetupJs> {
        let s = self.inner.totp_setup().await.map_err(core_err)?;
        Ok(TotpSetupJs { secret: s.secret, otpauth_uri: s.otpauth_uri })
    }

    #[napi]
    pub async fn totp_list(&self) -> CoreResult<Vec<TotpAuthenticatorJs>> {
        let l = self.inner.totp_list().await.map_err(core_err)?;
        Ok(l.into_iter().map(|a| TotpAuthenticatorJs { id: a.id, name: a.name, created_at_ms: a.created_at_ms, last_used_at_ms: a.last_used_at_ms }).collect())
    }

    #[napi]
    pub async fn totp_add(&self, code: String, name: Option<String>, current_code: Option<String>) -> CoreResult<()> {
        self.inner.totp_add(code, name, current_code).await.map_err(core_err)
    }

    #[napi]
    pub async fn totp_remove(&self, id: i64, code: String) -> CoreResult<()> {
        self.inner.totp_remove(id, code).await.map_err(core_err)
    }

    #[napi]
    pub async fn totp_disable(&self, code: String) -> CoreResult<()> {
        self.inner.totp_disable(code).await.map_err(core_err)
    }

    #[napi]
    pub fn devices(&self) -> Vec<DeviceJs> {
        self.inner
            .devices()
            .into_iter()
            .map(|d| {
                let can_wake = self.inner.can_wake(d.id.clone());
                DeviceJs {
                    id: d.id,
                    kind: kind_str(d.kind),
                    platform: platform_str(d.platform),
                    hostname: d.hostname,
                    os_version: d.os_version,
                    arch: d.arch,
                    app_version: d.app_version,
                    online: d.online,
                    lan_seen: d.lan_seen,
                    last_seen_at: d.last_seen_at,
                    is_self: d.is_self,
                    update_version: d.update_version,
                    update_state: d.update_state.map(update_js),
                    can_wake,
                }
            })
            .collect()
    }

    #[napi]
    pub async fn refresh_devices(&self) -> CoreResult<()> {
        self.inner.refresh_devices().await.map_err(core_err)
    }

    #[napi]
    pub async fn remove_device(&self, device_id: String) -> CoreResult<()> {
        self.inner.remove_device(device_id).await.map_err(core_err)
    }

    /// 设备列表页打开期间设为 true（局域网发现）。
    #[napi]
    pub fn set_lan_discovery(&self, active: bool) {
        self.inner.set_lan_discovery(active)
    }

    /// 加密库里界面要用的几类条目（文件夹、SSH 主机、设备别名与收藏）。
    #[napi]
    pub fn vault(&self) -> VaultJs {
        let mut v = VaultJs { folders: vec![], ssh_hosts: vec![], device_metas: vec![] };
        for e in self.inner.vault() {
            match e.data {
                g::VaultData::Folder { name, color, .. } => v.folders.push(FolderJs { id: e.id, parent_id: e.folder_id, name, color, sort: e.sort }),
                g::VaultData::SshHost { label, host, port, username, tags, note, favorite, jump_device_id, jump_host_id, .. } => v.ssh_hosts.push(SshHostJs {
                    id: e.id,
                    folder_id: e.folder_id,
                    label,
                    host,
                    port: port as u32,
                    username,
                    tags,
                    note,
                    favorite,
                    jump_device_id,
                    jump_host_id,
                    sort: e.sort,
                }),
                g::VaultData::DeviceMeta { device_id, alias, tags, note, favorite } => {
                    v.device_metas.push(DeviceMetaJs { entry_id: e.id, device_id, folder_id: e.folder_id, alias, tags, note, favorite })
                }
                _ => {}
            }
        }
        v
    }

    /// 设备的别名、收藏（加密库 DeviceMeta 条目；没有就新建）。
    #[napi]
    pub async fn save_device_meta(&self, device_id: String, alias: Option<String>, favorite: bool) -> CoreResult<()> {
        let existing = self.inner.vault().into_iter().find(|e| matches!(&e.data, g::VaultData::DeviceMeta { device_id: d, .. } if *d == device_id));
        let (id, folder_id, sort, tags, note) = match existing {
            Some(e) => match e.data {
                g::VaultData::DeviceMeta { tags, note, .. } => (e.id, e.folder_id, e.sort, tags, note),
                _ => unreachable!(),
            },
            None => (String::new(), None, 0, vec![], String::new()),
        };
        let entry = g::VaultEntry { id, folder_id, sort, data: g::VaultData::DeviceMeta { device_id, alias, tags, note, favorite }, updated_at: 0 };
        self.inner.vault_save(entry).await.map_err(core_err).map(|_| ())
    }

    /// 远程升级被控端（立即返回）：{"type":"started",version} / {"type":"progress",text} / {"type":"offline"} /
    /// {"type":"finished",version,error}。进度另经服务器推到设备列表的 updateState。
    #[napi]
    pub fn upgrade_device(&self, device_id: String, listener: JsCallback) {
        self.inner.upgrade_device(device_id, Arc::new(UpgradeEvents(Arc::new(listener))))
    }

    #[napi]
    pub fn can_wake(&self, device_id: String) -> bool {
        self.inner.can_wake(device_id)
    }

    /// 远程开机：返回代发唤醒包的设备名（空串为本机）。
    #[napi]
    pub async fn wake_device(&self, device_id: String) -> CoreResult<Vec<String>> {
        self.inner.wake_device(device_id).await.map_err(core_err)
    }

    #[napi]
    pub async fn connect(&self, device_id: String) -> CoreResult<Peer> {
        let s = self.inner.connect(device_id).await.map_err(core_err)?;
        Ok(Peer::wrap(s))
    }

    /// SSH 直连加密库里的主机；要密码、确认主机密钥时经 setPromptHandler 的回调问（title 是弹框标题）。
    #[napi]
    pub async fn connect_ssh(&self, host_id: String, title: String) -> CoreResult<SshPeer> {
        let s = self.inner.connect_ssh(host_id, Arc::new(JsPrompt { title })).await.map_err(core_err)?;
        Ok(SshPeer::wrap(s))
    }

    // ---------------- 扫码登录其他设备 ----------------

    #[napi]
    pub async fn qr_scan(&self, text: String) -> CoreResult<QrScanJs> {
        let i = self.inner.qr_scan(text).await.map_err(core_err)?;
        Ok(QrScanJs {
            device_name: i.device_name,
            device_kind: i.device_kind,
            platform: i.platform,
            os_version: i.os_version,
            app_version: i.app_version,
            ip: i.ip,
            expires_at_ms: i.expires_at_ms,
            grants_control: i.grants_control,
        })
    }

    #[napi]
    pub async fn qr_approve(&self) -> CoreResult<()> {
        self.inner.qr_approve().await.map_err(core_err)
    }

    #[napi]
    pub async fn qr_reject(&self) -> CoreResult<()> {
        self.inner.qr_reject().await.map_err(core_err)
    }
}
