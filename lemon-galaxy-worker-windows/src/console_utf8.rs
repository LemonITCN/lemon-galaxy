//! Windows 控制台按 UTF-8 显示中文。
//!
//! 程序输出是 UTF-8，中文 Windows 的控制台默认按 GBK（代码页 936）显示，「密码:」会变成「瀵嗙爜:」
//! （主控端「本机被控」弹出的安装窗口、在 cmd 里直接运行都这样）。启动时把控制台输入输出切到 UTF-8，
//! 退出时（C 运行库的 atexit，std::process::exit 也会执行）换回原来的，不影响这个 cmd 窗口之后运行的别的程序。
//! 没有控制台（系统服务）时这些调用直接失败，无害。XP 起都有这几个函数。

use std::sync::atomic::{AtomicU32, Ordering};

#[link(name = "kernel32")]
extern "system" {
    fn GetConsoleOutputCP() -> u32;
    fn GetConsoleCP() -> u32;
    fn SetConsoleOutputCP(cp: u32) -> i32;
    fn SetConsoleCP(cp: u32) -> i32;
}

extern "C" {
    fn atexit(f: extern "C" fn()) -> i32;
}

const CP_UTF8: u32 = 65001;
static OLD_OUT: AtomicU32 = AtomicU32::new(0);
static OLD_IN: AtomicU32 = AtomicU32::new(0);

extern "C" fn restore() {
    // SAFETY: 只是设控制台代码页
    unsafe {
        let (o, i) = (OLD_OUT.load(Ordering::Relaxed), OLD_IN.load(Ordering::Relaxed));
        if o != 0 && o != CP_UTF8 {
            SetConsoleOutputCP(o);
        }
        if i != 0 && i != CP_UTF8 {
            SetConsoleCP(i);
        }
    }
}

pub fn init() {
    // SAFETY: 只读写控制台代码页；atexit 注册一个不捕获任何东西的函数
    unsafe {
        let (o, i) = (GetConsoleOutputCP(), GetConsoleCP());
        if o == 0 {
            return; // 没有控制台
        }
        OLD_OUT.store(o, Ordering::Relaxed);
        OLD_IN.store(i, Ordering::Relaxed);
        if o == CP_UTF8 && i == CP_UTF8 {
            return;
        }
        SetConsoleOutputCP(CP_UTF8);
        SetConsoleCP(CP_UTF8);
        atexit(restore);
    }
}
