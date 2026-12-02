//! 二维码框（扫码登录）：白底黑块、四周至少留 4 格白边、整数倍放大（逐格填矩形，不插值、不糊）。
//! 上面可以盖一层：已扫码（二维码变淡 + 对勾 + 文字）、提示（文字 + 可选按钮：刷新、重新获取、重试）。
//! 没有二维码时是一块占位（正在获取、获取失败）。框本身固定大小，换一张二维码时版面不跳。
//!
//! 按钮是框的子窗口（框带 WS_CLIPCHILDREN，画框时不会盖住它），位置由框自己摆。

use super::*;
use windows::Win32::Foundation::COLORREF;

/// 框的边长（设计尺寸）
pub const QR_SIDE: i32 = 224;

/// 盖在二维码上的那层
#[derive(Clone, PartialEq, Eq)]
pub enum Cover {
    None,
    /// 手机已扫码：对勾 + 文字
    Scanned(String),
    /// 文字 + 可选按钮
    Note { text: String, action: Option<String> },
}

struct State {
    size: usize,
    modules: Vec<bool>,
    cover: Cover,
}

pub struct QrBox {
    pub ctl: Ctl,
    /// 盖层里的按钮（刷新 / 重新获取 / 重试 / 获取二维码），点了做什么由调用方 `on_click` 登记
    pub button: Ctl,
    state: RefCell<State>,
}

const WHITE: u32 = 0x00FF_FFFF;
const INK: u32 = 0x0000_0000;
/// 盖层下变淡的二维码
const FADED: u32 = 0x00E6_E6E6;
/// 盖层上的文字（底色固定是白的，不跟系统配色走）
const TEXT: u32 = 0x001F_1F1F;
const TEXT_DIM: u32 = 0x0070_7070;

impl QrBox {
    pub fn new(parent: HWND) -> Rc<QrBox> {
        let h = child_window(parent, WS_EX_CONTROLPARENT.0, WS_CLIPCHILDREN.0);
        // 按钮圆角外面的底色（WM_CTLCOLORBTN 用）
        set_bg(h, WHITE);
        let button = super::button(h, "");
        button.show(false);
        let b = Rc::new(QrBox { ctl: Ctl(h), button, state: RefCell::new(State { size: 0, modules: vec![], cover: Cover::None }) });
        set_width(b.ctl, px(QR_SIDE));
        let w = Rc::downgrade(&b);
        set_proc(h, move |h, msg, wp, _lp| {
            let b = w.upgrade()?;
            match msg {
                WM_ERASEBKGND => Some(LRESULT(1)),
                WM_SIZE => {
                    b.arrange();
                    Some(LRESULT(0))
                }
                WM_PAINT => {
                    unsafe {
                        let mut ps = PAINTSTRUCT::default();
                        let dc = BeginPaint(h, &mut ps);
                        let rc = client_rect(h);
                        // 双缓冲，免得换状态时闪
                        let mem = CreateCompatibleDC(Some(dc));
                        let bmp = CreateCompatibleBitmap(dc, rc.right.max(1), rc.bottom.max(1));
                        let old = SelectObject(mem, HGDIOBJ(bmp.0));
                        b.paint(mem, &rc);
                        let _ = BitBlt(dc, 0, 0, rc.right, rc.bottom, Some(mem), 0, 0, SRCCOPY);
                        SelectObject(mem, old);
                        let _ = DeleteObject(HGDIOBJ(bmp.0));
                        let _ = DeleteDC(mem);
                        let _ = EndPaint(h, &ps);
                    }
                    Some(LRESULT(0))
                }
                // 主题按钮画圆角外面时要父窗口的底
                WM_PRINTCLIENT => {
                    let rc = client_rect(h);
                    b.paint(HDC(wp.0 as _), &rc);
                    Some(LRESULT(0))
                }
                _ => None,
            }
        });
        b
    }

    /// 换一张二维码：`modules` 是 size×size 个 '0' / '1'（按行，'1' 为深色）
    pub fn set_matrix(&self, size: u32, modules: &str) {
        let n = size as usize;
        let m: Vec<bool> = modules.bytes().map(|c| c == b'1').collect();
        let mut st = self.state.borrow_mut();
        if m.len() == n * n {
            st.size = n;
            st.modules = m;
        } else {
            st.size = 0;
            st.modules.clear();
        }
        drop(st);
        self.arrange();
        self.ctl.redraw();
    }

    /// 去掉二维码（回到占位）
    pub fn clear_matrix(&self) {
        let mut st = self.state.borrow_mut();
        st.size = 0;
        st.modules.clear();
        drop(st);
        self.arrange();
        self.ctl.redraw();
    }

    pub fn has_matrix(&self) -> bool {
        self.state.borrow().size > 0
    }

    pub fn set_cover(&self, c: Cover) {
        if self.state.borrow().cover == c {
            return;
        }
        let action = match &c {
            Cover::Note { action: Some(a), .. } => Some(a.clone()),
            _ => None,
        };
        self.state.borrow_mut().cover = c;
        match action {
            Some(a) => {
                self.button.set_text(&a);
                self.arrange();
                self.button.show(true);
            }
            None => {
                // 焦点在按钮上时先交给框所在的窗口，免得焦点落在藏起来的控件上
                if unsafe { windows::Win32::UI::Input::KeyboardAndMouse::GetFocus() } == self.button.0 {
                    unsafe {
                        let _ = windows::Win32::UI::Input::KeyboardAndMouse::SetFocus(Some(GetAncestor(self.ctl.0, GA_ROOT)));
                    }
                }
                self.button.show(false);
            }
        }
        self.ctl.redraw();
    }

    /// 文字与按钮的位置：(文字框, 按钮框)
    fn note_rects(&self, rc: &RECT, text: &str, bold: bool, with_button: bool) -> (RECT, Option<RECT>) {
        let side = rc.right - rc.left;
        let tw = side - px(36);
        let f = font(if bold { Font::Bold } else { Font::Normal });
        let (_, th) = measure(f, text, tw, true);
        let (bw, bh) = if with_button { pref(self.button) } else { (0, 0) };
        let gap = if with_button { px(12) } else { 0 };
        let total = th + gap + bh;
        let y0 = rc.top + ((rc.bottom - rc.top) - total) / 2;
        let x0 = rc.left + (side - tw) / 2;
        let text_r = RECT { left: x0, top: y0, right: x0 + tw, bottom: y0 + th };
        let btn = with_button.then(|| {
            let bx = rc.left + (side - bw) / 2;
            let by = y0 + th + gap;
            RECT { left: bx, top: by, right: bx + bw, bottom: by + bh }
        });
        (text_r, btn)
    }

    /// 摆盖层里的按钮
    fn arrange(&self) {
        let st = self.state.borrow();
        let Cover::Note { text, action: Some(_) } = &st.cover else { return };
        let rc = client_rect(self.ctl.0);
        let (_, b) = self.note_rects(&rc, text, st.size > 0, true);
        drop(st);
        if let Some(b) = b {
            unsafe {
                let _ = SetWindowPos(self.button.0, None, b.left, b.top, b.right - b.left, b.bottom - b.top, SWP_NOZORDER | SWP_NOACTIVATE);
            }
        }
    }

    fn paint(&self, dc: HDC, rc: &RECT) {
        let st = self.state.borrow();
        unsafe {
            FillRect(dc, rc, brush(WHITE));
            // 细边框：窗口底色也是白的时候看得出框在哪
            let edge = brush(line_color());
            let _ = FrameRect(dc, rc, edge);
            let covered = st.cover != Cover::None;
            let n = st.size;
            if n > 0 {
                // 四周 4 格白边，整数倍放大，居中
                let side = (rc.right - rc.left).min(rc.bottom - rc.top);
                let total = n as i32 + 8;
                let scale = (side / total).max(1);
                let draw = scale * total;
                let ox = rc.left + ((rc.right - rc.left) - draw) / 2 + 4 * scale;
                let oy = rc.top + ((rc.bottom - rc.top) - draw) / 2 + 4 * scale;
                let ink = brush(if covered { FADED } else { INK });
                for y in 0..n {
                    // 一行里连着的深色格子合成一个矩形
                    let mut x = 0;
                    while x < n {
                        if !st.modules[y * n + x] {
                            x += 1;
                            continue;
                        }
                        let start = x;
                        while x < n && st.modules[y * n + x] {
                            x += 1;
                        }
                        let r = RECT { left: ox + start as i32 * scale, top: oy + y as i32 * scale, right: ox + x as i32 * scale, bottom: oy + (y as i32 + 1) * scale };
                        FillRect(dc, &r, ink);
                    }
                }
            }
            SetBkMode(dc, TRANSPARENT);
            match &st.cover {
                Cover::None => {}
                Cover::Scanned(text) => {
                    let d = px(44);
                    let (_, th) = measure(font(Font::Bold), text, rc.right - px(36), true);
                    let total = d + px(12) + th;
                    let cx = (rc.left + rc.right) / 2;
                    let top = rc.top + ((rc.bottom - rc.top) - total) / 2;
                    draw_check(dc, cx - d / 2, top, d);
                    let old = SelectObject(dc, HGDIOBJ(font(Font::Bold).0));
                    SetTextColor(dc, COLORREF(TEXT));
                    let mut t: Vec<u16> = text.encode_utf16().collect();
                    let mut r = RECT { left: rc.left + px(18), top: top + d + px(12), right: rc.right - px(18), bottom: top + total };
                    DrawTextW(dc, &mut t, &mut r, DT_CENTER | DT_WORDBREAK | DT_NOPREFIX);
                    SelectObject(dc, old);
                }
                Cover::Note { text, action } => {
                    let bold = n > 0;
                    let (mut r, _) = self.note_rects(rc, text, bold, action.is_some());
                    let old = SelectObject(dc, HGDIOBJ(font(if bold { Font::Bold } else { Font::Normal }).0));
                    SetTextColor(dc, COLORREF(if bold { TEXT } else { TEXT_DIM }));
                    let mut t: Vec<u16> = text.encode_utf16().collect();
                    DrawTextW(dc, &mut t, &mut r, DT_CENTER | DT_WORDBREAK | DT_NOPREFIX);
                    SelectObject(dc, old);
                }
            }
        }
    }
}

/// 绿色圆底 + 白色对勾（矢量画）
fn draw_check(dc: HDC, x: i32, y: i32, d: i32) {
    unsafe {
        let green = rgb(0x2E, 0xA0, 0x5E);
        let np = SelectObject(dc, GetStockObject(NULL_PEN));
        let ob = SelectObject(dc, HGDIOBJ(brush(green).0));
        let _ = Ellipse(dc, x, y, x + d + 1, y + d + 1);
        SelectObject(dc, ob);
        SelectObject(dc, np);
        let lb = LOGBRUSH { lbStyle: BS_SOLID, lbColor: COLORREF(WHITE), lbHatch: 0 };
        let w = (d / 10).max(2) as u32;
        let pen = ExtCreatePen(PEN_STYLE(PS_GEOMETRIC.0 | PS_SOLID.0 | PS_ENDCAP_ROUND.0 | PS_JOIN_ROUND.0), w, &lb, None);
        let op = SelectObject(dc, HGDIOBJ(pen.0));
        let f = |a: f32, b: f32| POINT { x: x + (d as f32 * a).round() as i32, y: y + (d as f32 * b).round() as i32 };
        let pts = [f(0.28, 0.52), f(0.44, 0.67), f(0.73, 0.36)];
        let _ = Polyline(dc, &pts);
        SelectObject(dc, op);
        let _ = DeleteObject(HGDIOBJ(pen.0));
    }
}
