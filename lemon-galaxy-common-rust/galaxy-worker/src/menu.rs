//! 交互菜单：在终端里不带任何参数运行 lemon-galaxy-worker 时出现，一项一项选，不用记命令
//! （树莓派、香橙派这类无头 Linux 上 SSH 进去设置）。
//!
//! - 只在标准输入输出都是终端时出现；脚本、管道里不带参数照旧显示状态，带任何参数照旧执行命令。
//! - 每一项都调用同名子命令（子进程，输出与命令行一致），菜单本身不改任何设置。
//! - 不是 root / 管理员时设置的是当前用户自己的数据目录与用户服务；要管系统服务可用 sudo
//!   （Windows：以管理员身份）重新打开菜单。
//! - 文字跟随命令行的语言（[`crate::zh`]）。

use crate::{is_admin, onoff, t, WorkerOs, VERSION};
use galaxy_host::accounts::HostState;
use galaxy_tui::{self as tui, bold, dim, green, red, yellow, Item, Quit, Tui};
use std::path::Path;
use std::process::Command;
use std::sync::Arc;

macro_rules! tf {
    ($zh:literal, $en:literal $(, $a:expr)* $(,)?) => {
        if $crate::zh() { format!($zh $(, $a)*) } else { format!($en $(, $a)*) }
    };
}

/// 是否进菜单：标准输入输出都是终端。
pub fn available() -> bool {
    use std::io::IsTerminal;
    std::io::stdin().is_terminal() && std::io::stdout().is_terminal()
}

/// 运行菜单，返回进程退出码。
pub fn run(os: Arc<dyn WorkerOs>, dir: &Path) -> i32 {
    let m = Menu {
        t: Tui {
            keys_help: t!("↑↓ 选择 · 回车确认 · 数字直达 · Esc 返回", "Up/Down select · Enter confirm · number jumps · Esc back").into(),
            keys_help_top: t!("↑↓ 选择 · 回车确认 · 数字直达 · q 退出", "Up/Down select · Enter confirm · number jumps · q quit").into(),
            input_help: t!("回车确认 · Esc 取消", "Enter confirm · Esc cancel").into(),
            pause_text: t!("按回车返回菜单", "Press Enter to go back").into(),
            yes: t!("是", "Yes").into(),
            no: t!("否", "No").into(),
            plain_prompt: t!("输入编号回车（直接回车返回）：", "Enter a number (empty to go back): ").into(),
        },
        os,
        dir,
    };
    println!();
    println!("{}", bold(&format!("LemonGalaxy worker {VERSION}")));
    match m.main_menu() {
        Ok(()) => 0,
        Err(e) if tui::is_quit(&e) => 0,
        Err(e) => {
            eprintln!("{e:#}");
            1
        }
    }
}

struct Menu<'a> {
    t: Tui,
    os: Arc<dyn WorkerOs>,
    dir: &'a Path,
}

// ---------------- 状态 ----------------

/// 系统服务（Linux：systemd 单元 lemon-galaxy-worker，不是 root 时看用户服务；Windows：系统服务）
struct Svc {
    /// None = 查不了（没有 systemd 等）
    installed: Option<bool>,
    /// 开机自启；None = 不知道
    autostart: Option<bool>,
    /// 服务管理器说正在运行
    active: bool,
}

const UNIT: &str = "lemon-galaxy-worker";

fn service_state(os: &dyn WorkerOs) -> Svc {
    // Windows：服务启动类型
    if let Some(s) = os.service_autostart() {
        return Svc { installed: Some(s.is_some()), autostart: s, active: false };
    }
    if !cfg!(target_os = "linux") || !Path::new("/run/systemd/system").exists() {
        return Svc { installed: None, autostart: None, active: false };
    }
    let systemctl = |args: &[&str]| -> String {
        let mut c = Command::new("systemctl");
        if !galaxy_host::sysuser::is_root() {
            c.arg("--user");
        }
        c.args(args).stdin(std::process::Stdio::null()).stderr(std::process::Stdio::null());
        c.output().map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string()).unwrap_or_default()
    };
    let enabled = systemctl(&["is-enabled", UNIT]);
    let (installed, autostart) = match enabled.as_str() {
        "enabled" | "enabled-runtime" | "alias" | "linked" | "linked-runtime" => (true, Some(true)),
        "disabled" | "indirect" => (true, Some(false)),
        "static" | "generated" | "transient" => (true, None),
        _ => (false, None),
    };
    let active = installed && systemctl(&["is-active", UNIT]) == "active";
    Svc { installed: Some(installed), autostart, active }
}

struct Snap {
    st: HostState,
    svc: Svc,
    /// 被控服务写的状态（30 秒内更新过才算在运行）
    live: Option<galaxy_host::HostStatus>,
}

impl Snap {
    fn load(os: &dyn WorkerOs, dir: &Path) -> Snap {
        let st = HostState::load(&dir.join("host.json"));
        let p = dir.join("status.json");
        let fresh = std::fs::metadata(&p).and_then(|m| m.modified()).map(|t| t.elapsed().map(|e| e.as_secs() < 30).unwrap_or(false)).unwrap_or(false);
        let live = if fresh { std::fs::read(&p).ok().and_then(|b| serde_json::from_slice(&b).ok()) } else { None };
        Snap { st, svc: service_state(os), live }
    }

    fn logged_in(&self) -> bool {
        !self.st.accounts.is_empty()
    }

    fn installed(&self) -> bool {
        self.svc.installed == Some(true)
    }

    fn service_text(&self) -> String {
        let running = match &self.live {
            Some(s) if s.online => Some(t!("运行中，已连上服务器", "running, connected")),
            Some(_) => Some(t!("运行中，正在连接服务器", "running, connecting")),
            None if self.svc.active => Some(t!("运行中", "running")),
            None => None,
        };
        let mut s = match (self.svc.installed, running) {
            (Some(false), Some(r)) => format!("{} {}   {}", dim("○"), t!("未安装", "not installed"), dim(&tf!("（前台{r}）", "(foreground: {r})"))),
            (Some(false), None) => format!("{} {}", dim("○"), t!("未安装", "not installed")),
            (_, Some(r)) => format!("{} {r}", green("●")),
            (Some(true), None) => format!("{} {}", red("●"), t!("已安装，未运行", "installed, not running")),
            (None, None) => format!("{} {}", dim("○"), t!("未运行", "not running")),
        };
        match self.svc.autostart {
            Some(true) => s.push_str(&dim(t!(" · 开机自启", " · starts at boot"))),
            Some(false) => s.push_str(&dim(t!(" · 开机不自启", " · not started at boot"))),
            None if self.svc.installed.is_none() && cfg!(target_os = "linux") => s.push_str(&dim(t!(" · 没有检测到 systemd", " · systemd not found"))),
            None => {}
        }
        s
    }

    fn summary(&self, dir: &Path) -> String {
        let mut rows: Vec<(String, String)> = Vec::new();
        if self.logged_in() {
            let names: Vec<String> = self
                .st
                .accounts
                .iter()
                .map(|a| {
                    let mut n = if a.display_name.is_empty() || a.display_name == a.username { a.username.clone() } else { format!("{} ({})", a.username, a.display_name) };
                    if a.status == galaxy_host::AccountStatus::NeedsRelogin {
                        n.push_str(&yellow(t!(" 需要重新登录", " needs re-login")));
                    }
                    n
                })
                .collect();
            rows.push((t!("账号", "Account").into(), names.join(t!("、", ", "))));
            // 地址里 # 后面是证书指纹，太长，只显示主机与端口
            let host = self.st.server.split('#').next().unwrap_or_default().to_string();
            rows.push((t!("服务器", "Server").into(), host));
        } else {
            rows.push((t!("账号", "Account").into(), yellow(t!("未登录", "not signed in"))));
        }
        rows.push((t!("服务", "Service").into(), self.service_text()));
        rows.push((t!("远程", "Remote access").into(), if self.st.remote_enabled { t!("允许", "enabled").to_string() } else { yellow(t!("已禁止", "disabled")) }));
        rows.push((t!("数据目录", "Data dir").into(), dir.display().to_string()));
        let w = rows.iter().map(|(k, _)| tui::display_width(k)).max().unwrap_or(0);
        let mut out: Vec<String> = rows.iter().map(|(k, v)| format!("  {}  {v}", dim(&pad(k, w)))).collect();
        if !is_admin() {
            out.push(format!("  {}", yellow(&elevate_note())));
        }
        out.join("\n")
    }
}

fn pad(s: &str, w: usize) -> String {
    format!("{s}{}", " ".repeat(w.saturating_sub(tui::display_width(s))))
}

fn headless_text(v: &str) -> String {
    match galaxy_host::accounts::parse_headless_display(v) {
        Some((w, h, hz)) => format!("{w}x{h}@{hz}"),
        None => t!("关", "off").to_string(),
    }
}

fn elevate_note() -> String {
    if cfg!(windows) {
        t!("当前不是管理员：设置的是你自己的数据目录；管理系统服务需要「以管理员身份重新打开」", "Not elevated: these are your own settings; managing the system service needs \"Reopen as administrator\"").into()
    } else {
        t!("当前不是 root：设置的是你自己的数据目录与用户服务；装开机即运行的系统服务需要 sudo", "Not root: these are your own settings and user service; the system service needs sudo").into()
    }
}

fn elevate_label() -> String {
    if cfg!(windows) {
        t!("以管理员身份重新打开菜单", "Reopen as administrator").into()
    } else {
        t!("用 sudo 重新打开菜单", "Reopen with sudo").into()
    }
}

// ---------------- 菜单 ----------------

impl Menu<'_> {
    fn main_menu(&self) -> anyhow::Result<()> {
        let mut sel = 0;
        loop {
            let s = Snap::load(self.os.as_ref(), self.dir);
            let mut items = Vec::new();
            if s.logged_in() {
                let names: Vec<&str> = s.st.accounts.iter().map(|a| a.username.as_str()).collect();
                items.push(Item::new("logout", t!("退出登录", "Sign out"), names.join(", ")));
            } else {
                items.push(Item::new("login", t!("登录", "Sign in"), t!("账号密码，或用手机扫码", "username and password, or scan a QR code")));
            }
            if s.installed() {
                items.push(Item::new("uninstall", t!("卸载服务", "Remove the service"), t!("停止并取消开机启动", "stop it and no longer start at boot")));
            } else {
                items.push(Item::new("install", t!("装成系统服务（开机启动）", "Install as a service (start at boot)"), ""));
            }
            if s.st.remote_enabled {
                items.push(Item::new("disable", t!("停用远程", "Disable remote access"), t!("现有连接会被断开", "active connections are closed")));
            } else {
                items.push(Item::new("enable", t!("启用远程", "Enable remote access"), t!("当前已禁止", "currently disabled")));
            }
            items.push(Item::new("auto-update", t!("自动更新", "Auto update"), onoff(s.st.auto_update)));
            items.push(Item::new("lock-on-end", t!("远程结束后锁屏", "Lock when remote ends"), onoff(s.st.lock_on_end)));
            items.push(Item::new("headless", t!("无头虚拟显示分辨率", "Headless display resolution"), headless_text(&s.st.headless_display)));
            items.push(Item::new("update", t!("检查更新", "Check for updates"), tf!("当前版本 {}", "current {}", VERSION)));
            items.push(Item::new("events", t!("查看最近事件", "Recent events"), t!("本机远程操作日志", "local remote-operation log")));
            items.push(Item::new("version", t!("版本", "Version"), VERSION));
            if !is_admin() {
                items.push(Item::new("elevate", elevate_label(), ""));
            }
            items.push(Item::new("quit", t!("退出", "Quit"), ""));
            let title = format!("\n{}\n\n{}", s.summary(self.dir), bold(t!("要做什么？", "What would you like to do?")));
            let Some(k) = self.t.choose(&title, &items, sel, true)? else { return Ok(()) };
            sel = items.iter().position(|i| i.key == k).unwrap_or(0);
            let r = match k.as_str() {
                "quit" => return Ok(()),
                "login" => self.run_self(&["login"], true),
                "logout" => self.logout(&s),
                "install" => self.install(),
                "uninstall" => self.uninstall(),
                "enable" => self.run_self(&["enable"], false),
                "disable" => self.run_self(&["disable"], false),
                "auto-update" => self.run_self(&["auto-update", if s.st.auto_update { "off" } else { "on" }], false),
                "lock-on-end" => self.run_self(&["lock-on-end", if s.st.lock_on_end { "off" } else { "on" }], false),
                "headless" => self.headless(&s),
                "update" => self.update(),
                "events" => self.run_self(&["events"], true),
                "version" => self.run_self(&["version"], true),
                "elevate" => Err(self.elevate()),
                _ => Ok(()),
            };
            self.after(r)?;
        }
    }

    /// 操作结束：Ctrl+C 往上传，其他错误显示出来等用户看完。
    fn after(&self, r: anyhow::Result<()>) -> anyhow::Result<()> {
        match r {
            Ok(()) => Ok(()),
            Err(e) if tui::is_quit(&e) => Err(e),
            Err(e) => {
                println!("{}", red(&tf!("  出错：{e:#}", "  Error: {e:#}")));
                self.t.pause()
            }
        }
    }

    /// 运行自己的子命令（输出直接显示）。pause 为真时结束后等用户按回车。
    fn run_self(&self, args: &[&str], pause: bool) -> anyhow::Result<()> {
        let exe = std::env::current_exe()?;
        let shown: Vec<String> = std::iter::once("lemon-galaxy-worker".to_string()).chain(args.iter().map(|a| shell_quote(a))).collect();
        println!("{}", dim(&format!("  $ {}", shown.join(" "))));
        let mut cmd = Command::new(&exe);
        cmd.args(args);
        match tui::run_child(&mut cmd) {
            Ok(st) if st.success() => {}
            // Ctrl+C 结束了子进程
            Ok(st) if st.code().is_none() => println!("\n{}", dim(t!("  已中断", "  Interrupted"))),
            Ok(st) => println!("{}", red(&tf!("  命令没有成功（退出码 {}）", "  Command failed (exit code {})", st.code().unwrap_or(-1)))),
            Err(e) => return Err(e.into()),
        }
        if pause {
            self.t.pause()?;
        }
        Ok(())
    }

    fn logout(&self, s: &Snap) -> anyhow::Result<()> {
        let name = if s.st.accounts.len() == 1 {
            s.st.accounts[0].username.clone()
        } else {
            let items: Vec<Item> = s.st.accounts.iter().map(|a| Item::new(a.username.clone(), a.username.clone(), a.display_name.clone())).collect();
            let Some(k) = self.t.choose(&bold(t!("退出哪个账号？", "Sign out which account?")), &items, 0, false)? else { return Ok(()) };
            k
        };
        if !self.t.confirm(&tf!("退出账号 {name}？退出后这个账号就连不了本机了。", "Sign out {name}? That account can no longer reach this machine.", ))? {
            return Ok(());
        }
        self.run_self(&["logout", &name], true)
    }

    fn install(&self) -> anyhow::Result<()> {
        if !is_admin() {
            if cfg!(windows) {
                return self.need_admin();
            }
            // Linux 普通用户：install-service 装成用户服务（用户登录时才运行）；开机即运行要 root
            println!("{}", yellow(t!("  当前不是 root：只能装成你自己的用户服务，你登录着才运行。", "  Not root: this installs a user service that only runs while you are logged in.")));
            let items = [
                Item::new("elevate", elevate_label(), t!("装开机即运行的系统服务", "for a system service that starts at boot")),
                Item::new("user", t!("装成用户服务", "Install a user service"), ""),
            ];
            match self.t.choose(&bold(t!("怎么装？", "How to install?")), &items, 0, false)?.as_deref() {
                Some("elevate") => return Err(self.elevate()),
                Some("user") => {}
                _ => return Ok(()),
            }
        } else if !self.t.confirm(t!("装成系统服务并启动？以后开机自动运行。", "Install the service and start it? It will start at boot."))? {
            return Ok(());
        }
        self.run_self(&["install-service"], true)
    }

    fn uninstall(&self) -> anyhow::Result<()> {
        if !is_admin() && cfg!(windows) {
            return self.need_admin();
        }
        if !self.t.confirm(t!("卸载服务？卸载后本机不再接受远程，直到重新安装或前台运行。", "Remove the service? This machine stops accepting remote connections until it is installed again."))? {
            return Ok(());
        }
        self.run_self(&["uninstall-service"], true)
    }

    fn headless(&self, s: &Snap) -> anyhow::Result<()> {
        let cur = if s.st.headless_display.is_empty() { "default".to_string() } else { s.st.headless_display.clone() };
        let hint = t!(
            "本机没有亮着的显示器时自动加的虚拟屏（需要虚拟屏驱动）。填 宽x高[@刷新率]（如 2560x1440@60）、off 关闭、default 恢复默认 1920x1080@60",
            "Virtual display added when no monitor is on (needs the driver). Enter WxH[@Hz] (e.g. 2560x1440@60), off, or default (1920x1080@60)"
        );
        let Some(v) = self.t.input(t!("分辨率", "Resolution"), &cur, hint, false)? else { return Ok(()) };
        if v.is_empty() || v == cur {
            return Ok(());
        }
        self.run_self(&["headless-display", &v], false)
    }

    fn update(&self) -> anyhow::Result<()> {
        println!("{}", dim(t!("  正在检查……", "  Checking...")));
        let rt = tokio::runtime::Builder::new_multi_thread().enable_all().build()?;
        let r = rt.block_on(crate::check_update(self.os.as_ref(), self.dir));
        drop(rt);
        match r {
            Ok(Some(i)) => {
                println!("  {} {}（{} {VERSION}）", t!("有新版本", "New version"), bold(&i.version), t!("当前", "current"));
                if self.t.confirm(t!("现在下载并安装？（发布签名校验通过才装）", "Download and install it now? (signature verified)"))? {
                    return self.run_self(&["update"], true);
                }
                Ok(())
            }
            Ok(None) => {
                println!("  {} {VERSION}", t!("已是最新版本", "Up to date:"));
                self.t.pause()
            }
            Err(e) => {
                println!("{}", red(&format!("  {e}")));
                self.t.pause()
            }
        }
    }

    /// Windows 上不是管理员：提示以管理员身份重新打开菜单。
    fn need_admin(&self) -> anyhow::Result<()> {
        println!("{}", yellow(t!("  这个操作需要管理员权限。", "  This needs administrator rights.")));
        if self.t.confirm(&tf!("{}？", "{}?", elevate_label()))? {
            return Err(self.elevate());
        }
        Ok(())
    }

    /// 以管理员身份在新窗口重新打开菜单。返回 Quit，让当前菜单退出。
    #[cfg(windows)]
    fn elevate(&self) -> anyhow::Error {
        let r = std::env::current_exe().map_err(anyhow::Error::from).and_then(|exe| shell_execute_runas(&exe));
        match r {
            Ok(()) => {
                println!("{}", dim(t!("  已在新窗口以管理员身份打开菜单。", "  Opened the menu as administrator in a new window.")));
                Quit.into()
            }
            Err(e) => e,
        }
    }

    /// 经 sudo 以 root 重新打开菜单，它退出后当前菜单也退出（返回 Quit）。
    #[cfg(not(windows))]
    fn elevate(&self) -> anyhow::Error {
        let exe = match std::env::current_exe() {
            Ok(e) => e,
            Err(e) => return e.into(),
        };
        // sudo 默认会清掉环境变量，菜单语言单独带过去
        let lang = if crate::zh() { "LEMON_GALAXY_LANG=zh" } else { "LEMON_GALAXY_LANG=en" };
        println!("{}", dim(&format!("  $ sudo env {} {}", lang, shell_quote(&exe.to_string_lossy()))));
        let mut c = Command::new("sudo");
        c.arg("env").arg(lang).arg(&exe);
        match tui::run_child(&mut c) {
            Ok(_) => Quit.into(),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => anyhow::anyhow!("{}", t!("找不到 sudo，请切换到 root 后再运行", "sudo not found; switch to root and run again")),
            Err(e) => e.into(),
        }
    }
}

/// 给用户看的命令行：有空格等特殊字符的参数加引号。
fn shell_quote(s: &str) -> String {
    if !s.is_empty() && s.chars().all(|c| c.is_ascii_alphanumeric() || "/._:@,+=-\\".contains(c)) {
        s.to_string()
    } else {
        format!("\"{}\"", s.replace('"', "\\\""))
    }
}

#[cfg(windows)]
fn shell_execute_runas(exe: &Path) -> anyhow::Result<()> {
    use std::ffi::c_void;
    use std::os::windows::ffi::OsStrExt;
    #[link(name = "shell32")]
    extern "system" {
        fn ShellExecuteW(hwnd: *mut c_void, op: *const u16, file: *const u16, params: *const u16, dir: *const u16, show: i32) -> isize;
    }
    let wide = |s: &std::ffi::OsStr| s.encode_wide().chain(std::iter::once(0)).collect::<Vec<u16>>();
    let op = wide("runas".as_ref());
    let file = wide(exe.as_os_str());
    let dir = std::env::current_dir().map(|d| wide(d.as_os_str())).unwrap_or_else(|_| vec![0]);
    // 返回值大于 32 表示成功；用户在 UAC 里点「否」也会失败
    let r = unsafe { ShellExecuteW(std::ptr::null_mut(), op.as_ptr(), file.as_ptr(), std::ptr::null(), dir.as_ptr(), 1) };
    anyhow::ensure!(r > 32, "{}", t!("没有以管理员身份打开（UAC 被取消？）", "Could not start as administrator (UAC cancelled?)"));
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quoting() {
        assert_eq!(shell_quote("headless-display"), "headless-display");
        assert_eq!(shell_quote("2560x1440@60"), "2560x1440@60");
        assert_eq!(shell_quote("a b"), "\"a b\"");
    }

    #[test]
    fn headless_shown() {
        assert_eq!(headless_text(""), "1920x1080@60");
        assert_eq!(headless_text("2560x1440@60"), "2560x1440@60");
    }
}
