//! LemonGalaxy 鸿蒙端的内核适配层（libgalaxy.so）。
//!
//! uniffi 不支持 ArkTS，这里把 galaxy-ffi 当 Rust 库直接调用，用 napi-ohos 导出给 ArkTS：
//! - 记录类型转成 ArkTS 对象（字段驼峰），枚举转成字符串；
//! - 回调统一是 `(json: string) => void`，在 ArkTS 主线程上触发（线程安全函数），内容是一个 JSON 事件；
//! - 内核错误抛成 Error，message 是 JSON：{"kind":"auth","code":"totp_invalid","message":"..."}；
//! - 远程画面不经 ArkTS：帧直接送进鸿蒙硬件解码器，画到 XComponent 的表面（decoder.rs）；
//! - 终端在这里接上内核的 TerminalScreen（vt100），ArkTS 收到「有新输出」后取快照自己画。
//!
//! 接口清单与 ArkTS 侧类型见 lemon-galaxy-mobile-harmony/entry/src/main/cpp/types/libgalaxy/index.d.ts。

use napi_derive_ohos::napi;
use napi_ohos::bindgen_prelude::*;
use napi_ohos::threadsafe_function::{ThreadsafeFunction, ThreadsafeFunctionCallMode};

mod audio;
mod client;
mod decoder;
mod files;
mod log;
mod prompt;
mod remote_tools;
mod session;
mod store;
mod vault;

pub use audio::*;
pub use client::*;
pub use files::*;
pub use prompt::*;
pub use remote_tools::*;
pub use session::*;
pub use vault::*;

/// ArkTS 回调：参数是一个 JSON 字符串。
pub type JsCallback = ThreadsafeFunction<String, Unknown<'static>, String, Status, false>;

pub(crate) fn emit(cb: &JsCallback, event: serde_json::Value) {
    cb.call(event.to_string(), ThreadsafeFunctionCallMode::NonBlocking);
}

/// 内核错误 → ArkTS 的 Error（message 为 JSON，ArkTS 侧 parseCoreError 解开）。
pub(crate) fn core_err(e: galaxy_ffi::GalaxyError) -> Error {
    use galaxy_ffi::GalaxyError as G;
    let (kind, code, message) = match e {
        G::Network { detail } => ("network", String::new(), detail),
        G::Auth { code, detail } => ("auth", code, detail),
        G::Permission { detail } => ("permission", String::new(), detail),
        G::NotFound { detail } => ("notFound", String::new(), detail),
        G::Protocol { detail } => ("protocol", String::new(), detail),
        G::Cancelled => ("cancelled", String::new(), "已取消".to_string()),
        G::Other { detail } => ("other", String::new(), detail),
    };
    Error::new(Status::GenericFailure, serde_json::json!({ "kind": kind, "code": code, "message": message }).to_string())
}

pub(crate) fn other_err(message: impl Into<String>) -> Error {
    Error::new(Status::GenericFailure, serde_json::json!({ "kind": "other", "code": "", "message": message.into() }).to_string())
}

pub(crate) type CoreResult<T> = std::result::Result<T, Error>;

#[napi(object)]
pub struct CoreConfigJs {
    pub data_dir: String,
    pub cache_dir: String,
    pub app_version: String,
    pub os_version: String,
    pub hostname: String,
    pub locale: String,
    pub debug: bool,
}

/// 每个进程调用一次（EntryAbility.onCreate）。
#[napi]
pub fn core_init(config: CoreConfigJs) {
    galaxy_ffi::core_init(galaxy_ffi::CoreConfig {
        data_dir: config.data_dir,
        cache_dir: config.cache_dir,
        log_level: if config.debug { "debug".into() } else { "info".into() },
        platform: galaxy_ffi::Platform::Harmonyos,
        device_kind: galaxy_ffi::DeviceKind::Mobile,
        app_version: config.app_version,
        os_version: config.os_version,
        hostname: config.hostname,
        locale: config.locale,
        host_enabled: false,
    });
    log::info("内核已初始化");
}

#[napi]
pub fn core_version() -> String {
    galaxy_ffi::core_version()
}

#[napi]
pub fn core_set_locale(locale: String) {
    galaxy_ffi::core_set_locale(locale);
}

#[napi]
pub fn core_log_path() -> String {
    galaxy_ffi::core_log_path()
}

/// 本机硬件能不能解 H.265（能就让被控端优先发 H.265，同样画质码率更低）。
#[napi]
pub fn supports_hevc() -> bool {
    decoder::supports_hevc()
}
