//! 中转节点（从服务器），见 docs/protocol.md 6.2 与 galaxy_proto::node。
//!
//! - 主服务器：管理员生成一次性加入码；从服务器带加入码调 `/api/v1/nodes/join` 登记，之后一直连着 `/api/v1/nodes/ws`。
//!   主服务器把在线的节点列表推给认得节点的各端（连信令时带 nodes=1），各端测到每个节点的延迟报回来；
//!   每次连接按「后台给设备指定的节点 > 两端延迟之和最小」选一台中转，先在那台上登记令牌再告诉两端。
//! - 从服务器（数据目录里有 node.json）：只开 UDP 中转 / 地址探测与 TCP 中转，不管账号与设备；令牌由主服务器经长连接登记。

use crate::auth::Ctx;
use crate::error::{AppError, AppResult};
use crate::state::St;
use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::State;
use axum::response::Response;
use axum::Json;
use futures::{SinkExt, StreamExt};
use galaxy_proto::node::{JoinReq, JoinResp, NodeMsg, NODE_AUTH_DOMAIN};
use galaxy_proto::ws::{RelayNode, WsMsg};
use galaxy_proto::ConnId;
use parking_lot::{Mutex, RwLock};
use r2d2_sqlite::rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::Ordering;
use std::time::Duration;
use tokio::sync::{mpsc, oneshot};

/// 加入码有效期
const INVITE_TTL_MS: i64 = 24 * 3_600_000;
/// 主服务器登记中转令牌后等节点确认的时间；超时就改用主服务器中转
const CREATE_WAIT: Duration = Duration::from_millis(1500);

/// 一台在线的节点（主服务器上）
pub struct Link {
    pub serial: u64,
    pub name: String,
    /// 「主机:端口」
    pub addr: String,
    pub fingerprint: String,
    pub version: String,
    pub enabled: bool,
    pub ip: String,
    pub pairs: u32,
    pub tx: mpsc::UnboundedSender<NodeMsg>,
}

#[derive(Default)]
pub struct Nodes {
    pub online: RwLock<HashMap<u32, Link>>,
    waiters: Mutex<HashMap<ConnId, oneshot::Sender<()>>>,
    serial: std::sync::atomic::AtomicU64,
}

impl Nodes {
    /// 给各端的节点列表：在线且启用的
    pub fn list(&self) -> Vec<RelayNode> {
        let mut v: Vec<RelayNode> = self
            .online
            .read()
            .iter()
            .filter(|(_, l)| l.enabled)
            .map(|(id, l)| RelayNode { id: *id, name: l.name.clone(), addr: l.addr.clone(), fingerprint: l.fingerprint.clone() })
            .collect();
        v.sort_by_key(|n| n.id);
        v
    }

    pub fn info(&self, id: u32) -> Option<RelayNode> {
        self.online.read().get(&id).filter(|l| l.enabled).map(|l| RelayNode { id, name: l.name.clone(), addr: l.addr.clone(), fingerprint: l.fingerprint.clone() })
    }

    pub fn send(&self, id: u32, m: NodeMsg) -> bool {
        self.online.read().get(&id).is_some_and(|l| l.tx.send(m).is_ok())
    }
}

/// 节点列表推给所有认得节点的端（节点上下线、启用停用、改名时）
pub fn broadcast(st: &St) {
    let list = st.nodes.list();
    for d in st.hub.devices.read().values() {
        for c in d.conns.iter().filter(|c| c.nodes) {
            let _ = c.tx.send(WsMsg::Nodes { items: list.clone() });
        }
    }
}

// ---------------- 选节点 ----------------

/// 每次连接选哪台中转：后台给被控端指定的节点 > 给主控端指定的 > 两端延迟之和最小（0 = 本服务器）。
/// `pins` 里 -1 表示没指定；指定的节点不在线或被排除时按延迟选。两端都没测到某台节点的延迟时那台不参与；都没有时用本服务器
pub fn choose(usable: &[u32], exclude: &[u32], pins: [i64; 2], ctl: &HashMap<u32, u32>, host: &HashMap<u32, u32>) -> u32 {
    let ok = |id: u32| (id == 0 || usable.contains(&id)) && !exclude.contains(&id);
    for p in pins {
        if p >= 0 && ok(p as u32) {
            return p as u32;
        }
    }
    let mut best: Option<(u32, u32)> = None;
    for id in std::iter::once(0).chain(usable.iter().copied()) {
        if !ok(id) {
            continue;
        }
        let (Some(a), Some(b)) = (ctl.get(&id), host.get(&id)) else { continue };
        let sum = a + b;
        // 一样快时优先本服务器（少一跳管理，出了问题也好查）
        if best.is_none_or(|(_, s)| sum < s) {
            best = Some((id, sum));
        }
    }
    best.map_or(0, |(id, _)| id)
}

/// 在节点上登记一对令牌，等它确认。失败（节点刚掉线、不回）返回 false，调用方改用本服务器中转
pub async fn create_relay(st: &St, node: u32, conn_id: ConnId, tokens: [[u8; 16]; 2]) -> bool {
    let (tx, rx) = oneshot::channel();
    st.nodes.waiters.lock().insert(conn_id, tx);
    let sent = st.nodes.send(node, NodeMsg::RelayCreate { conn_id, token_a: tokens[0].to_vec(), token_b: tokens[1].to_vec() });
    let ok = sent && matches!(tokio::time::timeout(CREATE_WAIT, rx).await, Ok(Ok(())));
    st.nodes.waiters.lock().remove(&conn_id);
    if !ok {
        tracing::warn!("中转节点 {node} 没有确认登记，这次改用本服务器中转");
        st.nodes.send(node, NodeMsg::RelayRemove { conn_id });
    }
    ok
}

// ---------------- 加入码 ----------------

fn normalize_code(code: &str) -> String {
    code.chars().filter(|c| c.is_ascii_alphanumeric()).map(|c| c.to_ascii_uppercase()).collect()
}

fn code_hash(code: &str) -> Vec<u8> {
    galaxy_crypto::sha256(format!("lemon-galaxy/node-invite/v1:{}", normalize_code(code)).as_bytes()).to_vec()
}

/// 新的一次性加入码：LGN-XXXX-XXXX-XXXX-XXXX（不含易混字符）
fn new_code() -> String {
    const CH: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    let r = galaxy_crypto::random_bytes::<16>();
    let s: String = r.iter().map(|b| CH[(*b as usize) % CH.len()] as char).collect();
    format!("LGN-{}-{}-{}-{}", &s[0..4], &s[4..8], &s[8..12], &s[12..16])
}

/// 生成加入码（后台与命令行共用）。返回（加入码，过期时间）
pub fn create_invite_sync(c: &mut r2d2_sqlite::rusqlite::Connection, name: &str) -> r2d2_sqlite::rusqlite::Result<(String, i64)> {
    let code = new_code();
    let now = galaxy_proto::now_ms();
    let exp = now + INVITE_TTL_MS;
    c.execute("DELETE FROM node_invites WHERE expires_at < ?1", params![now])?;
    c.execute("INSERT INTO node_invites(code_hash, name, created_at, expires_at) VALUES(?1,?2,?3,?4)", params![code_hash(&code), name, now, exp])?;
    Ok((code, exp))
}

/// `POST /api/v1/nodes/join`：从服务器带加入码登记。同一把节点公钥再加入（重装）时沿用原来的编号
pub async fn join(State(st): State<St>, ctx: Ctx, Json(req): Json<JoinReq>) -> AppResult<Json<JoinResp>> {
    if st.node_mode {
        return Err(AppError::not_found());
    }
    if !st.rate.check(&format!("node-join:{}", ctx.ip), 10, 600) {
        return Err(AppError::new(axum::http::StatusCode::TOO_MANY_REQUESTS, "rate_limited"));
    }
    if req.pubkey.len() != 32 || req.port == 0 || !req.fingerprint.starts_with("sha256-") {
        return Err(AppError::bad_request("加入信息不完整"));
    }
    let host = if req.host.trim().is_empty() { ctx.ip.clone() } else { req.host.trim().to_string() };
    let now = galaxy_proto::now_ms();
    let hash = code_hash(&req.code);
    let (pk, port, fp, ver) = (req.pubkey.clone(), req.port as i64, req.fingerprint.clone(), req.version.clone());
    let r: Option<(i64, String)> = st
        .db
        .call(move |c| {
            let tx = c.transaction()?;
            let name: Option<String> = tx
                .query_row("SELECT name FROM node_invites WHERE code_hash = ?1 AND expires_at >= ?2", params![hash, now], |r| r.get(0))
                .optional()?;
            let Some(name) = name else { return Ok(None) };
            tx.execute("DELETE FROM node_invites WHERE code_hash = ?1", params![hash])?;
            let existing: Option<i64> = tx.query_row("SELECT id FROM relay_nodes WHERE pubkey = ?1", params![pk], |r| r.get(0)).optional()?;
            let id = match existing {
                Some(id) => {
                    tx.execute(
                        "UPDATE relay_nodes SET name = ?1, host = ?2, port = ?3, fingerprint = ?4, version = ?5, enabled = 1 WHERE id = ?6",
                        params![name, host, port, fp, ver, id],
                    )?;
                    id
                }
                None => {
                    tx.execute(
                        "INSERT INTO relay_nodes(name, pubkey, host, port, fingerprint, version, created_at) VALUES(?1,?2,?3,?4,?5,?6,?7)",
                        params![name, pk, host, port, fp, ver, now],
                    )?;
                    tx.last_insert_rowid()
                }
            };
            tx.commit()?;
            Ok(Some((id, name)))
        })
        .await?;
    let Some((id, name)) = r else {
        return Err(AppError::new(axum::http::StatusCode::FORBIDDEN, "invalid_code").detail("加入码无效或已过期").lang(ctx.lang));
    };
    tracing::info!("中转节点「{name}」（{id}）已加入，来自 {}", ctx.ip);
    let actor = crate::audit::Actor { kind: "node", id: id.to_string(), name: name.clone(), ip: ctx.ip.clone() };
    crate::audit::log(&st, &actor, "node.join", crate::audit::Target::new("node", id.to_string(), &name), serde_json::json!({})).await;
    Ok(Json(JoinResp { node_id: id as u32, name }))
}

// ---------------- 主服务器：节点长连接 ----------------

pub async fn ws_handler(State(st): State<St>, ctx: Ctx, ws: WebSocketUpgrade) -> Response {
    ws.max_message_size(64 * 1024).on_upgrade(move |sock| async move {
        if let Err(e) = run_link(st, sock, ctx.ip).await {
            tracing::info!("中转节点连接结束：{e}");
        }
    })
}

async fn run_link(st: St, sock: WebSocket, ip: String) -> anyhow::Result<()> {
    anyhow::ensure!(!st.node_mode, "本服务器是中转节点");
    let (mut sink, mut stream) = sock.split();
    let nonce = galaxy_crypto::random_bytes::<32>().to_vec();
    sink.send(Message::Text(NodeMsg::Hello { nonce: nonce.clone() }.to_json().into())).await?;
    let auth = tokio::time::timeout(Duration::from_secs(15), async {
        while let Some(m) = stream.next().await {
            if let Message::Text(t) = m? {
                return Ok::<_, anyhow::Error>(NodeMsg::from_json(&t));
            }
        }
        Ok(None)
    })
    .await??;
    let Some(NodeMsg::Auth { node_id, signature, version, port, fingerprint, host }) = auth else { anyhow::bail!("没有认证") };
    let row: Option<(Vec<u8>, String, bool, String)> = st
        .db
        .call(move |c| {
            c.query_row("SELECT pubkey, name, enabled, host FROM relay_nodes WHERE id = ?1", params![node_id as i64], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get::<_, i64>(2)? != 0, r.get(3)?))
            })
            .optional()
        })
        .await?;
    let revoke = |msg: &str| Message::Text(NodeMsg::Revoked { message: msg.into() }.to_json().into());
    let Some((pk, name, enabled, saved_host)) = row else {
        let _ = sink.send(revoke("节点已被删除，请重新加入")).await;
        anyhow::bail!("节点 {node_id} 不存在");
    };
    if galaxy_crypto::verify(&pk, NODE_AUTH_DOMAIN, &nonce, &signature).is_err() {
        let _ = sink.send(revoke("节点签名不对，请重新加入")).await;
        anyhow::bail!("节点 {node_id} 签名不对");
    }
    // 对外地址：节点自己报的主机名 > 加入时记的 > 这次连上来的 IP
    let host = if !host.trim().is_empty() { host.trim().to_string() } else if !saved_host.is_empty() { saved_host } else { ip.clone() };
    let now = galaxy_proto::now_ms();
    {
        let (h, fp, ver) = (host.clone(), fingerprint.clone(), version.clone());
        st.db
            .call(move |c| {
                c.execute(
                    "UPDATE relay_nodes SET host = ?1, port = ?2, fingerprint = ?3, version = ?4, last_seen_at = ?5 WHERE id = ?6",
                    params![h, port as i64, fp, ver, now, node_id as i64],
                )
            })
            .await?;
    }
    let (relay_enabled, kbps) = {
        let s = st.settings.read();
        (s.relay_enabled, s.relay_session_kbps)
    };
    sink.send(Message::Text(NodeMsg::Ready { name: name.clone(), relay_enabled, relay_session_kbps: kbps }.to_json().into())).await?;

    let (tx, mut rx) = mpsc::unbounded_channel::<NodeMsg>();
    let serial = st.nodes.serial.fetch_add(1, Ordering::Relaxed) + 1;
    let addr = format!("{}:{}", crate::state::bracket_host(&host), port);
    if let Some(old) = st.nodes.online.write().insert(
        node_id,
        Link { serial, name: name.clone(), addr: addr.clone(), fingerprint, version, enabled, ip: ip.clone(), pairs: 0, tx },
    ) {
        let _ = old.tx.send(NodeMsg::Revoked { message: "同一个节点又连上来了".into() });
    }
    tracing::info!("中转节点「{name}」（{node_id}）已连上：{addr}，来自 {ip}");
    broadcast(&st);

    let writer = tokio::spawn(async move {
        let mut ping = tokio::time::interval(Duration::from_secs(20));
        ping.tick().await;
        loop {
            tokio::select! {
                m = rx.recv() => {
                    let Some(m) = m else { break };
                    let last = matches!(m, NodeMsg::Revoked { .. });
                    if sink.send(Message::Text(m.to_json().into())).await.is_err() || last {
                        break;
                    }
                }
                _ = ping.tick() => {
                    if sink.send(Message::Ping(Vec::new().into())).await.is_err() { break; }
                }
            }
        }
        let _ = sink.close().await;
    });
    loop {
        let m = match tokio::time::timeout(Duration::from_secs(70), stream.next()).await {
            Ok(Some(Ok(m))) => m,
            _ => break,
        };
        if writer.is_finished() {
            break;
        }
        let Message::Text(t) = m else { continue };
        match NodeMsg::from_json(&t) {
            Some(NodeMsg::RelayCreated { conn_id }) => {
                if let Some(w) = st.nodes.waiters.lock().remove(&conn_id) {
                    let _ = w.send(());
                }
            }
            Some(NodeMsg::Stats { pairs, bytes }) => {
                if let Some(l) = st.nodes.online.write().get_mut(&node_id) {
                    l.pairs = pairs;
                }
                let now = galaxy_proto::now_ms();
                let _ = st
                    .db
                    .call(move |c| c.execute("UPDATE relay_nodes SET relay_bytes = relay_bytes + ?1, last_seen_at = ?2 WHERE id = ?3", params![bytes as i64, now, node_id as i64]))
                    .await;
                if bytes > 0 {
                    crate::state::bump_stat(&st, "relay_bytes", bytes as i64).await;
                }
            }
            _ => {}
        }
    }
    writer.abort();
    let gone = {
        let mut on = st.nodes.online.write();
        if on.get(&node_id).is_some_and(|l| l.serial == serial) {
            on.remove(&node_id);
            true
        } else {
            false
        }
    };
    if gone {
        tracing::info!("中转节点「{name}」（{node_id}）已断开");
        let now = galaxy_proto::now_ms();
        let _ = st.db.call(move |c| c.execute("UPDATE relay_nodes SET last_seen_at = ?1 WHERE id = ?2", params![now, node_id as i64])).await;
        broadcast(&st);
    }
    Ok(())
}

/// 中转设置改了：告诉所有节点
pub fn push_settings(st: &St) {
    let (relay_enabled, relay_session_kbps) = {
        let s = st.settings.read();
        (s.relay_enabled, s.relay_session_kbps)
    };
    for l in st.nodes.online.read().values() {
        let _ = l.tx.send(NodeMsg::Settings { relay_enabled, relay_session_kbps });
    }
}

// ---------------- 从服务器 ----------------

/// 从服务器的配置（数据目录下 node.json）
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct NodeConfig {
    /// 主服务器地址（host:port#sha256-…）
    pub primary: String,
    pub node_id: u32,
    pub name: String,
}

pub fn config_path(data_dir: &Path) -> std::path::PathBuf {
    data_dir.join("node.json")
}

pub fn load_config(data_dir: &Path) -> Option<NodeConfig> {
    let s = std::fs::read_to_string(config_path(data_dir)).ok()?;
    serde_json::from_str(&s).ok()
}

/// 加入主服务器（命令行 `join`）：用本数据目录的服务器签名密钥当节点身份，证书指纹与端口一起报上去，写 node.json
pub async fn join_primary(primary: &str, code: &str, pubkey: [u8; 32], host: &str, port: u16, fingerprint: &str) -> anyhow::Result<NodeConfig> {
    let addr = galaxy_net::ServerAddr::parse(primary).map_err(anyhow::Error::msg)?;
    anyhow::ensure!(addr.fingerprint.is_some(), "主服务器地址要带指纹（主服务器上 lemon-galaxy-server info 显示的整串）");
    let cfg = galaxy_net::tls::server_client_config(addr.fingerprint, &[b"http/1.1"]);
    let http = reqwest::Client::builder().use_preconfigured_tls(cfg).connect_timeout(Duration::from_secs(15)).build()?;
    let req = JoinReq { code: code.trim().to_string(), pubkey: pubkey.to_vec(), host: host.to_string(), port, fingerprint: fingerprint.to_string(), version: galaxy_proto::APP_VERSION.into() };
    let resp = http.post(format!("https://{}:{}/api/v1/nodes/join", addr.host_for_url(), addr.port)).json(&req).send().await?;
    if !resp.status().is_success() {
        let body: serde_json::Value = resp.json().await.unwrap_or_default();
        let msg = body["error"]["message"].as_str().unwrap_or("加入失败").to_string();
        anyhow::bail!("{msg}");
    }
    let r: JoinResp = resp.json().await?;
    Ok(NodeConfig { primary: primary.to_string(), node_id: r.node_id, name: r.name })
}

/// 从服务器：一直连着主服务器，按它的指令登记 / 撤销中转令牌，每分钟报一次流量。断了就重连
pub async fn run_node_link(st: St, cfg: NodeConfig, host: String) {
    let mut backoff = 1u64;
    loop {
        match node_session(&st, &cfg, &host).await {
            Ok(true) => {
                tracing::error!("主服务器作废了本节点，不再连接。要重新加入：lemon-galaxy-server join <主服务器地址> <加入码>");
                return;
            }
            Ok(false) => backoff = 1,
            Err(e) => tracing::warn!("连不上主服务器（{} 秒后重试）：{e}", backoff),
        }
        tokio::time::sleep(Duration::from_secs(backoff)).await;
        backoff = (backoff * 2).min(30);
    }
}

/// 一次连接；返回 true 表示被作废，别再连
async fn node_session(st: &St, cfg: &NodeConfig, host: &str) -> anyhow::Result<bool> {
    use tokio_tungstenite::tungstenite::client::IntoClientRequest;
    use tokio_tungstenite::tungstenite::Message as TMsg;
    let addr = galaxy_net::ServerAddr::parse(&cfg.primary).map_err(anyhow::Error::msg)?;
    let req = addr.ws_url("/api/v1/nodes/ws").into_client_request()?;
    let tls = galaxy_net::tls::server_client_config(addr.fingerprint, &[b"http/1.1"]);
    let connector = tokio_tungstenite::Connector::Rustls(std::sync::Arc::new(tls));
    let (ws, _) = tokio::time::timeout(Duration::from_secs(15), tokio_tungstenite::connect_async_tls_with_config(req, None, true, Some(connector))).await??;
    let (mut sink, mut stream) = ws.split();
    let next = |m: Option<Result<TMsg, tokio_tungstenite::tungstenite::Error>>| -> anyhow::Result<Option<NodeMsg>> {
        match m {
            Some(Ok(TMsg::Text(t))) => Ok(NodeMsg::from_json(&t)),
            Some(Ok(_)) => Ok(None),
            Some(Err(e)) => Err(e.into()),
            None => anyhow::bail!("主服务器关闭了连接"),
        }
    };
    let hello = loop {
        if let Some(m) = next(tokio::time::timeout(Duration::from_secs(15), stream.next()).await?)? {
            break m;
        }
    };
    let NodeMsg::Hello { nonce } = hello else { anyhow::bail!("握手消息不对") };
    let auth = NodeMsg::Auth {
        node_id: cfg.node_id,
        signature: st.keys.sign.sign(NODE_AUTH_DOMAIN, &nonce),
        version: galaxy_proto::APP_VERSION.into(),
        port: st.port,
        fingerprint: st.keys.fingerprint.clone(),
        host: host.to_string(),
    };
    sink.send(TMsg::Text(auth.to_json().into())).await?;
    let ready = loop {
        if let Some(m) = next(tokio::time::timeout(Duration::from_secs(15), stream.next()).await?)? {
            break m;
        }
    };
    match ready {
        NodeMsg::Ready { name, relay_enabled, relay_session_kbps } => {
            tracing::info!("已作为中转节点「{name}」（{}）连上主服务器 {}", cfg.node_id, cfg.primary);
            let mut s = st.settings.write();
            s.relay_enabled = relay_enabled;
            s.relay_session_kbps = relay_session_kbps;
        }
        NodeMsg::Revoked { message } => {
            tracing::error!("主服务器拒绝了本节点：{message}");
            return Ok(true);
        }
        _ => anyhow::bail!("主服务器应答不对"),
    }
    let mut stats = tokio::time::interval(Duration::from_secs(60));
    stats.tick().await;
    let mut ping = tokio::time::interval(Duration::from_secs(25));
    ping.tick().await;
    let mut last_rx = tokio::time::Instant::now();
    loop {
        tokio::select! {
            m = stream.next() => {
                last_rx = tokio::time::Instant::now();
                let Some(m) = next(m)? else { continue };
                match m {
                    NodeMsg::RelayCreate { conn_id, token_a, token_b } => {
                        let (Ok(a), Ok(b)) = (<[u8; 16]>::try_from(token_a.as_slice()), <[u8; 16]>::try_from(token_b.as_slice())) else { continue };
                        st.relay.create_with(conn_id, [a, b]);
                        sink.send(TMsg::Text(NodeMsg::RelayCreated { conn_id }.to_json().into())).await?;
                    }
                    NodeMsg::RelayRemove { conn_id } => st.relay.remove(&conn_id),
                    NodeMsg::Settings { relay_enabled, relay_session_kbps } => {
                        let mut s = st.settings.write();
                        s.relay_enabled = relay_enabled;
                        s.relay_session_kbps = relay_session_kbps;
                    }
                    NodeMsg::Revoked { message } => {
                        tracing::error!("主服务器作废了本节点：{message}");
                        return Ok(true);
                    }
                    _ => {}
                }
            }
            _ = stats.tick() => {
                let bytes = st.relay.total_bytes.swap(0, Ordering::Relaxed);
                let pairs = st.relay.pairs.read().len() as u32;
                sink.send(TMsg::Text(NodeMsg::Stats { pairs, bytes }.to_json().into())).await?;
            }
            _ = ping.tick() => {
                if last_rx.elapsed() > Duration::from_secs(65) {
                    anyhow::bail!("主服务器 65 秒没有回应");
                }
                sink.send(TMsg::Ping(Vec::new().into())).await?;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn m(v: &[(u32, u32)]) -> HashMap<u32, u32> {
        v.iter().copied().collect()
    }

    #[test]
    fn choose_by_sum_of_rtts() {
        // 中国手机连美国电脑：东京（0）各 60 + 120，美西（2）各 180 + 10，大陆（1）各 10 + 190
        let ctl = m(&[(0, 60), (1, 10), (2, 180)]);
        let host = m(&[(0, 120), (1, 190), (2, 10)]);
        assert_eq!(choose(&[1, 2], &[], [-1, -1], &ctl, &host), 0);
        // 两端都在大陆：大陆节点
        let host2 = m(&[(0, 60), (1, 12), (2, 180)]);
        assert_eq!(choose(&[1, 2], &[], [-1, -1], &ctl, &host2), 1);
        // 不通的节点被排除
        assert_eq!(choose(&[1, 2], &[1], [-1, -1], &ctl, &host2), 0);
        // 不在线的节点不选
        assert_eq!(choose(&[2], &[], [-1, -1], &ctl, &host2), 0);
    }

    #[test]
    fn pins_win_and_fall_back() {
        let ctl = m(&[(0, 60), (1, 10)]);
        let host = m(&[(0, 60), (1, 12)]);
        // 被控端指定的优先
        assert_eq!(choose(&[1, 2], &[], [2, 1], &ctl, &host), 2);
        // 被控端指定的不在线：用主控端指定的
        assert_eq!(choose(&[1], &[], [2, 0], &ctl, &host), 0);
        // 都不可用：按延迟
        assert_eq!(choose(&[1], &[1], [2, 1], &ctl, &host), 0);
        // 没测到延迟：本服务器
        assert_eq!(choose(&[1], &[], [-1, -1], &HashMap::new(), &host), 0);
    }

    #[test]
    fn invite_code_normalizes() {
        let c = new_code();
        assert!(c.starts_with("LGN-") && c.len() == 23);
        assert_eq!(code_hash(&c), code_hash(&c.to_lowercase().replace('-', " ")));
    }
}
