//! 自动更新（客户端一侧）：同时向自己的服务器和官网查询新版本，取较新的那个，验发布签名与 SHA-256 后下载。
//! 服务器与官网都只是转发，签名私钥不在它们上面，任何一边被攻破也推不了假更新。
//!
//! 为什么两边都查：私有化部署的服务器不一定从 GitHub 拉得到新版本，用户的网络也不一定连得上官网。
//! 两边都有就用版本较新的；一样新用自己的服务器（通常更近）；一边出错或连不上就用另一边。

use crate::api::Api;
use crate::error::{ClientError, Result};
use base64::Engine;
use futures::StreamExt;
use galaxy_proto::api::UpdateLatestResp;
use galaxy_proto::update::{parse_sums, RELEASE_SIGN_DOMAIN, RELEASE_SIGN_PUBKEY, SUMS_FILE, SUMS_SIG_FILE};
use sha2::{Digest, Sha256};
use std::path::Path;
use std::time::Duration;
use tokio::io::AsyncWriteExt;

/// 官网同步的发布目录：product.lemonit.cn 的启动器从 GitHub 同步全部发布文件，最新版本的文件全部到齐后
/// 才更新 `current.json`（`{version, dir, notes}`），所以看到的新版本一定下得到。
pub const PORTAL_BASE: &str = "https://product.lemonit.cn/lemon-galaxy/releases/";
/// 官网查询的总时限：连不上官网（内网、被墙）时不能拖慢检查更新
const PORTAL_TIMEOUT: Duration = Duration::from_secs(15);
const PORTAL_LABEL: &str = "官网";

#[derive(Clone, Debug)]
pub struct UpdateInfo {
    pub version: String,
    pub file_name: String,
    pub size: u64,
    pub sha256: String,
    pub url: String,
    pub notes: String,
}

fn enc(s: &str) -> String {
    s.chars().filter(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_')).collect()
}

/// 下载地址里 `#` 后面记着当初的查询条件（各端把地址当不透明字符串原样传回来），文件被服务器清掉时据此重查。
const QUERY_MARK: &str = "#lg-update?";

/// 查询有没有比 `current` 新的版本：自己的服务器与官网同时查，取较新的。返回前已验证发布签名，并确认文件出现在签名的清单里。
pub async fn check(api: &Api, component: &str, platform: &str, arch: &str, current: &str) -> Result<Option<UpdateInfo>> {
    let (server, portal) = tokio::join!(check_server(api, component, platform, arch, current), check_portal(component, platform, arch, current));
    if let Err(e) = &portal {
        tracing::info!("官网查更新没成（只用自己的服务器）：{e}");
    }
    let portal = portal.ok().flatten();
    match server {
        Ok(Some(s)) => Ok(Some(match portal {
            Some(p) if galaxy_proto::update::version_newer(&p.version, &s.version) => {
                tracing::info!("官网的版本 {} 比服务器上的 {} 新，从官网下载", p.version, s.version);
                p
            }
            _ => s,
        })),
        Ok(None) => Ok(portal),
        Err(e) => match portal {
            Some(p) => {
                tracing::info!("服务器查更新失败（{e}），用官网的版本 {}", p.version);
                Ok(Some(p))
            }
            None => Err(e),
        },
    }
}

/// 向自己的服务器查询
async fn check_server(api: &Api, component: &str, platform: &str, arch: &str, current: &str) -> Result<Option<UpdateInfo>> {
    let r: UpdateLatestResp = api.get(&format!("/updates/latest?component={}&platform={}&arch={}&current={}", enc(component), enc(platform), enc(arch), enc(current))).await?;
    if !r.available {
        return Ok(None);
    }
    verify_sums(&r.sums, &r.signature)?;
    let listed = parse_sums(&r.sums);
    if !listed.iter().any(|(n, h)| n == &r.file_name && h.eq_ignore_ascii_case(&r.sha256)) {
        return Err(ClientError::Protocol("更新包不在签名的清单里，已拒绝".into()));
    }
    let url = format!("{}{QUERY_MARK}component={}&platform={}&arch={}&current={}", r.url, enc(component), enc(platform), enc(arch), enc(current));
    Ok(Some(UpdateInfo { version: r.version, file_name: r.file_name, size: r.size, sha256: r.sha256.to_ascii_lowercase(), url, notes: galaxy_proto::update::app_release_notes(&r.notes) }))
}

/// 验 SHA256SUMS.txt 的发布签名
fn verify_sums(sums: &str, signature: &str) -> Result<()> {
    let sig = base64::engine::general_purpose::STANDARD.decode(signature.trim()).map_err(|_| ClientError::Protocol("更新包签名格式不对".into()))?;
    galaxy_crypto::verify(&RELEASE_SIGN_PUBKEY, RELEASE_SIGN_DOMAIN, sums.as_bytes(), &sig).map_err(|_| ClientError::Protocol("更新包签名无效，已拒绝".into()))
}

#[derive(serde::Deserialize)]
struct PortalCurrent {
    version: String,
    dir: String,
    #[serde(default)]
    notes: String,
}

/// 官网来源的地址前缀；None 表示不查官网。
/// - 只认测试密钥的测试构建不查（官网上是正式签名的发布，测试构建本来就装不了）。
/// - 环境变量 LEMON_GALAXY_UPDATE_PORTAL=off 关掉（内网环境不想有对外请求时）；写成 https:// 开头的地址则改用那个镜像
///   （目录结构与官网相同：current.json、<版本>/SHA256SUMS.txt…）。签名照样在本机验，换地址不影响安全。
fn portal_base() -> Option<String> {
    if galaxy_proto::update::TEST_RELEASE_KEY {
        return None;
    }
    match std::env::var("LEMON_GALAXY_UPDATE_PORTAL").as_deref() {
        Ok("off" | "0" | "false") => None,
        Ok(u) if u.starts_with("https://") || u.starts_with("http://") => Some(if u.ends_with('/') { u.to_string() } else { format!("{u}/") }),
        _ => Some(PORTAL_BASE.to_string()),
    }
}

fn portal_http() -> Result<reqwest::Client> {
    galaxy_net::init_crypto();
    Ok(reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(8))
        .user_agent(format!("LemonGalaxy/{}", galaxy_proto::APP_VERSION))
        .use_rustls_tls()
        .build()?)
}

async fn portal_text(http: &reqwest::Client, url: &str) -> Result<String> {
    let resp = http.get(url).header("cache-control", "no-cache").send().await.map_err(|e| ClientError::Network(e.to_string()))?;
    if !resp.status().is_success() {
        return Err(ClientError::Network(format!("{} 返回 {}", PORTAL_LABEL, resp.status().as_u16())));
    }
    resp.text().await.map_err(|e| ClientError::Network(e.to_string()))
}

/// 从官网查：current.json 说最新是哪个版本 → 那个版本的 SHA256SUMS.txt 与签名（本机验）→ 按组件、平台、架构挑出文件。
async fn check_portal(component: &str, platform: &str, arch: &str, current: &str) -> Result<Option<UpdateInfo>> {
    let Some(portal) = portal_base() else { return Ok(None) };
    let work = async {
        let http = portal_http()?;
        let cur: PortalCurrent = serde_json::from_str(&portal_text(&http, &format!("{portal}current.json")).await?)
            .map_err(|e| ClientError::Protocol(format!("官网的版本信息格式不对：{e}")))?;
        // 目录只能是「版本号/」：不让官网借目录名把下载引到别处
        if !valid_version(&cur.version) || cur.dir != format!("{}/", cur.version) {
            return Err(ClientError::Protocol("官网的版本信息不对".into()));
        }
        if !current.is_empty() && !galaxy_proto::update::version_newer(&cur.version, current) {
            return Ok(None);
        }
        let base = format!("{portal}{}", cur.dir);
        let sums = portal_text(&http, &format!("{base}{SUMS_FILE}")).await?;
        let sig = portal_text(&http, &format!("{base}{SUMS_SIG_FILE}")).await?;
        verify_sums(&sums, &sig)?;
        let Some((file_name, sha256)) = pick_from_sums(&sums, component, platform, arch, &cur.version) else { return Ok(None) };
        let url = format!("{base}{file_name}");
        // 大小用于显示进度：清单里没有，问一下文件（拿不到就按 0，不影响下载与校验）
        let size = http
            .head(&url)
            .send()
            .await
            .ok()
            .filter(|r| r.status().is_success())
            .and_then(|r| r.headers().get(reqwest::header::CONTENT_LENGTH)?.to_str().ok()?.parse().ok())
            .unwrap_or(0);
        let url = format!("{url}{QUERY_MARK}component={}&platform={}&arch={}&current={}", enc(component), enc(platform), enc(arch), enc(current));
        Ok(Some(UpdateInfo { version: cur.version, file_name, size, sha256, url, notes: galaxy_proto::update::app_release_notes(&cur.notes) }))
    };
    tokio::time::timeout(PORTAL_TIMEOUT, work).await.map_err(|_| ClientError::Network(format!("{PORTAL_LABEL}在 {} 秒内没有响应", PORTAL_TIMEOUT.as_secs())))?
}

fn valid_version(v: &str) -> bool {
    !v.is_empty() && v.len() <= 32 && v.starts_with(|c: char| c.is_ascii_digit()) && v.chars().all(|c| c.is_ascii_digit() || c == '.')
}

/// 在签名的清单里挑出这个组件、平台、架构的文件（与服务器的规则一致：架构为 universal 的通用包，或没指定架构时都算）。
/// 文件名里必须带着这个版本号：不让来源拿一个旧的（同样签过名的）文件冒充新版本，把客户端降级。
fn pick_from_sums(sums: &str, component: &str, platform: &str, arch: &str, version: &str) -> Option<(String, String)> {
    parse_sums(sums).into_iter().find(|(name, _)| {
        name.contains(version)
            && galaxy_proto::update::classify_asset(name).is_some_and(|(c, p, a)| c == component && p == platform && (a == "universal" || arch.is_empty() || a == arch))
    })
}

/// 地址里记着的查询条件：(component, platform, arch, current)
fn query_of(url: &str) -> Option<(String, String, String, String)> {
    let q = url.split_once(QUERY_MARK)?.1;
    let get = |k: &str| q.split('&').find_map(|kv| kv.strip_prefix(k).and_then(|v| v.strip_prefix('='))).unwrap_or("").to_string();
    Some((get("component"), get("platform"), get("arch"), get("current")))
}

/// 下载到 `dest`，核对 SHA-256（不一致删掉并报错）。`progress(已下载, 总数)`。
///
/// 服务器只镜像最近几个版本，检查之后又出了新版本时，当初给的文件可能已被清掉（404）：这时按当初的条件重新查一次，
/// 改下最新的那个（同样验过签名、核对 SHA-256）。界面上显示的版本号可能比实际装上的旧，装好后以程序自己的版本为准。
pub async fn download(api: &Api, info: &UpdateInfo, dest: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    match download_one(api, info, dest, progress).await {
        Err(ClientError::NotFound(e)) => {
            let Some((component, platform, arch, current)) = query_of(&info.url) else { return Err(ClientError::NotFound(e)) };
            tracing::info!("更新包 {} 在服务器上已经没有了，重新查询", info.file_name);
            match check(api, &component, &platform, &arch, &current).await? {
                Some(fresh) if fresh.url != info.url => {
                    tracing::info!("改下 {}", fresh.file_name);
                    download_one(api, &fresh, dest, progress).await
                }
                _ => Err(ClientError::NotFound("服务器上已经没有这个版本的更新包，也没有更新的版本".into())),
            }
        }
        r => r,
    }
}

/// 下载更新包时连续这么久没收到数据就算断了
const DOWNLOAD_STALL: std::time::Duration = std::time::Duration::from_secs(60);

async fn download_one(api: &Api, info: &UpdateInfo, dest: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    let part = dest.with_extension("part");
    let path = info.url.split('#').next().unwrap_or(&info.url);
    let resp = if path.starts_with("https://") || path.starts_with("http://") {
        // 官网的文件：直接取，不带服务器的登录令牌
        let r = portal_http()?.get(path).timeout(Duration::from_secs(3600)).send().await.map_err(|e| ClientError::Network(e.to_string()))?;
        match r.status().as_u16() {
            200 => r,
            404 => return Err(ClientError::NotFound(format!("{PORTAL_LABEL}上已经没有 {}", info.file_name))),
            c => return Err(ClientError::Network(format!("从{PORTAL_LABEL}下载更新包失败（{c}）"))),
        }
    } else {
        api.get_stream(path).await?
    };
    let mut f = tokio::fs::File::create(&part).await.map_err(|e| ClientError::Other(e.to_string()))?;
    let mut h = Sha256::new();
    let mut done = 0u64;
    let mut s = resp.bytes_stream();
    // 整体只限 1 小时：慢没关系（跨境链路几十 KB/s 也要下完），但连接停住不动要尽早报出来，别让升级一直挂着
    loop {
        let c = match tokio::time::timeout(DOWNLOAD_STALL, s.next()).await {
            Ok(Some(c)) => c,
            Ok(None) => break,
            Err(_) => return Err(ClientError::Network(format!("下载更新包停住了：{} 秒没有收到数据（已下载 {done} / {} 字节）", DOWNLOAD_STALL.as_secs(), info.size))),
        };
        let c = c.map_err(|e| ClientError::Network(e.to_string()))?;
        h.update(&c);
        f.write_all(&c).await.map_err(|e| ClientError::Other(e.to_string()))?;
        done += c.len() as u64;
        progress(done, info.size.max(done));
    }
    f.flush().await.map_err(|e| ClientError::Other(e.to_string()))?;
    drop(f);
    let got = hex::encode(h.finalize());
    if got != info.sha256 {
        let _ = tokio::fs::remove_file(&part).await;
        return Err(ClientError::Protocol(format!("下载的更新包校验不对（应为 {}，实际 {got}）", info.sha256)));
    }
    tokio::fs::rename(&part, dest).await.map_err(|e| ClientError::Other(e.to_string()))?;
    Ok(())
}

#[cfg(test)]
mod tests {
    const SUMS: &str = "\
1111111111111111111111111111111111111111111111111111111111111111  LemonGalaxy-0.1.0.92-macOS.dmg
2222222222222222222222222222222222222222222222222222222222222222  LemonGalaxyWorker-0.1.0.92-macOS.dmg
3333333333333333333333333333333333333333333333333333333333333333  lemon-galaxy-worker-0.1.0.92-linux-x86_64
4444444444444444444444444444444444444444444444444444444444444444  lemon-galaxy-worker-0.1.0.92-linux-musl-x86_64
5555555555555555555555555555555555555555555555555555555555555555  LemonGalaxyWorker-0.1.0.92-windows-x64.zip
6666666666666666666666666666666666666666666666666666666666666666  LemonGalaxy-0.1.0.92-Android.apk
";

    #[test]
    fn pick_matches_server_rules() {
        let pick = |c, p, a| super::pick_from_sums(SUMS, c, p, a, "0.1.0.92").map(|x| x.0);
        assert_eq!(pick("control", "macos", "aarch64").as_deref(), Some("LemonGalaxy-0.1.0.92-macOS.dmg"));
        assert_eq!(pick("worker", "macos", "").as_deref(), Some("LemonGalaxyWorker-0.1.0.92-macOS.dmg"));
        assert_eq!(pick("worker", "linux", "x86_64").as_deref(), Some("lemon-galaxy-worker-0.1.0.92-linux-x86_64"));
        assert_eq!(pick("worker", "linux-musl", "x86_64").as_deref(), Some("lemon-galaxy-worker-0.1.0.92-linux-musl-x86_64"));
        assert_eq!(pick("worker-desktop", "windows", "x86_64").as_deref(), Some("LemonGalaxyWorker-0.1.0.92-windows-x64.zip"));
        assert_eq!(pick("mobile", "android", "").as_deref(), Some("LemonGalaxy-0.1.0.92-Android.apk"));
        assert_eq!(pick("worker", "linux", "aarch64"), None);
        // 文件名不带声称的版本号：不认（防止拿旧文件冒充新版本）
        assert_eq!(super::pick_from_sums(SUMS, "control", "macos", "", "0.1.0.99"), None);
    }

    /// 联网验证官网来源（默认不跑）：LEMON_GALAXY_UPDATE_PORTAL=<地址> cargo test -p galaxy-client --lib portal_live -- --ignored --nocapture
    #[tokio::test]
    #[ignore]
    async fn portal_live() {
        let r = super::check_portal("worker-desktop", "linux-deb", "aarch64", "0.1.0.1").await.expect("官网查询失败").expect("官网上没有更新");
        eprintln!("{} {} {} 字节 {}", r.version, r.file_name, r.size, r.url);
        let dir = std::env::temp_dir().join(format!("lg-portal-live-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let api = crate::api::Api::new(galaxy_net::ServerAddr::parse("https://127.0.0.1:9").unwrap(), "zh-Hans").unwrap();
        super::download(&api, &r, &dir.join(&r.file_name), &|_, _| {}).await.expect("下载或校验失败");
        eprintln!("下载并核对 SHA-256 通过：{}", dir.join(&r.file_name).display());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn portal_version_checks() {
        assert!(super::valid_version("0.1.0.92"));
        assert!(!super::valid_version("../x"));
        assert!(!super::valid_version("0.1.0.92/../.."));
        assert!(!super::valid_version(""));
    }

    #[test]
    fn query_roundtrip() {
        let url = format!("/api/v1/updates/files/12{}component=control&platform=macos&arch=&current=0.1.0.67", super::QUERY_MARK);
        assert_eq!(super::query_of(&url), Some(("control".into(), "macos".into(), "".into(), "0.1.0.67".into())));
        assert_eq!(super::query_of("/api/v1/updates/files/12"), None);
    }
}

/// 经服务器让自己账号下的一台被控端升级（`POST /devices/{id}/upgrade`）：请求用本机设备密钥签名、附本机设备证书，
/// 服务器只转发，由被控端核对。返回 `Some(Some(v))` 对方开始升级到 v；`Some(None)` 对方已是最新；
/// `None` 服务器或对方还不支持（调用方退回端到端的 MgmtReq::ApplyUpdate）。
pub async fn request_device_upgrade(
    api: &crate::api::Api,
    identity: &crate::identity::Identity,
    cert: &galaxy_proto::cert::SignedBlob,
    account_id: u64,
    target: galaxy_proto::DeviceId,
) -> crate::Result<Option<Option<String>>> {
    let req = galaxy_proto::cert::UpgradeRequest {
        v: 1,
        controller_device: identity.device_id,
        target_device: target,
        account_id,
        nonce: galaxy_crypto::random_bytes::<16>(),
        issued_at: galaxy_proto::now_ms(),
    };
    let body = galaxy_proto::api::UpgradeDeviceReq { cert: cert.clone(), request: galaxy_crypto::sign_upgrade_request(&identity.key, &req) };
    match api.post::<_, galaxy_proto::api::UpgradeDeviceResp>(&format!("/devices/{}/upgrade", target.to_hex()), &body).await {
        Ok(r) => Ok(Some(r.version)),
        Err(crate::ClientError::Auth { code, .. }) if code == "upgrade_unsupported" => Ok(None),
        // 老服务器没有这个接口（空的 404）
        Err(crate::ClientError::NotFound(m)) if m.trim().is_empty() => Ok(None),
        Err(e) => Err(e),
    }
}
