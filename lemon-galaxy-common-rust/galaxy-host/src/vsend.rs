//! 画面帧的发送：切成数据报，按节奏发出（Linux、Windows、macOS 被控端共用）。
//!
//! 以前平台层每编好一帧就在它的线程里把所有分片一口气交给 QUIC。局域网往返只有几毫秒，QUIC 的拥塞窗口很快涨得很大，
//! 一帧几百 KB 的关键帧或大面积变化就按有线网卡的线速（千兆）冲出去；主控在 Wi-Fi 上时路由器 / 无线这一段接不住，
//! 成片丢包（Ubuntu 有线 → Mac Wi-Fi 实测：帧大到一两百 KB 后丢包 6%～10%，两端网卡与套接字都没丢，丢在中间），
//! 丢一片整帧作废、主控要关键帧，关键帧更大更容易丢，越丢越糊。
//!
//! 现在每路画面一个发送任务：平台层只把帧放进队列；任务按令牌桶匀速发（速率见 [`pace_bps`]，远高于画面码率，
//! 平时不添延迟，只削掉线速突发）。发不过来积压时，新的关键帧到了就把排在它前面还没发的帧丢掉（关键帧不依赖它们），
//! 帧号只按真正发出的帧递增（主控端按帧号跳号判丢帧）。
//!
//! **不往 QUIC 里堆**（2026-12 中转画面卡死）：QUIC 的数据报发送缓冲有 4 MB，网络带不动时（中转只有几 Mbps、
//! 丢包让拥塞窗口缩到几 KB）以前帧全堆在那里，排队十几秒，过时的帧谁也丢不掉；关键帧、补发的分片都排在后面，
//! 主控端补要几轮就放弃、再要关键帧，画面一帧也拼不出来，只有关掉重开（连接重建、队列清空）才看得见一帧。
//! 现在按实测的排出速度只给 QUIC 留 [`QUIC_QUEUE_TIME`] 左右的量（[`Drain`]），其余留在这里；
//! 积压到 [`STALE_AFTER`] 还发不完就把还没发的帧全丢掉、要一个新关键帧、在它到之前不再发普通帧（[`Queue::stale_drops`]
//! 同时告诉码率自适应降码率）。关键帧在排队或刚发出去还在路上时，不再响应新的关键帧请求（[`Queue::want_keyframe`]），
//! 免得主控端每 500 毫秒一催、关键帧把带宽占满。
//!
//! 丢片重传（能力 video_nack）：Wi-Fi 上即使不拥塞也会成片丢包（同一台 Mac 用纯 UDP 实测 10 Mbps 时丢 5%～20%，
//! 隔空投送等功能周期性切走信道），一帧几十上百片，丢一片整帧就废。发过的分片留 [`HISTORY_AGE`]，
//! 主控端发 `Nack` 时优先补发（同样匀速），每片最多补 [`MAX_RESEND`] 次。

use bytes::Bytes;
use galaxy_proto::peer::{FragNack, VideoFragHeader};
use parking_lot::Mutex;
use std::collections::VecDeque;
use std::sync::atomic::{AtomicU32, AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tokio::sync::mpsc;

/// 匀速发送的最低速率（bit/s）
const PACE_MIN_BPS: u64 = 100_000_000;
/// 匀速发送速率至少是画面码率的几倍（码率很高时跟着提高）
const PACE_MULT: u64 = 6;
/// 令牌桶容量（字节）：允许连着发出的最大量
const BURST_BYTES: f64 = 32.0 * 1024.0;
/// 发过的分片留多久、最多留多少字节（供补发）。中转往返几百毫秒、补发要排队，留短了补要的时候已经没了
const HISTORY_AGE: Duration = Duration::from_secs(3);
const HISTORY_BYTES: usize = 16 << 20;
/// 同一片最多补发几次
const MAX_RESEND: u8 = 4;
/// 交给 QUIC 的数据报最多够它发这么久（按实测排出速度）
const QUIC_QUEUE_TIME: f64 = 0.06;
const QUIC_QUEUE_MIN: usize = 32 * 1024;
const QUIC_QUEUE_MAX: usize = 1 << 20;
/// 还没测出排出速度时按这个量放
const QUIC_QUEUE_INITIAL: usize = 64 * 1024;
/// 积压的帧最早的一帧等了这么久、且剩下的按排出速度还要这么久才发得完：过时了，丢掉等新关键帧
const STALE_AFTER: Duration = Duration::from_millis(500);

/// 画面码率为 `kbps` 时的发送速率（bit/s）。环境变量 LEMON_GALAXY_VIDEO_PACE_MBPS 可指定（0 为不限速，测试用）。
pub fn pace_bps(kbps: u32) -> Option<u64> {
    if let Some(v) = std::env::var("LEMON_GALAXY_VIDEO_PACE_MBPS").ok().and_then(|s| s.trim().parse::<u64>().ok()) {
        return (v > 0).then_some(v * 1_000_000);
    }
    Some((kbps as u64 * 1000 * PACE_MULT).max(PACE_MIN_BPS))
}

pub struct Frame {
    pub data: Vec<u8>,
    pub pts_us: u64,
    pub keyframe: bool,
}

/// 关键帧的进度：要过没到、在排队、刚发出去还在路上时都不再要新的
#[derive(Default)]
struct KeyState {
    /// 向平台层要了关键帧、还没到
    requested_at: Option<Instant>,
    /// 队列里（含正在发的）有几个关键帧
    queued: u32,
    /// 最近一个关键帧发完的时刻
    done_at: Option<Instant>,
}

/// 要了关键帧这么久还没到：编码器可能没理会，可以再要
const KEY_REQUEST_TIMEOUT: Duration = Duration::from_secs(1);

impl KeyState {
    fn want(&mut self, rtt: Duration, now: Instant) -> bool {
        if self.queued > 0 {
            return false;
        }
        if self.requested_at.is_some_and(|t| now.duration_since(t) < KEY_REQUEST_TIMEOUT) {
            return false;
        }
        // 刚发完的关键帧还在路上（丢了的分片主控端会补要），等它到了再说
        if self.done_at.is_some_and(|t| now.duration_since(t) < rtt * 3 / 2 + Duration::from_millis(150)) {
            return false;
        }
        self.requested_at = Some(now);
        true
    }
}

/// 平台层这边：把帧放进队列；主控端要补发的分片也从这里交给发送任务。
pub struct Queue {
    tx: mpsc::UnboundedSender<Frame>,
    nack_tx: mpsc::UnboundedSender<Vec<FragNack>>,
    /// 队列里还没发出的字节（码率自适应把它算进积压）
    pub queued: Arc<AtomicU64>,
    /// 因为过时整段丢掉的次数（累计；码率自适应据此降码率）
    pub stale_drops: Arc<AtomicU64>,
    key: Arc<Mutex<KeyState>>,
}

impl Queue {
    pub fn push(&self, f: Frame) {
        self.queued.fetch_add(f.data.len() as u64, Ordering::Relaxed);
        if f.keyframe {
            let mut k = self.key.lock();
            k.queued += 1;
            k.requested_at = None;
        }
        if self.tx.send(f).is_err() {
            // 发送任务已结束（画面在关）
        }
    }

    pub fn nack(&self, v: Vec<FragNack>) {
        let _ = self.nack_tx.send(v);
    }

    /// 主控端要关键帧时问一下：要不要真的让编码器出一个。关键帧在排队、刚发出去还在路上、或者刚要过还没到时不要
    /// （链路慢时关键帧要发好一阵，主控端等不到每 500 毫秒催一次，以前每催一次出一个，关键帧把带宽全占了）。
    pub fn want_keyframe(&self, rtt: Duration) -> bool {
        self.key.lock().want(rtt, Instant::now())
    }
}

/// 开一路画面的发送任务。`kbps` 是这一路现在的画面码率（码率自适应随时更新）；`request_key` 让编码器出一个关键帧
/// （积压过时、丢掉还没发的帧后用）。任务在队列关闭（`Queue` 被丢弃）后结束。
pub fn start(conn: quinn::Connection, channel: u8, kbps: Arc<AtomicU32>, request_key: Arc<dyn Fn() + Send + Sync>) -> Queue {
    let (tx, rx) = mpsc::unbounded_channel();
    let (nack_tx, nack_rx) = mpsc::unbounded_channel();
    let queued = Arc::new(AtomicU64::new(0));
    let stale_drops = Arc::new(AtomicU64::new(0));
    let key = Arc::new(Mutex::new(KeyState::default()));
    let task = Task { conn, channel, kbps, request_key, queued: queued.clone(), stale_drops: stale_drops.clone(), key: key.clone() };
    tokio::spawn(task.run(rx, nack_rx));
    Queue { tx, nack_tx, queued, stale_drops, key }
}

struct Sent {
    id: u32,
    at: Instant,
    frags: Vec<Bytes>,
    resent: Vec<u8>,
}

/// 最近发过的帧（按帧号顺序）
#[derive(Default)]
struct History {
    frames: VecDeque<Sent>,
    bytes: usize,
}

impl History {
    fn push(&mut self, id: u32, frags: Vec<Bytes>, now: Instant) {
        self.bytes += frags.iter().map(|b| b.len()).sum::<usize>();
        let n = frags.len();
        self.frames.push_back(Sent { id, at: now, frags, resent: vec![0; n] });
        while let Some(f) = self.frames.front() {
            if now.duration_since(f.at) <= HISTORY_AGE && self.bytes <= HISTORY_BYTES {
                break;
            }
            self.bytes -= f.frags.iter().map(|b| b.len()).sum::<usize>();
            self.frames.pop_front();
        }
    }

    /// 要补发的数据报（已扣掉补发次数用完的）
    fn take(&mut self, nacks: &[FragNack]) -> Vec<Bytes> {
        let mut out = Vec::new();
        for n in nacks {
            let Some(f) = self.frames.iter_mut().find(|f| f.id == n.frame_id) else { continue };
            let all: Vec<u16> = if n.frags.is_empty() { (0..f.frags.len() as u16).collect() } else { n.frags.clone() };
            for i in all {
                let i = i as usize;
                if i < f.frags.len() && f.resent[i] < MAX_RESEND {
                    f.resent[i] += 1;
                    out.push(f.frags[i].clone());
                }
            }
        }
        out
    }
}

/// 积压的帧里有关键帧时，它前面的帧都不用发了。返回丢掉的字节数与其中的关键帧个数。
fn skip_before_last_keyframe(pending: &mut VecDeque<(Instant, Frame)>) -> (u64, u32) {
    match pending.iter().rposition(|(_, f)| f.keyframe) {
        Some(k) if k > 0 => pending.drain(..k).fold((0, 0), |(b, n), (_, f)| (b + f.data.len() as u64, n + f.keyframe as u32)),
        _ => (0, 0),
    }
}

struct Bucket {
    tokens: f64,
    at: Instant,
}

impl Bucket {
    /// 发 `n` 字节前要等多久（按 `bps` 补充令牌）；返回 0 表示可以立即发（已扣掉）。
    fn take(&mut self, n: usize, bps: Option<u64>, now: Instant) -> Duration {
        let Some(bps) = bps else { return Duration::ZERO };
        let rate = bps as f64 / 8.0;
        self.tokens = (self.tokens + now.duration_since(self.at).as_secs_f64() * rate).min(BURST_BYTES);
        self.at = now;
        if self.tokens >= n as f64 {
            self.tokens -= n as f64;
            return Duration::ZERO;
        }
        Duration::from_secs_f64((n as f64 - self.tokens) / rate)
    }
}

/// QUIC 数据报缓冲的排出速度（字节/秒）：只在缓冲一直有货（QUIC 受拥塞窗口限制、是瓶颈）时测才准，
/// 缓冲空过的那段只用来往上修（我们自己没给够）。
struct Drain {
    /// 见过的最大空闲量＝缓冲总量（开始时缓冲是空的）
    cap: usize,
    at: Instant,
    buffered: usize,
    handed: usize,
    rate: Option<f64>,
}

impl Drain {
    fn new(space: usize, now: Instant) -> Self {
        Self { cap: space, at: now, buffered: 0, handed: 0, rate: None }
    }

    /// 刷新排出速度，返回缓冲里现在有多少字节
    fn update(&mut self, space: usize, now: Instant) -> usize {
        self.cap = self.cap.max(space);
        let buffered = self.cap - space;
        let dt = now.duration_since(self.at).as_secs_f64();
        if dt >= 0.05 {
            let drained = (self.buffered + self.handed).saturating_sub(buffered) as f64 / dt;
            let busy = self.buffered > 0 && buffered > 0;
            self.rate = match self.rate {
                Some(r) if busy => Some(r * 0.7 + drained * 0.3),
                Some(r) => Some(r.max(drained)),
                None if busy || drained > 0.0 => Some(drained),
                None => None,
            };
            self.at = now;
            self.buffered = buffered;
            self.handed = 0;
        }
        buffered
    }

    fn limit(&self) -> usize {
        match self.rate {
            Some(r) => ((r * QUIC_QUEUE_TIME) as usize).clamp(QUIC_QUEUE_MIN, QUIC_QUEUE_MAX),
            None => QUIC_QUEUE_INITIAL,
        }
    }

    /// 积压的 `bytes` 按排出速度还要发多久（没测出速度时不知道，按 0）
    fn time_for(&self, bytes: u64) -> Duration {
        match self.rate {
            Some(r) if r > 1.0 => Duration::from_secs_f64(bytes as f64 / r),
            _ => Duration::ZERO,
        }
    }
}

struct Task {
    conn: quinn::Connection,
    channel: u8,
    kbps: Arc<AtomicU32>,
    request_key: Arc<dyn Fn() + Send + Sync>,
    queued: Arc<AtomicU64>,
    stale_drops: Arc<AtomicU64>,
    key: Arc<Mutex<KeyState>>,
}

/// 发送任务的可变状态
struct Sender {
    bucket: Bucket,
    drain: Drain,
    hist: History,
}

impl Sender {
    /// 等 QUIC 的缓冲有地方，再匀速发一个数据报。返回 false 表示连接已断。
    async fn send(&mut self, conn: &quinn::Connection, pace: Option<u64>, d: Bytes) -> bool {
        loop {
            let buffered = self.drain.update(conn.datagram_send_buffer_space(), Instant::now());
            if buffered == 0 || buffered + d.len() <= self.drain.limit() {
                break;
            }
            if conn.close_reason().is_some() {
                return false;
            }
            tokio::time::sleep(Duration::from_millis(2)).await;
        }
        let wait = self.bucket.take(d.len(), pace, Instant::now());
        if !wait.is_zero() {
            tokio::time::sleep(wait).await;
            if !self.bucket.take(d.len(), pace, Instant::now()).is_zero() {
                // 计时器比要求的早醒（粒度粗的系统）：先欠着，下一片补回来
                self.bucket.tokens -= d.len() as f64;
            }
        }
        self.drain.handed += d.len();
        conn.send_datagram(d).is_ok()
    }

    /// 补发主控端要的分片。返回 false 表示连接已断。
    async fn resend(&mut self, conn: &quinn::Connection, pace: Option<u64>, nacks: Vec<FragNack>) -> bool {
        let list = self.hist.take(&nacks);
        if !list.is_empty() {
            tracing::trace!("补发 {} 片", list.len());
        }
        for d in list {
            if !self.send(conn, pace, d).await {
                return false;
            }
        }
        true
    }
}

impl Task {
    async fn run(self, mut rx: mpsc::UnboundedReceiver<Frame>, mut nack_rx: mpsc::UnboundedReceiver<Vec<FragNack>>) {
        let conn = self.conn.clone();
        let mut frame_id: u32 = 0;
        let now = Instant::now();
        let mut s = Sender { bucket: Bucket { tokens: BURST_BYTES, at: now }, drain: Drain::new(conn.datagram_send_buffer_space(), now), hist: History::default() };
        let mut pending: VecDeque<(Instant, Frame)> = VecDeque::new();
        // 丢过帧：在新关键帧到之前不发普通帧（解码要靠前面的帧）
        let mut need_key = false;
        loop {
            let pace = pace_bps(self.kbps.load(Ordering::Relaxed));
            while let Ok(v) = nack_rx.try_recv() {
                if !s.resend(&conn, pace, v).await {
                    return;
                }
            }
            if pending.is_empty() {
                tokio::select! {
                    f = rx.recv() => match f {
                        Some(f) => pending.push_back((Instant::now(), f)),
                        None => return,
                    },
                    v = nack_rx.recv() => match v {
                        Some(v) => {
                            if !s.resend(&conn, pace, v).await {
                                return;
                            }
                            continue;
                        }
                        None => return,
                    },
                }
            }
            while let Ok(f) = rx.try_recv() {
                pending.push_back((Instant::now(), f));
            }
            let (skipped, keys) = skip_before_last_keyframe(&mut pending);
            if skipped > 0 {
                self.drop_bytes(skipped, keys);
                tracing::debug!("画面发送积压，跳过关键帧之前的 {skipped} 字节");
            }
            if need_key {
                // 等关键帧：普通帧到了也解不了，直接丢
                while pending.front().is_some_and(|(_, f)| !f.keyframe) {
                    let (_, f) = pending.pop_front().expect("刚看过");
                    self.drop_bytes(f.data.len() as u64, 0);
                }
                if pending.is_empty() {
                    self.ask_key(&conn);
                    continue;
                }
                need_key = false;
            }
            // 积压过时：最早的一帧已经等了一阵，剩下的还要发好一阵——丢掉，要新关键帧（码率自适应也会因此降码率）
            let now = Instant::now();
            let backlog: u64 = pending.iter().map(|(_, f)| f.data.len() as u64).sum();
            if pending.front().is_some_and(|(t, _)| now.duration_since(*t) >= STALE_AFTER) && s.drain.time_for(backlog) >= STALE_AFTER && !pending.front().is_some_and(|(_, f)| f.keyframe) {
                let n = pending.len();
                let keys = pending.iter().filter(|(_, f)| f.keyframe).count() as u32;
                pending.clear();
                self.drop_bytes(backlog, keys);
                self.stale_drops.fetch_add(1, Ordering::Relaxed);
                tracing::info!("画面发送积压 {backlog} 字节（{n} 帧）已过时，丢掉等新关键帧");
                need_key = true;
                self.ask_key(&conn);
                continue;
            }
            let (_, f) = pending.pop_front().expect("不为空");
            let len = f.data.len() as u64;
            let max = conn.max_datagram_size().unwrap_or(1100).saturating_sub(VideoFragHeader::BASE_LEN + 8).max(256);
            let count = f.data.len().div_ceil(max).max(1);
            if count <= u16::MAX as usize {
                let id = frame_id;
                frame_id = frame_id.wrapping_add(1);
                let frags: Vec<Bytes> = f
                    .data
                    .chunks(max)
                    .enumerate()
                    .map(|(i, chunk)| {
                        let mut b = Vec::with_capacity(chunk.len() + 20);
                        VideoFragHeader { channel: self.channel, frame_id: id, frag_idx: i as u16, frag_count: count as u16, keyframe: f.keyframe, pts_us: f.pts_us }.encode(&mut b);
                        b.extend_from_slice(chunk);
                        Bytes::from(b)
                    })
                    .collect();
                s.hist.push(id, frags.clone(), Instant::now());
                for d in frags {
                    // 补发优先：主控端在等它们才能往下解码
                    while let Ok(v) = nack_rx.try_recv() {
                        if !s.resend(&conn, pace, v).await {
                            return;
                        }
                    }
                    if !s.send(&conn, pace, d).await {
                        return;
                    }
                }
            }
            self.queued.fetch_sub(len, Ordering::Relaxed);
            if f.keyframe {
                let mut k = self.key.lock();
                k.queued = k.queued.saturating_sub(1);
                k.done_at = Some(Instant::now());
            }
        }
    }

    /// 没发就丢掉的帧：从积压里扣掉，关键帧计数跟着改
    fn drop_bytes(&self, bytes: u64, keys: u32) {
        self.queued.fetch_sub(bytes, Ordering::Relaxed);
        if keys > 0 {
            let mut k = self.key.lock();
            k.queued = k.queued.saturating_sub(keys);
        }
    }

    /// 让编码器出关键帧（已经要过、在路上时不重复要）
    fn ask_key(&self, conn: &quinn::Connection) {
        if self.key.lock().want(conn.rtt(), Instant::now()) {
            (self.request_key)();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fr(n: usize, key: bool) -> Frame {
        Frame { data: vec![0; n], pts_us: 0, keyframe: key }
    }

    fn q(v: Vec<Frame>) -> VecDeque<(Instant, Frame)> {
        let t = Instant::now();
        v.into_iter().map(|f| (t, f)).collect()
    }

    #[test]
    fn keyframe_supersedes_older_pending() {
        let mut v = q(vec![fr(10, false), fr(20, false), fr(30, true), fr(5, false)]);
        assert_eq!(skip_before_last_keyframe(&mut v), (30, 0));
        assert_eq!(v.len(), 2);
        assert!(v[0].1.keyframe);
        // 关键帧已在最前面或没有关键帧：不动
        assert_eq!(skip_before_last_keyframe(&mut v), (0, 0));
        let mut w = q(vec![fr(10, false), fr(20, false)]);
        assert_eq!(skip_before_last_keyframe(&mut w), (0, 0));
        assert_eq!(w.len(), 2);
        // 多个关键帧：留最后一个，丢掉的关键帧要从关键帧计数里扣
        let mut x = q(vec![fr(1, true), fr(2, false), fr(3, true)]);
        assert_eq!(skip_before_last_keyframe(&mut x), (3, 1));
        assert_eq!(x.len(), 1);
    }

    #[test]
    fn keyframe_requests_are_throttled() {
        let t = Instant::now();
        let rtt = Duration::from_millis(300);
        let mut k = KeyState::default();
        // 第一次要；编码器还没出之前（1 秒内）不重复要
        assert!(k.want(rtt, t));
        assert!(!k.want(rtt, t + Duration::from_millis(500)));
        // 关键帧到了、在排队：不要
        k.requested_at = None;
        k.queued = 1;
        assert!(!k.want(rtt, t + Duration::from_millis(600)));
        // 发完了还在路上（往返的 1.5 倍 + 150 毫秒内）：不要；之后可以
        k.queued = 0;
        k.done_at = Some(t + Duration::from_millis(1000));
        assert!(!k.want(rtt, t + Duration::from_millis(1500)));
        assert!(k.want(rtt, t + Duration::from_millis(1700)));
        // 要了 1 秒还没到（编码器没理会）：再要
        assert!(!k.want(rtt, t + Duration::from_millis(2600)));
        assert!(k.want(rtt, t + Duration::from_millis(2700)));
    }

    #[test]
    fn drain_measures_bottleneck_rate() {
        let t = Instant::now();
        let cap = 4 << 20;
        let mut d = Drain::new(cap, t);
        assert_eq!(d.limit(), QUIC_QUEUE_INITIAL);
        // 交了 100 KB，缓冲里还剩 100 KB：没测出速度
        d.handed += 100_000;
        assert_eq!(d.update(cap - 100_000, t + Duration::from_millis(10)), 100_000);
        // 100 毫秒排出 25 KB（2 Mbps）且缓冲一直有货
        d.update(cap - 100_000, t + Duration::from_millis(50));
        d.handed += 25_000;
        assert_eq!(d.update(cap - 100_000, t + Duration::from_millis(150)), 100_000);
        let r = d.rate.expect("测出了");
        assert!((200_000.0..300_000.0).contains(&r), "{r}");
        // 2 Mbps 时 60 毫秒只有 15 KB，按下限 32 KB
        assert_eq!(d.limit(), QUIC_QUEUE_MIN);
        // 积压 250 KB 约要 1 秒
        let s = d.time_for(250_000).as_secs_f64();
        assert!((0.8..1.3).contains(&s), "{s}");
    }

    #[test]
    fn bucket_paces_to_rate() {
        let t0 = Instant::now();
        let mut b = Bucket { tokens: BURST_BYTES, at: t0 };
        // 100 Mbit/s = 12.5 MB/s；先用掉桶里的 32 KB
        let mut sent = 0usize;
        while b.take(1200, Some(100_000_000), t0).is_zero() {
            sent += 1200;
        }
        assert!(sent >= 32 * 1024 - 1200 && sent <= 32 * 1024, "{sent}");
        // 再发 1200 字节要等约 1200 / 12.5 MB/s ≈ 0.1 毫秒以内
        let w = b.take(1200, Some(100_000_000), t0);
        assert!(w > Duration::ZERO && w < Duration::from_micros(100), "{w:?}");
        // 1 毫秒后补了约 12.5 KB
        let t1 = t0 + Duration::from_millis(1);
        let mut more = 0;
        while b.take(1200, Some(100_000_000), t1).is_zero() {
            more += 1200;
        }
        assert!((10_000..=13_000).contains(&more), "{more}");
        // 不限速
        assert_eq!(b.take(1_000_000, None, t1), Duration::ZERO);
    }

    #[test]
    fn history_resends_and_limits() {
        let t0 = Instant::now();
        let mut h = History::default();
        let fr = |n: usize| (0..n).map(|i| Bytes::from(vec![i as u8; 100])).collect::<Vec<_>>();
        h.push(7, fr(3), t0);
        h.push(8, fr(2), t0);
        // 指定分片；越界的忽略；不认识的帧忽略
        assert_eq!(h.take(&[FragNack { frame_id: 7, frags: vec![1, 5] }, FragNack { frame_id: 99, frags: vec![0] }]).len(), 1);
        // 整帧
        assert_eq!(h.take(&[FragNack { frame_id: 8, frags: vec![] }]).len(), 2);
        // 每片最多补 MAX_RESEND 次
        for _ in 1..MAX_RESEND {
            assert_eq!(h.take(&[FragNack { frame_id: 7, frags: vec![1] }]).len(), 1);
        }
        assert_eq!(h.take(&[FragNack { frame_id: 7, frags: vec![1] }]).len(), 0);
        // 过期的帧清掉
        h.push(9, fr(1), t0 + HISTORY_AGE + Duration::from_millis(1));
        assert_eq!(h.frames.len(), 1);
        assert_eq!(h.bytes, 100);
    }

    #[test]
    fn pace_follows_bitrate() {
        assert_eq!(pace_bps(4_000), Some(PACE_MIN_BPS));
        assert_eq!(pace_bps(50_000), Some(300_000_000));
    }
}
