//! TCP 中转：`wss://服务器/api/v1/relay?token=`，二进制帧即负载。

use crate::addr::ServerAddr;
use bytes::Bytes;
use futures::{SinkExt, StreamExt};
use std::sync::Arc;
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::Connector;

pub async fn connect(server: &ServerAddr, token: [u8; 16]) -> anyhow::Result<(mpsc::Sender<Bytes>, mpsc::Receiver<Bytes>)> {
    let url = server.ws_url(&format!("/api/v1/relay?token={}", galaxy_proto::b64::encode(&token)));
    let cfg = crate::tls::server_client_config(server.fingerprint, &[b"http/1.1"]);
    let (ws, _) = tokio::time::timeout(
        std::time::Duration::from_secs(10),
        tokio_tungstenite::connect_async_tls_with_config(url, None, true, Some(Connector::Rustls(Arc::new(cfg)))),
    )
    .await??;
    let (mut sink, mut stream) = ws.split();
    let (out_tx, mut out_rx) = mpsc::channel::<Bytes>(2048);
    let (in_tx, in_rx) = mpsc::channel::<Bytes>(2048);
    tokio::spawn(async move {
        while let Some(b) = out_rx.recv().await {
            if sink.send(Message::Binary(b)).await.is_err() {
                break;
            }
        }
        let _ = sink.close().await;
    });
    tokio::spawn(async move {
        while let Some(Ok(m)) = stream.next().await {
            if let Message::Binary(b) = m {
                if in_tx.send(b).await.is_err() {
                    break;
                }
            }
        }
    });
    Ok((out_tx, in_rx))
}

/// 中转兜底（主控端与被控端共用）：先绑 UDP 中转（2.5 秒），绑不上就走 TCP 中转。
/// 绑上了也一直盯着：正在走 UDP 中转、且它的探测丢包持续不低于 `RELAY_UDP_LOSSY` 时另开 TCP 中转——
/// 有的网络出国 UDP 被运营商限速丢包（实测家宽到海外服务器丢 20%），画面拆成的 UDP 包凑不齐整帧，TCP 不受影响。
/// 两条都在时按分数选（丢包折进分数，见 magicsock）。`stop` 置位或连接结束时返回。
pub async fn relay_fallback(ms: Arc<crate::magicsock::MagicSock>, peer: Arc<crate::magicsock::Peer>, server: ServerAddr, token: [u8; 16], mut stop: tokio::sync::watch::Receiver<bool>) {
    use std::time::Duration;
    if ms.bind_relay(&peer, Duration::from_millis(2500)).await {
        loop {
            tokio::select! {
                _ = tokio::time::sleep(Duration::from_secs(1)) => {}
                r = stop.changed() => {
                    if r.is_err() || *stop.borrow() {
                        return;
                    }
                }
            }
            if ms.has_relay_tcp(&peer) {
                return;
            }
            let relaying = peer.current_path().kind == galaxy_proto::PathKind::RelayUdp;
            if let Some(f) = ms.relay_udp_loss(&peer).filter(|f| relaying && *f >= crate::magicsock::RELAY_UDP_LOSSY) {
                tracing::info!("UDP 中转丢包 {:.0}%，另开 TCP 中转", f * 100.0);
                break;
            }
        }
    } else if *stop.borrow() {
        return;
    }
    match connect(&server, token).await {
        Ok((tx, mut rx)) => {
            ms.set_relay_tcp(&peer, Some(tx));
            while let Some(b) = rx.recv().await {
                ms.inject_relay_tcp(&peer, b);
            }
            ms.set_relay_tcp(&peer, None);
        }
        Err(e) => tracing::debug!("TCP 中转失败: {e}"),
    }
}
