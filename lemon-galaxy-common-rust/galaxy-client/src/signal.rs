//! 信令长连接：断线自动重连，收到的消息广播给订阅者。

use crate::error::{ClientError, Result};
use crate::identity::Identity;
use futures::{SinkExt, StreamExt};
use galaxy_net::ServerAddr;
use galaxy_proto::cert::WS_AUTH_DOMAIN;
use galaxy_proto::ws::WsMsg;
use galaxy_proto::{ConnMode, DeviceId};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{broadcast, mpsc, watch};
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::Connector;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SignalState {
    Connecting,
    Connected { public_ip: String, assist_code: Option<String> },
    Disconnected { reason: String },
}

/// 未登录（临时协助）模式下附带的设备信息。
#[derive(Clone, Debug, Default)]
pub struct AssistParams {
    pub kind: String,
    pub platform: String,
    pub hostname: String,
    pub os_version: String,
    pub arch: String,
    pub app_version: String,
    /// 更新通道「组件/平台/架构」（服务器据此在设备列表里标「可升级」）
    pub update_channel: String,
}

pub struct SignalClient {
    tx: mpsc::UnboundedSender<WsMsg>,
    events: broadcast::Sender<WsMsg>,
    state: watch::Receiver<SignalState>,
    stop: watch::Sender<bool>,
}

impl Drop for SignalClient {
    fn drop(&mut self) {
        let _ = self.stop.send(true);
    }
}

fn enc(s: &str) -> String {
    s.chars()
        .flat_map(|c| {
            if c.is_ascii_alphanumeric() || "-_.".contains(c) {
                vec![c.to_string()]
            } else {
                c.to_string().bytes().map(|b| format!("%{b:02X}")).collect()
            }
        })
        .collect()
}

impl SignalClient {
    pub fn start(server: ServerAddr, identity: Identity, token: Option<String>, assist: Option<AssistParams>) -> Arc<Self> {
        Self::start_inner(server, identity, token, assist, None)
    }

    /// 已登录的被控端：连上时把版本号、系统、更新通道报给服务器（每次连上都报，升级后设备列表跟着变）
    pub fn start_device(server: ServerAddr, identity: Identity, report: AssistParams) -> Arc<Self> {
        Self::start_inner(server, identity, None, None, Some(report))
    }

    fn start_inner(server: ServerAddr, identity: Identity, token: Option<String>, assist: Option<AssistParams>, report: Option<AssistParams>) -> Arc<Self> {
        let (tx, rx) = mpsc::unbounded_channel();
        let (events, _) = broadcast::channel(1024);
        let (state_tx, state) = watch::channel(SignalState::Connecting);
        let (stop, stop_rx) = watch::channel(false);
        let ev = events.clone();
        tokio::spawn(run(server, identity, token, assist, report, rx, ev, state_tx, stop_rx));
        Arc::new(Self { tx, events, state, stop })
    }

    pub fn send(&self, m: WsMsg) -> bool {
        self.tx.send(m).is_ok()
    }

    pub fn subscribe(&self) -> broadcast::Receiver<WsMsg> {
        self.events.subscribe()
    }

    pub fn state(&self) -> watch::Receiver<SignalState> {
        self.state.clone()
    }

    pub fn is_connected(&self) -> bool {
        matches!(*self.state.borrow(), SignalState::Connected { .. })
    }

    pub fn stop(&self) {
        let _ = self.stop.send(true);
    }

    /// 等待连上（或超时）。
    pub async fn wait_connected(&self, timeout: Duration) -> bool {
        let mut st = self.state.clone();
        let fut = async {
            loop {
                if matches!(*st.borrow(), SignalState::Connected { .. }) {
                    return true;
                }
                if st.changed().await.is_err() {
                    return false;
                }
            }
        };
        tokio::time::timeout(timeout, fut).await.unwrap_or(false)
    }

    /// 发起连接请求，等待服务器回复 connect_ok / connect_error。
    pub async fn request_connect(&self, target: Option<DeviceId>, mode: ConnMode, assist_code: Option<String>) -> Result<WsMsg> {
        if !self.is_connected() && !self.wait_connected(Duration::from_secs(5)).await {
            return Err(ClientError::Network("连不上服务器".into()));
        }
        let req_id = uuid::Uuid::new_v4().simple().to_string();
        let mut sub = self.subscribe();
        self.send(WsMsg::Connect { req_id: req_id.clone(), target, mode, assist_code });
        let fut = async {
            loop {
                match sub.recv().await {
                    Ok(m @ WsMsg::ConnectOk { .. }) => {
                        if let WsMsg::ConnectOk { req_id: r, .. } = &m {
                            if *r == req_id {
                                return Ok(m);
                            }
                        }
                    }
                    Ok(WsMsg::ConnectError { req_id: r, code, message }) if r == req_id => {
                        let msg = match code.as_str() {
                            "offline" => "设备不在线".to_string(),
                            "forbidden" => "没有权限控制该设备".to_string(),
                            "not_found" => "设备码不存在或已失效".to_string(),
                            "rate_limited" => "操作太频繁，请稍后再试".to_string(),
                            _ => if message.is_empty() { code.clone() } else { message },
                        };
                        return Err(if code == "forbidden" { ClientError::Permission(msg) } else if code == "not_found" { ClientError::NotFound(msg) } else { ClientError::Network(msg) });
                    }
                    Ok(_) => {}
                    Err(broadcast::error::RecvError::Lagged(_)) => {}
                    Err(_) => return Err(ClientError::Network("信令已断开".into())),
                }
            }
        };
        tokio::time::timeout(Duration::from_secs(12), fut).await.map_err(|_| ClientError::Network("服务器响应超时".into()))?
    }
}

/// 连上后多久收不到服务器任何消息（服务器每 20 秒 ping 一次）就当连接已断
const SILENT_LIMIT: Duration = Duration::from_secs(65);
/// 两次 ping（25 秒一次）之间墙上时钟走了超过这么久，当作系统睡眠过
const SLEEP_JUMP: Duration = Duration::from_secs(60);
/// 睡眠唤醒后发 ping，等多久收不到任何回应就重连
const PROBE_WAIT: Duration = Duration::from_secs(10);

#[allow(clippy::too_many_arguments)]
async fn run(
    server: ServerAddr,
    identity: Identity,
    token: Option<String>,
    assist: Option<AssistParams>,
    report: Option<AssistParams>,
    mut rx: mpsc::UnboundedReceiver<WsMsg>,
    events: broadcast::Sender<WsMsg>,
    state: watch::Sender<SignalState>,
    mut stop: watch::Receiver<bool>,
) {
    let mut backoff = 1u64;
    loop {
        if *stop.borrow() {
            break;
        }
        let _ = state.send(SignalState::Connecting);
        let r = session(&server, &identity, token.as_deref(), assist.as_ref(), report.as_ref(), &mut rx, &events, &state, &mut stop).await;
        if *stop.borrow() {
            break;
        }
        // 这一次连上过：断开是新的一次，从 1 秒重新开始退避。以前从不归零，程序开得越久（托盘里一开几天），
        // 偶尔断一下就要等满 30 秒才重连，期间一直显示「服务器不可达」
        if matches!(*state.borrow(), SignalState::Connected { .. }) {
            backoff = 1;
        }
        let (reason, fatal) = match r {
            Ok(()) => ("连接已断开".to_string(), false),
            Err(e) => {
                let s = e.to_string();
                let fatal = s.contains("unknown_device") || s.contains("no_account") || s.contains("bad_signature");
                (s, fatal)
            }
        };
        tracing::info!("信令断开（{wait_hint} 秒后重连）: {reason}", wait_hint = if fatal { 60 } else { backoff });
        let _ = state.send(SignalState::Disconnected { reason });
        let wait = if fatal { 60 } else { backoff };
        backoff = (backoff * 2).min(30);
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(wait)) => {}
            _ = stop.changed() => {}
        }
    }
}

#[allow(clippy::too_many_arguments)]
async fn session(
    server: &ServerAddr,
    identity: &Identity,
    token: Option<&str>,
    assist: Option<&AssistParams>,
    report: Option<&AssistParams>,
    rx: &mut mpsc::UnboundedReceiver<WsMsg>,
    events: &broadcast::Sender<WsMsg>,
    state: &watch::Sender<SignalState>,
    stop: &mut watch::Receiver<bool>,
) -> anyhow::Result<()> {
    let mut url = server.ws_url("/api/v1/ws");
    if let Some(a) = assist {
        url.push_str(&format!(
            "?assist=1&kind={}&platform={}&hostname={}&os_version={}&arch={}&app_version={}",
            enc(&a.kind), enc(&a.platform), enc(&a.hostname), enc(&a.os_version), enc(&a.arch), enc(&a.app_version)
        ));
    } else if token.is_some() {
        // 主控端连接：与同一设备上的被控服务各占一条，互不挤掉
        url.push_str("?role=client");
    } else if let Some(r) = report {
        url.push_str(&format!(
            "?os_version={}&arch={}&app_version={}&update_channel={}",
            enc(&r.os_version), enc(&r.arch), enc(&r.app_version), enc(&r.update_channel)
        ));
    }
    let mut req = url.into_client_request()?;
    if let Some(t) = token {
        req.headers_mut().insert("authorization", format!("Bearer {t}").parse()?);
    }
    let cfg = galaxy_net::tls::server_client_config(server.fingerprint, &[b"http/1.1"]);
    let connector = if server.fingerprint.is_some() { Some(Connector::Rustls(Arc::new(cfg))) } else { None };
    let (ws, _) = tokio::time::timeout(Duration::from_secs(15), tokio_tungstenite::connect_async_tls_with_config(req, None, true, connector)).await??;
    let (mut sink, mut stream) = ws.split();

    // 认证
    let hello = loop {
        match tokio::time::timeout(Duration::from_secs(15), stream.next()).await? {
            Some(Ok(Message::Text(t))) => break WsMsg::from_json(&t),
            Some(Ok(_)) => continue,
            _ => anyhow::bail!("服务器关闭了连接"),
        }
    };
    let Some(WsMsg::Hello { nonce, .. }) = hello else { anyhow::bail!("握手消息错误") };
    let sig = identity.key.sign(WS_AUTH_DOMAIN, &nonce);
    // 被控连接（不是主控、不是临时协助）上报网卡 MAC，供远程开机
    let macs = if token.is_none() && assist.is_none() { galaxy_net::ifaces::wake_macs() } else { vec![] };
    let auth = WsMsg::Auth { device_id: identity.device_id, signature: sig, device_pubkey: Some(identity.key.public().to_vec()), macs };
    sink.send(Message::Text(auth.to_json().into())).await?;

    let mut ping = tokio::time::interval(Duration::from_secs(25));
    // 睡眠唤醒后不补发一串积压的 ping
    ping.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    ping.tick().await;
    // 服务器每 20 秒发一次 ping：太久什么都没收到说明连接已经死了（睡眠唤醒、换网络、NAT 表项过期），
    // 不等系统的 TCP 重传超时（可能好几分钟），马上重连
    let mut last_rx = tokio::time::Instant::now();
    // 睡眠唤醒（电脑合盖、手机切后台被挂起）：Mac、iOS、安卓、Linux 的单调时钟睡眠期间不走，上面的判断要等醒来后再过 65 秒；
    // 墙上时钟一次跳得比 ping 间隔多很多就当刚醒来，发 ping 后 10 秒内没有任何回应即重连
    let mut last_wall = std::time::SystemTime::now();
    let mut probe: Option<tokio::time::Instant> = None;
    loop {
        tokio::select! {
            _ = tokio::time::sleep_until(probe.unwrap_or_else(tokio::time::Instant::now)), if probe.is_some() => {
                anyhow::bail!("睡眠唤醒后服务器 {} 秒没有回应", PROBE_WAIT.as_secs());
            }
            m = stream.next() => {
                let Some(m) = m else { return Ok(()) };
                last_rx = tokio::time::Instant::now();
                probe = None;
                match m? {
                    Message::Text(t) => {
                        let Some(msg) = WsMsg::from_json(&t) else { continue };
                        match &msg {
                            WsMsg::Ready { public_ip, assist_code, .. } => {
                                let _ = state.send(SignalState::Connected { public_ip: public_ip.clone(), assist_code: assist_code.clone() });
                            }
                            WsMsg::Error { code, .. } => {
                                let _ = events.send(msg.clone());
                                anyhow::bail!("{code}");
                            }
                            _ => {}
                        }
                        let _ = events.send(msg);
                    }
                    Message::Close(_) => return Ok(()),
                    _ => {}
                }
            }
            out = rx.recv() => {
                let Some(out) = out else { return Ok(()) };
                sink.send(Message::Text(out.to_json().into())).await?;
            }
            _ = ping.tick() => {
                if last_rx.elapsed() > SILENT_LIMIT {
                    anyhow::bail!("服务器 {} 秒没有回应", SILENT_LIMIT.as_secs());
                }
                let now = std::time::SystemTime::now();
                let jumped = now.duration_since(last_wall).is_ok_and(|d| d > SLEEP_JUMP);
                last_wall = now;
                sink.send(Message::Ping(Vec::new().into())).await?;
                if jumped && probe.is_none() {
                    tracing::info!("系统刚从睡眠中醒来，确认信令连接是否还活着");
                    probe = Some(tokio::time::Instant::now() + PROBE_WAIT);
                }
            }
            _ = stop.changed() => {
                let _ = sink.close().await;
                return Ok(());
            }
        }
    }
}
