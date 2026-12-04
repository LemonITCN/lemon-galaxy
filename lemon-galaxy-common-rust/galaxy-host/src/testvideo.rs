//! 端到端测试用的合成画面（测试平台层，环境变量 LEMON_GALAXY_TEST_VIDEO=1 时启用）。
//!
//! 不是真的 H.264：按码率与帧率出随机字节的「帧」，关键帧按请求出、比普通帧大得多（像桌面画面那样），
//! 用来在本机测网络链路（中转、丢包、限速下画面能不能持续交出来、延迟多大）。主控端 galaxy-dev view 只数帧不解码。
//! pts 填的是出帧时刻的 Unix 微秒，同一台机器上测时主控端可直接算出端到端延迟。

use crate::platform::{CaptureStarted, FrameSink};
use galaxy_proto::peer::VideoCodec;
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

pub const WIDTH: u32 = 1920;
pub const HEIGHT: u32 = 1080;
/// 关键帧大小（字节）：1080p 桌面画面的关键帧通常一两百 KB
const KEYFRAME_BYTES: usize = 160 * 1024;

#[derive(Default)]
pub struct TestVideo {
    run: Option<Arc<Run>>,
}

struct Run {
    stop: AtomicBool,
    keyframe: AtomicBool,
    kbps: AtomicU32,
}

impl TestVideo {
    pub fn start(&mut self, max_fps: u32, kbps: u32, sink: Arc<dyn FrameSink>) -> CaptureStarted {
        self.stop();
        let run = Arc::new(Run { stop: AtomicBool::new(false), keyframe: AtomicBool::new(true), kbps: AtomicU32::new(kbps) });
        self.run = Some(run.clone());
        let fps = max_fps.clamp(1, 60);
        std::thread::spawn(move || {
            let gap = Duration::from_secs_f64(1.0 / fps as f64);
            let mut next = Instant::now();
            let mut n: u64 = 0;
            while !run.stop.load(Ordering::Relaxed) {
                let key = run.keyframe.swap(false, Ordering::Relaxed);
                let p_bytes = (run.kbps.load(Ordering::Relaxed) as usize * 1000 / 8 / fps as usize).max(200);
                let len = if key { KEYFRAME_BYTES.max(p_bytes * 4) } else { p_bytes };
                let mut data = vec![0u8; len];
                // 内容无所谓，填点变化的字节免得被哪里压缩
                for (i, b) in data.iter_mut().enumerate() {
                    *b = (i as u64).wrapping_mul(2654435761).wrapping_add(n) as u8;
                }
                let pts = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_micros() as u64).unwrap_or(0);
                sink.push(data, pts, key);
                n += 1;
                next += gap;
                let now = Instant::now();
                if next > now {
                    std::thread::sleep(next - now);
                } else {
                    next = now;
                }
            }
        });
        CaptureStarted { width: WIDTH, height: HEIGHT, codec: VideoCodec::H264 }
    }

    pub fn stop(&mut self) {
        if let Some(r) = self.run.take() {
            r.stop.store(true, Ordering::Relaxed);
        }
    }

    pub fn request_keyframe(&self) {
        if let Some(r) = &self.run {
            r.keyframe.store(true, Ordering::Relaxed);
        }
    }

    pub fn set_bitrate(&self, kbps: u32) {
        if let Some(r) = &self.run {
            r.kbps.store(kbps, Ordering::Relaxed);
        }
    }
}
