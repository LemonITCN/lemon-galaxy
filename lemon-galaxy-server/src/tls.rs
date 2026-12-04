//! TLS 监听器：后台任务完成握手，axum 只拿到握手完成的连接，慢客户端不会卡住接入。

use axum::extract::connect_info::Connected;
use axum::serve::IncomingStream;
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::mpsc;
use tokio_rustls::server::TlsStream;
use tokio_rustls::TlsAcceptor;

/// 系统发送缓冲里没发出去的字节最多这么多（Linux / macOS 的 TCP_NOTSENT_LOWAT；Windows 没有，不设）。
/// 与客户端 galaxy-net relay_tcp.rs 的 NOTSENT_BYTES 一致
const NOTSENT_BYTES: i32 = 64 * 1024;

fn limit_unsent(sock: &TcpStream) {
    #[cfg(any(target_os = "linux", target_vendor = "apple"))]
    {
        use std::os::fd::AsRawFd;
        #[cfg(target_vendor = "apple")]
        const TCP_NOTSENT_LOWAT: libc::c_int = 0x201;
        #[cfg(not(target_vendor = "apple"))]
        const TCP_NOTSENT_LOWAT: libc::c_int = libc::TCP_NOTSENT_LOWAT;
        let v: libc::c_int = NOTSENT_BYTES;
        // SAFETY: 套接字有效，参数是 c_int
        unsafe {
            libc::setsockopt(sock.as_raw_fd(), libc::IPPROTO_TCP, TCP_NOTSENT_LOWAT, &v as *const _ as *const libc::c_void, std::mem::size_of::<libc::c_int>() as libc::socklen_t);
        }
    }
    #[cfg(not(any(target_os = "linux", target_vendor = "apple")))]
    let _ = (sock, NOTSENT_BYTES);
}

pub struct TlsListener {
    rx: mpsc::Receiver<(TlsStream<TcpStream>, SocketAddr)>,
    local: SocketAddr,
}

impl TlsListener {
    pub fn new(tcp: TcpListener, cfg: Arc<rustls::ServerConfig>) -> std::io::Result<Self> {
        let local = tcp.local_addr()?;
        let (tx, rx) = mpsc::channel(256);
        let acceptor = TlsAcceptor::from(cfg);
        tokio::spawn(async move {
            loop {
                let (sock, addr) = match tcp.accept().await {
                    Ok(x) => x,
                    Err(e) => {
                        tracing::warn!("TCP accept: {e}");
                        tokio::time::sleep(Duration::from_millis(50)).await;
                        continue;
                    }
                };
                let _ = sock.set_nodelay(true);
                // 系统发送缓冲里没发出去的量限制住：TCP 中转里是 QUIC 包，排在这里 QUIC 看不见也丢不掉，
                // 网络带不动时能排几秒（见 galaxy-net relay_tcp.rs）。只限没发出去的，不影响下载速度
                limit_unsent(&sock);
                let acceptor = acceptor.clone();
                let tx = tx.clone();
                tokio::spawn(async move {
                    match tokio::time::timeout(Duration::from_secs(10), acceptor.accept(sock)).await {
                        Ok(Ok(s)) => {
                            let _ = tx.send((s, addr)).await;
                        }
                        Ok(Err(e)) => tracing::debug!("TLS 握手失败 {addr}: {e}"),
                        Err(_) => tracing::debug!("TLS 握手超时 {addr}"),
                    }
                });
            }
        });
        Ok(Self { rx, local })
    }
}

impl axum::serve::Listener for TlsListener {
    type Io = TlsStream<TcpStream>;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            if let Some(x) = self.rx.recv().await {
                return x;
            }
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }

    fn local_addr(&self) -> std::io::Result<Self::Addr> {
        Ok(self.local)
    }
}

/// 请求的对端地址（ConnectInfo）。
#[derive(Clone, Copy, Debug)]
pub struct PeerAddr(pub SocketAddr);

impl Connected<IncomingStream<'_, TlsListener>> for PeerAddr {
    fn connect_info(stream: IncomingStream<'_, TlsListener>) -> Self {
        PeerAddr(*stream.remote_addr())
    }
}
