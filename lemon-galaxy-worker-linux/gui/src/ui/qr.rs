//! 扫码登录的二维码区域：白底黑块、四周至少留 4 格白边、按整数倍放大直接画方块（不缩放图片，不会糊）；
//! 深色主题下也是白底。已扫码、过期、手机上取消、失败时二维码变淡，盖一层说明与按钮。下方一行提示。

use super::*;
use crate::tr;
use gtk::prelude::*;
use gtk::{cairo, glib};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// 二维码区域边长（点）
pub const SIDE: i32 = 240;
/// 四周留白（格）
pub const QUIET: i32 = 4;

/// 解析服务给的点阵（size×size 个 '0' / '1'，按行，'1' = 深色）；不完整时返回 None
pub fn parse_modules(size: u32, s: &str) -> Option<Vec<bool>> {
    let n = (size as usize).checked_mul(size as usize)?;
    if size == 0 || s.len() != n {
        return None;
    }
    s.bytes()
        .map(|b| match b {
            b'1' => Some(true),
            b'0' => Some(false),
            _ => None,
        })
        .collect()
}

/// 每格画几个点（整数，至少 1）：点阵加四周留白整个放进 `side` 里
pub fn module_px(size: usize, side: i32) -> i32 {
    let total = size as i32 + 2 * QUIET;
    (side / total.max(1)).max(1)
}

/// 每行连续的深色格合成一段：(行, 起始列, 长度)。一段画一个矩形，相邻格之间不会出缝
pub fn dark_runs(size: usize, modules: &[bool]) -> Vec<(usize, usize, usize)> {
    let mut v = vec![];
    for r in 0..size {
        let row = &modules[r * size..(r + 1) * size];
        let mut c = 0;
        while c < size {
            if row[c] {
                let s = c;
                while c < size && row[c] {
                    c += 1;
                }
                v.push((r, s, c - s));
            } else {
                c += 1;
            }
        }
    }
    v
}

/// 当前显示什么
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Kind {
    /// 还没有二维码：「获取二维码」
    Idle,
    Loading,
    Waiting,
    Scanned,
    Expired,
    Rejected,
    Failed,
}

pub enum View<'a> {
    Idle,
    Loading,
    Waiting,
    /// 谁扫的（显示名，没有时用户名）
    Scanned(&'a str),
    Expired,
    Rejected,
    Failed { title: &'a str, message: &'a str },
}

#[derive(Default)]
struct Paint {
    size: usize,
    modules: Vec<bool>,
    /// 盖一层半透明白（二维码变淡）
    cover: bool,
}

pub struct QrPane {
    pub root: gtk::Box,
    area: gtk::DrawingArea,
    paint: Rc<RefCell<Paint>>,
    check: gtk::DrawingArea,
    spinner: gtk::Spinner,
    title: gtk::Label,
    action: gtk::Button,
    hint: gtk::Label,
    kind: Cell<Kind>,
    on_action: RefCell<Option<Rc<dyn Fn()>>>,
}

impl QrPane {
    pub fn new() -> Rc<Self> {
        let root = gtk::Box::new(gtk::Orientation::Vertical, 12);
        root.set_halign(gtk::Align::Center);

        let overlay = gtk::Overlay::new();
        overlay.set_halign(gtk::Align::Center);
        let area = gtk::DrawingArea::new();
        area.set_size_request(SIDE, SIDE);
        overlay.add(&area);

        let cover = gtk::Box::new(gtk::Orientation::Vertical, 10);
        cover.set_halign(gtk::Align::Center);
        cover.set_valign(gtk::Align::Center);
        cover.set_margin_start(16);
        cover.set_margin_end(16);
        let check = gtk::DrawingArea::new();
        check.set_size_request(44, 44);
        check.set_halign(gtk::Align::Center);
        check.connect_draw(|w, cr| {
            draw_check(cr, w.allocated_width() as f64, w.allocated_height() as f64);
            glib::Propagation::Proceed
        });
        let spinner = gtk::Spinner::new();
        spinner.set_size_request(32, 32);
        spinner.style_context().add_class("lg-qr-spinner");
        let title = gtk::Label::new(None);
        title.set_justify(gtk::Justification::Center);
        title.set_line_wrap(true);
        title.set_max_width_chars(18);
        title.style_context().add_class("lg-qr-title");
        let action = gtk::Button::new();
        action.style_context().add_class("suggested-action");
        action.set_halign(gtk::Align::Center);
        for w in [check.upcast_ref::<gtk::Widget>(), spinner.upcast_ref(), title.upcast_ref(), action.upcast_ref()] {
            w.set_no_show_all(true);
            cover.pack_start(w, false, false, 0);
        }
        overlay.add_overlay(&cover);
        root.pack_start(&overlay, false, false, 0);

        // 下方一行提示 + 补充说明
        let hb = gtk::Box::new(gtk::Orientation::Horizontal, 2);
        hb.set_halign(gtk::Align::Center);
        let hint = gtk::Label::new(None);
        hint.set_justify(gtk::Justification::Center);
        hint.set_line_wrap(true);
        hint.set_line_wrap_mode(gtk::pango::WrapMode::WordChar);
        hint.set_max_width_chars(44);
        // 固定留两行高：各状态的提示长短不一，窗口不跟着一会高一会矮
        let two_lines = |l: &gtk::Label| {
            let h = l.create_pango_layout(Some("用Ag")).pixel_size().1;
            l.set_size_request(-1, h * 2);
        };
        two_lines(&hint);
        hint.connect_style_updated(two_lines);
        hb.pack_start(&hint, false, false, 0);
        hb.pack_start(
            &info_button(tr!(
                "二维码 3 分钟内有效。手机上确认后，还要在这台电脑上点「登录」才会登录：扫码的人不一定在这台电脑前，登录后这个账号可以远程控制这台电脑。开了两步验证的账号不用再输验证码。",
                "The QR code is valid for 3 minutes. After it is confirmed on the phone, click Sign In on this computer as well: whoever scans the code may not be at this computer, and the account will be able to control it remotely. Accounts with two-factor authentication need no code."
            )),
            false,
            false,
            0,
        );
        root.pack_start(&hb, false, false, 0);

        let paint = Rc::new(RefCell::new(Paint::default()));
        let p = paint.clone();
        area.connect_draw(move |w, cr| {
            draw_code(cr, w.allocated_width(), w.allocated_height(), &p.borrow());
            glib::Propagation::Proceed
        });

        let me = Rc::new(Self { root, area, paint, check, spinner, title, action, hint, kind: Cell::new(Kind::Idle), on_action: RefCell::new(None) });
        let m = Rc::downgrade(&me);
        me.action.connect_clicked(move |_| {
            let Some(m) = m.upgrade() else { return };
            let f = m.on_action.borrow().clone();
            if let Some(f) = f {
                f();
            }
        });
        me.show(View::Idle);
        me
    }

    /// 按钮（获取二维码 / 刷新 / 重新获取 / 重试）点了做什么：都是要一张新二维码
    pub fn connect_action(&self, f: impl Fn() + 'static) {
        *self.on_action.borrow_mut() = Some(Rc::new(f));
    }

    pub fn kind(&self) -> Kind {
        self.kind.get()
    }

    /// 换上服务给的点阵；不完整时返回 false
    pub fn set_code(&self, size: u32, modules: &str) -> bool {
        let Some(m) = parse_modules(size, modules) else { return false };
        let mut p = self.paint.borrow_mut();
        if p.size != size as usize || p.modules != m {
            p.size = size as usize;
            p.modules = m;
            drop(p);
            self.area.queue_draw();
        }
        true
    }

    pub fn show(&self, v: View) {
        let (kind, cover, check, spin, title, action, hint): (Kind, bool, bool, bool, &str, Option<&str>, String) = match v {
            View::Idle => (Kind::Idle, false, false, false, "", Some(tr!("获取二维码", "Get QR Code")), scan_line().into()),
            View::Loading => (Kind::Loading, true, false, true, "", None, scan_line().into()),
            View::Waiting => (Kind::Waiting, false, false, false, "", None, scan_line().into()),
            View::Scanned(who) => (
                Kind::Scanned,
                true,
                true,
                false,
                tr!("已扫码", "Scanned"),
                None,
                if crate::i18n::zh() { format!("{who} 已扫码，请在手机上确认") } else { format!("{who} scanned the code. Confirm on the phone.") },
            ),
            View::Expired => (Kind::Expired, true, false, false, tr!("二维码已过期", "QR code expired"), Some(tr!("刷新", "Refresh")), scan_line().into()),
            View::Rejected => (Kind::Rejected, true, false, false, tr!("已在手机上取消", "Cancelled on the phone"), Some(tr!("重新获取", "Get New Code")), scan_line().into()),
            View::Failed { title, message } => (Kind::Failed, true, false, false, title, Some(tr!("重试", "Try Again")), message.into()),
        };
        self.kind.set(kind);
        {
            let mut p = self.paint.borrow_mut();
            if kind == Kind::Idle {
                p.size = 0;
                p.modules.clear();
            }
            // 没有二维码时（还没拿到、拿失败了）不用盖
            p.cover = cover && !p.modules.is_empty();
        }
        self.area.queue_draw();
        self.check.set_visible(check);
        self.spinner.set_visible(spin);
        if spin {
            self.spinner.start();
        } else {
            self.spinner.stop();
        }
        self.title.set_text(title);
        self.title.set_visible(!title.is_empty());
        match action {
            Some(a) => {
                self.action.set_label(a);
                self.action.set_visible(true);
            }
            None => self.action.set_visible(false),
        }
        self.set_hint(&hint, kind == Kind::Failed);
    }

    /// 只改下方那行（如「请先填写服务器地址」）
    pub fn set_hint(&self, text: &str, error: bool) {
        self.hint.set_text(text);
        let sc = self.hint.style_context();
        if error {
            sc.add_class("error");
        } else {
            sc.remove_class("error");
        }
    }
}

fn scan_line() -> &'static str {
    tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with the LemonGalaxy mobile app and confirm on the phone to sign in")
}

fn rounded(cr: &cairo::Context, x: f64, y: f64, w: f64, h: f64, r: f64) {
    use std::f64::consts::{FRAC_PI_2, PI};
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -FRAC_PI_2, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, FRAC_PI_2);
    cr.arc(x + r, y + h - r, r, FRAC_PI_2, PI);
    cr.arc(x + r, y + r, r, PI, 3.0 * FRAC_PI_2);
    cr.close_path();
}

fn draw_code(cr: &cairo::Context, w: i32, h: i32, p: &Paint) {
    let side = w.min(h);
    let (x0, y0) = ((w - side) / 2, (h - side) / 2);
    // 白底卡片（深色主题下也是白的），细边框让它在浅色背景上也看得出边界
    rounded(cr, x0 as f64 + 0.5, y0 as f64 + 0.5, side as f64 - 1.0, side as f64 - 1.0, 10.0);
    cr.set_source_rgb(1.0, 1.0, 1.0);
    let _ = cr.fill_preserve();
    cr.set_source_rgba(0.0, 0.0, 0.0, 0.16);
    cr.set_line_width(1.0);
    let _ = cr.stroke();

    // 关掉抗锯齿、整数坐标：每格都是实心方块，边缘锐利
    cr.set_antialias(cairo::Antialias::None);
    if p.modules.is_empty() {
        // 还没有二维码：浅灰的三个定位角示意这里会出现二维码
        let n = 25;
        let s = module_px(n, side);
        let ox = x0 + (side - s * (n as i32 + 2 * QUIET)) / 2 + QUIET * s;
        let oy = y0 + (side - s * (n as i32 + 2 * QUIET)) / 2 + QUIET * s;
        for (cx, cy) in [(0, 0), (n as i32 - 7, 0), (0, n as i32 - 7)] {
            let (x, y) = (ox + cx * s, oy + cy * s);
            cr.set_source_rgb(0.9, 0.9, 0.9);
            cr.rectangle(x as f64, y as f64, (7 * s) as f64, (7 * s) as f64);
            let _ = cr.fill();
            cr.set_source_rgb(1.0, 1.0, 1.0);
            cr.rectangle((x + s) as f64, (y + s) as f64, (5 * s) as f64, (5 * s) as f64);
            let _ = cr.fill();
            cr.set_source_rgb(0.9, 0.9, 0.9);
            cr.rectangle((x + 2 * s) as f64, (y + 2 * s) as f64, (3 * s) as f64, (3 * s) as f64);
            let _ = cr.fill();
        }
    } else {
        let n = p.size;
        let s = module_px(n, side);
        let total = n as i32 + 2 * QUIET;
        let ox = x0 + (side - s * total) / 2 + QUIET * s;
        let oy = y0 + (side - s * total) / 2 + QUIET * s;
        cr.set_source_rgb(0.0, 0.0, 0.0);
        for (r, c, len) in dark_runs(n, &p.modules) {
            cr.rectangle((ox + c as i32 * s) as f64, (oy + r as i32 * s) as f64, (len as i32 * s) as f64, s as f64);
        }
        let _ = cr.fill();
    }
    cr.set_antialias(cairo::Antialias::Default);

    if p.cover {
        rounded(cr, x0 as f64 + 1.0, y0 as f64 + 1.0, side as f64 - 2.0, side as f64 - 2.0, 9.5);
        cr.set_source_rgba(1.0, 1.0, 1.0, 0.9);
        let _ = cr.fill();
    }
}

/// 绿色圆底白对勾
fn draw_check(cr: &cairo::Context, w: f64, h: f64) {
    let d = w.min(h);
    let (cx, cy, r) = (w / 2.0, h / 2.0, d / 2.0);
    cr.arc(cx, cy, r, 0.0, std::f64::consts::TAU);
    cr.set_source_rgb(0.149, 0.635, 0.412);
    let _ = cr.fill();
    cr.set_source_rgb(1.0, 1.0, 1.0);
    cr.set_line_width(d * 0.09);
    cr.set_line_cap(cairo::LineCap::Round);
    cr.set_line_join(cairo::LineJoin::Round);
    cr.move_to(cx - r * 0.42, cy + r * 0.02);
    cr.line_to(cx - r * 0.12, cy + r * 0.32);
    cr.line_to(cx + r * 0.44, cy - r * 0.30);
    let _ = cr.stroke();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn modules_parse() {
        assert_eq!(parse_modules(2, "1001"), Some(vec![true, false, false, true]));
        assert_eq!(parse_modules(2, "100"), None, "长度不对");
        assert_eq!(parse_modules(2, "10x1"), None, "只认 0 和 1");
        assert_eq!(parse_modules(0, ""), None);
    }

    #[test]
    fn integer_scale_keeps_quiet_zone() {
        // 常见的 57 格（版本 10）：加两边各 4 格白边共 65 格，240 点里每格 3 点
        assert_eq!(module_px(57, SIDE), 3);
        assert!(module_px(57, SIDE) * (57 + 2 * QUIET) <= SIDE);
        // 21 格（版本 1）：29 格，每格 8 点
        assert_eq!(module_px(21, SIDE), 8);
        // 极端情况至少 1 点
        assert_eq!(module_px(500, SIDE), 1);
        for n in (21..=177).step_by(4) {
            let s = module_px(n, SIDE);
            assert!(s * (n as i32 + 2 * QUIET) <= SIDE || s == 1);
        }
    }

    #[test]
    fn runs_merge_rows() {
        let m = parse_modules(4, concat!("1101", "0000", "1111", "0110")).unwrap();
        assert_eq!(dark_runs(4, &m), vec![(0, 0, 2), (0, 3, 1), (2, 0, 4), (3, 1, 2)]);
    }
}
