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
/// 断点续传：没下完的部分留在 `dest` 旁边的 `<文件名>.<SHA-256 前 16 位>.part`，再下同一个文件时从断开处接着下
/// （服务器、官网支持 Range 时；不支持的从头下）。下载中途网络断了自动接着重试几次。
///
/// 服务器只镜像最近几个版本，检查之后又出了新版本时，当初给的文件可能已被清掉（404）：这时按当初的条件重新查一次，
/// 改下最新的那个（同样验过签名、核对 SHA-256）。界面上显示的版本号可能比实际装上的旧，装好后以程序自己的版本为准。
pub async fn download(api: &Api, info: &UpdateInfo, dest: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    match download_retrying(api, info, dest, progress).await {
        Err(ClientError::NotFound(e)) => {
            let Some((component, platform, arch, current)) = query_of(&info.url) else { return Err(ClientError::NotFound(e)) };
            tracing::info!("更新包 {} 在服务器上已经没有了，重新查询", info.file_name);
            match check(api, &component, &platform, &arch, &current).await? {
                Some(fresh) if fresh.url != info.url => {
                    tracing::info!("改下 {}", fresh.file_name);
                    download_retrying(api, &fresh, dest, progress).await
                }
                _ => Err(ClientError::NotFound("服务器上已经没有这个版本的更新包，也没有更新的版本".into())),
            }
        }
        r => r,
    }
}

/// 下载更新包时连续这么久没收到数据就算断了
const DOWNLOAD_STALL: std::time::Duration = std::time::Duration::from_secs(60);
/// 网络断开后自动接着下的次数（每次从断开处续传）
const DOWNLOAD_RETRIES: u32 = 3;

pub(crate) async fn download_retrying(api: &Api, info: &UpdateInfo, dest: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    let mut attempt = 0;
    loop {
        match download_one(api, info, dest, progress).await {
            Err(ClientError::Network(e)) if attempt < DOWNLOAD_RETRIES => {
                attempt += 1;
                tracing::warn!("下载更新包断开（{e}），{} 秒后接着下（第 {attempt} 次）", attempt * 3);
                tokio::time::sleep(Duration::from_secs(u64::from(attempt) * 3)).await;
            }
            r => return r,
        }
    }
}

/// 没下完的部分：`<文件名>.<SHA-256 前 16 位>.part`（换了文件就不会接到别的文件后面）
fn part_path(dest: &Path, sha256: &str) -> std::path::PathBuf {
    let name = dest.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_else(|| "update".into());
    let tag: String = sha256.chars().filter(|c| c.is_ascii_hexdigit()).take(16).collect();
    dest.with_file_name(format!("{name}.{}.part", if tag.is_empty() { "x" } else { &tag }))
}

/// 同一个目标的其他没下完的部分（别的版本的、老版本内核留下的 `<文件名去掉扩展名>.part`）删掉
async fn remove_stale_parts(dest: &Path, keep: &Path) {
    let (Some(dir), Some(name)) = (dest.parent(), dest.file_name().map(|n| n.to_string_lossy().into_owned())) else { return };
    let _ = tokio::fs::remove_file(dest.with_extension("part")).await;
    let Ok(mut rd) = tokio::fs::read_dir(dir).await else { return };
    while let Ok(Some(e)) = rd.next_entry().await {
        let n = e.file_name().to_string_lossy().into_owned();
        if n.starts_with(&format!("{name}.")) && n.ends_with(".part") && e.path() != keep {
            let _ = tokio::fs::remove_file(e.path()).await;
        }
    }
}

/// 已经下到的部分算进摘要，返回字节数
async fn hash_existing(part: &Path, h: &mut Sha256) -> std::io::Result<u64> {
    use tokio::io::AsyncReadExt;
    let mut f = tokio::fs::File::open(part).await?;
    let mut buf = vec![0u8; 256 * 1024];
    let mut n = 0u64;
    loop {
        let k = f.read(&mut buf).await?;
        if k == 0 {
            return Ok(n);
        }
        h.update(&buf[..k]);
        n += k as u64;
    }
}

/// 206 的 Content-Range 起点是不是我们要的
fn range_starts_at(resp: &reqwest::Response, offset: u64) -> bool {
    resp.headers()
        .get(reqwest::header::CONTENT_RANGE)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("bytes "))
        .and_then(|v| v.split('-').next())
        .and_then(|v| v.trim().parse::<u64>().ok())
        == Some(offset)
}

async fn download_one(api: &Api, info: &UpdateInfo, dest: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    let io = |e: std::io::Error| ClientError::Other(e.to_string());
    let part = part_path(dest, &info.sha256);
    remove_stale_parts(dest, &part).await;
    // 上次没下完的接着下：先把已有部分算进摘要
    let mut h = Sha256::new();
    let mut have = match tokio::fs::metadata(&part).await {
        Ok(m) if m.len() > 0 && (info.size == 0 || m.len() <= info.size) => hash_existing(&part, &mut h).await.unwrap_or(0),
        _ => 0,
    };
    if have == 0 {
        h = Sha256::new();
    }
    if have > 0 && have == info.size {
        // 上次其实下完了（改名前断了）：直接核对
        return finish(&part, dest, h, info).await;
    }
    let path = info.url.split('#').next().unwrap_or(&info.url);
    let resp = if path.starts_with("https://") || path.starts_with("http://") {
        // 官网的文件：直接取，不带服务器的登录令牌
        let mut rq = portal_http()?.get(path).timeout(Duration::from_secs(3600));
        if have > 0 {
            rq = rq.header(reqwest::header::RANGE, format!("bytes={have}-"));
        }
        let r = rq.send().await.map_err(|e| ClientError::Network(e.to_string()))?;
        match r.status().as_u16() {
            200 | 206 => r,
            404 => return Err(ClientError::NotFound(format!("{PORTAL_LABEL}上已经没有 {}", info.file_name))),
            416 => r,
            c => return Err(ClientError::Network(format!("从{PORTAL_LABEL}下载更新包失败（{c}）"))),
        }
    } else {
        api.get_stream_from(path, have).await?
    };
    if resp.status() == reqwest::StatusCode::RANGE_NOT_SATISFIABLE {
        // 续传的起点不在文件里（文件变了）：丢掉已有部分，重试时从头下
        let _ = tokio::fs::remove_file(&part).await;
        return Err(ClientError::Network("续传失败，从头重新下载".into()));
    }
    let resumed = have > 0 && resp.status().as_u16() == 206 && range_starts_at(&resp, have);
    let mut f = if resumed {
        tracing::info!("更新包 {} 从 {have} 字节处接着下载", info.file_name);
        tokio::fs::OpenOptions::new().append(true).open(&part).await.map_err(io)?
    } else {
        // 从头下（第一次下，或对方不支持续传回了整个文件）
        have = 0;
        h = Sha256::new();
        tokio::fs::File::create(&part).await.map_err(io)?
    };
    let mut done = have;
    progress(done, info.size.max(done));
    let mut s = resp.bytes_stream();
    // 整体只限 1 小时：慢没关系（跨境链路几十 KB/s 也要下完），但连接停住不动要尽早报出来，别让升级一直挂着。
    // 断了的时候已经写下的部分留着（先刷到盘上），下次从这里接着下
    let failed = loop {
        let c = match tokio::time::timeout(DOWNLOAD_STALL, s.next()).await {
            Ok(Some(Ok(c))) => c,
            Ok(None) => break None,
            Ok(Some(Err(e))) => break Some(ClientError::Network(e.to_string())),
            Err(_) => break Some(ClientError::Network(format!("下载更新包停住了：{} 秒没有收到数据（已下载 {done} / {} 字节）", DOWNLOAD_STALL.as_secs(), info.size))),
        };
        if info.size > 0 && done + c.len() as u64 > info.size {
            drop(f);
            let _ = tokio::fs::remove_file(&part).await;
            return Err(ClientError::Protocol(format!("下载的更新包比清单说的大（{} 字节）", info.size)));
        }
        h.update(&c);
        if let Err(e) = f.write_all(&c).await {
            break Some(io(e));
        }
        done += c.len() as u64;
        progress(done, info.size.max(done));
    };
    f.flush().await.map_err(io)?;
    drop(f);
    if let Some(e) = failed {
        return Err(e);
    }
    finish(&part, dest, h, info).await
}

/// 核对 SHA-256，对了改名成 `dest`；不对删掉（下次从头下）
async fn finish(part: &Path, dest: &Path, h: Sha256, info: &UpdateInfo) -> Result<()> {
    let got = hex::encode(h.finalize());
    if got != info.sha256 {
        let _ = tokio::fs::remove_file(part).await;
        return Err(ClientError::Protocol(format!("下载的更新包校验不对（应为 {}，实际 {got}）", info.sha256)));
    }
    tokio::fs::rename(part, dest).await.map_err(|e| ClientError::Other(e.to_string()))?;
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

    /// 断点续传：第一次只收到一半就断了，再下时带 Range 从断开处接着下，拼起来核对 SHA-256 通过；
    /// 对方不支持续传（回 200 整个文件）时从头下；已有部分属于别的文件时不会接上去
    #[tokio::test]
    async fn download_resumes_after_cut() {
        use sha2::Digest;
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let data: Vec<u8> = (0..300_000u32).map(|i| (i % 251) as u8).collect();
        let sha = hex::encode(sha2::Sha256::digest(&data));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        // 每次请求带的 Range 起点（没带记 None）；cut[i] 为真时第 i 次请求只发一半就断；ranges_ok 为假时不认 Range
        let seen = std::sync::Arc::new(parking_lot::Mutex::new(Vec::<Option<usize>>::new()));
        let cut = std::sync::Arc::new(parking_lot::Mutex::new(vec![true]));
        let ranges_ok = std::sync::Arc::new(std::sync::atomic::AtomicBool::new(true));
        let (d, seen2, cut2, ok2) = (data.clone(), seen.clone(), cut.clone(), ranges_ok.clone());
        tokio::spawn(async move {
            loop {
                let Ok((mut s, _)) = listener.accept().await else { return };
                let mut buf = vec![0u8; 8192];
                let k = s.read(&mut buf).await.unwrap_or(0);
                let req = String::from_utf8_lossy(&buf[..k]).to_ascii_lowercase();
                let start = req.lines().find_map(|l| l.strip_prefix("range: bytes=")).and_then(|v| v.trim().trim_end_matches('-').parse::<usize>().ok());
                let i = {
                    let mut g = seen2.lock();
                    g.push(start);
                    g.len() - 1
                };
                let short = cut2.lock().get(i).copied().unwrap_or(false);
                let (head, body) = match start.filter(|_| ok2.load(std::sync::atomic::Ordering::SeqCst)) {
                    Some(st) => (format!("HTTP/1.1 206 Partial Content\r\nContent-Length: {}\r\nContent-Range: bytes {st}-{}/{}\r\nConnection: close\r\n\r\n", d.len() - st, d.len() - 1, d.len()), &d[st..]),
                    None => (format!("HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", d.len()), &d[..]),
                };
                let _ = s.write_all(head.as_bytes()).await;
                let _ = s.write_all(if short { &body[..body.len() / 2] } else { body }).await;
                let _ = s.shutdown().await;
            }
        });
        let dir = std::env::temp_dir().join(format!("lg-resume-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let dest = dir.join("LemonGalaxy-9.9.9.9-Android.apk");
        let info = super::UpdateInfo { version: "9.9.9.9".into(), file_name: "LemonGalaxy-9.9.9.9-Android.apk".into(), size: data.len() as u64, sha256: sha.clone(), url: format!("http://{addr}/f"), notes: String::new() };
        let api = crate::api::Api::new(galaxy_net::ServerAddr::parse("https://127.0.0.1:9").unwrap(), "zh-Hans").unwrap();
        // 别的版本留下的半截文件：要被清掉
        let stale = dir.join("LemonGalaxy-9.9.9.9-Android.apk.0000000000000000.part");
        std::fs::write(&stale, b"old").unwrap();

        // 1. 第一次只收到一半：报网络错误，半截文件留着
        let e = super::download_one(&api, &info, &dest, &|_, _| {}).await.expect_err("只收到一半应该失败");
        assert!(matches!(e, crate::error::ClientError::Network(_)), "{e:?}");
        let part = super::part_path(&dest, &sha);
        let half = std::fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
        assert_eq!(half, data.len() as u64 / 2, "断开前收到的部分要留着");
        assert!(!stale.exists(), "别的版本的半截文件要删掉");

        // 2. 再下：带 Range 从一半处接着下，进度从一半开始，拼起来校验通过
        let first = std::sync::Arc::new(std::sync::atomic::AtomicU64::new(u64::MAX));
        let f2 = first.clone();
        super::download_one(&api, &info, &dest, &move |done, _| {
            let _ = f2.compare_exchange(u64::MAX, done, std::sync::atomic::Ordering::SeqCst, std::sync::atomic::Ordering::SeqCst);
        })
        .await
        .expect("续传后应该下完并校验通过");
        assert_eq!(std::fs::read(&dest).unwrap(), data);
        assert!(!part.exists());
        assert_eq!(first.load(std::sync::atomic::Ordering::SeqCst), half, "进度应从断开处开始");
        assert_eq!(seen.lock().clone(), vec![None, Some(half as usize)]);

        // 3. 对方不认 Range（回 200 整个文件）：从头下，照样校验通过
        std::fs::remove_file(&dest).unwrap();
        std::fs::write(&part, &data[..1000]).unwrap();
        ranges_ok.store(false, std::sync::atomic::Ordering::SeqCst);
        super::download_one(&api, &info, &dest, &|_, _| {}).await.expect("不支持续传时从头下");
        assert_eq!(std::fs::read(&dest).unwrap(), data);

        // 4. 已有部分其实不是这个文件的（内容不对）：校验失败、删掉，下次从头下
        std::fs::remove_file(&dest).unwrap();
        ranges_ok.store(true, std::sync::atomic::Ordering::SeqCst);
        std::fs::write(&part, vec![0u8; 1000]).unwrap();
        let e = super::download_one(&api, &info, &dest, &|_, _| {}).await.expect_err("接到不对的半截上应校验失败");
        assert!(matches!(e, crate::error::ClientError::Protocol(_)), "{e:?}");
        assert!(!part.exists(), "校验失败要删掉，下次从头下");
        super::download_one(&api, &info, &dest, &|_, _| {}).await.expect("删掉后从头下");
        assert_eq!(std::fs::read(&dest).unwrap(), data);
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
