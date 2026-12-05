//! 中转节点延迟（docs/protocol.md 6.2）：服务器推来节点列表（连信令时带了 nodes=1）后，测本机到主服务器（编号 0）
//! 与每台节点的 UDP 往返，报回服务器；之后每分钟、列表变了、信令重连时再测。服务器每次连接按两端延迟之和选中转节点。
//! 老服务器不推列表，这里什么都不做。

use crate::signal::SignalClient;
use galaxy_net::magicsock::MagicSock;
use galaxy_net::ServerAddr;
use galaxy_proto::ws::{NodeRtt, RelayNode, WsMsg};
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;
use tokio::sync::broadcast::error::RecvError;

/// 多久重测一次
const PROBE_EVERY: Duration = Duration::from_secs(60);
/// 一次探测等多久
const PROBE_TIMEOUT: Duration = Duration::from_secs(2);

/// 解析「主机:端口」（域名查 DNS）
pub async fn resolve(addr: &str) -> Vec<SocketAddr> {
    match tokio::time::timeout(Duration::from_secs(5), tokio::net::lookup_host(addr.to_string())).await {
        Ok(Ok(it)) => it.collect(),
        _ => vec![],
    }
}

/// 节点的服务器地址（带证书指纹，TCP 中转用）
pub fn node_server_addr(n: &RelayNode) -> Option<ServerAddr> {
    ServerAddr::parse(&format!("{}#{}", n.addr, n.fingerprint)).ok()
}

/// 到一组地址里最快那个的往返（测两轮取小的）
async fn rtt_of(ms: &MagicSock, addrs: &[SocketAddr]) -> Option<u32> {
    let mut best: Option<Duration> = None;
    for round in 0..2 {
        if round > 0 {
            tokio::time::sleep(Duration::from_millis(150)).await;
        }
        let rs = futures::future::join_all(addrs.iter().map(|a| ms.probe_rtt(*a, PROBE_TIMEOUT))).await;
        for d in rs.into_iter().flatten() {
            best = Some(best.map_or(d, |b| b.min(d)));
        }
    }
    best.map(|d| d.as_millis().clamp(1, 60_000) as u32)
}

/// 在后台测节点延迟并上报；信令结束（SignalClient 释放）时随之结束
pub fn spawn_prober(ms: Arc<MagicSock>, signal: &Arc<SignalClient>, primary: ServerAddr) {
    let weak = Arc::downgrade(signal);
    let mut sub = signal.subscribe();
    tokio::spawn(async move {
        let mut nodes: Option<Vec<RelayNode>> = None;
        let mut next = tokio::time::Instant::now() + Duration::from_secs(3600);
        loop {
            tokio::select! {
                m = sub.recv() => match m {
                    Ok(WsMsg::Nodes { items }) => {
                        nodes = Some(items);
                        next = tokio::time::Instant::now();
                    }
                    Ok(_) | Err(RecvError::Lagged(_)) => {}
                    Err(RecvError::Closed) => break,
                },
                _ = tokio::time::sleep_until(next), if nodes.is_some() => {
                    next = tokio::time::Instant::now() + PROBE_EVERY;
                    let list = nodes.clone().unwrap_or_default();
                    // 没有节点时不用测：服务器只能用自己
                    if list.is_empty() {
                        continue;
                    }
                    let mut items = vec![];
                    if let Some(r) = rtt_of(&ms, &resolve(&format!("{}:{}", primary.host_for_url(), primary.port)).await).await {
                        items.push(NodeRtt { id: 0, rtt_ms: r });
                    }
                    for n in &list {
                        if let Some(r) = rtt_of(&ms, &resolve(&n.addr).await).await {
                            items.push(NodeRtt { id: n.id, rtt_ms: r });
                        }
                    }
                    tracing::debug!("中转节点延迟：{items:?}");
                    let Some(sig) = weak.upgrade() else { break };
                    sig.send(WsMsg::NodeRtts { items });
                }
            }
        }
    });
}
