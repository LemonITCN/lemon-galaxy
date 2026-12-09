//! 远程升级经服务器中转（docs/api.md「升级被控端」、docs/protocol.md 2 节）：
//!
//! - 发起：主控端 `POST /api/v1/devices/{id}/upgrade`，带自己设备密钥签名的升级请求与设备证书；服务器经被控端的信令连接转给它
//!   （`WsMsg::UpgradeRequest`），等它回复要升级到的版本。一个 HTTPS 请求就完成，点完立刻走开、关掉程序都不影响。
//!   服务器只转发，签名与权限由被控端按账号公钥核对，伪造不了；最坏是让被控端升到已签名发布的更新版本。
//! - 进度：被控端经信令报升级进度（`WsMsg::UpdateStatus`，谁发起的都报），服务器按设备记最近状态（完成的保留 1 分钟、失败的保留 10 分钟），
//!   设备列表里返回、变化时推给这台设备所属账号的各端（`WsMsg::DeviceUpdate`）。

use crate::audit::{self, Target};
use crate::auth::User;
use crate::error::{AppError, AppResult};
use crate::state::St;
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use galaxy_proto::api::{DeviceUpdateStage, DeviceUpdateState, UpgradeDeviceReq, UpgradeDeviceResp};
use galaxy_proto::cert::DeviceCert;
use galaxy_proto::peer::{UpdateProgress, UpdateStage};
use galaxy_proto::ws::WsMsg;
use galaxy_proto::DeviceId;
use r2d2_sqlite::rusqlite::{params, OptionalExtension};
use serde_json::json;
use std::time::Duration;

/// 失败的升级在设备列表里留多久（毫秒）
pub const KEEP_FINISHED_MS: i64 = 600_000;
/// 完成的升级在设备列表里留多久（毫秒）：标一分钟「已升级」就够了，各端也只显示一分钟
pub const KEEP_DONE_MS: i64 = 60_000;
/// 等被控端回复升级请求最多多久（它要先向服务器 / 官网查新版本）
const REPLY_TIMEOUT: Duration = Duration::from_secs(25);

/// 设备列表里显示的升级状态（完成超过 1 分钟、失败超过 10 分钟的不再显示）
pub fn visible(s: &DeviceUpdateState, now: i64) -> bool {
    let keep = if s.stage == DeviceUpdateStage::Done { KEEP_DONE_MS } else { KEEP_FINISHED_MS };
    s.running() || now - s.updated_at < keep
}

pub fn current(st: &St, id: &DeviceId) -> Option<DeviceUpdateState> {
    let now = galaxy_proto::now_ms();
    st.hub.update_states.read().get(id).filter(|s| visible(s, now)).cloned()
}

fn stage_of(s: UpdateStage) -> DeviceUpdateStage {
    match s {
        UpdateStage::Checking => DeviceUpdateStage::Checking,
        UpdateStage::Downloading => DeviceUpdateStage::Downloading,
        UpdateStage::Installing => DeviceUpdateStage::Installing,
        UpdateStage::Restarting => DeviceUpdateStage::Restarting,
        UpdateStage::Failed => DeviceUpdateStage::Failed,
    }
}

/// 两个状态除了时间以外是否一样（一样就不用推）
fn same(a: &DeviceUpdateState, b: &DeviceUpdateState) -> bool {
    a.stage == b.stage && a.version == b.version && a.done == b.done && a.total == b.total && a.error == b.error
}

/// 被控端报来的进度 + 之前记的状态 + 它现在的版本 → 新状态。纯函数，便于单元测试。
///
/// - 报了进度：照报的阶段记；同一轮（之前还在进行、版本一致或有一边还不知道版本）沿用开始时间。
/// - 报「没有进行中的升级」：之前在查新版本 → 查完没有新版本，清掉；之前在装 / 重启、它现在已是目标版本 → 已完成；
///   别的情况（比如重启后新版本还没报）保持原样。结束的状态保持到过期。
pub fn merge(prev: Option<&DeviceUpdateState>, reported: Option<&UpdateProgress>, app_version: &str, now: i64) -> Option<DeviceUpdateState> {
    match reported {
        Some(p) => {
            let stage = stage_of(p.stage);
            let same_round = prev.is_some_and(|o| o.running() && (o.version == p.version || o.version.is_empty() || p.version.is_empty()));
            // 被控端重启后 10 分钟内仍报上次的失败：与已记的一样就不当成新的
            if let Some(o) = prev {
                if !o.running() && o.stage == stage && o.version == p.version && o.error == p.error {
                    return Some(o.clone());
                }
            }
            let started_at = if same_round { prev.map(|o| o.started_at).unwrap_or(now) } else { now };
            let version = if p.version.is_empty() { prev.filter(|_| same_round).map(|o| o.version.clone()).unwrap_or_default() } else { p.version.clone() };
            Some(DeviceUpdateState { stage, version, done: p.done, total: p.total, error: p.error.clone(), started_at, updated_at: now })
        }
        None => {
            let o = prev?;
            if !o.running() {
                return Some(o.clone());
            }
            if o.stage == DeviceUpdateStage::Checking && (o.version.is_empty() || o.version != app_version) {
                return None;
            }
            if !o.version.is_empty() && o.version == app_version {
                return Some(DeviceUpdateState { stage: DeviceUpdateStage::Done, done: 0, total: 0, error: String::new(), updated_at: now, ..o.clone() });
            }
            Some(o.clone())
        }
    }
}

/// 设备以 `app_version` 连上来时：之前在装 / 重启的那一轮如果已是目标版本，记成已完成
pub fn on_connected(st: &St, id: DeviceId, app_version: &str) {
    let prev = st.hub.update_states.read().get(&id).cloned();
    if let Some(o) = prev.filter(|o| o.running() && !o.version.is_empty() && o.version == app_version) {
        let now = galaxy_proto::now_ms();
        set(st, id, Some(DeviceUpdateState { stage: DeviceUpdateStage::Done, done: 0, total: 0, error: String::new(), updated_at: now, ..o }));
    }
}

/// 被控端报来进度（`WsMsg::UpdateStatus`）
pub fn on_reported(st: &St, id: DeviceId, reported: Option<UpdateProgress>) {
    let app_version = {
        let mut devs = st.hub.devices.write();
        match devs.get_mut(&id) {
            Some(d) => {
                d.update_aware = true;
                d.app_version.clone()
            }
            None => String::new(),
        }
    };
    let prev = st.hub.update_states.read().get(&id).cloned();
    let next = merge(prev.as_ref(), reported.as_ref(), &app_version, galaxy_proto::now_ms());
    let changed = match (&prev, &next) {
        (Some(a), Some(b)) => !same(a, b),
        (None, None) => false,
        _ => true,
    };
    if changed {
        set(st, id, next);
    }
}

/// 记下并推给这台设备所属账号的各端
fn set(st: &St, id: DeviceId, s: Option<DeviceUpdateState>) {
    {
        let mut all = st.hub.update_states.write();
        match &s {
            Some(v) => {
                all.insert(id, v.clone());
            }
            None => {
                all.remove(&id);
            }
        }
        // 顺手清掉过期的
        let now = galaxy_proto::now_ms();
        all.retain(|_, v| visible(v, now));
    }
    let accounts = st.hub.devices.read().get(&id).map(|d| d.accounts.clone()).unwrap_or_default();
    for u in accounts {
        st.hub.notify_user(u, WsMsg::DeviceUpdate { device_id: id, state: s.clone() });
    }
}

/// 被控端回复升级请求（`WsMsg::UpgradeReply`）：交给等着的那个 HTTP 请求
pub fn on_reply(st: &St, from: DeviceId, msg: WsMsg) {
    let WsMsg::UpgradeReply { req_id, .. } = &msg else { return };
    let waiter = {
        let mut w = st.hub.upgrade_waiters.lock();
        match w.get(req_id) {
            Some((dev, _)) if *dev == from => w.remove(req_id),
            _ => None,
        }
    };
    if let Some((_, tx)) = waiter {
        let _ = tx.send(msg);
    }
}

/// `POST /api/v1/devices/{id}/upgrade`
pub async fn upgrade_device(State(st): State<St>, User(s): User, Path(id): Path<String>, Json(req): Json<UpgradeDeviceReq>) -> AppResult<Json<UpgradeDeviceResp>> {
    let lang = s.lang;
    let target = DeviceId::from_hex(&id).ok_or_else(|| AppError::bad_request("id").lang(lang))?;
    if !st.rate.check(&format!("upgrade:{}", s.user_id), 30, 60) {
        return Err(AppError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited").lang(lang));
    }
    // 请求里的证书要是发起请求的这台设备、这个账号的（签名由被控端核对）
    let cert = DeviceCert::from_bytes(&req.cert.data).ok_or_else(|| AppError::bad_request("cert").lang(lang))?;
    if cert.device_id != s.device_id || cert.account_id != s.user_id {
        return Err(AppError::forbidden().lang(lang));
    }
    let (raw, uid) = (target.0.to_vec(), s.user_id as i64);
    let (name, mine): (String, bool) = st
        .db
        .call(move |c| {
            let name: Option<String> = c.query_row("SELECT hostname FROM devices WHERE id = ?1", params![raw.clone()], |r| r.get(0)).optional()?;
            let mine: bool = c
                .query_row("SELECT COUNT(*) FROM device_accounts WHERE device_id = ?1 AND user_id = ?2 AND status = 'active'", params![raw, uid], |r| r.get::<_, i64>(0))?
                > 0;
            Ok((name.unwrap_or_default(), mine))
        })
        .await?;
    if !mine {
        return Err(AppError::not_found().lang(lang));
    }
    let aware = {
        let devs = st.hub.devices.read();
        match devs.get(&target) {
            Some(d) if d.reachable() => d.update_aware,
            _ => return Err(AppError::conflict("offline").lang(lang)),
        }
    };
    if !aware {
        // 老版本的被控端：主控端退回端到端升级
        return Err(AppError::conflict("upgrade_unsupported").lang(lang));
    }
    let req_id = hex::encode(galaxy_crypto::random_bytes::<12>());
    let (tx, rx) = tokio::sync::oneshot::channel();
    st.hub.upgrade_waiters.lock().insert(req_id.clone(), (target, tx));
    let sent = st.hub.send_host(&target, WsMsg::UpgradeRequest { req_id: req_id.clone(), cert: req.cert, request: req.request });
    if !sent {
        st.hub.upgrade_waiters.lock().remove(&req_id);
        return Err(AppError::conflict("offline").lang(lang));
    }
    let reply = tokio::time::timeout(REPLY_TIMEOUT, rx).await;
    st.hub.upgrade_waiters.lock().remove(&req_id);
    let Ok(Ok(WsMsg::UpgradeReply { version, code, message, .. })) = reply else {
        return Err(AppError::new(StatusCode::GATEWAY_TIMEOUT, "upgrade_timeout").lang(lang));
    };
    let detail = json!({ "version": version, "code": code, "via": "server" });
    audit::log(&st, &s.actor(), "device.upgrade", Target::new("device", target.to_hex(), &name), detail).await;
    match code.as_str() {
        "" => Ok(Json(UpgradeDeviceResp { version })),
        "denied" => Err(AppError::new(StatusCode::FORBIDDEN, "upgrade_denied").detail(message).lang(lang)),
        "unsupported" => Err(AppError::conflict("upgrade_unsupported").lang(lang)),
        _ => Err(AppError::conflict("upgrade_failed").detail(message).lang(lang)),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn p(stage: UpdateStage, v: &str, done: u64) -> UpdateProgress {
        UpdateProgress { stage, version: v.into(), done, total: 100, error: String::new() }
    }

    #[test]
    fn one_round_from_check_to_done() {
        let s1 = merge(None, Some(&p(UpdateStage::Checking, "", 0)), "1.0", 10).unwrap();
        assert_eq!((s1.stage, s1.started_at), (DeviceUpdateStage::Checking, 10));
        let s2 = merge(Some(&s1), Some(&p(UpdateStage::Downloading, "2.0", 40)), "1.0", 20).unwrap();
        assert_eq!((s2.stage, s2.version.as_str(), s2.done, s2.started_at), (DeviceUpdateStage::Downloading, "2.0", 40, 10));
        let s3 = merge(Some(&s2), Some(&p(UpdateStage::Restarting, "2.0", 0)), "1.0", 30).unwrap();
        // 重启后新版本报「没有进行中的升级」：已是目标版本 → 完成，开始时间不变
        let s4 = merge(Some(&s3), None, "2.0", 40).unwrap();
        assert_eq!((s4.stage, s4.started_at, s4.updated_at), (DeviceUpdateStage::Done, 10, 40));
        assert!(!s4.running() && visible(&s4, 40 + KEEP_DONE_MS - 1) && !visible(&s4, 40 + KEEP_DONE_MS));
        // 结束后保持到过期
        assert_eq!(merge(Some(&s4), None, "2.0", 50), Some(s4.clone()));
    }

    #[test]
    fn check_without_update_clears_and_old_version_keeps_waiting() {
        let s1 = merge(None, Some(&p(UpdateStage::Checking, "", 0)), "1.0", 10).unwrap();
        assert_eq!(merge(Some(&s1), None, "1.0", 20), None);
        // 还在重启（旧版本连接还没断、或新版本还没报）：保持
        let r = merge(None, Some(&p(UpdateStage::Restarting, "2.0", 0)), "1.0", 10).unwrap();
        assert_eq!(merge(Some(&r), None, "1.0", 20), Some(r));
    }

    #[test]
    fn failure_reported_again_after_restart_is_not_new() {
        let mut f = p(UpdateStage::Failed, "2.0", 0);
        f.error = "起不来".into();
        let s1 = merge(None, Some(&f), "1.0", 10).unwrap();
        assert_eq!((s1.stage, s1.updated_at), (DeviceUpdateStage::Failed, 10));
        assert_eq!(merge(Some(&s1), Some(&f), "1.0", 99).unwrap().updated_at, 10);
        // 之后再发起一轮：重新开始计时
        let s2 = merge(Some(&s1), Some(&p(UpdateStage::Checking, "", 0)), "1.0", 200).unwrap();
        assert_eq!((s2.stage, s2.started_at), (DeviceUpdateStage::Checking, 200));
    }
}
