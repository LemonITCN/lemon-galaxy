//! 远程升级被控端（`MgmtReq::ApplyUpdate`）：主控端在设备详情里点「升级被控端」，被控端自己走完整个升级。
//!
//! 具体怎么升级由运行被控内核的程序提供（`HostService::set_updater`）：Windows / Linux 的被控服务换程序后由服务管理器拉起，
//! Mac 应用交给应用自己的升级流程。没装的程序（比如测试用的被控端）不报 "remote_update" 能力。

use crate::accounts::{AccountStatus, HostState};
use galaxy_proto::cert::{DeviceCert, SignedBlob};
use galaxy_proto::{DeviceId, DeviceKind, Platform};
use std::collections::HashMap;
use std::future::Future;
use std::pin::Pin;

/// 执行远程升级。`start` 先查有没有新版本：有就把升级放到后台开始做并立即返回要升级到的版本（之后进程会退出、
/// 以新版本重新上线），没有返回 None，出错返回原因。必须全程不需要人操作。
pub trait RemoteUpdater: Send + Sync {
    fn start(&self) -> Pin<Box<dyn Future<Output = Result<Option<String>, String>> + Send + '_>>;
    /// 能不能报进度（报了 "update_status" 能力，主控端才会来问）
    fn reports_progress(&self) -> bool {
        false
    }
    /// 这次运行以来最近一次升级的进度（`MgmtReq::UpdateStatus`）
    fn progress(&self) -> Option<galaxy_proto::peer::UpdateProgress> {
        None
    }
}

/// 本程序的更新通道「组件/平台/架构」，与发布文件的分类（galaxy_proto::update::classify_asset）一致。
/// Windows 兼容版（win7 目标）、XP 版（构建时加 --cfg lemon_galaxy_xp）、Linux musl 版各算一个平台。
pub fn update_channel(kind: DeviceKind, platform: Platform) -> String {
    let component = match kind {
        DeviceKind::Control => "control",
        DeviceKind::Mobile => "mobile",
        _ => "worker",
    };
    let (plat, arch): (&str, String) = match platform {
        Platform::Macos => ("macos", "universal".into()),
        Platform::Android => ("android", "universal".into()),
        Platform::Ios => ("ios", "universal".into()),
        Platform::Windows if cfg!(lemon_galaxy_xp) => ("windowsxp", galaxy_proto::update::this_arch().into()),
        Platform::Windows if cfg!(target_vendor = "win7") => ("windows7", galaxy_proto::update::this_arch().into()),
        Platform::Windows => ("windows", galaxy_proto::update::this_arch().into()),
        _ if cfg!(target_env = "musl") => ("linux-musl", galaxy_proto::update::this_arch().into()),
        _ => ("linux", galaxy_proto::update::this_arch().into()),
    };
    format!("{component}/{plat}/{arch}")
}


/// 经服务器转发来的远程升级请求放不放行（服务器只转发，伪造不了）：
/// - 主控端证书属于本机登录着的账号：账号公钥签的、纪元对、能发起控制、没被吊销；
/// - 请求由这张证书里的设备密钥签名，发给本机、主控端与账号和证书一致；
/// - 5 分钟内签的（防止拿旧请求重放），nonce 10 分钟内没用过；
/// - 本机允许远程、这个账号在本机有控制权限。
/// 通过返回发起人的名字（记日志用），否则返回原因。`seen` 是用过的 nonce（调用方保存）。
pub fn check_upgrade_request(
    st: &HostState,
    me: DeviceId,
    cert_blob: &SignedBlob,
    req_blob: &SignedBlob,
    now: i64,
    seen: &mut HashMap<[u8; 16], i64>,
) -> Result<String, String> {
    if !st.remote_enabled {
        return Err("本机已禁止远程".into());
    }
    let unverified = DeviceCert::from_bytes(&cert_blob.data).ok_or("证书格式错误")?;
    let acct = st
        .accounts
        .iter()
        .find(|a| a.user_id == unverified.account_id && a.status == AccountStatus::Active)
        .ok_or("本机未登录该账号")?;
    let cert = galaxy_crypto::verify_device_cert(&acct.account_pubkey, cert_blob).map_err(|_| "证书签名无效")?;
    if cert.account_epoch != acct.epoch {
        return Err("账号密钥已更换，请重新登录".into());
    }
    if !cert.kind.can_control() {
        return Err("该设备不能发起控制".into());
    }
    if acct.revoked.contains(&cert.device_id) {
        return Err("该设备已被吊销".into());
    }
    let req = galaxy_crypto::verify_upgrade_request(&cert.device_pubkey, req_blob).map_err(|_| "升级请求签名无效")?;
    if req.controller_device != cert.device_id || req.account_id != cert.account_id || req.target_device != me {
        return Err("升级请求与证书或本机不符".into());
    }
    if (now - req.issued_at).abs() > 300_000 {
        return Err("升级请求已过期（两台设备的时间差太多？）".into());
    }
    if !acct.policy.permissions().control {
        return Err("这个账号在本机没有控制权限，不能升级".into());
    }
    seen.retain(|_, t| now - *t < 600_000);
    if seen.insert(req.nonce, now).is_some() {
        return Err("重复的升级请求".into());
    }
    Ok(if acct.display_name.is_empty() { acct.username.clone() } else { format!("{}（{}）", acct.display_name, acct.username) })
}

#[cfg(test)]
mod upgrade_request_tests {
    use super::*;
    use crate::accounts::{HostAccount, HostPolicy};
    use galaxy_crypto::{AccountSecrets, SignKey};
    use galaxy_proto::cert::UpgradeRequest;

    struct World {
        st: HostState,
        me: DeviceId,
        ctl: DeviceId,
        ctl_key: SignKey,
        cert: SignedBlob,
    }

    fn world() -> World {
        let acct = AccountSecrets::generate();
        let ctl_key = SignKey::generate();
        let ctl = DeviceId::random();
        let cert = galaxy_crypto::sign_device_cert(
            &acct,
            &DeviceCert { v: 1, account_id: 7, account_epoch: 1, device_id: ctl, device_pubkey: ctl_key.public(), kind: DeviceKind::Control, issued_at: 1 },
        );
        let account = HostAccount {
            user_id: 7,
            username: "alice".into(),
            display_name: "Alice".into(),
            account_pubkey: acct.public(),
            epoch: 1,
            cert: cert.clone(),
            token: String::new(),
            status: AccountStatus::Active,
            policy: HostPolicy::default_for("alice"),
            revoked: vec![],
            added_at: 0,
        };
        let st = HostState { accounts: vec![account], remote_enabled: true, ..Default::default() };
        World { st, me: DeviceId::random(), ctl, ctl_key, cert }
    }

    fn request(w: &World, target: DeviceId, issued_at: i64, nonce: u8) -> SignedBlob {
        let r = UpgradeRequest { v: 1, controller_device: w.ctl, target_device: target, account_id: 7, nonce: [nonce; 16], issued_at };
        galaxy_crypto::sign_upgrade_request(&w.ctl_key, &r)
    }

    #[test]
    fn accepts_signed_request_once() {
        let w = world();
        let mut seen = HashMap::new();
        let now = 1_000_000;
        let req = request(&w, w.me, now - 5_000, 1);
        assert_eq!(check_upgrade_request(&w.st, w.me, &w.cert, &req, now, &mut seen).unwrap(), "Alice（alice）");
        // 服务器（或别人）把同一个请求再发一遍：拒绝
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &req, now + 1_000, &mut seen).unwrap_err().contains("重复"));
    }

    #[test]
    fn rejects_forged_stale_or_misdirected_requests() {
        let w = world();
        let mut seen = HashMap::new();
        let now = 1_000_000;
        // 发给别的设备的
        let other = request(&w, DeviceId::random(), now, 2);
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &other, now, &mut seen).is_err());
        // 太久以前签的
        let old = request(&w, w.me, now - 400_000, 3);
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &old, now, &mut seen).unwrap_err().contains("过期"));
        // 改过的请求（签名对不上）
        let mut bad = request(&w, w.me, now, 4);
        bad.data[3] ^= 1;
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &bad, now, &mut seen).is_err());
        // 别的设备密钥签的（服务器自己造的）
        let forged = galaxy_crypto::sign_upgrade_request(
            &SignKey::generate(),
            &UpgradeRequest { v: 1, controller_device: w.ctl, target_device: w.me, account_id: 7, nonce: [5; 16], issued_at: now },
        );
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &forged, now, &mut seen).unwrap_err().contains("签名"));
        // 别的账号签的证书
        let stranger = AccountSecrets::generate();
        let fake_cert = galaxy_crypto::sign_device_cert(
            &stranger,
            &DeviceCert { v: 1, account_id: 7, account_epoch: 1, device_id: w.ctl, device_pubkey: w.ctl_key.public(), kind: DeviceKind::Control, issued_at: 1 },
        );
        let req = request(&w, w.me, now, 6);
        assert!(check_upgrade_request(&w.st, w.me, &fake_cert, &req, now, &mut seen).unwrap_err().contains("证书"));
    }

    #[test]
    fn respects_local_switches_and_permissions() {
        let mut w = world();
        let mut seen = HashMap::new();
        let now = 1_000_000;
        w.st.remote_enabled = false;
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &request(&w, w.me, now, 7), now, &mut seen).unwrap_err().contains("禁止远程"));
        w.st.remote_enabled = true;
        w.st.accounts[0].policy.control = false;
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &request(&w, w.me, now, 8), now, &mut seen).unwrap_err().contains("控制权限"));
        w.st.accounts[0].policy.control = true;
        w.st.accounts[0].revoked.push(w.ctl);
        assert!(check_upgrade_request(&w.st, w.me, &w.cert, &request(&w, w.me, now, 9), now, &mut seen).unwrap_err().contains("吊销"));
    }
}
