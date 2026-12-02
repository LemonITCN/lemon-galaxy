//! 登录向导（模态对话框）：上方两段切换「账号密码 / 扫码登录」，服务器地址两种方式共用。
//!
//! 账号密码：服务器地址、用户名、密码 → 两步验证码 → 首次登录设新密码 → 选系统用户（选 SYSTEM 二次确认）；换服务器确认。
//! 扫码登录：要一张二维码（`LoginQrStart`），每秒问一次进度（`LoginQrStatus`）；手机确认后服务回 `ChooseSystemUser`
//! （带确认的手机名），本机写明是哪个账号、再点「登录」才真正登录（扫码的人不一定是本机的人）。过期、手机上取消、
//! 出错时二维码变淡、盖一层说明和按钮，点了重新获取（不自动刷新）。关掉对话框、切回账号密码、改服务器地址都发 `LoginCancel`。
//!
//! 与 Linux 版 ui/login.rs、WPF 版 Login 同一套流程。

use super::*;
use crate::win::dialog::{Dialog, IDCANCEL_, IDOK_};
use crate::win::qr::{Cover, QrBox, QR_SIDE};

const EN_CHANGE_: u32 = 0x0300;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Step {
    Creds,
    Totp,
    NewPassword,
    SystemUser,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Password,
    Qr,
}

/// 扫码页现在的样子
#[derive(Clone, PartialEq)]
enum QrPhase {
    /// 还没要二维码
    Idle,
    Loading,
    Waiting,
    Scanned(String),
    Expired,
    Rejected,
    /// 出错（错误信息显示在下面）
    Failed,
}

struct Wizard {
    ctx: Rc<Ctx>,
    d: Rc<Dialog>,
    step: Cell<Step>,
    mode: Cell<Mode>,
    busy: Cell<bool>,
    replace_server: Cell<bool>,
    next: Ctl,
    error: Ctl,
    hint: Ctl,
    server: Ctl,
    user: Ctl,
    pass: Ctl,
    totp: Ctl,
    new1: Ctl,
    new2: Ctl,
    sysuser: Ctl,
    seg_pass: Ctl,
    seg_qr: Ctl,
    qr: Rc<QrBox>,
    qr_hint: Ctl,
    qr_phase: RefCell<QrPhase>,
    /// 框里正画着的那张二维码的文字（同一张只更新状态，不重画点阵）
    qr_text: RefCell<String>,
    /// 每要一张新二维码 / 取消一次加一：旧的回复、旧的轮询作废
    qr_gen: Cell<u32>,
    /// 手机确认后：确认的那台手机（选系统用户这一步的说明与按钮文字用）
    approver: RefCell<Option<String>>,
}

pub fn open(ctx: &Rc<Ctx>, username: Option<&str>) {
    let d = Dialog::new(ctx.parent(), tr!("登录账号", "Sign In"), 420, ctx.parent().is_some(), false);
    let p = d.panel.hwnd;
    let lbl = |t: &str| {
        let c = create("STATIC", t, SS_NOPREFIX_ | 0x2 /* SS_RIGHT */, 0, p, None);
        set_tone(c, Tone::Dim);
        c
    };
    // 两段切换（Tab 顺序在最前；紧跟的「服务器」标签带 WS_GROUP 结束这一组单选）
    let seg_pass = segment(p, tr!("账号密码", "Password"), true);
    let seg_qr = segment(p, tr!("扫码登录", "QR Code"), false);
    seg_pass.set_checked(true);
    let server_l = create("STATIC", tr!("服务器", "Server"), SS_NOPREFIX_ | 0x2 /* SS_RIGHT */ | windows::Win32::UI::WindowsAndMessaging::WS_GROUP.0, 0, p, None);
    set_tone(server_l, Tone::Dim);
    let server = edit(p, &ctx.status.borrow().as_ref().map(|s| s.server.clone()).unwrap_or_default(), false);
    server.set_cue(tr!("主机:端口#sha256-指纹", "host:port#sha256-fingerprint"));
    server.set_font(Font::Mono);
    let server_info = info(
        p,
        tr!(
            "在管理后台「服务器信息」页复制完整地址，格式为 主机:端口#sha256-指纹。被控端会固定这个指纹，服务器证书被替换时拒绝连接。一台电脑上的账号必须在同一台服务器上。",
            "Copy the full address from the Server Info page of the admin console (host:port#sha256-fingerprint). The fingerprint is pinned, so a replaced server certificate is rejected. All accounts on this computer must use the same server."
        ),
    );
    let user_l = lbl(tr!("用户名", "Username"));
    let user = edit(p, username.unwrap_or(""), false);
    let pass_l = lbl(tr!("密码", "Password"));
    let pass = edit(p, "", true);
    let qr = QrBox::new(p);
    let qr_hint = center_label(p, "", Font::Normal, Tone::Dim);
    let qr_info = info(
        p,
        tr!(
            "二维码 3 分钟内有效。手机上确认后，还要在这台电脑上点「登录」才会登录：登录后这个账号可以远程控制这台电脑。账号开了两步验证也不用再输验证码。",
            "The QR code is valid for 3 minutes. After the phone confirms, click Sign In on this computer to finish: the account can then control this computer remotely. No two-factor code is needed."
        ),
    );
    let hint = label(p, "");
    let totp_l = lbl(tr!("验证码", "Code"));
    let totp = edit(p, "", false);
    totp.set_limit(8);
    totp.set_font(Font::Mono);
    let new1_l = lbl(tr!("新密码", "New password"));
    let new1 = edit(p, "", true);
    let new1_info = info(
        p,
        tr!(
            "至少 8 位。新密码只在本机参与 OPAQUE 计算，服务器和管理员都无法得知。忘记密码只能请管理员重置，重置后要在每台设备上重新登录。",
            "At least 8 characters. The password only takes part in OPAQUE on this computer, so neither the server nor administrators can learn it. If you forget it, an administrator must reset it and you sign in again on every device."
        ),
    );
    let new2_l = lbl(tr!("再次输入", "Confirm"));
    let new2 = edit(p, "", true);
    let sys_l = lbl(tr!("系统用户", "System user"));
    let sysuser = combo(p, &[]);
    let sys_info = info(
        p,
        tr!(
            "这个账号远程打开的终端、执行的命令、读写的文件都以这个 Windows 账号的身份进行，只有它的权限。以后可以在「账号与权限」里修改。",
            "Remote terminals, commands and file access for this account run as this Windows account, with only its permissions. You can change it later under Accounts."
        ),
    );
    let error = label_tone(p, "", Tone::Error);
    let next = button_id(p, tr!("登录", "Sign In"), IDOK_, true);
    let cancel = button_id(p, tr!("取消", "Cancel"), IDCANCEL_, false);
    let spinner = marquee(p);
    set_width(spinner, px(90));
    next.set_shield(ctx.needs_elevation());
    qr.button.set_shield(ctx.needs_elevation());
    // 两段一样宽
    let seg_w = [seg_pass, seg_qr].iter().map(|c| measure(c.get_font(), &c.text(), 10_000, false).0).max().unwrap_or(0) + px(32);
    let seg_w = seg_w.max(px(110));
    set_width(seg_pass, seg_w);
    set_width(seg_qr, seg_w);

    let w = Rc::new(Wizard {
        ctx: ctx.clone(),
        d: d.clone(),
        step: Cell::new(Step::Creds),
        mode: Cell::new(Mode::Password),
        busy: Cell::new(false),
        replace_server: Cell::new(false),
        next,
        error,
        hint,
        server,
        user,
        pass,
        totp,
        new1,
        new2,
        sysuser,
        seg_pass,
        seg_qr,
        qr: qr.clone(),
        qr_hint,
        qr_phase: RefCell::new(QrPhase::Idle),
        qr_text: RefCell::new(String::new()),
        qr_gen: Cell::new(0),
        approver: RefCell::new(None),
    });
    w.show_qr_phase(QrPhase::Idle);

    let lw = [server_l, user_l, pass_l, totp_l, new1_l, new2_l, sys_l].iter().map(|c| pref(*c).0).max().unwrap_or(px(70)) + px(4);
    let ww = Rc::downgrade(&w);
    d.set_layout(move |f| {
        let Some(w) = ww.upgrade() else { return };
        match w.step.get() {
            Step::Creds => {
                // 两段切换：居中、两段紧挨着
                let (sw, sh) = pref(seg_pass);
                let x = f.x + (f.w - 2 * sw) / 2;
                f.place(seg_pass, x, f.y, sw, sh);
                f.place(seg_qr, x + sw, f.y, sw, sh);
                f.y += sh;
                f.gap(18);
                f.field(server_l, lw, server, Some(server_info));
                match w.mode.get() {
                    Mode::Password => {
                        f.gap(10);
                        f.field(user_l, lw, user, None);
                        f.gap(10);
                        f.field(pass_l, lw, pass, None);
                    }
                    Mode::Qr => {
                        f.gap(16);
                        let s = px(QR_SIDE);
                        f.place(w.qr.ctl, f.x + (f.w - s) / 2, f.y, s, s);
                        f.y += s;
                        f.gap(10);
                        // 下方一行说明，右边「i」
                        let iw = px(16 + 6);
                        let max = f.w - 2 * iw;
                        let (tw, th) = measure(qr_hint.get_font(), &qr_hint.text(), max, true);
                        let tw = tw.min(max);
                        let x = f.x + (f.w - tw) / 2;
                        f.place(qr_hint, x, f.y, tw, th);
                        let first = measure(qr_hint.get_font(), "Ag", 10_000, false).1;
                        f.place(qr_info, x + tw + px(6), f.y + (first - px(16)) / 2, px(16), px(16));
                        f.y += th;
                    }
                }
            }
            Step::Totp => {
                f.text(hint);
                f.gap(14);
                f.field(totp_l, lw, totp, None);
            }
            Step::NewPassword => {
                f.text(hint);
                f.gap(14);
                f.field(new1_l, lw, new1, Some(new1_info));
                f.gap(10);
                f.field(new2_l, lw, new2, None);
            }
            Step::SystemUser => {
                f.text(hint);
                f.gap(14);
                f.field(sys_l, lw, sysuser, Some(sys_info));
            }
        }
        if !error.text().is_empty() {
            f.gap(12);
            f.text(error);
        }
        let left: Vec<Ctl> = if w.busy.get() { vec![spinner] } else { vec![] };
        // 扫码页的操作都在二维码框里（获取、刷新、重试），底部只留「取消」
        if w.step.get() == Step::Creds && w.mode.get() == Mode::Qr {
            f.footer(&[cancel], &left);
        } else {
            f.footer(&[next, cancel], &left);
        }
    });

    let w2 = w.clone();
    on_click(next, move || w2.clone().submit());
    let w2 = w.clone();
    d.on_ok(move || w2.clone().submit());
    let w2 = w.clone();
    on_click(cancel, move || w2.close());
    let w2 = Rc::downgrade(&w);
    d.on_cancel(move || {
        if let Some(w) = w2.upgrade() {
            w.close();
        }
    });
    let w2 = Rc::downgrade(&w);
    on_click(seg_pass, move || {
        if let Some(w) = w2.upgrade() {
            w.set_mode(Mode::Password);
        }
    });
    let w2 = Rc::downgrade(&w);
    on_click(seg_qr, move || {
        if let Some(w) = w2.upgrade() {
            w.set_mode(Mode::Qr);
        }
    });
    let w2 = Rc::downgrade(&w);
    on_click(qr.button, move || {
        if let Some(w) = w2.upgrade() {
            w.qr_start();
        }
    });
    // 扫码时改了服务器地址：这张二维码是旧服务器的，作废
    let w2 = Rc::downgrade(&w);
    on_command(server, move |code| {
        if code != EN_CHANGE_ {
            return;
        }
        if let Some(w) = w2.upgrade() {
            if w.mode.get() == Mode::Qr && *w.qr_phase.borrow() != QrPhase::Idle {
                w.qr_abandon();
                w.show_qr_phase(QrPhase::Idle);
                w.error.set_text("");
                w.d.fit();
            }
        }
    });
    d.show();
    if server.text().is_empty() {
        server.focus();
    } else if user.text().is_empty() {
        user.focus();
    } else {
        pass.focus();
    }
    // 对话框关掉前一直活着：回调（按钮）里持有它
    std::mem::drop(w);
}

impl Wizard {
    fn close(&self) {
        self.qr_gen.set(self.qr_gen.get() + 1);
        self.ctx.client.send(Request::LoginCancel);
        self.d.close();
    }

    fn set_busy(&self, b: bool) {
        self.busy.set(b);
        self.next.enable(!b);
        self.d.panel.relayout();
    }

    fn show_error(&self, m: &str) {
        self.error.set_text(m);
        self.d.fit();
    }

    fn go(&self, s: Step) {
        self.step.set(s);
        self.error.set_text("");
        // 扫码登录确认后这一步才是真正的登录
        let qr_confirm = s == Step::SystemUser && self.approver.borrow().is_some();
        self.next.set_text(match s {
            Step::Creds => tr!("登录", "Sign In"),
            Step::Totp => tr!("验证", "Verify"),
            Step::NewPassword => tr!("设置并登录", "Set and Sign In"),
            Step::SystemUser if qr_confirm => tr!("登录", "Sign In"),
            Step::SystemUser => tr!("完成", "Done"),
        });
        self.d.fit();
        let f = match s {
            Step::Creds if self.mode.get() == Mode::Qr => self.server,
            Step::Creds => self.pass,
            Step::Totp => self.totp,
            Step::NewPassword => self.new1,
            Step::SystemUser => self.sysuser,
        };
        f.focus();
        f.select_all();
    }

    fn set_mode(self: &Rc<Self>, m: Mode) {
        if self.mode.get() == m || self.busy.get() {
            self.seg_pass.set_checked(self.mode.get() == Mode::Password);
            self.seg_qr.set_checked(self.mode.get() == Mode::Qr);
            return;
        }
        self.mode.set(m);
        self.seg_pass.set_checked(m == Mode::Password);
        self.seg_qr.set_checked(m == Mode::Qr);
        self.error.set_text("");
        match m {
            Mode::Password => {
                if *self.qr_phase.borrow() != QrPhase::Idle {
                    self.qr_abandon();
                    self.show_qr_phase(QrPhase::Idle);
                }
                self.d.fit();
                if self.user.text().trim().is_empty() {
                    self.user.focus();
                } else {
                    self.pass.focus();
                }
            }
            Mode::Qr => {
                self.d.fit();
                // 已经有服务器地址就直接要二维码（要管理员授权时等用户点按钮，不一切过来就弹 UAC）
                if !self.server.text().trim().is_empty() && !self.ctx.needs_elevation() {
                    self.qr_start();
                } else {
                    self.server.focus();
                }
            }
        }
    }

    fn submit(self: Rc<Self>) {
        if self.busy.get() || self.d.is_closed() {
            return;
        }
        let req = match self.step.get() {
            Step::Creds if self.mode.get() == Mode::Qr => {
                // 回车：还没有能扫的二维码时去要一张
                if !matches!(*self.qr_phase.borrow(), QrPhase::Loading | QrPhase::Waiting | QrPhase::Scanned(_)) {
                    self.qr_start();
                }
                return;
            }
            Step::Creds | Step::Totp => {
                let totp = (self.step.get() == Step::Totp).then(|| self.totp.text().trim().to_string());
                if self.user.text().trim().is_empty() || self.pass.text().is_empty() {
                    self.show_error(tr!("请填写用户名和密码。", "Enter your username and password."));
                    return;
                }
                Request::Login { server: self.server.text().trim().to_string(), username: self.user.text().trim().to_string(), password: self.pass.text(), totp, replace_server: self.replace_server.get() }
            }
            Step::NewPassword => {
                let (a, b) = (self.new1.text(), self.new2.text());
                if a.chars().count() < 8 {
                    self.show_error(tr!("新密码至少 8 位。", "The new password must be at least 8 characters."));
                    return;
                }
                if a != b {
                    self.show_error(tr!("两次输入不一致。", "The passwords do not match."));
                    return;
                }
                Request::LoginSetPassword { new_password: a }
            }
            Step::SystemUser => {
                let Some(u) = self.sysuser.selected_id() else { return };
                Request::LoginFinish { system_user: u, confirm_root: false }
            }
        };
        self.set_busy(true);
        self.send(req);
    }

    fn send(self: Rc<Self>, req: Request) {
        let me = self.clone();
        let again = req.clone();
        self.ctx.call(req, move |r| {
            if me.d.is_closed() {
                return;
            }
            me.on_reply(again, r);
        });
    }

    fn on_reply(self: Rc<Self>, mut req: Request, r: Response) {
        let owner = Some(self.d.hwnd);
        match r {
            Response::Login { step: LoginStep::NeedTotp } => {
                let name = self.user.text().trim().to_string();
                self.hint.set_text(&crate::i18n::fmt(tr!("{0} 开启了两步验证。输入验证器应用里的 6 位数字。", "{0} uses two-factor authentication. Enter the 6-digit code from your authenticator app."), &[&name]));
                self.go(Step::Totp);
            }
            Response::Login { step: LoginStep::ConfirmServerChange { current_server, accounts } } => {
                if self.confirm_server_change(&current_server, accounts) {
                    self.replace_server.set(true);
                    if let Request::Login { replace_server, .. } = &mut req {
                        *replace_server = true;
                    }
                    self.send(req);
                    return;
                }
            }
            Response::Login { step: LoginStep::NeedNewPassword { username, .. } } => {
                self.hint.set_text(&crate::i18n::fmt(tr!("{0} 是首次登录，需要设置自己的密码。", "This is the first sign-in for {0}. Set your own password."), &[&username]));
                self.go(Step::NewPassword);
            }
            Response::Login { step: LoginStep::ChooseSystemUser { username, display_name, default_user, users, can_choose, approver, .. } } => {
                let mut list = users;
                if !list.iter().any(|u| u.eq_ignore_ascii_case(&default_user)) {
                    list.insert(0, default_user.clone());
                }
                let items: Vec<(&str, &str)> = list.iter().map(|u| (u.as_str(), u.as_str())).collect();
                self.sysuser.set_items(&items);
                if !self.sysuser.select_id(&default_user) {
                    self.sysuser.select_index(0);
                }
                self.sysuser.enable(can_choose);
                set_width(self.sysuser, px(240));
                let who = if display_name.is_empty() { username } else { format!("{display_name}（{username}）") };
                self.hint.set_text(&if let Some(phone) = &approver {
                    // 扫码登录：写明是哪个账号、在哪台手机上确认的，请本机的人再确认一次
                    crate::i18n::fmt(tr!("{0} 已在手机「{1}」上确认。登录后这个账号可以远程控制这台电脑。", "{0} was confirmed on the phone \"{1}\". Once signed in, this account can control this computer remotely."), &[&who, phone])
                } else if can_choose {
                    crate::i18n::fmt(tr!("已验证 {0}。最后选一下：这个账号远程操作这台电脑时以哪个 Windows 账号运行。", "Signed in as {0}. Last step: choose which Windows account this account runs as on this computer."), &[&who])
                } else {
                    crate::i18n::fmt(tr!("已验证 {0}。被控服务以普通用户运行，这个账号远程操作这台电脑时也以 {1} 运行。", "Signed in as {0}. The service runs as a regular user, so this account also runs as {1}."), &[&who, &default_user])
                });
                *self.approver.borrow_mut() = approver;
                self.go(Step::SystemUser);
                // 不能选（下拉框禁用）时焦点放在按钮上
                if !can_choose {
                    self.next.focus();
                }
            }
            Response::Login { step: LoginStep::Done { username, .. } } => {
                self.ctx.toast(&crate::i18n::fmt(tr!("已登录 {0}", "Signed in as {0}"), &[&username]));
                self.d.close();
                return;
            }
            Response::Error { code: ErrorCode::ConfirmRoot, message } if matches!(req, Request::LoginFinish { confirm_root: false, .. }) => {
                if crate::win::dialog::confirm(owner, app_name(), tr!("以 SYSTEM 身份运行？", "Run as SYSTEM?"), &message, tr!("仍然使用 SYSTEM", "Use SYSTEM Anyway"), tr!("取消", "Cancel"), true) {
                    if let Request::LoginFinish { confirm_root, .. } = &mut req {
                        *confirm_root = true;
                    }
                    self.send(req);
                    return;
                }
            }
            Response::Error { code, message } => {
                // 登录已失效：回到第一步；密码错：清掉密码
                if code == ErrorCode::Invalid && !matches!(req, Request::Login { .. }) && (message.contains("重新登录") || message.contains("start again")) {
                    self.back_to_creds();
                }
                if code == ErrorCode::InvalidCredentials {
                    self.pass.set_text("");
                    self.go(Step::Creds);
                }
                self.set_busy(false);
                self.show_error(&message);
                return;
            }
            _ => {}
        }
        self.set_busy(false);
    }

    /// 回到第一步（扫码确认后的会话失效了：二维码也要重新获取）
    fn back_to_creds(&self) {
        if self.approver.borrow_mut().take().is_some() {
            self.show_qr_phase(QrPhase::Idle);
        }
        self.go(Step::Creds);
    }

    fn confirm_server_change(&self, current_server: &str, accounts: u32) -> bool {
        let body = crate::i18n::fmt(
            tr!("这台电脑上已经登录了 {0} 个账号，它们在服务器 {1} 上。换到新服务器会退出这些账号。", "{0} account(s) on server {1} are signed in on this computer. Switching servers signs them out."),
            &[&accounts.to_string(), server_host(current_server)],
        );
        crate::win::dialog::confirm(Some(self.d.hwnd), app_name(), tr!("更换服务器？", "Switch servers?"), &body, tr!("更换并登录", "Switch and Sign In"), tr!("取消", "Cancel"), true)
    }

    // ---------------- 扫码登录 ----------------

    /// 二维码框与下方一行跟着状态变
    fn show_qr_phase(&self, ph: QrPhase) {
        let (cover, line, tone) = match &ph {
            QrPhase::Idle => (
                Cover::Note { text: tr!("填好服务器地址后获取二维码", "Enter the server address, then get a QR code").into(), action: Some(tr!("获取二维码", "Get QR Code").into()) },
                tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").to_string(),
                Tone::Dim,
            ),
            QrPhase::Loading => (Cover::Note { text: tr!("正在获取二维码…", "Getting a QR code…").into(), action: None }, tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").into(), Tone::Dim),
            QrPhase::Waiting => (Cover::None, tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").into(), Tone::Dim),
            QrPhase::Scanned(name) => (Cover::Scanned(tr!("已扫码", "Scanned").into()), crate::i18n::fmt(tr!("{0} 已扫码，请在手机上确认", "{0} scanned the code. Confirm on the phone."), &[name]), Tone::Normal),
            QrPhase::Expired => (
                Cover::Note { text: tr!("二维码已过期", "QR code expired").into(), action: Some(tr!("刷新", "Refresh").into()) },
                tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").into(),
                Tone::Dim,
            ),
            QrPhase::Rejected => (
                Cover::Note { text: tr!("已在手机上取消", "Cancelled on the phone").into(), action: Some(tr!("重新获取", "Get New Code").into()) },
                tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").into(),
                Tone::Dim,
            ),
            QrPhase::Failed => (
                Cover::Note { text: tr!("没能完成扫码登录", "QR sign-in did not complete").into(), action: Some(tr!("重试", "Retry").into()) },
                tr!("用 LemonGalaxy 手机端扫一扫，在手机上确认后登录", "Scan with LemonGalaxy on your phone and confirm there to sign in").into(),
                Tone::Dim,
            ),
        };
        if matches!(ph, QrPhase::Idle | QrPhase::Loading) {
            self.qr.clear_matrix();
            self.qr_text.borrow_mut().clear();
        }
        self.qr.set_cover(cover);
        let relayout = self.qr_hint.text() != line;
        self.qr_hint.set_text(&line);
        set_tone(self.qr_hint, tone);
        *self.qr_phase.borrow_mut() = ph;
        if relayout {
            self.d.panel.relayout();
        }
    }

    /// 作废当前这张二维码（服务那边一起作废票据）
    fn qr_abandon(&self) {
        self.qr_gen.set(self.qr_gen.get() + 1);
        self.ctx.client.send(Request::LoginCancel);
    }

    /// 要一张二维码（再要一次即换一张）
    fn qr_start(self: &Rc<Self>) {
        if self.d.is_closed() || self.mode.get() != Mode::Qr || self.step.get() != Step::Creds || *self.qr_phase.borrow() == QrPhase::Loading {
            return;
        }
        let server = self.server.text().trim().to_string();
        if server.is_empty() {
            self.show_error(tr!("请填写服务器地址。", "Enter the server address."));
            self.server.focus();
            return;
        }
        self.error.set_text("");
        let gen = self.qr_gen.get() + 1;
        self.qr_gen.set(gen);
        self.show_qr_phase(QrPhase::Loading);
        self.d.fit();
        let me = self.clone();
        self.ctx.call(Request::LoginQrStart { server, replace_server: self.replace_server.get() }, move |r| {
            if me.d.is_closed() || me.qr_gen.get() != gen {
                return;
            }
            match r {
                Response::LoginQr { qr } => {
                    me.qr_apply(&qr);
                    me.qr_poll_later(gen);
                }
                Response::Login { step: LoginStep::ConfirmServerChange { current_server, accounts } } => {
                    *me.qr_phase.borrow_mut() = QrPhase::Idle;
                    if me.confirm_server_change(&current_server, accounts) {
                        me.replace_server.set(true);
                        me.qr_start();
                    } else {
                        me.show_qr_phase(QrPhase::Idle);
                    }
                }
                Response::Error { message, .. } => me.qr_fail(&message),
                _ => me.qr_fail(tr!("被控服务的回复看不懂。", "Unexpected reply from the service.")),
            }
        });
    }

    fn qr_fail(&self, message: &str) {
        self.show_qr_phase(QrPhase::Failed);
        self.show_error(message);
    }

    /// 服务报来的二维码与状态
    fn qr_apply(&self, qr: &QrLogin) {
        if !self.qr.has_matrix() || *self.qr_text.borrow() != qr.text {
            *self.qr_text.borrow_mut() = qr.text.clone();
            self.qr.set_matrix(qr.size, &qr.modules);
        }
        let ph = match &qr.state {
            QrStep::Waiting if qr.expires_in == 0 => QrPhase::Expired,
            QrStep::Waiting => QrPhase::Waiting,
            QrStep::Scanned { username, display_name } => QrPhase::Scanned(if display_name.is_empty() { username.clone() } else { display_name.clone() }),
            QrStep::Expired => QrPhase::Expired,
            QrStep::Rejected => QrPhase::Rejected,
            QrStep::Failed { message } => {
                self.qr_fail(message);
                return;
            }
        };
        if *self.qr_phase.borrow() != ph {
            self.show_qr_phase(ph);
        }
    }

    /// 一秒后问一次进度（还在等扫码、等手机确认时）
    fn qr_poll_later(self: &Rc<Self>, gen: u32) {
        if !matches!(*self.qr_phase.borrow(), QrPhase::Waiting | QrPhase::Scanned(_)) {
            return;
        }
        let me = Rc::downgrade(self);
        set_timeout(1000, move || {
            if let Some(me) = me.upgrade() {
                me.qr_poll(gen);
            }
        });
    }

    fn qr_poll(self: &Rc<Self>, gen: u32) {
        if self.d.is_closed() || self.qr_gen.get() != gen || self.mode.get() != Mode::Qr || self.step.get() != Step::Creds {
            return;
        }
        let me = self.clone();
        // 轮询不弹 UAC：授权过期就按出错处理（再点「重试」时会重新授权）
        self.ctx.client.call(Request::LoginQrStatus, move |r| {
            if me.d.is_closed() || me.qr_gen.get() != gen || me.mode.get() != Mode::Qr || me.step.get() != Step::Creds {
                return;
            }
            match r {
                Response::LoginQr { qr } => {
                    me.qr_apply(&qr);
                    me.qr_poll_later(gen);
                }
                // 手机确认了：本机确认这一步（写明账号与手机），再 LoginFinish
                Response::Login { step } => {
                    me.qr_gen.set(gen + 1);
                    me.clone().on_reply(Request::LoginQrStatus, Response::Login { step });
                }
                Response::Error { message, .. } => me.qr_fail(&message),
                _ => me.qr_fail(tr!("被控服务的回复看不懂。", "Unexpected reply from the service.")),
            }
        });
    }
}
