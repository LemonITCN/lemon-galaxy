//! 画面码率自适应（被控端）：按数据报发送队列的积压与 QUIC 连接的丢包调整编码码率。
//!
//! 主控端要求的码率是上限。QUIC 自己的拥塞控制决定实际能发多快：发得比网络快时数据报在发送队列里越积越多，
//! 这是最可靠的「超出网络能力」信号，按积压够发多久判断（连续两次采样都超过 [`QUEUE_LIMIT`]）。
//! 丢包只作辅助：Wi-Fi 上不拥塞也会丢包（Mac 用纯 UDP 实测 5%～20%，降码率也不会少丢），丢的分片有重传补回来
//! （vsend.rs）。以前按单秒 3% 判拥塞，加上 15 秒才升 25%、最低 300 kbps，码率一路被压到底，几分钟都回不来，
//! 画面满屏马赛克。现在按两秒合计、至少丢 [`LOSS_MIN_PACKETS`] 个且超过 [`LOSS_RATE`] 才算。
//! 不会补要分片的老主控端（没发过 `Nack`）丢一片整帧就废，丢包多时只能靠降码率把帧变小，门槛照旧敏感些
//! （[`LEGACY_LOSS_RATE`]、[`LEGACY_LOSS_MIN_PACKETS`]）。
//!
//! 另外两个拥塞信号（2026-12 中转画面卡死后加）：
//! - **往返变长**：走 TCP 中转时 QUIC 不会丢包，网络带不动时数据都排在中转两头的 TCP 缓冲里，拥塞窗口照样涨，
//!   发送队列不积压、也不丢包，只有往返时间被撑大（实测 290 毫秒涨到一两秒）。连续两次比最近最小往返多出
//!   [`RTT_BLOAT_MIN`] 与最小往返一半中较大者，算拥塞。
//! - **发送端丢过过时的帧**（vsend.rs）：已经积压得发不完了，直接降。
//!
//! 拥塞时降到七成，知道路径的交付速率（galaxy-net cc.rs）时至少降到它的 [`DELIVERY_SHARE`]（网络比码率慢很多时一步到位，
//! 不用每两秒降三成慢慢试，那样排队早就几秒了）；之后至少 [`DOWN_GAP`] 内不再降，等效果出来。
//! 连续 [`UP_AFTER`] 平稳就升：离上限还远（不到一半）时升 50%，否则升 30%，直到上限
//! （以前 4 秒升 30%，降到几百 kbps 后要半分钟才回到链路带得动的码率，画面一直糊）。

use std::time::{Duration, Instant};

pub const MIN_KBPS: u32 = 300;
/// 发送队列积压超过按当前码率能发这么久的量，算发不出去
const QUEUE_LIMIT: Duration = Duration::from_millis(300);
/// 两秒合计的丢包率门槛与最少丢包数
const LOSS_RATE: f32 = 0.25;
const LOSS_MIN_PACKETS: u64 = 20;
const LEGACY_LOSS_RATE: f32 = 0.08;
const LEGACY_LOSS_MIN_PACKETS: u64 = 10;
/// 降码率后多久内不再降
const DOWN_GAP: Duration = Duration::from_secs(2);
/// 平稳多久升一档
const UP_AFTER: Duration = Duration::from_secs(2);
/// 往返比最近最小值多出这么多（且多出最小值的一半）算被撑大
const RTT_BLOAT_MIN: Duration = Duration::from_millis(100);
/// 最小往返看最近多久
const MIN_RTT_WINDOW: Duration = Duration::from_secs(20);
/// 拥塞时码率至多占交付速率的这么多（留给补发、声音、控制）
const DELIVERY_SHARE: f64 = 0.75;
/// 往返被撑大的拥塞时记下链路交付速率，之后这么久里往上升最多到它的 [`LINK_SHARE`]（不再一路升到撞线、排队几百毫秒再降，来回锯齿）；
/// 过了这段时间再试探更高的（网络可能变好了）
const LINK_MEMORY: Duration = Duration::from_secs(20);
const LINK_SHARE: f64 = 0.85;

/// 一秒的网络采样。
#[derive(Clone, Copy, Debug, Default)]
pub struct Sample {
    pub sent_packets: u64,
    pub lost_packets: u64,
    /// 数据报发送队列里还没发出去的字节数
    pub queued_bytes: u64,
    /// QUIC 估的往返时间（0 表示不知道）
    pub rtt: Duration,
    /// 发送端因为积压过时整段丢帧的次数（累计）
    pub stale_drops: u64,
    /// 路径的交付速率（bit/s，0 表示不知道）
    pub delivery_bps: u64,
}

pub struct RateCtl {
    ceiling: u32,
    current: u32,
    last: Option<Sample>,
    /// 上一秒的 (发送, 丢失, 积压是否超限)
    prev: (u64, u64, bool),
    /// 上一秒往返是否被撑大
    prev_bloat: bool,
    /// 最近一次拥塞时链路的交付速率（kbps）与时刻
    link: Option<(u32, Instant)>,
    /// 最近的往返采样（求最小往返）
    rtts: std::collections::VecDeque<(Instant, Duration)>,
    last_down: Option<Instant>,
    stable_since: Instant,
    /// 主控端会补要丢了的分片
    retransmits: bool,
}

impl RateCtl {
    pub fn new(ceiling_kbps: u32, now: Instant) -> Self {
        let c = ceiling_kbps.max(MIN_KBPS);
        Self { ceiling: c, current: c, last: None, prev: (0, 0, false), prev_bloat: false, link: None, rtts: Default::default(), last_down: None, stable_since: now, retransmits: false }
    }

    /// 主控端会补要丢了的分片（收到过它的 `Nack`）：零星丢包不再降码率。
    pub fn set_retransmits(&mut self, on: bool) {
        self.retransmits = on;
    }

    pub fn current(&self) -> u32 {
        self.current
    }

    /// 主控端改了码率（用户主动选择）：直接用新值作为当前码率与上限，之后照常自适应。
    pub fn set_ceiling(&mut self, kbps: u32, now: Instant) -> u32 {
        self.ceiling = kbps.max(MIN_KBPS);
        self.current = self.ceiling;
        self.stable_since = now;
        self.last_down = None;
        self.current
    }

    /// 喂一次采样（约每秒一次，发送与丢失是累计值）。返回需要改成的新码率。
    pub fn on_sample(&mut self, s: Sample, now: Instant) -> Option<u32> {
        let Some(prev) = self.last.replace(s) else { return None };
        let sent = s.sent_packets.saturating_sub(prev.sent_packets);
        let lost = s.lost_packets.saturating_sub(prev.lost_packets);
        // 按当前码率，积压的数据要发多久
        let queued = Duration::from_secs_f64(s.queued_bytes as f64 * 8.0 / (self.current.max(1) as f64 * 1000.0));
        let backlog = queued > QUEUE_LIMIT;
        let (sent2, lost2) = (sent + self.prev.0, lost + self.prev.1);
        let backlog2 = backlog && self.prev.2;
        self.prev = (sent, lost, backlog);
        let (rate, min) = if self.retransmits { (LOSS_RATE, LOSS_MIN_PACKETS) } else { (LEGACY_LOSS_RATE, LEGACY_LOSS_MIN_PACKETS) };
        // 两秒发了不到 60 个包时丢包率没有意义
        let lossy = sent2 >= 60 && lost2 >= min && lost2 as f32 > sent2 as f32 * rate;
        let bloat = self.rtt_bloated(s.rtt, now);
        let bloat2 = bloat && self.prev_bloat;
        self.prev_bloat = bloat;
        let stale = s.stale_drops > prev.stale_drops;
        if backlog2 || lossy || bloat2 || stale {
            self.stable_since = now;
            let recently = self.last_down.is_some_and(|t| now.duration_since(t) < DOWN_GAP);
            if recently || self.current <= MIN_KBPS {
                return None;
            }
            let mut next = (self.current as f32 * 0.7) as u32;
            if s.delivery_bps > 0 {
                next = next.min((s.delivery_bps as f64 * DELIVERY_SHARE / 1000.0) as u32);
                // 只有往返被撑大（真在瓶颈处排队）时量到的才是链路速率；刚连上换路径、丢包时量到的偏低，记了会卡住不升
                if bloat2 {
                    self.link = Some(((s.delivery_bps / 1000) as u32, now));
                }
            }
            let next = next.max(MIN_KBPS);
            self.current = next;
            self.last_down = Some(now);
            return Some(next);
        }
        if backlog || bloat || lost > 0 && lost as f32 > sent as f32 * rate {
            // 有苗头但还不够：先不升
            self.stable_since = now;
            return None;
        }
        if self.current < self.ceiling && now.duration_since(self.stable_since) >= UP_AFTER {
            let step = if self.current < self.ceiling / 2 { 1.5 } else { 1.3 };
            let mut next = ((self.current as f32 * step) as u32).min(self.ceiling);
            if let Some((link, _)) = self.link.filter(|(_, at)| now.duration_since(*at) < LINK_MEMORY) {
                let top = (link as f64 * LINK_SHARE) as u32;
                if next > top {
                    if self.current >= top {
                        return None;
                    }
                    next = top;
                }
            }
            self.current = next;
            self.stable_since = now;
            return Some(next);
        }
        None
    }
}

impl RateCtl {
    /// 这次的往返比最近最小往返明显变长（排队了）
    fn rtt_bloated(&mut self, rtt: Duration, now: Instant) -> bool {
        if rtt.is_zero() {
            return false;
        }
        self.rtts.push_back((now, rtt));
        while self.rtts.front().is_some_and(|(t, _)| now.duration_since(*t) > MIN_RTT_WINDOW) {
            self.rtts.pop_front();
        }
        if self.rtts.len() < 3 {
            return false;
        }
        let min = self.rtts.iter().map(|(_, r)| *r).min().unwrap_or(rtt);
        rtt > min + RTT_BLOAT_MIN.max(min / 2)
    }
}

/// 连接卡死：数据报积压超过这么多字节…
const STALL_QUEUE_BYTES: u64 = 256 * 1024;
/// …且这么久里 QUIC 几乎没发出包（少于 [`STALL_MIN_PACKETS`] 个）：路径已经不通（比如对方收不到、确认回不来），
/// 连接却还没超时（零星小包还在通，空闲超时不会触发），画面永远发不出去
const STALL_AFTER: Duration = Duration::from_secs(10);
const STALL_MIN_PACKETS: u64 = 20;

/// 看画面这一路所在的连接是不是卡死了（被控端）。卡死时断开连接，主控端重连时建新连接、重新选路径——
/// 以前一直卡着：主控端的会话看起来还活着，重连反复复用这条连接，只有结束主控端进程才好。
#[derive(Default)]
pub struct StallWatch {
    /// 开始积压时的已发包数与时刻
    since: Option<(u64, Instant)>,
}

impl StallWatch {
    /// 每秒采样一次；返回 true 表示卡死了
    pub fn update(&mut self, s: Sample, now: Instant) -> bool {
        if s.queued_bytes < STALL_QUEUE_BYTES {
            self.since = None;
            return false;
        }
        match self.since {
            None => {
                self.since = Some((s.sent_packets, now));
                false
            }
            Some((sent0, t0)) => {
                if s.sent_packets.saturating_sub(sent0) >= STALL_MIN_PACKETS {
                    // 还在发（只是慢）：从这里重新算
                    self.since = Some((s.sent_packets, now));
                    false
                } else {
                    now.duration_since(t0) >= STALL_AFTER
                }
            }
        }
    }
}

#[cfg(test)]
mod stall_tests {
    use super::*;

    fn s(sent: u64, queued: u64) -> Sample {
        Sample { sent_packets: sent, lost_packets: 0, queued_bytes: queued, ..Default::default() }
    }

    #[test]
    fn stalled_when_backlog_grows_and_nothing_goes_out() {
        let t = Instant::now();
        let mut w = StallWatch::default();
        // 实际日志（每 2 秒一行）：积压一路涨到 1 MB，18 秒里只多发了 4 个包；积压超过门槛 10 秒后判卡死
        for (i, (sent, q)) in [(12042, 426_493), (12044, 471_508), (12044, 517_344), (12044, 572_719), (12044, 628_595)].iter().enumerate() {
            assert!(!w.update(s(*sent, *q), t + Duration::from_secs(2 * i as u64)), "第 {i} 次不该判卡死");
        }
        assert!(w.update(s(12046, 831_640), t + Duration::from_secs(10)));
    }

    #[test]
    fn slow_but_moving_or_drained_is_not_stalled() {
        let t = Instant::now();
        let mut w = StallWatch::default();
        // 积压着但一直在发：不算
        for i in 0..30u64 {
            assert!(!w.update(s(1000 + i * 50, 900_000), t + Duration::from_secs(i)));
        }
        // 积压清掉了：重新算
        let mut w = StallWatch::default();
        assert!(!w.update(s(5, 900_000), t));
        assert!(!w.update(s(5, 0), t + Duration::from_secs(9)));
        assert!(!w.update(s(5, 900_000), t + Duration::from_secs(11)));
        assert!(!w.update(s(5, 900_000), t + Duration::from_secs(15)));
        assert!(w.update(s(5, 900_000), t + Duration::from_secs(21)));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(sent: u64, lost: u64, queued: u64) -> Sample {
        Sample { sent_packets: sent, lost_packets: lost, queued_bytes: queued, ..Default::default() }
    }

    fn sr(sent: u64, rtt_ms: u64, stale: u64) -> Sample {
        Sample { sent_packets: sent, rtt: Duration::from_millis(rtt_ms), stale_drops: stale, ..Default::default() }
    }

    #[test]
    fn rtt_bloat_backs_off() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(8_000, t0);
        r.on_sample(sr(0, 290, 0), t0);
        // 往返稳定在 290 毫秒附近：不降
        for i in 1..=5 {
            assert_eq!(r.on_sample(sr(100 * i, 290 + i * 5, 0), t0 + sec(i)), None);
        }
        // 撑大到 700 毫秒：一次不算，连续两次降
        assert_eq!(r.on_sample(sr(600, 700, 0), t0 + sec(6)), None);
        assert_eq!(r.on_sample(sr(700, 800, 0), t0 + sec(7)), Some(5_600));
        // 局域网往返 3 毫秒抖到 60 毫秒：不到 100 毫秒，不算
        let mut l = RateCtl::new(8_000, t0);
        l.on_sample(sr(0, 3, 0), t0);
        for i in 1..=6 {
            assert_eq!(l.on_sample(sr(100 * i, if i % 2 == 0 { 60 } else { 3 }, 0), t0 + sec(i)), None);
        }
    }

    #[test]
    fn backs_off_to_delivery_rate() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(8_000, t0);
        r.on_sample(sr(0, 0, 0), t0);
        // 网络只有 3 Mbps：一步降到 2250 kbps，而不是 5600
        let s = Sample { sent_packets: 100, stale_drops: 1, delivery_bps: 3_000_000, ..Default::default() };
        assert_eq!(r.on_sample(s, t0 + sec(1)), Some(2_250));
        // 交付速率比七成还高时照常降七成
        let mut h = RateCtl::new(8_000, t0);
        h.on_sample(sr(0, 0, 0), t0);
        let s = Sample { sent_packets: 100, stale_drops: 1, delivery_bps: 50_000_000, ..Default::default() };
        assert_eq!(h.on_sample(s, t0 + sec(1)), Some(5_600));
    }

    #[test]
    fn remembers_link_rate_after_congestion() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(8_000, t0);
        let rs = |sent: u64, rtt: u64, bps: u64| Sample { sent_packets: sent, rtt: Duration::from_millis(rtt), delivery_bps: bps, ..Default::default() };
        r.on_sample(rs(0, 290, 0), t0);
        for i in 1..=3 {
            assert_eq!(r.on_sample(rs(100 * i, 290, 0), t0 + sec(i)), None);
        }
        // 3 Mbps 的链路撞线（往返撑大连续两秒）：降到 2250，之后最多升到 2550（85%），不再撞
        assert_eq!(r.on_sample(rs(400, 800, 3_000_000), t0 + sec(4)), None);
        assert_eq!(r.on_sample(rs(500, 900, 3_000_000), t0 + sec(5)), Some(2_250));
        assert_eq!(r.on_sample(rs(600, 290, 2_300_000), t0 + sec(7)), Some(2_550));
        assert_eq!(r.on_sample(rs(700, 290, 2_600_000), t0 + sec(10)), None);
        // 20 秒后再试探更高的
        assert_eq!(r.on_sample(rs(800, 290, 2_600_000), t0 + sec(26)), Some(3_825));
        // 丢过时帧降的（不是排队）不记链路速率，之后照常升
        let mut q = RateCtl::new(8_000, t0);
        q.on_sample(sr(0, 0, 0), t0);
        let s = Sample { sent_packets: 100, stale_drops: 1, delivery_bps: 400_000, ..Default::default() };
        assert_eq!(q.on_sample(s, t0 + sec(1)), Some(300));
        assert_eq!(q.on_sample(Sample { sent_packets: 200, stale_drops: 1, ..Default::default() }, t0 + sec(3)), Some(450));
    }

    #[test]
    fn stale_drop_backs_off_at_once() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(8_000, t0);
        r.on_sample(sr(0, 0, 0), t0);
        assert_eq!(r.on_sample(sr(100, 0, 0), t0 + sec(1)), None);
        assert_eq!(r.on_sample(sr(200, 0, 1), t0 + sec(2)), Some(5_600));
        // 两秒内不再降，之后又丢了再降
        assert_eq!(r.on_sample(sr(300, 0, 2), t0 + sec(3)), None);
        assert_eq!(r.on_sample(sr(400, 0, 3), t0 + sec(5)), Some(3_920));
    }

    fn sec(n: u64) -> Duration {
        Duration::from_secs(n)
    }

    #[test]
    fn sporadic_wifi_loss_does_not_back_off() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(12_000, t0);
        r.on_sample(s(0, 0, 0), t0);
        // 每秒 40 个包丢 1~2 个（3%~5%）：以前每次都降，一路降到 300 kbps
        let mut sent = 0;
        let mut lost = 0;
        for i in 1..=60 {
            sent += 40;
            lost += 1 + i % 2;
            assert_eq!(r.on_sample(s(sent, lost, 0), t0 + sec(i)), None, "第 {i} 秒");
        }
        assert_eq!(r.current(), 12_000);
    }

    #[test]
    fn backlog_backs_off_then_recovers() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(12_000, t0);
        r.on_sample(s(0, 0, 0), t0);
        // 12 Mbps 时 300 毫秒约 450 KB；只有一秒积压（关键帧刚发出去）不算
        assert_eq!(r.on_sample(s(1000, 0, 600_000), t0 + sec(1)), None);
        assert_eq!(r.on_sample(s(2000, 0, 0), t0 + sec(2)), None);
        // 连续两秒积压：降到七成
        assert_eq!(r.on_sample(s(3000, 0, 600_000), t0 + sec(3)), None);
        assert_eq!(r.on_sample(s(4000, 0, 600_000), t0 + sec(4)), Some(8_400));
        // 两秒内不再降
        assert_eq!(r.on_sample(s(5000, 0, 600_000), t0 + sec(5)), None);
        assert_eq!(r.on_sample(s(6000, 0, 600_000), t0 + sec(6)), Some(5_880));
        // 平稳 2 秒就升：不到上限一半时升 50%，之后升 30%，直到上限
        assert_eq!(r.on_sample(s(7000, 0, 0), t0 + sec(7)), None);
        assert_eq!(r.on_sample(s(8000, 0, 0), t0 + sec(10)), Some(8_820));
        assert_eq!(r.on_sample(s(8500, 0, 0), t0 + sec(11)), None);
        assert_eq!(r.on_sample(s(9000, 0, 0), t0 + sec(14)), Some(11_466));
        assert_eq!(r.on_sample(s(10000, 0, 0), t0 + sec(18)), Some(12_000));
        assert_eq!(r.on_sample(s(11000, 0, 0), t0 + sec(30)), None);
    }

    #[test]
    fn heavy_loss_backs_off() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(8_000, t0);
        r.set_retransmits(true);
        r.on_sample(s(0, 0, 0), t0);
        // 两秒合计 300 个包丢 90 个（30%）
        assert_eq!(r.on_sample(s(150, 30, 0), t0 + sec(1)), None);
        assert_eq!(r.on_sample(s(300, 90, 0), t0 + sec(2)), Some(5_600));
        // 10%（Wi-Fi 上常见，重传补得回来）不降
        let mut w = RateCtl::new(8_000, t0);
        w.set_retransmits(true);
        w.on_sample(s(0, 0, 0), t0);
        for i in 1..=10u64 {
            assert_eq!(w.on_sample(s(300 * i, 30 * i, 0), t0 + sec(i)), None);
        }
        // 不会补要的老主控端：10% 丢包要降（帧变小才收得齐）
        let mut l = RateCtl::new(8_000, t0);
        l.on_sample(s(0, 0, 0), t0);
        assert_eq!(l.on_sample(s(300, 30, 0), t0 + sec(1)), Some(5_600));
        // 包太少不算丢包率
        let mut q = RateCtl::new(8_000, t0);
        q.on_sample(s(0, 0, 0), t0);
        assert_eq!(q.on_sample(s(20, 9, 0), t0 + sec(1)), None);
        assert_eq!(q.on_sample(s(40, 19, 0), t0 + sec(2)), None);
    }

    #[test]
    fn floor_and_ceiling_changes() {
        let t0 = Instant::now();
        let mut r = RateCtl::new(400, t0);
        r.on_sample(s(0, 0, 0), t0);
        assert_eq!(r.on_sample(s(200, 100, 0), t0 + sec(1)), Some(MIN_KBPS));
        assert_eq!(r.on_sample(s(400, 200, 0), t0 + sec(4)), None);
        assert_eq!(r.set_ceiling(4000, t0), 4000);
        assert_eq!(r.set_ceiling(10000, t0), 10000);
        assert_eq!(r.set_ceiling(10, t0), MIN_KBPS);
    }
}
