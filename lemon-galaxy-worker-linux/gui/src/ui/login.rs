//! 登录向导。上方切换「账号密码 / 扫码登录」，服务器地址两种方式共用：
//!
//! - 账号密码：用户名、密码 → 两步验证码 → 首次登录设新密码 → 选系统用户（root 二次确认）；
//! - 扫码登录：二维码（每秒问一次进度）→ 手机上确认 → 本机确认页（写明账号与确认的手机，同时选系统用户）→ 登录。
//!   扫码的人不一定是本机的人，所以手机确认后还要本机再点一次「登录」。离开扫码页、关窗口都发 LoginCancel。

use super::*;
use crate::control::*;
use crate::tr;
use gtk::glib;
use gtk::prelude::*;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

#[derive(Clone, Copy, PartialEq, Eq)]
enum Step {
    Creds,
    Totp,
    NewPassword,
    SystemUser,
}

struct Wizard {
    ctx: Rc<Ctx>,
    win: gtk::Window,
    stack: gtk::Stack,
    next: gtk::Button,
    spinner: gtk::Spinner,
    error: gtk::Label,
    step: Cell<Step>,
    server: gtk::Entry,
    /// 「password」或「qr」
    modes: gtk::Stack,
    user: gtk::Entry,
    pass: gtk::Entry,
    qr: Rc<qr::QrPane>,
    totp: gtk::Entry,
    totp_hint: gtk::Label,
    new1: gtk::Entry,
    new2: gtk::Entry,
    newpw_hint: gtk::Label,
    sysuser: gtk::ComboBoxText,
    sysuser_hint: gtk::Label,
    replace_server: Cell<bool>,
    superuser: RefCell<String>,
    busy: Cell<bool>,
    /// 每次要新二维码、放弃二维码都加一：等回复期间变了，回复就作废
    qr_gen: Cell<u64>,
    /// 有一个 LoginQrStart 还没回来
    qr_starting: Cell<bool>,
    /// 服务上可能挂着这个窗口要的二维码（离开扫码页时要 LoginCancel 作废）
    qr_live: Cell<bool>,
    /// 当前的选系统用户页来自扫码登录（按钮叫「登录」）
    via_qr: Cell<bool>,
    /// 还没回来的 LoginCancel 个数：服务端同一连接的请求是并发处理的，新的登录请求要等它们处理完再发，
    /// 免得后发的取消把新建的登录也作废了
    cancels: Rc<Cell<u32>>,
    closed: Cell<bool>,
}

/// 一行：左边标题，中间控件，右边可选「i」。返回标题（对齐用）
fn field(grid: &gtk::Grid, row: i32, title: &str, w: &impl IsA<gtk::Widget>, info: Option<&str>) -> gtk::Label {
    let l = gtk::Label::new(Some(title));
    l.set_xalign(1.0);
    l.style_context().add_class("dim-label");
    grid.attach(&l, 0, row, 1, 1);
    w.set_hexpand(true);
    grid.attach(w, 1, row, 1, 1);
    if let Some(i) = info {
        grid.attach(&info_button(i), 2, row, 1, 1);
    }
    l
}

fn grid() -> gtk::Grid {
    let g = gtk::Grid::new();
    g.set_row_spacing(10);
    g.set_column_spacing(12);
    g
}

fn entry(secret: bool) -> gtk::Entry {
    let e = gtk::Entry::new();
    e.set_activates_default(true);
    if secret {
        e.set_visibility(false);
        e.set_input_purpose(gtk::InputPurpose::Password);
    }
    e
}

pub fn open(ctx: &Rc<Ctx>) {
    let win = gtk::Window::new(gtk::WindowType::Toplevel);
    win.set_modal(true);
    win.set_transient_for(ctx.parent().as_ref());
    win.set_destroy_with_parent(true);
    win.set_default_size(480, -1);
    win.set_resizable(false);
    win.set_type_hint(gtk::gdk::WindowTypeHint::Dialog);
    win.set_position(gtk::WindowPosition::CenterOnParent);
    let header = gtk::HeaderBar::new();
    header.set_title(Some(tr!("登录账号", "Sign In")));
    let cancel = gtk::Button::with_label(tr!("取消", "Cancel"));
    header.pack_start(&cancel);
    let next = gtk::Button::with_label(tr!("登录", "Sign In"));
    next.style_context().add_class("suggested-action");
    next.set_can_default(true);
    header.pack_end(&next);
    let spinner = gtk::Spinner::new();
    header.pack_end(&spinner);
    win.set_titlebar(Some(&header));

    let body = gtk::Box::new(gtk::Orientation::Vertical, 14);
    body.set_margin_top(22);
    body.set_margin_bottom(22);
    body.set_margin_start(24);
    body.set_margin_end(24);
    let stack = gtk::Stack::new();
    stack.set_transition_type(gtk::StackTransitionType::SlideLeft);
    stack.set_vhomogeneous(false);
    stack.set_interpolate_size(true);

    // 第一步：两种方式切换 + 服务器（共用）+ 用户名密码 / 二维码
    let creds = gtk::Box::new(gtk::Orientation::Vertical, 10);
    let modes = gtk::Stack::new();
    modes.set_transition_type(gtk::StackTransitionType::Crossfade);
    modes.set_vhomogeneous(false);
    modes.set_interpolate_size(true);
    let switcher = gtk::StackSwitcher::new();
    switcher.set_stack(Some(&modes));
    switcher.set_halign(gtk::Align::Center);
    switcher.set_margin_bottom(8);
    switcher.style_context().add_class("lg-mode-switcher");
    creds.pack_start(&switcher, false, false, 0);
    // 服务器一行和用户名密码分在两个表格里：标题列、右边「i」列各用一个尺寸组对齐
    let titles = gtk::SizeGroup::new(gtk::SizeGroupMode::Horizontal);
    let tails = gtk::SizeGroup::new(gtk::SizeGroupMode::Horizontal);
    let g = grid();
    let server = entry(false);
    server.set_placeholder_text(Some(tr!("主机:端口#sha256-指纹", "host:port#sha256-fingerprint")));
    if let Some(s) = ctx.status.borrow().as_ref() {
        server.set_text(&s.server);
    }
    titles.add_widget(&field(
        &g,
        0,
        tr!("服务器", "Server"),
        &server,
        Some(tr!(
            "在管理后台「服务器信息」页复制完整地址，格式为 主机:端口#sha256-指纹。被控端会固定这个指纹，服务器证书被替换时拒绝连接。一台电脑上的账号必须在同一台服务器上。",
            "Copy the full address from the Server Info page of the admin console (host:port#sha256-fingerprint). The fingerprint is pinned, so a replaced server certificate is rejected. All accounts on this computer must use the same server."
        )),
    ));
    if let Some(i) = g.child_at(2, 0) {
        tails.add_widget(&i);
    }
    creds.pack_start(&g, false, false, 0);
    let g = grid();
    let user = entry(false);
    titles.add_widget(&field(&g, 0, tr!("用户名", "Username"), &user, None));
    let pass = entry(true);
    titles.add_widget(&field(&g, 1, tr!("密码", "Password"), &pass, None));
    let pad = gtk::Box::new(gtk::Orientation::Horizontal, 0);
    g.attach(&pad, 2, 0, 1, 1);
    tails.add_widget(&pad);
    modes.add_titled(&g, "password", tr!("账号密码", "Password"));
    let qr = qr::QrPane::new();
    qr.root.set_margin_top(10);
    modes.add_titled(&qr.root, "qr", tr!("扫码登录", "QR Code"));
    creds.pack_start(&modes, false, false, 0);
    stack.add_named(&creds, "creds");

    // 两步验证
    let tb = gtk::Box::new(gtk::Orientation::Vertical, 12);
    let totp_hint = wrap_label("", &[]);
    tb.pack_start(&totp_hint, false, false, 0);
    let g = grid();
    let totp = entry(false);
    totp.set_input_purpose(gtk::InputPurpose::Digits);
    totp.set_max_length(8);
    field(&g, 0, tr!("验证码", "Code"), &totp, None);
    tb.pack_start(&g, false, false, 0);
    stack.add_named(&tb, "totp");

    // 首次登录设新密码
    let nb = gtk::Box::new(gtk::Orientation::Vertical, 12);
    let newpw_hint = wrap_label("", &[]);
    nb.pack_start(&newpw_hint, false, false, 0);
    let g = grid();
    let new1 = entry(true);
    field(
        &g,
        0,
        tr!("新密码", "New password"),
        &new1,
        Some(tr!(
            "至少 8 位。新密码只在本机参与 OPAQUE 计算，服务器和管理员都无法得知。忘记密码只能请管理员重置，重置后要在每台设备上重新登录。",
            "At least 8 characters. The password only takes part in OPAQUE on this computer, so neither the server nor administrators can learn it. If you forget it, an administrator must reset it and you sign in again on every device."
        )),
    );
    let new2 = entry(true);
    field(&g, 1, tr!("再次输入", "Confirm"), &new2, None);
    nb.pack_start(&g, false, false, 0);
    stack.add_named(&nb, "newpw");

    // 选系统用户（扫码登录时也是本机确认页）
    let ub = gtk::Box::new(gtk::Orientation::Vertical, 12);
    let sysuser_hint = wrap_label("", &[]);
    ub.pack_start(&sysuser_hint, false, false, 0);
    let g = grid();
    let sysuser = gtk::ComboBoxText::new();
    field(
        &g,
        0,
        tr!("系统用户", "System user"),
        &sysuser,
        Some(tr!(
            "这个账号远程打开的终端、执行的命令、读写的文件都以这个系统用户的身份进行，只有这个用户的权限。以后可以在「账号与权限」里修改。",
            "Remote terminals, commands and file access for this account run as this system user, with only that user's permissions. You can change it later under Accounts."
        )),
    );
    ub.pack_start(&g, false, false, 0);
    stack.add_named(&ub, "sysuser");

    body.pack_start(&stack, false, false, 0);
    let error = wrap_label("", &["lg-small"]);
    error.style_context().add_class("error");
    error.set_no_show_all(true);
    body.pack_start(&error, false, false, 0);
    win.add(&body);

    let w = Rc::new(Wizard {
        ctx: ctx.clone(),
        win: win.clone(),
        stack,
        next: next.clone(),
        spinner,
        error,
        step: Cell::new(Step::Creds),
        server,
        modes,
        user,
        pass,
        qr,
        totp,
        totp_hint,
        new1,
        new2,
        newpw_hint,
        sysuser,
        sysuser_hint,
        replace_server: Cell::new(false),
        superuser: RefCell::new("root".into()),
        busy: Cell::new(false),
        qr_gen: Cell::new(0),
        qr_starting: Cell::new(false),
        qr_live: Cell::new(false),
        via_qr: Cell::new(false),
        cancels: Rc::new(Cell::new(0)),
        closed: Cell::new(false),
    });
    let w2 = w.clone();
    next.connect_clicked(move |_| w2.clone().submit());
    let w2 = w.clone();
    cancel.connect_clicked(move |_| w2.close());
    let w2 = w.clone();
    w.modes.connect_visible_child_name_notify(move |_| w2.clone().mode_changed());
    let w2 = w.clone();
    w.qr.connect_action(move || w2.clone().qr_fetch());
    let w2 = w.clone();
    w.server.connect_changed(move |_| w2.server_changed());
    let w2 = w.clone();
    win.connect_delete_event(move |_, _| {
        w2.shut(true);
        glib::Propagation::Proceed
    });
    win.set_default(Some(&next));
    win.show_all();
    if w.server.text().is_empty() {
        w.server.grab_focus();
    } else {
        w.user.grab_focus();
    }
}

impl Wizard {
    fn close(&self) {
        self.shut(true);
        self.win.close();
    }

    /// 窗口要关了：停掉扫码轮询；没登录完就作废服务上进行到一半的登录（扫码登录已建的会话会退掉）
    fn shut(&self, cancel: bool) {
        if self.closed.replace(true) {
            return;
        }
        self.qr_gen.set(self.qr_gen.get() + 1);
        if cancel {
            self.cancel_login();
        }
    }

    fn cancel_login(&self) {
        self.cancels.set(self.cancels.get() + 1);
        let (c, n) = (self.ctx.clone(), self.cancels.clone());
        spawn(async move {
            let _ = c.client.call(Request::LoginCancel).await;
            n.set(n.get().saturating_sub(1));
        });
    }

    /// 等发出去的 LoginCancel 都处理完
    async fn settle(&self) {
        while self.cancels.get() > 0 {
            glib::timeout_future(std::time::Duration::from_millis(30)).await;
        }
    }

    fn set_busy(&self, b: bool) {
        self.busy.set(b);
        self.next.set_sensitive(!b);
        if b {
            self.spinner.start();
        } else {
            self.spinner.stop();
        }
    }

    fn show_error(&self, m: &str) {
        self.error.set_text(m);
        self.error.set_visible(!m.is_empty());
    }

    fn qr_mode(&self) -> bool {
        self.modes.visible_child_name().as_deref() == Some("qr")
    }

    /// 扫码页的二维码由页内按钮管，标题栏的主按钮只在别的时候显示
    fn update_next(&self) {
        self.next.set_visible(!(self.step.get() == Step::Creds && self.qr_mode()));
    }

    fn go(&self, s: Step) {
        self.step.set(s);
        self.show_error("");
        let (name, button) = match s {
            Step::Creds => ("creds", tr!("登录", "Sign In")),
            Step::Totp => ("totp", tr!("验证", "Verify")),
            Step::NewPassword => ("newpw", tr!("设置并登录", "Set and Sign In")),
            Step::SystemUser if self.via_qr.get() => ("sysuser", tr!("登录", "Sign In")),
            Step::SystemUser => ("sysuser", tr!("完成", "Done")),
        };
        self.stack.set_visible_child_name(name);
        self.next.set_label(button);
        self.update_next();
        match s {
            Step::Creds if self.qr_mode() => {
                // 扫码登录在本机确认时失效了（如被控服务重启）：回到扫码页重新获取
                self.qr_reset();
                self.via_qr.set(false);
            }
            Step::Creds => self.pass.grab_focus(),
            Step::Totp => self.totp.grab_focus(),
            Step::NewPassword => self.new1.grab_focus(),
            Step::SystemUser => self.sysuser.grab_focus(),
        }
    }

    fn submit(self: Rc<Self>) {
        if self.busy.get() {
            return;
        }
        // 扫码页上在服务器一栏按回车：要二维码（已经有能扫的就不换）
        if self.step.get() == Step::Creds && self.qr_mode() {
            if !matches!(self.qr.kind(), qr::Kind::Loading | qr::Kind::Waiting | qr::Kind::Scanned) {
                self.qr_fetch();
            }
            return;
        }
        let req = match self.step.get() {
            Step::Creds | Step::Totp => {
                let totp = (self.step.get() == Step::Totp).then(|| self.totp.text().to_string());
                if self.user.text().trim().is_empty() || self.pass.text().is_empty() {
                    self.show_error(tr!("请填写用户名和密码。", "Enter your username and password."));
                    return;
                }
                Request::Login { server: self.server.text().trim().to_string(), username: self.user.text().trim().to_string(), password: self.pass.text().to_string(), totp, replace_server: self.replace_server.get() }
            }
            Step::NewPassword => {
                let (a, b) = (self.new1.text().to_string(), self.new2.text().to_string());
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
                let Some(u) = self.sysuser.active_text() else { return };
                Request::LoginFinish { system_user: u.to_string(), confirm_root: false }
            }
        };
        spawn(async move { self.send(req).await });
    }

    /// 换服务器会退出本机已有账号：问一下，同意了以后的请求都带 replace_server
    async fn confirm_server_change(&self, current_server: &str, accounts: u32) -> bool {
        let body = if crate::i18n::zh() {
            format!("这台电脑上已经登录了 {accounts} 个账号，它们在服务器 {current_server} 上。换到新服务器会退出这些账号。")
        } else {
            format!("{accounts} account(s) on server {current_server} are signed in on this computer. Switching servers signs them out.")
        };
        let ok = confirm(Some(self.win.clone()), tr!("更换服务器？", "Switch servers?"), &body, tr!("更换并登录", "Switch and Sign In"), true).await;
        if ok {
            self.replace_server.set(true);
        }
        ok
    }

    /// 已验证账号（密码登录）或手机已确认（扫码登录）：选系统用户 / 本机确认
    #[allow(clippy::too_many_arguments)]
    fn choose_user(&self, username: String, display_name: String, default_user: String, users: Vec<String>, can_choose: bool, superuser: String, approver: Option<String>) {
        self.sysuser.remove_all();
        for u in &users {
            self.sysuser.append(Some(u), u);
        }
        self.sysuser.set_active_id(Some(&default_user));
        if self.sysuser.active().is_none() {
            self.sysuser.set_active(Some(0));
        }
        self.sysuser.set_sensitive(can_choose);
        *self.superuser.borrow_mut() = superuser;
        let zh = crate::i18n::zh();
        let who = match (display_name.is_empty(), zh) {
            (true, _) => username,
            (false, true) => format!("{display_name}（{username}）"),
            (false, false) => format!("{display_name} ({username})"),
        };
        // 全角括号后面直接接中文，不留空格
        let gap = if display_name.is_empty() { " " } else { "" };
        let text = match (approver, zh, can_choose) {
            (Some(phone), true, _) => format!("{who}{gap}已在手机「{phone}」上确认。登录后这个账号可以远程控制这台电脑。"),
            (Some(phone), false, _) => format!("{who} confirmed on the phone \u{201c}{phone}\u{201d}. Once signed in, this account can control this computer remotely."),
            (None, true, true) => format!("已验证 {who}。最后选一下：这个账号远程操作这台电脑时以哪个系统用户运行。"),
            (None, true, false) => format!("已验证 {who}。被控服务以普通用户运行，这个账号远程操作这台电脑时也以 {default_user} 运行。"),
            (None, false, true) => format!("Signed in as {who}. Last step: choose which system user this account runs as on this computer."),
            (None, false, false) => format!("Signed in as {who}. The service runs as a regular user, so this account also runs as {default_user}."),
        };
        self.sysuser_hint.set_text(&text);
        self.go(Step::SystemUser);
    }

    async fn send(self: Rc<Self>, req: Request) {
        self.set_busy(true);
        self.settle().await;
        let mut req = req;
        loop {
            let r = self.ctx.client.call(req.clone()).await;
            match r {
                Response::Login { step: LoginStep::NeedTotp } => {
                    let name = self.user.text().to_string();
                    self.totp_hint.set_text(&if crate::i18n::zh() { format!("{name} 开启了两步验证。输入验证器应用里的 6 位数字。") } else { format!("{name} uses two-factor authentication. Enter the 6-digit code from your authenticator app.") });
                    self.go(Step::Totp);
                }
                Response::Login { step: LoginStep::ConfirmServerChange { current_server, accounts } } => {
                    if self.confirm_server_change(&current_server, accounts).await {
                        if let Request::Login { replace_server, .. } = &mut req {
                            *replace_server = true;
                        }
                        continue;
                    }
                }
                Response::Login { step: LoginStep::NeedNewPassword { username, .. } } => {
                    self.newpw_hint.set_text(&if crate::i18n::zh() { format!("{username} 是首次登录，需要设置自己的密码。") } else { format!("This is the first sign-in for {username}. Set your own password.") });
                    self.go(Step::NewPassword);
                }
                Response::Login { step: LoginStep::ChooseSystemUser { username, display_name, default_user, users, can_choose, superuser, approver } } => {
                    self.via_qr.set(false);
                    self.choose_user(username, display_name, default_user, users, can_choose, superuser, approver);
                }
                Response::Login { step: LoginStep::Done { username, .. } } => {
                    self.set_busy(false);
                    self.ctx.toast(&if crate::i18n::zh() { format!("已登录 {username}") } else { format!("Signed in as {username}") });
                    // 登录完成，服务上已经没有进行到一半的登录：关窗口不用再发 LoginCancel
                    self.shut(false);
                    self.win.close();
                    return;
                }
                Response::Error { code: ErrorCode::ConfirmRoot, message } => {
                    if confirm(Some(self.win.clone()), tr!("以 root 身份运行？", "Run as root?"), &message, tr!("仍然使用 root", "Use root Anyway"), true).await {
                        if let Request::LoginFinish { confirm_root, .. } = &mut req {
                            *confirm_root = true;
                        }
                        continue;
                    }
                }
                Response::Error { code, message } => {
                    // 登录已失效：回到第一步
                    if code == ErrorCode::Invalid && matches!(req, Request::LoginFinish { .. } | Request::LoginSetPassword { .. }) && self.step.get() != Step::Creds && message.contains(tr!("重新登录", "start again")) {
                        self.go(Step::Creds);
                    }
                    if code == ErrorCode::InvalidCredentials {
                        self.go(Step::Creds);
                        self.pass.set_text("");
                    }
                    self.show_error(&message);
                }
                _ => {}
            }
            break;
        }
        self.set_busy(false);
    }

    // ---------------- 扫码登录 ----------------

    fn mode_changed(self: Rc<Self>) {
        if self.step.get() != Step::Creds {
            return;
        }
        self.show_error("");
        self.update_next();
        if self.qr_mode() {
            if self.server.text().trim().is_empty() {
                self.qr_reset();
                self.server.grab_focus();
            } else {
                self.qr_fetch();
            }
        } else {
            self.qr_reset();
            if self.user.text().trim().is_empty() {
                self.user.grab_focus();
            } else {
                self.pass.grab_focus();
            }
        }
    }

    /// 服务器地址改了：已有的二维码是旧服务器的，作废，等用户再点「获取二维码」
    fn server_changed(&self) {
        if self.step.get() == Step::Creds && self.qr_mode() {
            self.qr_reset();
        }
    }

    /// 放弃当前二维码（服务上的一并作废），回到「获取二维码」
    fn qr_reset(&self) {
        self.qr_gen.set(self.qr_gen.get() + 1);
        if self.qr_live.replace(false) {
            self.cancel_login();
        }
        self.qr.show(qr::View::Idle);
    }

    /// 要一张新二维码（第一次、刷新、重新获取、重试都走这里）
    fn qr_fetch(self: Rc<Self>) {
        if self.closed.get() {
            return;
        }
        if self.server.text().trim().is_empty() {
            self.qr_reset();
            self.qr.set_hint(tr!("请先填写服务器地址。", "Enter the server address first."), true);
            self.server.grab_focus();
            return;
        }
        self.show_error("");
        self.qr_gen.set(self.qr_gen.get() + 1);
        self.qr.show(qr::View::Loading);
        // 上一个还没回来：等它回来发现过时了，会按最新的地址再要一张（不并发要，免得服务上留下的不是显示的这张）
        if !self.qr_starting.get() {
            spawn(self.qr_start());
        }
    }

    /// 还想要二维码吗（在扫码页、正在等二维码）
    fn qr_wanted(&self) -> bool {
        !self.closed.get() && self.step.get() == Step::Creds && self.qr_mode() && self.qr.kind() == qr::Kind::Loading
    }

    async fn qr_start(self: Rc<Self>) {
        self.qr_starting.set(true);
        let mut gen = self.qr_gen.get();
        loop {
            self.settle().await;
            if self.qr_gen.get() != gen && !self.qr_wanted() {
                break;
            }
            gen = self.qr_gen.get();
            let server = self.server.text().trim().to_string();
            let r = self.ctx.client.call(Request::LoginQrStart { server, replace_server: self.replace_server.get() }).await;
            if matches!(r, Response::LoginQr { .. }) {
                self.qr_live.set(true);
            }
            if self.qr_gen.get() != gen {
                // 等回复期间又要了一张：按最新的再要（服务上的新二维码替换旧的）
                if self.qr_wanted() {
                    gen = self.qr_gen.get();
                    continue;
                }
                // 已经不要了（离开扫码页、改了服务器、关了窗口）：作废服务上刚建的。密码登录正在进行时别打断它
                if self.qr_live.get() && !self.busy.get() {
                    self.qr_live.set(false);
                    self.cancel_login();
                }
                break;
            }
            match r {
                Response::LoginQr { qr } => {
                    if self.qr_apply(&qr) {
                        spawn(self.clone().qr_poll(gen));
                    }
                }
                Response::Login { step: LoginStep::ConfirmServerChange { current_server, accounts } } => {
                    if self.confirm_server_change(&current_server, accounts).await {
                        if self.qr_gen.get() == gen || self.qr_wanted() {
                            gen = self.qr_gen.get();
                            continue;
                        }
                    } else if self.qr_gen.get() == gen {
                        self.qr.show(qr::View::Idle);
                    }
                }
                Response::Error { message, .. } => self.qr.show(qr::View::Failed { title: tr!("二维码获取失败", "Couldn't get a QR code"), message: &message }),
                _ => self.qr.show(qr::View::Failed { title: tr!("二维码获取失败", "Couldn't get a QR code"), message: tr!("被控服务的回复看不懂，请更新 LemonGalaxy。", "Unexpected reply from the service. Please update LemonGalaxy.") }),
            }
            break;
        }
        self.qr_starting.set(false);
        // 等回复期间（如确认换服务器时）又要了一张、还没发出去
        if self.qr_wanted() {
            spawn(self.qr_start());
        }
    }

    /// 按服务给的二维码与状态更新界面；返回还要不要接着问
    fn qr_apply(&self, q: &QrLogin) -> bool {
        if !self.qr.set_code(q.size, &q.modules) {
            self.qr.show(qr::View::Failed { title: tr!("二维码获取失败", "Couldn't get a QR code"), message: tr!("被控服务给的二维码不完整。", "The service returned an incomplete QR code.") });
            return false;
        }
        match &q.state {
            // 到时间了服务器还没来得及说过期：按过期显示，不再问
            QrStep::Waiting if q.expires_in == 0 => {
                self.qr.show(qr::View::Expired);
                false
            }
            QrStep::Waiting => {
                self.qr.show(qr::View::Waiting);
                true
            }
            QrStep::Scanned { username, display_name } => {
                self.qr.show(qr::View::Scanned(if display_name.is_empty() { username.as_str() } else { display_name.as_str() }));
                true
            }
            QrStep::Expired => {
                self.qr.show(qr::View::Expired);
                false
            }
            QrStep::Rejected => {
                self.qr.show(qr::View::Rejected);
                false
            }
            QrStep::Failed { message } => {
                self.qr.show(qr::View::Failed { title: tr!("扫码登录失败", "QR sign-in failed"), message });
                false
            }
        }
    }

    /// 每秒问一次进度，直到手机确认（进本机确认页）、过期、取消、失败，或这张二维码已经不要了
    async fn qr_poll(self: Rc<Self>, gen: u64) {
        loop {
            glib::timeout_future_seconds(1).await;
            if self.closed.get() || self.qr_gen.get() != gen {
                return;
            }
            let r = self.ctx.client.call(Request::LoginQrStatus).await;
            if self.closed.get() || self.qr_gen.get() != gen {
                return;
            }
            match r {
                Response::LoginQr { qr } => {
                    if !self.qr_apply(&qr) {
                        return;
                    }
                }
                Response::Login { step: LoginStep::ChooseSystemUser { username, display_name, default_user, users, can_choose, superuser, approver } } => {
                    // 服务上已建好会话、等本机确认：之后不同意就 LoginCancel（关窗口、点取消都会发）
                    self.qr_live.set(false);
                    self.via_qr.set(true);
                    let approver = Some(approver.filter(|a| !a.is_empty()).unwrap_or_else(|| tr!("未命名手机", "Unnamed phone").to_string()));
                    self.choose_user(username, display_name, default_user, users, can_choose, superuser, approver);
                    return;
                }
                Response::Error { message, .. } => {
                    self.qr.show(qr::View::Failed { title: tr!("扫码登录失败", "QR sign-in failed"), message: &message });
                    return;
                }
                _ => {}
            }
        }
    }
}
