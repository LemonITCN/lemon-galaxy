//! TCP 中转：`wss://服务器/api/v1/relay?token=`，二进制帧即负载。
//!
//! 中转里走的是 QUIC 包。TCP 本身不丢包，网络带不动时包都排在发送端的队列与系统 TCP 缓冲里，QUIC 收不到丢包信号，
//! 拥塞窗口照样涨，排队越来越长（2026-12 实测 3 Mbps 的中转排到五六秒，画面看一眼就不动了）。所以这里：
//! - 每个包记入队时刻，写出前已经排了 [`MAX_QUEUE_DELAY`] 的丢掉（像路由器的主动队列管理），QUIC 见到丢包自己降速；
//! - 系统 TCP 缓冲里没发出去的量限制在 [`NOTSENT_BYTES`]（Linux / macOS 的 TCP_NOTSENT_LOWAT；Windows 没有这个选项，
//!   把发送缓冲固定成 [`WIN_SNDBUF`]），队列留在我们看得见、丢得掉的地方。
//!
//! 服务器那头（lemon-galaxy-server 的 ws.rs / tls.rs）同样处理。

use crate::addr::ServerAddr;
use bytes::Bytes;
use futures::{SinkExt, StreamExt};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::mpsc;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::Connector;

/// 包在发送队列里最多排多久，再久就丢（QUIC 会重传要紧的，画面靠补发与关键帧）
pub const MAX_QUEUE_DELAY: Duration = Duration::from_millis(150);
/// 系统 TCP 缓冲里最多留多少还没发出去的字节
pub const NOTSENT_BYTES: u32 = 64 * 1024;
/// Windows 的发送缓冲（含已发未确认的；太小会限住往返长的链路的速度）
pub const WIN_SNDBUF: usize = 256 * 1024;

/// 给中转用的 TCP 连接设上面的缓冲限制。
pub fn limit_send_buffer(sock: &socket2::Socket) {
    #[cfg(any(target_os = "linux", target_os = "android", target_vendor = "apple"))]
    {
        use std::os::fd::AsRawFd;
        // libc 里苹果平台没有这个常量（netinet/tcp.h：0x201）
        #[cfg(target_vendor = "apple")]
        const TCP_NOTSENT_LOWAT: libc::c_int = 0x201;
        #[cfg(not(target_vendor = "apple"))]
        const TCP_NOTSENT_LOWAT: libc::c_int = libc::TCP_NOTSENT_LOWAT;
        let v: libc::c_int = NOTSENT_BYTES as libc::c_int;
        // SAFETY: 套接字有效，参数是 c_int
        unsafe {
            libc::setsockopt(sock.as_raw_fd(), libc::IPPROTO_TCP, TCP_NOTSENT_LOWAT, &v as *const _ as *const libc::c_void, std::mem::size_of::<libc::c_int>() as libc::socklen_t);
        }
    }
    #[cfg(windows)]
    {
        let _ = sock.set_send_buffer_size(WIN_SNDBUF);
    }
    #[cfg(not(any(target_os = "linux", target_os = "android", target_vendor = "apple", windows)))]
    let _ = sock;
}

async fn connect_tcp(server: &ServerAddr) -> anyhow::Result<tokio::net::TcpStream> {
    let addrs = tokio::net::lookup_host((server.host.as_str(), server.port)).await?;
    let mut last = None;
    for a in addrs {
        let sock = socket2::Socket::new(socket2::Domain::for_address(a), socket2::Type::STREAM, Some(socket2::Protocol::TCP))?;
        limit_send_buffer(&sock);
        let _ = sock.set_nodelay(true);
        sock.set_nonblocking(true)?;
        let s = tokio::net::TcpSocket::from_std_stream(sock.into());
        match s.connect(a).await {
            Ok(t) => return Ok(t),
            Err(e) => last = Some(e),
        }
    }
    Err(last.map(Into::into).unwrap_or_else(|| anyhow::anyhow!("解析不到服务器地址")))
}

/// 发送队列：一个任务收下包就记时刻，写的任务丢掉排太久的。返回给调用方的发送端随时可以 try_send。
pub fn aged_queue<S>(mut sink: S) -> mpsc::Sender<Bytes>
where
    S: futures::Sink<Message> + Unpin + Send + 'static,
{
    let (out_tx, mut out_rx) = mpsc::channel::<Bytes>(2048);
    let (aged_tx, mut aged_rx) = mpsc::unbounded_channel::<(Instant, Bytes)>();
    tokio::spawn(async move {
        while let Some(b) = out_rx.recv().await {
            if aged_tx.send((Instant::now(), b)).is_err() {
                break;
            }
        }
    });
    tokio::spawn(async move {
        let mut dropped: u64 = 0;
        let mut last_report = Instant::now();
        while let Some((t, b)) = aged_rx.recv().await {
            if t.elapsed() > MAX_QUEUE_DELAY {
                dropped += 1;
                if last_report.elapsed() >= Duration::from_secs(5) {
                    tracing::debug!("TCP 中转排队太久，丢了 {dropped} 个包");
                    dropped = 0;
                    last_report = Instant::now();
                }
                continue;
            }
            if sink.send(Message::Binary(b)).await.is_err() {
                break;
            }
        }
        let _ = sink.close().await;
    });
    out_tx
}

pub async fn connect(server: &ServerAddr, token: [u8; 16]) -> anyhow::Result<(mpsc::Sender<Bytes>, mpsc::Receiver<Bytes>)> {
    let url = server.ws_url(&format!("/api/v1/relay?token={}", galaxy_proto::b64::encode(&token)));
    let cfg = crate::tls::server_client_config(server.fingerprint, &[b"http/1.1"]);
    let (ws, _) = tokio::time::timeout(std::time::Duration::from_secs(10), async {
        let tcp = connect_tcp(server).await?;
        anyhow::Ok(tokio_tungstenite::client_async_tls_with_config(url, tcp, None, Some(Connector::Rustls(Arc::new(cfg)))).await?)
    })
    .await??;
    let (sink, mut stream) = ws.split();
    let out_tx = aged_queue(sink);
    let (in_tx, in_rx) = mpsc::channel::<Bytes>(2048);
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
            if crate::magicsock::force_udp_relay_only() {
                continue;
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
