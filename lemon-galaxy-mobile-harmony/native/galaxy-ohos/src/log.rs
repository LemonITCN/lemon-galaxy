//! 适配层自己的日志：写进系统日志（hdc shell hilog | grep LemonGalaxy），内核的日志另在数据目录 logs/core.log。

use std::ffi::{c_char, CString};

#[link(name = "hilog_ndk.z")]
extern "C" {
    fn OH_LOG_Print(kind: i32, level: i32, domain: u32, tag: *const c_char, fmt: *const c_char, ...) -> i32;
}

const LOG_APP: i32 = 0;
const LOG_INFO: i32 = 4;
const LOG_WARN: i32 = 5;
const DOMAIN: u32 = 0x4c47;

fn print(level: i32, msg: &str) {
    let tag = CString::new("LemonGalaxy").unwrap();
    let fmt = CString::new("%{public}s").unwrap();
    let Ok(m) = CString::new(msg.replace('\0', " ")) else { return };
    unsafe {
        OH_LOG_Print(LOG_APP, level, DOMAIN, tag.as_ptr(), fmt.as_ptr(), m.as_ptr());
    }
    if level >= LOG_WARN {
        tracing::warn!(target: "galaxy_ohos", "{msg}");
    } else {
        tracing::info!(target: "galaxy_ohos", "{msg}");
    }
}

pub fn info(msg: &str) {
    print(LOG_INFO, msg);
}

pub fn warn(msg: &str) {
    print(LOG_WARN, msg);
}
