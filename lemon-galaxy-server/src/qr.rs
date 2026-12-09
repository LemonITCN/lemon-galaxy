//! 扫码登录（docs/api.md 2.3、docs/security.md 3.4）。
//!
//! 要登录的设备发起 → 拿到票据画进二维码（二维码里另带一把一次性密钥，不经过服务器）→ 已登录的手机扫码，
//! 查看是哪台设备 → 手机确认：服务器给那台设备登记并建会话，手机用一次性密钥加密账号机密交服务器转交 →
//! 那台设备轮询拿到会话与密文，自己解开、签设备证书。票据只在内存里，三分钟有效，用过即删。

use crate::audit::{self, Target};
use crate::auth::{new_token, token_hash, Ctx, User};
use crate::client::{load_user, register_session};
use crate::error::{AppError, AppResult};
use crate::state::{bump_stat, St};
use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::routing::{get, post};
use axum::{Json, Router};
use galaxy_proto::api::*;
use parking_lot::Mutex;
use r2d2_sqlite::rusqlite::{params, OptionalExtension};
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::{Duration, Instant};

/// 二维码有效期
pub const QR_TTL: Duration = Duration::from_secs(180);
/// 一次轮询最多挂起多久
const MAX_WAIT: Duration = Duration::from_secs(25);

pub struct QrPending {
    pub device: DeviceRegistration,
    pub ip: String,
    poll_hash: Vec<u8>,
    created_at: i64,
    created: Instant,
    inner: Mutex<Inner>,
    notify: tokio::sync::Notify,
}

struct Inner {
    version: u32,
    state: QrState,
    /// 已有一部手机在确认（两部手机同时点确认时只有一部成功）
    claimed: bool,
}

impl QrPending {
    fn expired(&self) -> bool {
        self.created.elapsed() >= QR_TTL
    }

    fn set(&self, state: QrState) {
        let mut g = self.inner.lock();
        g.version += 1;
        g.state = state;
        drop(g);
        self.notify.notify_waiters();
    }

    /// 当前状态；过期了顺手改成 Expired（已确认的不算过期，等那台设备取走）
    fn snapshot(&self) -> (u32, QrState) {
        let mut g = self.inner.lock();
        if self.expired() && matches!(g.state, QrState::Waiting | QrState::Scanned { .. }) {
            g.version += 1;
            g.state = QrState::Expired;
        }
        (g.version, g.state.clone())
    }
}

pub fn routes() -> Router<St> {
    Router::new()
        .route("/auth/qr/start", post(start))
        .route("/auth/qr/poll", post(poll))
        .route("/auth/qr/cancel", post(cancel))
        .route("/auth/qr/{ticket}", get(info))
        .route("/auth/qr/{ticket}/approve", post(approve))
        .route("/auth/qr/{ticket}/reject", post(reject))
}

fn find(st: &St, ticket: &str) -> Option<Arc<QrPending>> {
    st.qr_logins.lock().get(ticket).cloned()
}

fn gone(ctx_lang: crate::error::Lang) -> AppError {
    AppError::new(StatusCode::GONE, "qr_expired").lang(ctx_lang)
}

async fn start(State(st): State<St>, ctx: Ctx, Json(req): Json<QrStartReq>) -> AppResult<Json<QrStartResp>> {
    if !st.rate.check(&format!("qr-ip:{}", ctx.ip), 30, 60) {
        return Err(AppError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited").lang(ctx.lang));
    }
    let dev = req.device;
    if dev.device_pubkey.len() != 32 || dev.device_id.is_zero() {
        return Err(AppError::bad_request("device").lang(ctx.lang));
    }
    let ticket = new_token();
    let poll_secret = new_token();
    let p = Arc::new(QrPending {
        device: dev,
        ip: ctx.ip.clone(),
        poll_hash: token_hash(&poll_secret),
        created_at: galaxy_proto::now_ms(),
        created: Instant::now(),
        inner: Mutex::new(Inner { version: 1, state: QrState::Waiting, claimed: false }),
        notify: tokio::sync::Notify::new(),
    });
    {
        let mut m = st.qr_logins.lock();
        // 过期一分钟以上的清掉（留一分钟让那台设备还能看到「已过期」）
        m.retain(|_, p| p.created.elapsed() < QR_TTL + Duration::from_secs(60));
        if m.len() >= 10_000 {
            return Err(AppError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited").lang(ctx.lang));
        }
        m.insert(ticket.clone(), p);
    }
    Ok(Json(QrStartResp { ticket, poll_secret, expires_in: QR_TTL.as_secs() as u32 }))
}

async fn poll(State(st): State<St>, ctx: Ctx, Json(req): Json<QrPollReq>) -> AppResult<Json<QrPollResp>> {
    let p = find(&st, &req.ticket).ok_or_else(|| gone(ctx.lang))?;
    if !galaxy_crypto::ct_eq(&p.poll_hash, &token_hash(&req.poll_secret)) {
        return Err(AppError::unauthorized().lang(ctx.lang));
    }
    let wait = Duration::from_millis(req.wait_ms as u64).min(MAX_WAIT);
    let deadline = tokio::time::Instant::now() + wait;
    loop {
        // 先登记等待再看状态，免得状态恰好在两者之间变了而漏掉唤醒
        let notified = p.notify.notified();
        tokio::pin!(notified);
        notified.as_mut().enable();
        let (version, state) = p.snapshot();
        let terminal = !matches!(state, QrState::Waiting | QrState::Scanned { .. });
        if version != req.known || terminal || tokio::time::Instant::now() >= deadline {
            if terminal {
                // 结果只交付一次
                st.qr_logins.lock().remove(&req.ticket);
            }
            return Ok(Json(QrPollResp { version, state }));
        }
        // 到期时刻也要醒来一次，好把状态改成过期
        let until_expiry = QR_TTL.saturating_sub(p.created.elapsed()) + Duration::from_millis(50);
        let _ = tokio::time::timeout_at(deadline.min(tokio::time::Instant::now() + until_expiry), notified).await;
    }
}

#[derive(Deserialize)]
struct CancelReq {
    ticket: String,
    poll_secret: String,
}

async fn cancel(State(st): State<St>, Json(req): Json<CancelReq>) -> AppResult<Json<Value>> {
    if let Some(p) = find(&st, &req.ticket) {
        if galaxy_crypto::ct_eq(&p.poll_hash, &token_hash(&req.poll_secret)) {
            st.qr_logins.lock().remove(&req.ticket);
            p.set(QrState::Failed { code: "cancelled".into(), message: String::new() });
        }
    }
    Ok(Json(json!({ "ok": true })))
}

/// 手机扫到后查看：同时让那台设备显示「已扫码，请在手机上确认」
async fn info(State(st): State<St>, User(s): User, Path(ticket): Path<String>) -> AppResult<Json<QrInfoResp>> {
    let p = find(&st, &ticket).ok_or_else(|| gone(s.lang))?;
    match p.snapshot().1 {
        QrState::Waiting | QrState::Scanned { .. } => {}
        QrState::Expired => return Err(gone(s.lang)),
        _ => return Err(AppError::conflict("qr_used").lang(s.lang)),
    }
    if let Some(u) = load_user(&st, s.username.clone()).await? {
        p.set(QrState::Scanned { username: u.username, display_name: u.display_name });
    }
    Ok(Json(QrInfoResp {
        device: p.device.clone(),
        ip: p.ip.clone(),
        created_at: p.created_at,
        expires_at: p.created_at + QR_TTL.as_millis() as i64,
    }))
}

async fn approve(State(st): State<St>, User(s): User, Path(ticket): Path<String>, Json(req): Json<QrApproveReq>) -> AppResult<Json<Value>> {
    if !st.rate.check(&format!("qr-approve:{}", s.user_id), 30, 60) {
        return Err(AppError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited").lang(s.lang));
    }
    let p = find(&st, &ticket).ok_or_else(|| gone(s.lang))?;
    match p.snapshot().1 {
        QrState::Waiting | QrState::Scanned { .. } => {}
        QrState::Expired => return Err(gone(s.lang)),
        _ => return Err(AppError::conflict("qr_used").lang(s.lang)),
    }
    if req.nonce.len() != 24 || req.sealed.is_empty() || req.sealed.len() > 4096 {
        return Err(AppError::bad_request("sealed").lang(s.lang));
    }
    let user = load_user(&st, s.username.clone()).await?.ok_or_else(|| AppError::unauthorized().lang(s.lang))?;
    if user.disabled {
        return Err(AppError::new(StatusCode::FORBIDDEN, "disabled").lang(s.lang));
    }
    let Some(pubkey) = user.pubkey.clone() else {
        return Err(AppError::new(StatusCode::FORBIDDEN, "must_change_password").lang(s.lang));
    };
    // 同一张票据只能确认一次：先占住
    {
        let mut g = p.inner.lock();
        if g.claimed || !matches!(g.state, QrState::Waiting | QrState::Scanned { .. }) {
            return Err(AppError::conflict("qr_used").lang(s.lang));
        }
        g.claimed = true;
    }
    let dev = p.device.clone();
    let token = match register_session(&st, user.id, dev.clone(), p.ip.clone(), false).await {
        Ok(Some(t)) => t,
        Ok(None) => {
            p.set(QrState::Failed { code: "device_conflict".into(), message: crate::error::message("device_conflict", s.lang).into() });
            return Err(AppError::conflict("device_conflict").lang(s.lang));
        }
        Err(e) => {
            p.set(QrState::Failed { code: "internal".into(), message: crate::error::message("internal", s.lang).into() });
            return Err(e.into());
        }
    };
    let approver_raw = s.device_id.0.to_vec();
    let approver: String = st
        .db
        .call(move |c| c.query_row("SELECT hostname FROM devices WHERE id = ?1", params![approver_raw], |r| r.get(0)).optional())
        .await
        .ok()
        .flatten()
        .unwrap_or_default();
    p.set(QrState::Approved {
        result: Box::new(QrApproved {
            session_token: token,
            user: UserSelf {
                id: user.id as u64,
                username: user.username.clone(),
                display_name: user.display_name.clone(),
                // 自带 AI 已移除，固定 false 兼容老客户端（见 client.rs 登录）
                ai_enabled: false,
                totp_enabled: user.totp_enabled,
            },
            account: AccountMaterial { epoch: user.epoch as u32, pubkey: Some(pubkey), wrapped_secrets: None, nonce: None },
            nonce: req.nonce,
            sealed: req.sealed,
            approver: approver.clone(),
        }),
    });
    bump_stat(&st, "logins", 1).await;
    let actor = audit::Actor { kind: "user", id: user.id.to_string(), name: user.username.clone(), ip: p.ip.clone() };
    audit::log(
        &st,
        &actor,
        "user.login_qr",
        Target::new("device", dev.device_id.to_hex(), &dev.hostname),
        json!({ "kind": dev.kind.as_str(), "platform": dev.platform.as_str(), "approver_device": s.device_id.to_hex(), "approver_name": approver, "approver_ip": s.ip }),
    )
    .await;
    Ok(Json(json!({ "ok": true })))
}

async fn reject(State(st): State<St>, User(s): User, Path(ticket): Path<String>) -> AppResult<Json<Value>> {
    if let Some(p) = find(&st, &ticket) {
        if matches!(p.snapshot().1, QrState::Waiting | QrState::Scanned { .. }) {
            p.set(QrState::Rejected);
        }
    }
    let _ = s;
    Ok(Json(json!({ "ok": true })))
}
