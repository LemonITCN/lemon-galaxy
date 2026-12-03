//! SSH 直连时向用户要东西（密码、私钥口令、键盘交互问题、主机密钥确认）。
//! 内核在自己的线程上同步调用；这里把请求作为事件发给 ArkTS（setPromptHandler 登记的回调），
//! 在内核线程上等 ArkTS 调 respondPrompt / respondHostKey 回答。ArkTS 主线程从不等内核，不会互相卡死。

use crate::{emit, JsCallback};
use napi_derive_ohos::napi;
use parking_lot::Mutex;
use std::collections::HashMap;
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc;
use std::sync::Arc;
use std::time::Duration;

enum Answer {
    Text(Option<String>),
    Trust(bool),
}

static HANDLER: Mutex<Option<Arc<JsCallback>>> = Mutex::new(None);
static PENDING: Mutex<Option<HashMap<u32, mpsc::Sender<Answer>>>> = Mutex::new(None);
static NEXT_ID: AtomicU32 = AtomicU32::new(1);

/// 登记处理询问的回调（应用启动时一次）。事件：
/// {"kind":"ask","id":1,"title":"主机名","prompt":"Password:","echo":false}
/// {"kind":"hostKey","id":2,"host":"...","port":22,"keyType":"ssh-ed25519","fingerprint":"SHA256:...","changed":false}
#[napi]
pub fn set_prompt_handler(callback: JsCallback) {
    *HANDLER.lock() = Some(Arc::new(callback));
}

#[napi]
pub fn respond_prompt(id: u32, answer: Option<String>) {
    if let Some(tx) = PENDING.lock().as_mut().and_then(|m| m.remove(&id)) {
        let _ = tx.send(Answer::Text(answer));
    }
}

#[napi]
pub fn respond_host_key(id: u32, trust: bool) {
    if let Some(tx) = PENDING.lock().as_mut().and_then(|m| m.remove(&id)) {
        let _ = tx.send(Answer::Trust(trust));
    }
}

/// 发出询问并在当前（内核）线程上等回答；没有登记回调或 10 分钟没回答都按取消算。
fn ask(mut event: serde_json::Value) -> Option<Answer> {
    let handler = HANDLER.lock().clone()?;
    let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
    let (tx, rx) = mpsc::channel();
    PENDING.lock().get_or_insert_with(HashMap::new).insert(id, tx);
    event["id"] = id.into();
    emit(&handler, event);
    let r = rx.recv_timeout(Duration::from_secs(600)).ok();
    if r.is_none() {
        PENDING.lock().as_mut().map(|m| m.remove(&id));
    }
    r
}

pub(crate) struct JsPrompt {
    pub title: String,
}

impl galaxy_ffi::SecretPrompt for JsPrompt {
    fn ask(&self, prompt: String, echo: bool) -> Option<String> {
        match ask(serde_json::json!({ "kind": "ask", "title": self.title, "prompt": prompt, "echo": echo })) {
            Some(Answer::Text(t)) => t,
            _ => None,
        }
    }

    fn confirm_host_key(&self, host: String, port: u16, key_type: String, fingerprint: String, changed: bool) -> bool {
        matches!(
            ask(serde_json::json!({ "kind": "hostKey", "host": host, "port": port, "keyType": key_type, "fingerprint": fingerprint, "changed": changed })),
            Some(Answer::Trust(true))
        )
    }
}
