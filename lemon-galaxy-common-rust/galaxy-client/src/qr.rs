//! 扫码登录（docs/security.md 3.4）。
//!
//! 要登录的设备（主控端、被控端）：[`QrLogin::start`] 拿到二维码内容 → 反复 [`QrLogin::poll`] 等手机确认 →
//! 确认后自己解开账号机密、签本设备证书，结果与密码登录的 [`LoggedIn`] 一样。
//! 手机：[`QrScan::inspect`] 查看是哪台设备要登录 → [`QrScan::approve`] / [`QrScan::reject`]。
//!
//! 二维码内容 `lemongalaxy://login?v=1&s=<服务器地址>&t=<票据>&k=<一次性密钥>`：
//! 一次性密钥只在二维码里（手机用摄像头读到），不经过服务器；手机用它加密账号机密，服务器只能转交。

use crate::account::{sign_cert, upload_cert, DeviceMeta, LoggedIn};
use crate::api::Api;
use crate::error::{ClientError, Result};
use crate::identity::Identity;
use galaxy_crypto::AccountSecrets;
use galaxy_net::ServerAddr;
use galaxy_proto::api::*;
use galaxy_proto::DeviceKind;

pub const QR_PREFIX: &str = "lemongalaxy://login?";

/// 二维码点阵：`size`×`size`，行优先，true 为深色。不含四周留白（画的时候四周留 4 格）。
#[derive(Clone, Debug)]
pub struct QrMatrix {
    pub size: u32,
    pub modules: Vec<bool>,
}

pub fn qr_matrix(text: &str) -> QrMatrix {
    use qrcodegen::{QrCode, QrCodeEcc};
    let q = QrCode::encode_text(text, QrCodeEcc::Medium).unwrap_or_else(|_| QrCode::encode_text("", QrCodeEcc::Low).expect("qr"));
    let n = q.size();
    let mut modules = Vec::with_capacity((n * n) as usize);
    for y in 0..n {
        for x in 0..n {
            modules.push(q.get_module(x, y));
        }
    }
    QrMatrix { size: n as u32, modules }
}

/// 在终端里画二维码：每个字符上下两格（▀ ▄ █），浅色格画成实心块、深色格留空。
/// `ansi` 时用颜色固定成黑底白块（浅色背景的终端也扫得出）；写进日志时不带颜色，按深色背景画。
pub fn qr_terminal(text: &str, ansi: bool) -> String {
    let m = qr_matrix(text);
    let n = m.size as i32;
    let quiet = 2;
    let dark = |x: i32, y: i32| x >= 0 && y >= 0 && x < n && y < n && m.modules[(y * n + x) as usize];
    let mut out = String::new();
    let mut y = -quiet;
    while y < n + quiet {
        if ansi {
            out.push_str("\x1b[97;40m");
        }
        for x in -quiet..n + quiet {
            out.push(match (!dark(x, y), !dark(x, y + 1)) {
                (true, true) => '█',
                (true, false) => '▀',
                (false, true) => '▄',
                (false, false) => ' ',
            });
        }
        if ansi {
            out.push_str("\x1b[0m");
        }
        out.push('\n');
        y += 2;
    }
    out
}

fn pct_encode(s: &str) -> String {
    let mut o = String::new();
    for b in s.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            o.push(b as char);
        } else {
            o.push_str(&format!("%{b:02X}"));
        }
    }
    o
}

fn pct_decode(s: &str) -> String {
    let b = s.as_bytes();
    let mut out = Vec::with_capacity(b.len());
    let mut i = 0;
    while i < b.len() {
        if b[i] == b'%' && i + 2 < b.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(if b[i] == b'+' { b' ' } else { b[i] });
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// 二维码里的内容
#[derive(Clone)]
pub struct QrPayload {
    pub server: String,
    pub ticket: String,
    pub key: [u8; 32],
}

impl QrPayload {
    pub fn to_text(&self) -> String {
        format!("{QR_PREFIX}v=1&s={}&t={}&k={}", pct_encode(&self.server), self.ticket, galaxy_proto::b64::encode(&self.key))
    }

    /// 不是 LemonGalaxy 扫码登录的二维码时返回 None
    pub fn parse(text: &str) -> Option<Self> {
        let q = text.trim().strip_prefix(QR_PREFIX)?;
        let (mut server, mut ticket, mut key) = (None, None, None);
        for kv in q.split('&') {
            let (k, v) = kv.split_once('=')?;
            match k {
                "s" => server = Some(pct_decode(v)),
                "t" => ticket = Some(pct_decode(v)),
                "k" => key = galaxy_proto::b64::decode(&pct_decode(v)).ok().and_then(|b| <[u8; 32]>::try_from(b.as_slice()).ok()),
                _ => {}
            }
        }
        let ticket = ticket.filter(|t| !t.is_empty() && t.len() <= 128 && t.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_'))?;
        Some(Self { server: server?, ticket, key: key? })
    }
}

// ---------------- 要登录的设备 ----------------

pub enum QrPoll {
    Waiting,
    /// 手机已扫到，等手机上确认
    Scanned { username: String, display_name: String },
    /// 登录完成（`approver` 是确认的那台手机）
    Done { logged: Box<LoggedIn>, approver: String },
    Rejected,
    Expired,
    Failed { code: String, message: String },
}

pub struct QrLogin {
    api: Api,
    payload: QrPayload,
    poll_secret: String,
    pub expires_in: u32,
}

impl QrLogin {
    /// 向服务器要一张票据。`api` 不带令牌；登录成功后它会带上新会话令牌。
    pub async fn start(api: Api, id: &Identity, meta: &DeviceMeta) -> Result<Self> {
        api.set_token(None);
        let resp: QrStartResp = api.post("/auth/qr/start", &QrStartReq { device: meta.registration(id) }).await?;
        let payload = QrPayload { server: api.server.to_string_full(), ticket: resp.ticket, key: galaxy_crypto::random_bytes() };
        Ok(Self { api, payload, poll_secret: resp.poll_secret, expires_in: resp.expires_in })
    }

    pub fn api(&self) -> &Api {
        &self.api
    }

    /// 画进二维码的文字
    pub fn text(&self) -> String {
        self.payload.to_text()
    }

    pub fn matrix(&self) -> QrMatrix {
        qr_matrix(&self.text())
    }

    /// 等状态变化：`known` 是上次拿到的序号（第一次传 0），最多等 `wait_ms`。返回新序号与状态。
    pub async fn poll(&self, id: &Identity, meta: &DeviceMeta, known: u32, wait_ms: u32) -> Result<(u32, QrPoll)> {
        let req = QrPollReq { ticket: self.payload.ticket.clone(), poll_secret: self.poll_secret.clone(), known, wait_ms };
        let resp: QrPollResp = match self.api.post("/auth/qr/poll", &req).await {
            Ok(r) => r,
            Err(ClientError::Auth { code, .. }) if code == "qr_expired" => return Ok((known + 1, QrPoll::Expired)),
            Err(e) => return Err(e),
        };
        let st = match resp.state {
            QrState::Waiting => QrPoll::Waiting,
            QrState::Scanned { username, display_name } => QrPoll::Scanned { username, display_name },
            QrState::Rejected => QrPoll::Rejected,
            QrState::Expired => QrPoll::Expired,
            QrState::Failed { code, message } => QrPoll::Failed { code, message },
            QrState::Approved { result } => {
                let r = *result;
                let approver = r.approver.clone();
                QrPoll::Done { logged: Box::new(self.finish(id, meta, r).await?), approver }
            }
        };
        Ok((resp.version, st))
    }

    async fn finish(&self, id: &Identity, meta: &DeviceMeta, r: QrApproved) -> Result<LoggedIn> {
        let pk: [u8; 32] = r
            .account
            .pubkey
            .as_deref()
            .and_then(|p| p.try_into().ok())
            .ok_or_else(|| ClientError::Protocol("账号公钥格式错误".into()))?;
        let opened = AccountSecrets::open_from_qr(&self.payload.key, &self.payload.ticket, r.user.id, r.account.epoch, &id.device_id.0, &r.nonce, &r.sealed)
            .map_err(|_| ClientError::Protocol("无法解开手机发来的账号密钥".into()))
            .and_then(|s| if s.public() == pk { Ok(s) } else { Err(ClientError::Protocol("账号密钥与服务器记录不一致".into())) });
        self.api.set_token(Some(r.session_token.clone()));
        let secrets = match opened {
            Ok(s) => s,
            Err(e) => {
                // 服务器已经建好的会话用不上了，顺手退掉
                let _ = tokio::time::timeout(std::time::Duration::from_secs(5), self.api.post::<_, serde_json::Value>("/auth/logout", &serde_json::json!({}))).await;
                self.api.set_token(None);
                return Err(e);
            }
        };
        let cert = sign_cert(id, meta, &secrets, r.user.id, r.account.epoch);
        upload_cert(&self.api, &cert).await?;
        Ok(LoggedIn { token: r.session_token, user: r.user, account_pubkey: pk, epoch: r.account.epoch, secrets: Some(secrets), cert })
    }

    /// 不等了（关掉二维码）：让服务器作废这张票据
    pub async fn cancel(&self) {
        let body = serde_json::json!({ "ticket": self.payload.ticket, "poll_secret": self.poll_secret });
        let _ = tokio::time::timeout(std::time::Duration::from_secs(5), self.api.post::<_, serde_json::Value>("/auth/qr/cancel", &body)).await;
    }
}

// ---------------- 手机 ----------------

/// 手机扫到的一次登录请求
#[derive(Clone)]
pub struct QrScan {
    pub payload: QrPayload,
    pub device: DeviceRegistration,
    /// 要登录的设备的公网 IP（服务器看到的）
    pub ip: String,
    pub expires_at: i64,
}

impl QrScan {
    /// 二维码与本机登录的服务器是不是同一个：两边都带证书指纹时比指纹，否则比主机与端口
    pub fn same_server(qr_server: &str, mine: &ServerAddr) -> bool {
        let Ok(q) = ServerAddr::parse(qr_server) else { return false };
        match (q.fingerprint, mine.fingerprint) {
            (Some(a), Some(b)) => a == b,
            _ => q.host.eq_ignore_ascii_case(&mine.host) && q.port == mine.port,
        }
    }

    /// 查看是哪台设备要登录（同时让那台设备显示「已扫码」）。`api` 是手机已登录的会话。
    pub async fn inspect(api: &Api, text: &str) -> Result<Self> {
        let payload = QrPayload::parse(text).ok_or_else(|| ClientError::Auth { code: "qr_invalid".into(), message: "不是 LemonGalaxy 的登录二维码".into() })?;
        if !Self::same_server(&payload.server, &api.server) {
            let host = ServerAddr::parse(&payload.server).map(|a| format!("{}:{}", a.host, a.port)).unwrap_or(payload.server.clone());
            return Err(ClientError::Auth {
                code: "qr_other_server".into(),
                message: format!("这个二维码来自服务器 {host}，这台手机登录的是 {}:{}", api.server.host, api.server.port),
            });
        }
        let info: QrInfoResp = api.get(&format!("/auth/qr/{}", payload.ticket)).await?;
        Ok(Self { payload, device: info.device, ip: info.ip, expires_at: info.expires_at })
    }

    /// 确认登录：把账号机密用二维码里的一次性密钥加密后交给服务器转交
    pub async fn approve(&self, api: &Api, secrets: &AccountSecrets, user_id: u64, epoch: u32) -> Result<()> {
        let (nonce, sealed) = secrets.seal_for_qr(&self.payload.key, &self.payload.ticket, user_id, epoch, &self.device.device_id.0);
        let _: serde_json::Value = api.post(&format!("/auth/qr/{}/approve", self.payload.ticket), &QrApproveReq { nonce, sealed }).await?;
        Ok(())
    }

    pub async fn reject(&self, api: &Api) -> Result<()> {
        let _: serde_json::Value = api.post(&format!("/auth/qr/{}/reject", self.payload.ticket), &serde_json::json!({})).await?;
        Ok(())
    }

    /// 确认后对方能远程控制这台设备（被控端 / 主控端自带的被控）还是只是主控登录
    pub fn grants_control(&self) -> bool {
        self.device.kind != DeviceKind::Mobile
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn payload_roundtrip() {
        let p = QrPayload { server: "[::1]:7443#sha256-ab".into(), ticket: "abc-DEF_123".into(), key: [7u8; 32] };
        let t = p.to_text();
        assert!(t.starts_with(QR_PREFIX));
        let q = QrPayload::parse(&t).unwrap();
        assert_eq!(q.server, p.server);
        assert_eq!(q.ticket, p.ticket);
        assert_eq!(q.key, p.key);
        assert!(QrPayload::parse("https://example.com").is_none());
        assert!(QrPayload::parse("lemongalaxy://login?v=1&s=a&t=bad/ticket&k=AAAA").is_none());
    }

    #[test]
    fn matrix_and_terminal() {
        let m = qr_matrix("lemongalaxy://login?v=1&s=x&t=y&k=z");
        assert!(m.size >= 21);
        assert_eq!(m.modules.len(), (m.size * m.size) as usize);
        let t = qr_terminal("hello", false);
        assert!(t.lines().count() >= 12);
    }

    #[test]
    fn server_match() {
        let mine = ServerAddr::parse("galaxy.example.com:7443").unwrap();
        assert!(QrScan::same_server("galaxy.example.com:7443", &mine));
        assert!(!QrScan::same_server("other.example.com:7443", &mine));
    }
}
