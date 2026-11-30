//! 光标形状（docs/protocol.md 8.3.1）：主控端用本机光标显示远端形状时，画面里不画光标，
//! 采集线程在光标换了时取一次图像经代理协议报给服务（`FromAgent::CursorShape`）。
//! 只用 XP 起就有的接口（GetCursorInfo、GetIconInfo、GetObjectW、GetDIBits），老系统兼容版也能用；像素转换在 cursorimg.rs。

use crate::cursorimg::{self, Bitmaps};
use galaxy_proto::peer::CursorImage;
use std::time::{Duration, Instant};
use windows::Win32::Graphics::Gdi::{DeleteObject, GetDC, GetDIBits, GetObjectW, ReleaseDC, BITMAP, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS, HBITMAP, HDC};
use windows::Win32::UI::WindowsAndMessaging::{GetCursorInfo, GetIconInfo, CURSORINFO, CURSOR_SHOWING, HCURSOR, ICONINFO};

/// 同一个光标句柄隔多久再取一次图像（改光标大小、换指针方案时系统光标的句柄不变）
const RECHECK: Duration = Duration::from_secs(1);

/// 当前光标（句柄、位置、是否显示）
pub fn info() -> Option<CURSORINFO> {
    let mut ci = CURSORINFO { cbSize: std::mem::size_of::<CURSORINFO>() as u32, ..Default::default() };
    unsafe { GetCursorInfo(&mut ci) }.ok()?;
    Some(ci)
}

pub fn showing(ci: &CURSORINFO) -> bool {
    ci.flags.0 & CURSOR_SHOWING.0 != 0
}

/// 光标图像（屏幕上的实际像素，不预乘 RGBA）。动画光标是 GetIconInfo 给的那一帧。
pub fn image(h: HCURSOR) -> Option<CursorImage> {
    let mut ii = ICONINFO::default();
    unsafe { GetIconInfo(h.into(), &mut ii) }.ok()?;
    let r = read(&ii);
    // GetIconInfo 给的是新建的位图副本，用完删掉
    unsafe {
        if !ii.hbmMask.is_invalid() {
            let _ = DeleteObject(ii.hbmMask.into());
        }
        if !ii.hbmColor.is_invalid() {
            let _ = DeleteObject(ii.hbmColor.into());
        }
    }
    r
}

fn size(bmp: HBITMAP) -> Option<(u32, u32)> {
    let mut bm = BITMAP::default();
    let n = unsafe { GetObjectW(bmp.into(), std::mem::size_of::<BITMAP>() as i32, Some(&mut bm as *mut BITMAP as _)) };
    (n != 0 && bm.bmWidth > 0 && bm.bmHeight > 0).then_some((bm.bmWidth as u32, bm.bmHeight as u32))
}

/// 位图取成 32 位、自顶向下的 BGRX（单色位图取出来 0 为黑、1 为白）
fn pixels(dc: HDC, bmp: HBITMAP, w: u32, h: u32) -> Option<Vec<u8>> {
    // 32 位 BI_RGB 不写颜色表，这里多留一点位置以防万一
    #[repr(C)]
    struct Info {
        header: BITMAPINFOHEADER,
        colors: [u32; 4],
    }
    let mut bi = Info {
        header: BITMAPINFOHEADER { biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32, biWidth: w as i32, biHeight: -(h as i32), biPlanes: 1, biBitCount: 32, biCompression: BI_RGB.0, ..Default::default() },
        colors: [0; 4],
    };
    let mut buf = vec![0u8; w as usize * h as usize * 4];
    let n = unsafe { GetDIBits(dc, bmp, 0, h, Some(buf.as_mut_ptr() as _), &mut bi as *mut Info as *mut BITMAPINFO, DIB_RGB_COLORS) };
    (n > 0).then_some(buf)
}

fn read(ii: &ICONINFO) -> Option<CursorImage> {
    if ii.hbmMask.is_invalid() {
        return None;
    }
    let (w, mh) = size(ii.hbmMask)?;
    let color = !ii.hbmColor.is_invalid();
    // 彩色光标：掩码与颜色一样大；单色光标：掩码两倍高，上半 AND、下半 XOR
    let h = if color {
        let (cw, ch) = size(ii.hbmColor)?;
        if cw != w || ch > mh {
            return None;
        }
        ch
    } else {
        mh / 2
    };
    if w > cursorimg::MAX_SOURCE || h == 0 || mh > 2 * cursorimg::MAX_SOURCE {
        return None;
    }
    let (mask, col) = unsafe {
        let dc = GetDC(None);
        if dc.is_invalid() {
            return None;
        }
        let mask = pixels(dc, ii.hbmMask, w, mh);
        let col = if color { pixels(dc, ii.hbmColor, w, h) } else { None };
        ReleaseDC(None, dc);
        (mask?, col)
    };
    if color && col.is_none() {
        return None;
    }
    cursorimg::convert(&Bitmaps { width: w, height: h, hot_x: ii.xHotspot, hot_y: ii.yHotspot, color: col.as_deref(), mask: &mask })
}

/// 采集线程里跟踪光标形状：光标换了（句柄变了）就取一次图像，同一个句柄每秒也复查一次；内容没变的不重复报。
#[derive(Default)]
pub struct ShapeTracker {
    handle: usize,
    checked: Option<Instant>,
    sent: Option<u64>,
}

impl ShapeTracker {
    /// 该报的新形状（形状指纹, 图像）。光标隐藏时不取（是否显示另经位置上报）
    pub fn poll(&mut self, ci: &CURSORINFO) -> Option<(u64, CursorImage)> {
        if !showing(ci) || ci.hCursor.is_invalid() {
            return None;
        }
        let h = ci.hCursor.0 as usize;
        if h == self.handle && self.checked.map(|t| t.elapsed() < RECHECK).unwrap_or(false) {
            return None;
        }
        self.handle = h;
        self.checked = Some(Instant::now());
        let img = image(ci.hCursor)?;
        let id = img.id();
        (self.sent != Some(id)).then_some((id, img))
    }

    /// 报出去了
    pub fn sent(&mut self, id: u64) {
        self.sent = Some(id);
    }

    /// 没送出去（输出队列满）：下一轮重取
    pub fn retry(&mut self) {
        self.checked = None;
    }

    /// 重开截屏后：下一轮重取并照报一次（内核去重，多报无害）
    pub fn reset(&mut self) {
        *self = Self::default();
    }
}
