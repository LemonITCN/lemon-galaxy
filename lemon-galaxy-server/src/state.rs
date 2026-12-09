//! 进程内共享状态：数据库、密钥、设置、在线设备、中转表、登录中的 OPAQUE 状态、限速。

use crate::db::Db;
use crate::keys::Keys;
use galaxy_proto::ws::WsMsg;
use galaxy_proto::{ConnId, ConnMode, DeviceId, DeviceKind, PathKind};
use parking_lot::{Mutex, RwLock};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::path::PathBuf;
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Instant;
use tokio::sync::mpsc;

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub server_name: String,
    pub public_host: String,
    pub relay_enabled: bool,
    pub relay_session_kbps: u64,
    pub relay_total_mbps: u64,
    pub login_lockout_threshold: u32,
    pub login_lockout_minutes: u32,
    pub session_idle_days: u32,
    pub audit_retention_days: u32,
    pub admin_ip_allowlist: Vec<String>,
    pub update_source: String,
    pub update_github_repo: String,
    pub update_check_hours: u32,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            server_name: "LemonGalaxy".into(),
            public_host: String::new(),
            relay_enabled: true,
            relay_session_kbps: 0,
            relay_total_mbps: 0,
            login_lockout_threshold: 5,
            login_lockout_minutes: 15,
            session_idle_days: 30,
            audit_retention_days: 180,
            admin_ip_allowlist: vec![],
            update_source: "github".into(),
            update_github_repo: "LemonITCN/lemon-galaxy".into(),
            update_check_hours: 1,
        }
    }
}

/// 一台设备的一条信令连接。同一设备最多两条：主控（带用户会话）与被控（设备身份）。
pub struct WsConn {
    pub serial: u64,
    pub client: bool,
    pub tx: mpsc::UnboundedSender<WsMsg>,
    /// 这一端认得中转节点（连信令时带 nodes=1）：能收节点列表、能经节点中转
    pub nodes: bool,
}

pub struct OnlineDevice {
    pub conns: Vec<WsConn>,
    pub kind: DeviceKind,
    pub public_ip: IpAddr,
    pub accounts: Vec<u64>,
    pub assist_code: Option<String>,
    pub hostname: String,
    /// 被控连接连上时报的版本（升级后以新版本重新上线时据此判断「已完成」）
    pub app_version: String,
    /// 被控连接报过升级进度：能经服务器转发升级请求（老版本的被控端不报，主控端退回端到端升级）
    pub update_aware: bool,
    #[allow(dead_code)]
    pub connected_at: i64,
    /// 这台设备报的到各中转节点（0 = 本服务器）的往返延迟（毫秒）；测不到的节点不在里面
    pub node_rtts: HashMap<u32, u32>,
    /// 最近一次报延迟的时间（毫秒）；0 = 还没报过（老版本、还没收到节点列表或还没测完）
    pub node_rtts_at: i64,
}

impl OnlineDevice {
    /// 能被连：能被控的设备要有被控那条连接（主控端不跑本机被控时只有主控连接，不算）；手机只要在线即可。
    pub fn reachable(&self) -> bool {
        !self.kind.can_host() || self.conns.iter().any(|c| !c.client)
    }
}

#[derive(Default)]
pub struct Hub {
    pub devices: RwLock<HashMap<DeviceId, OnlineDevice>>,
    pub assist_codes: RwLock<HashMap<String, DeviceId>>,
    serial: AtomicU64,
    /// 各设备正在进行或刚结束的升级（见 crate::upgrade）
    pub update_states: RwLock<HashMap<DeviceId, galaxy_proto::api::DeviceUpdateState>>,
    /// 经服务器转发、等被控端回复的升级请求：req_id → (被控端, 回复)
    pub upgrade_waiters: Mutex<HashMap<String, (DeviceId, tokio::sync::oneshot::Sender<WsMsg>)>>,
}

impl Hub {
    pub fn next_serial(&self) -> u64 {
        self.serial.fetch_add(1, Ordering::Relaxed) + 1
    }

    /// 只发给某设备的被控连接（主控端兼本机被控时有两条连接）。没有被控连接返回 false。
    pub fn send_host(&self, id: &DeviceId, msg: WsMsg) -> bool {
        match self.devices.read().get(id) {
            Some(d) => d.conns.iter().filter(|c| !c.client).fold(false, |ok, c| ok | c.tx.send(msg.clone()).is_ok()),
            None => false,
        }
    }

    /// 发给某设备的所有信令连接（各连接只处理与自己相关的消息）。
    pub fn send(&self, id: &DeviceId, msg: WsMsg) -> bool {
        match self.devices.read().get(id) {
            Some(d) => {
                let mut ok = false;
                for c in &d.conns {
                    ok |= c.tx.send(msg.clone()).is_ok();
                }
                ok
            }
            None => false,
        }
    }

    /// 发给某账号下所有在线设备。
    pub fn notify_user(&self, user_id: u64, msg: WsMsg) {
        for d in self.devices.read().values() {
            if d.accounts.contains(&user_id) {
                for c in &d.conns {
                    let _ = c.tx.send(msg.clone());
                }
            }
        }
    }


    pub fn set_accounts(&self, id: &DeviceId, accounts: Vec<u64>) {
        if let Some(d) = self.devices.write().get_mut(id) {
            d.accounts = accounts;
        }
    }
}

/// 中转一端的去向。
pub enum RelayEnd {
    None,
    Udp(SocketAddr),
    Tcp(mpsc::Sender<bytes::Bytes>),
}

pub struct RelayPair {
    #[allow(dead_code)]
    pub conn_id: ConnId,
    pub tokens: [[u8; 16]; 2],
    pub ends: [Mutex<RelayEnd>; 2],
    pub last_activity: AtomicI64,
    pub bytes: AtomicU64,
    /// 限速令牌桶：本秒已转发字节、所在秒
    pub window: Mutex<(i64, u64)>,
}

#[derive(Default)]
pub struct Relay {
    pub by_token: RwLock<HashMap<[u8; 16], (Arc<RelayPair>, usize)>>,
    pub pairs: RwLock<HashMap<ConnId, Arc<RelayPair>>>,
    pub total_bytes: AtomicU64,
}

impl Relay {
    pub fn create(&self, conn_id: ConnId) -> Arc<RelayPair> {
        self.create_with(conn_id, [galaxy_crypto::random_bytes::<16>(), galaxy_crypto::random_bytes::<16>()])
    }

    /// 用给定的令牌登记一对中转（从服务器收到主服务器的 RelayCreate 时）
    pub fn create_with(&self, conn_id: ConnId, tokens: [[u8; 16]; 2]) -> Arc<RelayPair> {
        self.remove(&conn_id);
        let pair = Arc::new(RelayPair {
            conn_id,
            tokens,
            ends: [Mutex::new(RelayEnd::None), Mutex::new(RelayEnd::None)],
            last_activity: AtomicI64::new(galaxy_proto::now_ms()),
            bytes: AtomicU64::new(0),
            window: Mutex::new((0, 0)),
        });
        let mut bt = self.by_token.write();
        bt.insert(tokens[0], (pair.clone(), 0));
        bt.insert(tokens[1], (pair.clone(), 1));
        self.pairs.write().insert(conn_id, pair.clone());
        pair
    }

    pub fn lookup(&self, token: &[u8; 16]) -> Option<(Arc<RelayPair>, usize)> {
        self.by_token.read().get(token).cloned()
    }

    pub fn remove(&self, conn_id: &ConnId) {
        if let Some(p) = self.pairs.write().remove(conn_id) {
            let mut bt = self.by_token.write();
            bt.remove(&p.tokens[0]);
            bt.remove(&p.tokens[1]);
        }
    }

    /// 清理长时间无流量的中转。
    pub fn sweep(&self, idle_ms: i64) -> Vec<ConnId> {
        let now = galaxy_proto::now_ms();
        let stale: Vec<ConnId> = self
            .pairs
            .read()
            .iter()
            .filter(|(_, p)| now - p.last_activity.load(Ordering::Relaxed) > idle_ms)
            .map(|(k, _)| *k)
            .collect();
        for c in &stale {
            self.remove(c);
        }
        stale
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct ConnInfo {
    pub id: ConnId,
    pub kind: ConnMode,
    pub user_id: u64,
    pub username: String,
    pub from_device_id: DeviceId,
    pub from_device_name: String,
    pub to_device_id: DeviceId,
    pub to_device_name: String,
    pub path: PathKind,
    pub started_at: i64,
    /// 这次中转用的节点（0 = 本服务器）
    pub relay_node: u32,
}

pub struct PendingLogin {
    pub user_id: Option<u64>,
    pub username: String,
    pub server_state: Vec<u8>,
    pub created: Instant,
}

#[derive(Default)]
pub struct RateLimiter {
    buckets: Mutex<HashMap<String, (Instant, u32)>>,
}

impl RateLimiter {
    /// 每个 key 在 window 秒内最多 limit 次。
    pub fn check(&self, key: &str, limit: u32, window_secs: u64) -> bool {
        let mut b = self.buckets.lock();
        let now = Instant::now();
        if b.len() > 50_000 {
            b.retain(|_, (t, _)| now.duration_since(*t).as_secs() < window_secs);
        }
        let e = b.entry(key.to_string()).or_insert((now, 0));
        if now.duration_since(e.0).as_secs() >= window_secs {
            *e = (now, 0);
        }
        e.1 += 1;
        e.1 <= limit
    }
}

pub struct AppState {
    pub db: Db,
    pub db_path: PathBuf,
    #[allow(dead_code)]
    pub data_dir: PathBuf,
    pub keys: Keys,
    pub settings: RwLock<Settings>,
    pub hub: Hub,
    pub relay: Relay,
    pub conns: RwLock<HashMap<ConnId, ConnInfo>>,
    pub logins: Mutex<HashMap<String, PendingLogin>>,
    /// 扫码登录中的票据（只在内存里，见 qr.rs）
    pub qr_logins: Mutex<HashMap<String, Arc<crate::qr::QrPending>>>,
    pub rate: RateLimiter,
    pub started_at: i64,
    pub port: u16,
    pub udp: Arc<tokio::net::UdpSocket>,
    pub http: reqwest::Client,
    pub setup_token: Mutex<Option<String>>,
    pub updates: crate::update::UpdateStatus,
    /// 连着本服务器的中转节点（本服务器是主服务器时）
    pub nodes: crate::node::Nodes,
    /// 本服务器是从服务器（中转节点）：只做中转与地址探测
    pub node_mode: bool,
}

pub type St = Arc<AppState>;

impl AppState {
    pub fn public_host(&self) -> String {
        let s = self.settings.read();
        if s.public_host.is_empty() {
            "127.0.0.1".to_string()
        } else {
            s.public_host.clone()
        }
    }

    /// 客户端填写的完整服务器地址。
    pub fn client_address(&self) -> String {
        client_address(&self.public_host(), self.port, &self.keys.fingerprint)
    }

    pub async fn save_settings(&self) -> anyhow::Result<()> {
        let json = serde_json::to_string(&*self.settings.read())?;
        self.db
            .call(move |c| {
                c.execute(
                    "INSERT INTO settings(key, value) VALUES('settings', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                    [json],
                )
            })
            .await?;
        Ok(())
    }
}

pub fn today() -> String {
    let now = time::OffsetDateTime::now_utc();
    format!("{:04}-{:02}-{:02}", now.year(), now.month() as u8, now.day())
}

/// 累加当日统计。
pub async fn bump_stat(st: &AppState, field: &'static str, n: i64) {
    let day = today();
    let sql = format!(
        "INSERT INTO daily_stats(day, {field}) VALUES(?1, ?2) ON CONFLICT(day) DO UPDATE SET {field} = {field} + excluded.{field}"
    );
    let _ = st.db.call(move |c| c.execute(&sql, galaxy_params![day, n])).await;
}

#[macro_export]
macro_rules! galaxy_params {
    ($($p:expr),* $(,)?) => {
        r2d2_sqlite::rusqlite::params![$($p),*]
    };
}
pub use galaxy_params;

/// IPv6 地址放进网址或「主机:端口」时要加方括号。
pub fn bracket_host(host: &str) -> String {
    if host.contains(':') && !host.starts_with('[') {
        format!("[{host}]")
    } else {
        host.to_string()
    }
}

/// 客户端填写的完整服务器地址：主机:端口#证书指纹（没设对外地址时为 127.0.0.1）。
pub fn client_address(public_host: &str, port: u16, fingerprint: &str) -> String {
    let host = if public_host.is_empty() { "127.0.0.1" } else { public_host };
    format!("{}:{}#{}", bracket_host(host), port, fingerprint)
}
