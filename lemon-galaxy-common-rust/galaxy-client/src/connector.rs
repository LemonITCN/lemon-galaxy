//! 主控端发起连接：信令申请 → 收集并交换候选 → 局域网查询 → 中转兜底 → 持续探测选路 → QUIC → 端到端握手。

use crate::error::{ClientError, Result};
use crate::identity::Identity;
use crate::session::PeerSession;
use crate::signal::SignalClient;
use galaxy_net::handshake::{self, AssistSecret};
use galaxy_net::lan::LanDiscovery;
use galaxy_net::magicsock::MagicSock;
use galaxy_net::ServerAddr;
use galaxy_proto::cert::SignedBlob;
use galaxy_proto::peer::Hello;
use galaxy_proto::ws::{Candidate, CandidateKind, WsMsg};
use galaxy_proto::{ConnMode, DeviceId, PathKind};
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::watch;

pub struct Connector {
    pub ms: Arc<MagicSock>,
    pub ep: quinn::Endpoint,
    pub lan: Arc<LanDiscovery>,
    pub signal: Arc<SignalClient>,
    pub identity: Identity,
    pub server: ServerAddr,
    pub account_pubkey: [u8; 32],
    pub cert: SignedBlob,
    pub lan_key: [u8; 32],
}

impl Connector {
    pub fn new(ms: Arc<MagicSock>, ep: quinn::Endpoint, signal: Arc<SignalClient>, identity: Identity, server: ServerAddr, account_pubkey: [u8; 32], cert: SignedBlob) -> Arc<Self> {
        ms.set_server(server.resolve());
        let lan = LanDiscovery::new(ms.clone());
        let lan_key = galaxy_crypto::lan_key(&account_pubkey);
        // 测到各中转节点的延迟报给服务器（服务器推了节点列表才测）
        crate::nodes::spawn_prober(ms.clone(), &signal, server.clone());
        Arc::new(Self { ms, ep, lan, signal, identity, server, account_pubkey, cert, lan_key })
    }

    /// 查询局域网内同账号的设备（设备列表页定期调用）。
    pub async fn lan_scan(&self) {
        self.lan.query(self.lan_key, None).await;
    }

    pub fn lan_seen(&self, d: &DeviceId) -> bool {
        self.lan.lookup(d, Duration::from_secs(45)).is_some()
    }

    /// 连接自己账号下的设备。
    ///
    /// 信令没连着（手机刚回到前台、刚换网络、刚断过在等退避）时先叫醒它马上重连，等服务器最多 10 秒；
    /// 以前只等 2 秒就当「服务器不可达」改走局域网离线连接，不在同一局域网时必然失败，报「局域网内也没有找到该设备」。
    /// 只有服务器一直连不上、而局域网里看得到对方时才走局域网离线连接（对方此时多半也连不上服务器）
    pub async fn connect(self: &Arc<Self>, device: DeviceId) -> Result<Arc<PeerSession>> {
        if !self.signal.is_connected() {
            self.signal.kick();
            let me = self.clone();
            tokio::spawn(async move { me.lan.query(me.lan_key, Some(device)).await });
            if !self.signal.wait_connected(crate::signal::CONNECT_WAIT).await {
                if self.lan.lookup(&device, Duration::from_secs(600)).is_some() {
                    return self.connect_offline(device).await;
                }
                return Err(ClientError::Network("连不上服务器，请检查网络".into()));
            }
        }
        self.establish_retry(Some(device), ConnMode::Control, None).await
    }

    /// 服务器不可达时直接在局域网里连接（双方凭本地缓存的账号公钥与设备证书认证，没有服务器票据）。
    pub async fn connect_offline(self: &Arc<Self>, device: DeviceId) -> Result<Arc<PeerSession>> {
        let conn_id = galaxy_proto::ConnId::random();
        let tag = galaxy_crypto::conn_tag(&conn_id.0);
        let peer = self.ms.add_peer(device, tag, None);
        if let Some(seen) = self.lan.lookup(&device, Duration::from_secs(600)) {
            let c: Vec<Candidate> = seen.addrs.iter().map(|a| Candidate { addr: a.to_string(), kind: CandidateKind::Lan }).collect();
            self.ms.add_candidates(&peer, &c);
        }
        let (stop_tx, stop_rx) = watch::channel(false);
        {
            let mut lan_rx = self.lan.subscribe();
            let ms = self.ms.clone();
            let peer = peer.clone();
            let mut stop = stop_rx.clone();
            tokio::spawn(async move {
                loop {
                    tokio::select! {
                        m = lan_rx.recv() => match m {
                            Ok(s) if s.device == device => {
                                let c: Vec<Candidate> = s.addrs.iter().map(|a| Candidate { addr: a.to_string(), kind: CandidateKind::Lan }).collect();
                                ms.add_candidates(&peer, &c);
                                ms.ping_all(&peer).await;
                            }
                            Ok(_) => {}
                            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {}
                            Err(_) => break,
                        },
                        r = stop.changed() => if r.is_err() || *stop.borrow() { break },
                    }
                }
            });
        }
        let me = self.clone();
        tokio::spawn(async move {
            for _ in 0..4 {
                me.lan.connect_request(me.lan_key, device, me.identity.device_id, conn_id.0).await;
                tokio::time::sleep(Duration::from_millis(300)).await;
            }
        });
        self.ms.spawn_prober(peer.clone(), stop_rx.clone());
        let deadline = tokio::time::Instant::now() + Duration::from_secs(6);
        while !self.ms.has_path(&peer) && tokio::time::Instant::now() < deadline {
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        if !self.ms.has_path(&peer) {
            let _ = stop_tx.send(true);
            return Err(ClientError::Network("连不上服务器，局域网内也没有找到该设备".into()));
        }
        let conn = match tokio::time::timeout(Duration::from_secs(10), self.ep.connect(peer.virt, "lemon-galaxy").map_err(|e| ClientError::Network(e.to_string()))?).await {
            Ok(Ok(c)) => c,
            _ => {
                let _ = stop_tx.send(true);
                return Err(ClientError::Network("局域网连接失败".into()));
            }
        };
        let account_pk = self.account_pubkey;
        let verify = move |h: &Hello| -> std::result::Result<Option<galaxy_proto::cert::DeviceCert>, String> {
            let blob = h.cert.as_ref().ok_or("对方没有提供设备证书")?;
            let cert = galaxy_crypto::verify_device_cert(&account_pk, blob).map_err(|_| "对方证书不属于本账号".to_string())?;
            if cert.device_id != device || cert.device_pubkey != h.device_pubkey || !cert.kind.can_host() {
                return Err("对方证书与设备不符".into());
            }
            Ok(Some(cert))
        };
        let est = match handshake::controller(&conn, &self.identity.key, Some(self.cert.clone()), None, None, verify).await {
            Ok(e) => e,
            Err(e) => {
                conn.close(1u32.into(), b"auth");
                let _ = stop_tx.send(true);
                return Err(e.into());
            }
        };
        tracing::info!("局域网离线连接 {} 成功", device.short());
        Ok(PeerSession::new(conn, est.ack, device, None, (est.send, est.recv), self.ms.clone(), peer, stop_tx, None))
    }

    pub async fn connect_assist(self: &Arc<Self>, device_code: &str, code: &str) -> Result<Arc<PeerSession>> {
        let dc: String = device_code.chars().filter(|c| c.is_ascii_digit()).collect();
        self.establish_retry(None, ConnMode::Assist, Some(AssistSecret { code: code.to_string(), device_code: dc })).await
    }

    /// 建立连接；对方没收到来连通知（它的信令刚好在重连）、或直连和中转一时都没通时，换一次新连接再试一次
    /// 临时协助不重试（对方要在弹窗里点允许，重试会再弹一次）
    async fn establish_retry(self: &Arc<Self>, target: Option<DeviceId>, mode: ConnMode, assist: Option<AssistSecret>) -> Result<Arc<PeerSession>> {
        if assist.is_some() {
            return self.establish(target, mode, assist, &[]).await.map_err(Attempt::into_error);
        }
        match self.establish(target, mode, None, &[]).await {
            Err(Attempt::Retry(e, node)) => {
                // 经中转节点没通：这次别再选它（服务器改用别的节点或主服务器）
                let exclude: Vec<u32> = node.into_iter().collect();
                tracing::info!("连接没成功（{e}），换一次新连接再试{}", if exclude.is_empty() { String::new() } else { format!("，不用中转节点 {exclude:?}") });
                self.establish(target, mode, None, &exclude).await.map_err(Attempt::into_error)
            }
            r => r.map_err(Attempt::into_error),
        }
    }

    async fn establish(self: &Arc<Self>, target: Option<DeviceId>, mode: ConnMode, assist: Option<AssistSecret>, exclude: &[u32]) -> std::result::Result<Arc<PeerSession>, Attempt> {
        // 先查一轮局域网，和信令并行
        if let Some(t) = target {
            let me = self.clone();
            tokio::spawn(async move {
                for _ in 0..3 {
                    me.lan.query(me.lan_key, Some(t)).await;
                    tokio::time::sleep(Duration::from_millis(250)).await;
                }
            });
        }
        let t0 = std::time::Instant::now();
        // 发请求之前就开始收信令：对方收到通知后马上发候选，可能比 connect_ok 处理完还早，晚订阅会漏掉
        // （漏了以前没关系，现在会被当成「对方没有应答」白白重试）
        let early_sub = self.signal.subscribe();
        let ok = self.signal.request_connect(target, mode, assist.as_ref().map(|a| a.device_code.clone()), exclude.to_vec()).await?;
        let WsMsg::ConnectOk { conn_id, target: tdev, ticket, ticket_sig, relay_token, same_public_ip, relay_node, .. } = ok else {
            return Err(ClientError::Protocol("信令应答错误".into()).into());
        };
        let token: [u8; 16] = relay_token.as_slice().try_into().map_err(|_| ClientError::Protocol("中转令牌错误".into()))?;
        let tag = galaxy_crypto::conn_tag(&conn_id.0);
        let peer = self.ms.add_peer(tdev, tag, Some(token));
        // 经中转节点中转（服务器按两端延迟选的）：UDP 中转与 TCP 中转都找它
        let node_id = relay_node.as_ref().map(|n| n.id);
        let node_name = relay_node.as_ref().map(|n| n.name.clone());
        let relay_server = match &relay_node {
            Some(n) => {
                let addrs = crate::nodes::resolve(&n.addr).await;
                match (addrs.is_empty(), crate::nodes::node_server_addr(n)) {
                    (false, Some(a)) => {
                        tracing::info!("经中转节点「{}」（{}）中转", n.name, n.addr);
                        self.ms.set_relay_servers(&peer, addrs);
                        a
                    }
                    _ => {
                        self.signal.send(WsMsg::ConnClose { conn_id });
                        return Err(Attempt::Retry(ClientError::Network(format!("找不到中转节点 {}", n.addr)), node_id));
                    }
                }
            }
            None => self.server.clone(),
        };
        let (stop_tx, stop_rx) = watch::channel(false);
        // 对方收到来连通知后马上发候选：一直没有说明通知没送到（对方信令刚好断了在重连），这次连接不会成
        let answered = Arc::new(std::sync::atomic::AtomicBool::new(false));
        // 对方回了「连接关闭」（关了远程、没开临时协助）：不用再等
        let refused = Arc::new(std::sync::atomic::AtomicBool::new(false));

        // 对方的候选
        {
            let mut sub = early_sub;
            let ms = self.ms.clone();
            let peer = peer.clone();
            let mut stop = stop_rx.clone();
            let answered = answered.clone();
            let refused = refused.clone();
            tokio::spawn(async move {
                loop {
                    tokio::select! {
                        m = sub.recv() => match m {
                            Ok(WsMsg::Candidates { conn_id: c, items }) if c == conn_id => {
                                answered.store(true, std::sync::atomic::Ordering::SeqCst);
                                ms.add_candidates(&peer, &items)
                            }
                            Ok(WsMsg::ConnClose { conn_id: c }) if c == conn_id => {
                                refused.store(true, std::sync::atomic::Ordering::SeqCst);
                                break;
                            }
                            Ok(_) => {}
                            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {}
                            Err(_) => break,
                        },
                        r = stop.changed() => if r.is_err() || *stop.borrow() { break },
                    }
                }
            });
        }
        // 局域网发现到的地址
        if let Some(seen) = self.lan.lookup(&tdev, Duration::from_secs(60)) {
            let c: Vec<Candidate> = seen.addrs.iter().map(|a| Candidate { addr: a.to_string(), kind: CandidateKind::Lan }).collect();
            self.ms.add_candidates(&peer, &c);
        }
        {
            let mut lan_rx = self.lan.subscribe();
            let ms = self.ms.clone();
            let peer = peer.clone();
            let mut stop = stop_rx.clone();
            tokio::spawn(async move {
                loop {
                    tokio::select! {
                        m = lan_rx.recv() => match m {
                            Ok(s) if s.device == tdev => {
                                let c: Vec<Candidate> = s.addrs.iter().map(|a| Candidate { addr: a.to_string(), kind: CandidateKind::Lan }).collect();
                                ms.add_candidates(&peer, &c);
                                ms.ping_all(&peer).await;
                            }
                            Ok(_) => {}
                            Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {}
                            Err(_) => break,
                        },
                        r = stop.changed() => if r.is_err() || *stop.borrow() { break },
                    }
                }
            });
        }
        // 自己的候选：网卡地址 + 服务器看到的公网地址
        let mut mine = self.ms.host_candidates();
        self.signal.send(WsMsg::Candidates { conn_id, items: mine.clone() });
        for a in self.ms.discover_reflexive(Duration::from_millis(800)).await {
            mine.push(Candidate { addr: a.to_string(), kind: CandidateKind::Srflx });
        }
        self.signal.send(WsMsg::Candidates { conn_id, items: mine });
        tracing::debug!("候选已发出 {:?}", t0.elapsed());
        if same_public_ip {
            tracing::debug!("两端公网 IP 相同，优先局域网");
        }

        // 中转兜底：UDP 绑定不上、或 UDP 中转丢包严重时走 TCP
        tokio::spawn(galaxy_net::relay_tcp::relay_fallback(self.ms.clone(), peer.clone(), relay_server, token, stop_rx.clone()));
        self.ms.spawn_prober(peer.clone(), stop_rx.clone());

        // 等对方应答（发来候选）：服务器在线表里它在线，来连通知却可能没送到（它的信令刚断、正在重连）
        let answer_by = tokio::time::Instant::now() + ANSWER_WAIT;
        while !answered.load(std::sync::atomic::Ordering::SeqCst) && tokio::time::Instant::now() < answer_by {
            if refused.load(std::sync::atomic::Ordering::SeqCst) {
                let _ = stop_tx.send(true);
                // 经中转节点时对方也可能是找不到节点才回绝：不用这个节点再试一次（真是关了远程，第二次照样回绝）
                if node_id.is_some() {
                    return Err(Attempt::Retry(ClientError::Network("对方连不上这个中转节点".into()), node_id));
                }
                return Err(Attempt::Fail(ClientError::Permission(if mode == ConnMode::Assist { "对方没有开启临时协助".into() } else { "对方已禁止远程".into() })));
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        if !answered.load(std::sync::atomic::Ordering::SeqCst) {
            let _ = stop_tx.send(true);
            self.signal.send(WsMsg::ConnClose { conn_id });
            return Err(Attempt::Retry(ClientError::Network("对方没有应答连接请求".into()), None));
        }
        // 等到有任何可用路径（最多 8 秒），再发起 QUIC
        let deadline = tokio::time::Instant::now() + Duration::from_secs(8);
        while !self.ms.has_path(&peer) && tokio::time::Instant::now() < deadline {
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        tracing::debug!("路径就绪={} {:?} {:?}", self.ms.has_path(&peer), t0.elapsed(), peer.current_path());
        let connecting = self.ep.connect(peer.virt, "lemon-galaxy").map_err(|e| ClientError::Network(e.to_string()))?;
        let conn = match tokio::time::timeout(Duration::from_secs(15), connecting).await {
            Ok(Ok(c)) => c,
            Ok(Err(e)) => {
                let _ = stop_tx.send(true);
                self.signal.send(WsMsg::ConnClose { conn_id });
                return Err(Attempt::Retry(ClientError::Network(format!("无法建立连接：{e}")), node_id));
            }
            Err(_) => {
                let _ = stop_tx.send(true);
                self.signal.send(WsMsg::ConnClose { conn_id });
                return Err(Attempt::Retry(ClientError::Network("连接超时：直连和中转都不通".into()), node_id));
            }
        };

        tracing::debug!("QUIC 已建立 {:?}", t0.elapsed());
        let account_pk = self.account_pubkey;
        let verify = move |h: &Hello| -> std::result::Result<Option<galaxy_proto::cert::DeviceCert>, String> {
            if mode == ConnMode::Assist {
                return Ok(None);
            }
            let blob = h.cert.as_ref().ok_or("对方没有提供设备证书")?;
            let cert = galaxy_crypto::verify_device_cert(&account_pk, blob).map_err(|_| "对方证书不属于本账号".to_string())?;
            if cert.device_id != tdev || cert.device_pubkey != h.device_pubkey || !cert.kind.can_host() {
                return Err("对方证书与设备不符".into());
            }
            Ok(Some(cert))
        };
        let ticket_blob = SignedBlob { data: ticket, sig: ticket_sig };
        let est = match handshake::controller(&conn, &self.identity.key, Some(self.cert.clone()), Some(ticket_blob), assist, verify).await {
            Ok(e) => e,
            Err(e) => {
                conn.close(1u32.into(), b"auth");
                let _ = stop_tx.send(true);
                self.signal.send(WsMsg::ConnClose { conn_id });
                return Err(Attempt::Fail(e.into()));
            }
        };
        let session = PeerSession::new(conn, est.ack, tdev, Some(conn_id), (est.send, est.recv), self.ms.clone(), peer.clone(), stop_tx, Some(self.signal.clone()));
        if let Some(n) = node_name {
            session.set_relay_node(n);
        }
        tracing::info!("已连接 {}，路径 {:?}", tdev.short(), session.path().kind);
        let _ = PathKind::Connecting;
        Ok(session)
    }
}

/// 被控端收到来连通知后马上发候选，多久没收到就当通知没送到
const ANSWER_WAIT: Duration = Duration::from_secs(6);

/// 一次建立连接的结果：Retry 是换一次新连接可能就好的（对方没应答、路径没通），Fail 是再试也一样的（权限、认证）
/// Retry 带着这次用的中转节点（重试时排除它）
enum Attempt {
    Retry(ClientError, Option<u32>),
    Fail(ClientError),
}

impl Attempt {
    fn into_error(self) -> ClientError {
        match self {
            Attempt::Retry(e, _) | Attempt::Fail(e) => e,
        }
    }
}

impl From<ClientError> for Attempt {
    fn from(e: ClientError) -> Self {
        Attempt::Fail(e)
    }
}
