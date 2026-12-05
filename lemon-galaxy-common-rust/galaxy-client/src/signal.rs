//! 信令长连接：断线自动重连，收到的消息广播给订阅者。

use crate::error::{ClientError, Result};
use crate::identity::Identity;
use futures::{SinkExt, StreamExt};
use galaxy_net::ServerAddr;
use galaxy_proto::cert::WS_AUTH_DOMAIN;
use galaxy_proto::ws::WsMsg;
use galaxy_proto::{ConnMode, DeviceId};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::{broadcast, mpsc, watch, Notify};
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
    wake: Arc<Wake>,
}

/// 叫醒信令：断着时不等退避马上重连；连着时确认一下还活着；或者直接断开重连
#[derive(Default)]
struct Wake {
    kick: Notify,
    restart: Notify,
    /// 下一次重连不等退避
    now: AtomicBool,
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
        let wake = Arc::new(Wake::default());
        tokio::spawn(run(server, identity, token, assist, report, rx, ev, state_tx, stop_rx, wake.clone()));
        Arc::new(Self { tx, events, state, stop, wake })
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

    /// 叫醒：断着时马上重连（不等退避，手机回到前台、要发起连接时）；连着时发 ping 确认还活着，几秒没回应就重连
    pub fn kick(&self) {
        self.wake.now.store(true, Ordering::SeqCst);
        self.wake.kick.notify_one();
    }

    /// 断开当前信令马上重连（发出的请求迟迟没有回应，连接多半已经假死）
    pub fn restart(&self) {
        self.wake.now.store(true, Ordering::SeqCst);
        self.wake.restart.notify_one();
    }

    /// 叫醒并等待连上（或超时）
    pub async fn ensure_connected(&self, timeout: Duration) -> bool {
        if self.is_connected() {
            return true;
        }
        self.kick();
        self.wait_connected(timeout).await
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
    /// 服务器收到就马上回（不等被控端），几秒没回应说明信令连接已经假死（手机切后台回来、换了网络，
    /// 系统还没发现 TCP 断了）：断开重连后再发一次，不让用户干等十几秒再看「服务器响应超时」
    /// `exclude_nodes`：刚才不通的中转节点，这次别选
    pub async fn request_connect(&self, target: Option<DeviceId>, mode: ConnMode, assist_code: Option<String>, exclude_nodes: Vec<u32>) -> Result<WsMsg> {
        if !self.ensure_connected(CONNECT_WAIT).await {
            return Err(ClientError::Network("连不上服务器，请检查网络".into()));
        }
        match self.request_connect_once(target, mode, assist_code.clone(), exclude_nodes.clone(), FIRST_REPLY_WAIT).await? {
            Some(m) => Ok(m),
            None => {
                tracing::info!("服务器 {} 秒没有回应连接请求，重连信令后再试一次", FIRST_REPLY_WAIT.as_secs());
                self.restart();
                // 等旧连接断开、状态离开「已连接」，再等新的连上
                let mut st = self.state.clone();
                let _ = tokio::time::timeout(Duration::from_secs(2), st.wait_for(|s| !matches!(s, SignalState::Connected { .. }))).await;
                if !self.wait_connected(CONNECT_WAIT).await {
                    return Err(ClientError::Network("连不上服务器，请检查网络".into()));
                }
                self.request_connect_once(target, mode, assist_code, exclude_nodes, Duration::from_secs(10))
                    .await?
                    .ok_or_else(|| ClientError::Network("服务器响应超时".into()))
            }
        }
    }

    /// 发一次连接请求；`wait` 内没有回应返回 None
    async fn request_connect_once(&self, target: Option<DeviceId>, mode: ConnMode, assist_code: Option<String>, exclude_nodes: Vec<u32>, wait: Duration) -> Result<Option<WsMsg>> {
        let req_id = uuid::Uuid::new_v4().simple().to_string();
        let mut sub = self.subscribe();
        self.send(WsMsg::Connect { req_id: req_id.clone(), target, mode, assist_code, exclude_nodes });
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
        match tokio::time::timeout(wait, fut).await {
            Ok(r) => r.map(Some),
            Err(_) => Ok(None),
        }
    }
}

/// 发起连接时等服务器（信令）连上最多多久
pub const CONNECT_WAIT: Duration = Duration::from_secs(10);
/// 连接请求发出后多久没回应就当信令假死、重连再发
const FIRST_REPLY_WAIT: Duration = Duration::from_secs(4);
/// 叫醒时信令这么久没收到过任何消息才发 ping 确认
const KICK_QUIET: Duration = Duration::from_secs(3);
/// 叫醒后发 ping，多久没回应就重连
const KICK_PROBE_WAIT: Duration = Duration::from_secs(4);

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
    wake: Arc<Wake>,
) {
    let mut backoff = 1u64;
    loop {
        if *stop.borrow() {
            break;
        }
        let _ = state.send(SignalState::Connecting);
        wake.now.store(false, Ordering::SeqCst);
        // 上一条连接断开前没来得及处理的「断开重连」不能留给这条新连接（连上就又被断开）
        let _ = futures::FutureExt::now_or_never(wake.restart.notified());
        let r = session(&server, &identity, token.as_deref(), assist.as_ref(), report.as_ref(), &mut rx, &events, &state, &mut stop, &wake).await;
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
        // 等待期间被叫醒（要发起连接、手机回到前台）：马上重连，退避从头算
        if !fatal && wake.now.swap(false, Ordering::SeqCst) {
            backoff = 1;
            continue;
        }
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(wait)) => {}
            _ = wake.kick.notified(), if !fatal => { backoff = 1; }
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
    wake: &Wake,
) -> anyhow::Result<()> {
    // nodes=1：认得中转节点（收节点列表、报延迟、能经节点中转；docs/protocol.md 6.2）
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
    url.push_str(if url.contains('?') { "&nodes=1" } else { "?nodes=1" });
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
                anyhow::bail!("确认连接时服务器没有回应");
            }
            _ = wake.kick.notified() => {
                wake.now.store(false, Ordering::SeqCst);
                // 刚收到过消息就不用确认
                if last_rx.elapsed() >= KICK_QUIET && probe.is_none() {
                    sink.send(Message::Ping(Vec::new().into())).await?;
                    probe = Some(tokio::time::Instant::now() + KICK_PROBE_WAIT);
                }
            }
            _ = wake.restart.notified() => {
                let _ = tokio::time::timeout(Duration::from_secs(1), sink.close()).await;
                anyhow::bail!("请求没有回应，重新连接");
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
