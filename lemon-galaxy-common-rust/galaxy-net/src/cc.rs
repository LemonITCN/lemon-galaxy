//! 拥塞控制：cubic 外面包一层，按实测交付速率与最近最小往返限制在途数据（[`Capped`]）。
//!
//! 2026-12 中转画面卡死：走 TCP 中转时 QUIC 不会丢包（TCP 自己重传），cubic 没有丢包信号，拥塞窗口一路涨到一两 MB，
//! 网络带不动时这些数据都排在路上（中转两头的 TCP 缓冲、路由器 / 透明代理的缓冲），实测 3 Mbps 的中转往返从
//! 290 毫秒撑到 5 秒，画面跟着晚 5 秒；这些队列不在我们手里，发送端看不见也丢不掉。
//!
//! 这里像 BBR 那样量「瓶颈的交付速率」（确认到达的速度）和「最近的最小往返」，在途数据最多
//! `交付速率 × (1.5 × 最小往返 + 50 毫秒) + 32 KB`：比带宽时延积多出的余量够 Wi-Fi 的抖动与确认聚合，
//! 又不让队列长到秒级。还没量出来时只按 cubic。丢包照旧交给 cubic 处理。
//!
//! **随机丢包不缩窗口**：出国 UDP 常被运营商随机丢 5%～20%（不是我们发多了），cubic 每丢一次就把窗口砍三成，
//! 往返几百毫秒时窗口被压到几 KB、只剩一两百 kbps，画面完全出不来。丢包时往返没有变长（没有排队）、
//! 丢包率也不离谱（[`RANDOM_LOSS_MAX`]），且已经量出交付速率能限住在途数据时，判为随机丢包，不交给 cubic；
//! 真的发多了会先排队、往返变长，那时的丢包照常让 cubic 降。丢的画面分片靠补发（vsend.rs）。
//!
//! 交付速率也给画面码率自适应用（[`path_rate`]）：拥塞时直接把码率降到交付速率以下，不用一档档试。
//! 没有用 quinn 自带的 BBR：它标着实验性，实测在丢包的中转上把窗口放到几 MB、延迟两三秒。

use quinn::congestion::{Controller, ControllerFactory, ControllerMetrics, Cubic, CubicConfig};
use quinn_proto::RttEstimator;
use std::any::Any;
use std::collections::VecDeque;
use std::sync::Arc;
use std::time::{Duration, Instant};

/// 最小往返看最近多久（按秒分桶）
const MIN_RTT_BUCKETS: usize = 10;
/// 最大交付速率看最近多久（按 250 毫秒分桶）
const BW_BUCKET: Duration = Duration::from_millis(250);
const BW_BUCKETS: usize = 8;
/// 在途上限 = 交付速率 × (RTT_GAIN × 最小往返 + HEADROOM_TIME) + HEADROOM_BYTES
const RTT_GAIN: f64 = 1.5;
const HEADROOM_TIME: Duration = Duration::from_millis(50);
const HEADROOM_BYTES: u64 = 32 * 1024;
/// 丢包时最近的往返不超过 最小往返 + max(最小往返 / 4, 这个) 算没有排队
const QUEUE_FREE_MARGIN: Duration = Duration::from_millis(20);
/// 一秒内丢包超过这个比例就不当随机丢包了
const RANDOM_LOSS_MAX: f64 = 0.3;
/// 一个交付速率样本至少统计这么久
const SAMPLE_MIN: Duration = Duration::from_millis(50);

pub struct CappedFactory;

impl ControllerFactory for CappedFactory {
    fn build(self: Arc<Self>, now: Instant, current_mtu: u16) -> Box<dyn Controller> {
        let inner = Box::new(Cubic::new(Arc::new(CubicConfig::default()), now, current_mtu));
        Box::new(Capped::new(inner, current_mtu))
    }
}

pub struct Capped {
    inner: Box<dyn Controller>,
    mtu: u16,
    /// 每秒一个桶的最小往返样本
    rtt_buckets: VecDeque<(Instant, Duration)>,
    /// 正在统计的交付速率样本：开始时刻、确认的字节、期间是否有过应用不够发
    sample: Option<(Instant, u64, bool)>,
    /// 每 250 毫秒一个桶的最大交付速率（字节/秒）
    bw_buckets: VecDeque<(Instant, u64)>,
    /// 最近一次有效的交付速率（桶都过期了也留着）
    last_bw: Option<u64>,
    /// 最近一个往返样本
    last_rtt: Option<Duration>,
    /// 这一秒确认与丢失的字节（判断是不是随机丢包）
    loss_win: (Option<Instant>, u64, u64),
}

impl Clone for Capped {
    fn clone(&self) -> Self {
        Self {
            inner: self.inner.clone_box(),
            mtu: self.mtu,
            rtt_buckets: self.rtt_buckets.clone(),
            sample: self.sample,
            bw_buckets: self.bw_buckets.clone(),
            last_bw: self.last_bw,
            last_rtt: self.last_rtt,
            loss_win: self.loss_win,
        }
    }
}

impl Capped {
    fn new(inner: Box<dyn Controller>, mtu: u16) -> Self {
        Self { inner, mtu, rtt_buckets: VecDeque::new(), sample: None, bw_buckets: VecDeque::new(), last_bw: None, last_rtt: None, loss_win: (None, 0, 0) }
    }

    /// 最近的最小往返
    pub fn min_rtt(&self) -> Option<Duration> {
        self.rtt_buckets.iter().map(|(_, r)| *r).min()
    }

    /// 最近的最大交付速率（字节/秒）
    pub fn bandwidth(&self) -> Option<u64> {
        self.bw_buckets.iter().map(|(_, b)| *b).max().or(self.last_bw)
    }

    fn on_rtt_sample(&mut self, now: Instant, rtt: Duration) {
        match self.rtt_buckets.back_mut() {
            Some((t, r)) if now.duration_since(*t) < Duration::from_secs(1) => *r = (*r).min(rtt),
            _ => self.rtt_buckets.push_back((now, rtt)),
        }
        while self.rtt_buckets.len() > MIN_RTT_BUCKETS {
            self.rtt_buckets.pop_front();
        }
    }

    fn on_bw_sample(&mut self, now: Instant, bw: u64, app_limited: bool) {
        // 应用不够发时量到的只是下限：比现有的高才算
        if app_limited && self.bandwidth().is_some_and(|b| bw <= b) {
            return;
        }
        match self.bw_buckets.back_mut() {
            Some((t, b)) if now.duration_since(*t) < BW_BUCKET => *b = (*b).max(bw),
            _ => self.bw_buckets.push_back((now, bw)),
        }
        while self.bw_buckets.front().is_some_and(|(t, _)| now.duration_since(*t) > BW_BUCKET * BW_BUCKETS as u32) {
            self.bw_buckets.pop_front();
        }
        self.last_bw = self.bandwidth();
    }

    fn loss_window(&mut self, now: Instant) -> &mut (Option<Instant>, u64, u64) {
        if self.loss_win.0.is_none_or(|t| now.duration_since(t) >= Duration::from_secs(1)) {
            self.loss_win = (Some(now), 0, 0);
        }
        &mut self.loss_win
    }

    /// 这次丢包像是随机丢的（没有排队、丢得不多，且在途数据有交付速率限着）
    fn random_loss(&mut self, now: Instant, lost_bytes: u64) -> bool {
        let w = self.loss_window(now);
        w.2 += lost_bytes;
        let (acked, lost) = (w.1, w.2);
        if self.cap().is_none() {
            return false;
        }
        let (Some(min), Some(last)) = (self.min_rtt(), self.last_rtt) else { return false };
        let queue_free = last <= min + (min / 4).max(QUEUE_FREE_MARGIN);
        queue_free && (lost as f64) <= (acked + lost) as f64 * RANDOM_LOSS_MAX
    }

    /// 在途数据上限（量出交付速率与最小往返之后才有）
    fn cap(&self) -> Option<u64> {
        let (bw, rtt) = (self.bandwidth()?, self.min_rtt()?);
        let t = rtt.mul_f64(RTT_GAIN) + HEADROOM_TIME;
        let cap = (bw as f64 * t.as_secs_f64()) as u64 + HEADROOM_BYTES;
        Some(cap.max(4 * self.mtu as u64))
    }
}

impl Controller for Capped {
    fn on_sent(&mut self, now: Instant, bytes: u64, last_packet_number: u64) {
        self.inner.on_sent(now, bytes, last_packet_number)
    }

    fn on_ack(&mut self, now: Instant, sent: Instant, bytes: u64, app_limited: bool, rtt: &RttEstimator) {
        self.inner.on_ack(now, sent, bytes, app_limited, rtt);
        let sample = now.saturating_duration_since(sent);
        self.on_rtt_sample(now, sample);
        self.last_rtt = Some(sample);
        self.loss_window(now).1 += bytes;
        let span = SAMPLE_MIN.max(self.min_rtt().unwrap_or(SAMPLE_MIN));
        let (start, acked, limited) = self.sample.get_or_insert((now, 0, false));
        *acked += bytes;
        *limited |= app_limited;
        let elapsed = now.duration_since(*start);
        if elapsed >= span {
            let (bw, limited) = ((*acked as f64 / elapsed.as_secs_f64()) as u64, *limited);
            self.sample = None;
            self.on_bw_sample(now, bw, limited);
        }
    }

    fn on_end_acks(&mut self, now: Instant, in_flight: u64, app_limited: bool, largest_packet_num_acked: Option<u64>) {
        self.inner.on_end_acks(now, in_flight, app_limited, largest_packet_num_acked)
    }

    fn on_congestion_event(&mut self, now: Instant, sent: Instant, is_persistent_congestion: bool, lost_bytes: u64) {
        if !is_persistent_congestion && self.random_loss(now, lost_bytes) {
            return;
        }
        self.inner.on_congestion_event(now, sent, is_persistent_congestion, lost_bytes)
    }

    fn on_mtu_update(&mut self, new_mtu: u16) {
        self.mtu = new_mtu;
        self.inner.on_mtu_update(new_mtu)
    }

    fn window(&self) -> u64 {
        let w = self.inner.window();
        match self.cap() {
            Some(c) => w.min(c),
            None => w,
        }
    }

    fn metrics(&self) -> ControllerMetrics {
        let mut m = self.inner.metrics();
        m.congestion_window = self.window();
        m
    }

    fn clone_box(&self) -> Box<dyn Controller> {
        Box::new(self.clone())
    }

    fn initial_window(&self) -> u64 {
        self.inner.initial_window()
    }

    fn into_any(self: Box<Self>) -> Box<dyn Any> {
        self
    }
}

/// 连接当前路径的交付速率（字节/秒）与最近最小往返；还没量出来或用的不是 [`Capped`] 时为 None。
pub fn path_rate(conn: &quinn::Connection) -> Option<(u64, Duration)> {
    let c = conn.congestion_state().into_any().downcast::<Capped>().ok()?;
    Some((c.bandwidth()?, c.min_rtt()?))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn capped() -> Capped {
        Capped::new(Box::new(Cubic::new(Arc::new(CubicConfig::default()), Instant::now(), 1200)), 1200)
    }

    #[test]
    fn caps_window_to_bdp_with_headroom() {
        let t = Instant::now();
        let mut c = capped();
        assert_eq!(c.cap(), None, "没量出来不限");
        // 3 Mbps（375 KB/s）、最小往返 290 毫秒：上限 375K × (0.435 + 0.05) + 32K ≈ 214 KB
        c.on_rtt_sample(t, Duration::from_millis(290));
        c.on_rtt_sample(t + Duration::from_millis(500), Duration::from_millis(900));
        c.on_bw_sample(t, 375_000, false);
        let cap = c.cap().expect("有了");
        assert!((200_000..230_000).contains(&cap), "{cap}");
        // 局域网 100 Mbps、往返 2 毫秒：上限 12.5M × 0.053 + 32K ≈ 700 KB，Wi-Fi 抖到 20 毫秒也够
        let mut l = capped();
        l.on_rtt_sample(t, Duration::from_millis(2));
        l.on_bw_sample(t, 12_500_000, false);
        let cap = l.cap().unwrap();
        assert!(cap > 12_500_000 / 50, "{cap}");
    }

    #[test]
    fn random_loss_does_not_shrink_window() {
        let t = Instant::now();
        let mut c = capped();
        // 没量出交付速率前照常交给 cubic
        assert!(!c.random_loss(t, 1200));
        c.on_rtt_sample(t, Duration::from_millis(290));
        c.on_bw_sample(t, 1_000_000, false);
        c.last_rtt = Some(Duration::from_millis(300));
        c.loss_win = (Some(t), 100_000, 0);
        // 没排队、丢得不多：随机丢包
        assert!(c.random_loss(t, 1200));
        // 往返变长了（排队）：是拥塞
        c.last_rtt = Some(Duration::from_millis(500));
        assert!(!c.random_loss(t, 1200));
        // 丢得太多：不当随机丢包
        c.last_rtt = Some(Duration::from_millis(300));
        assert!(!c.random_loss(t, 60_000));
    }

    #[test]
    fn bandwidth_max_filter_and_app_limited() {
        let t = Instant::now();
        let mut c = capped();
        c.on_bw_sample(t, 1_000_000, false);
        // 应用不够发时量到的低值不算
        c.on_bw_sample(t + Duration::from_millis(300), 100_000, true);
        assert_eq!(c.bandwidth(), Some(1_000_000));
        // 2 秒后旧的过期，饱和时量到的低值生效（网络变差了）
        c.on_bw_sample(t + Duration::from_millis(2600), 400_000, false);
        assert_eq!(c.bandwidth(), Some(400_000));
        // 最小往返只看最近 10 秒
        for i in 0..12u64 {
            c.on_rtt_sample(t + Duration::from_secs(i), Duration::from_millis(if i == 0 { 5 } else { 300 }));
        }
        assert_eq!(c.min_rtt(), Some(Duration::from_millis(300)));
    }
}
