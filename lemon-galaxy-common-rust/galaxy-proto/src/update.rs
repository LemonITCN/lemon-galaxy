//! 自动更新：发布文件分类、版本比较、SHA256SUMS 解析与发布签名。
//!
//! 每次发布附 `SHA256SUMS.txt` 与它的签名 `SHA256SUMS.txt.sig`（Ed25519，域 `RELEASE_SIGN_DOMAIN`，base64）。
//! 客户端用内置的 `RELEASE_SIGN_PUBKEY` 验签名，再核对下载文件的 SHA-256 出现在清单里，才会安装。

/// LemonGalaxy 发布签名公钥（私钥只在 GitHub Actions 的密钥里）。
#[cfg(not(feature = "test-release-key"))]
pub const RELEASE_SIGN_PUBKEY: [u8; 32] = OFFICIAL_RELEASE_SIGN_PUBKEY;

/// 测试构建（打开 `test-release-key` 特性）只认测试密钥，不认正式密钥：端到端测试要发「可信的新版本」，
/// 正式私钥又只在发布任务里。特性默认关、发布构建从不打开，所以正式包只认正式密钥，不会被测试密钥绕过；
/// 测试构建反过来也装不了正式发布（两边互不相通）。发布任务会核对发布文件里没有测试公钥（.github/workflows/build.yml）。
#[cfg(feature = "test-release-key")]
pub const RELEASE_SIGN_PUBKEY: [u8; 32] = TEST_RELEASE_SIGN_PUBKEY;

#[cfg_attr(feature = "test-release-key", allow(dead_code))]
const OFFICIAL_RELEASE_SIGN_PUBKEY: [u8; 32] = [
    0x40, 0xd8, 0xac, 0x3e, 0x53, 0x0b, 0xac, 0x93, 0x13, 0x2b, 0x42, 0x16, 0xcf, 0x77, 0x3d, 0xff, 0x72, 0x56, 0x66, 0x1a, 0x0b, 0x82, 0xec, 0xc2, 0xc8, 0xfd, 0xcc, 0x4f, 0x60, 0xc4, 0x2f, 0x64,
];

/// 测试密钥的公钥。私钥种子公开写在仓库里（scripts/e2e-update.sh），任何人都能用它签名，所以只有测试构建认它。
/// 种子 = SHA-256("lemon-galaxy/test-release-key/v1: only trusted by builds with feature test-release-key")。
pub const TEST_RELEASE_SIGN_PUBKEY: [u8; 32] = [
    0xf8, 0xe1, 0x36, 0x53, 0x24, 0x73, 0x98, 0x0d, 0xad, 0xbe, 0x4f, 0x7f, 0x47, 0xbf, 0x93, 0xa9, 0xc7, 0x0b, 0xa6, 0x5f, 0xb6, 0x48, 0x05, 0x0b, 0x1e, 0x11, 0xa7, 0x92, 0x76, 0x87, 0xdd, 0x01,
];

/// 这是不是只认测试密钥的测试构建（启动时打警告，`version` 也会注明）。
pub const TEST_RELEASE_KEY: bool = cfg!(feature = "test-release-key");

pub const RELEASE_SIGN_DOMAIN: &[u8] = b"lemon-galaxy/release/v1";

pub const SUMS_FILE: &str = "SHA256SUMS.txt";
pub const SUMS_SIG_FILE: &str = "SHA256SUMS.txt.sig";

/// 被控端桌面端（界面 + 被控服务一起的安装包）的组件名。平台：windows / windows7 / windowsxp（压缩包），
/// linux-deb / linux-rpm（安装包）。被控服务自动更新时，装了桌面端的机器换整套，只装了命令行的照旧只换核心程序（`worker`）。
pub const WORKER_DESKTOP: &str = "worker-desktop";

/// 发布文件对应的 (组件, 平台, 架构)。组件：control / worker / worker-desktop / mobile / server。
pub fn classify_asset(name: &str) -> Option<(&'static str, &'static str, String)> {
    let lower = name.to_ascii_lowercase();
    if let Some(x) = classify_worker_desktop(&lower) {
        return Some(x);
    }
    if lower.ends_with("-macos.dmg") {
        return Some(if lower.starts_with("lemongalaxyworker-") { ("worker", "macos", "universal".into()) } else { ("control", "macos", "universal".into()) });
    }
    if lower.ends_with("-android.apk") {
        return Some(("mobile", "android", "universal".into()));
    }
    let arch_of = |s: &str| -> String {
        let a = s.rsplit('-').next().unwrap_or("");
        let a = a.split('.').next().unwrap_or("");
        match a {
            "x64" | "amd64" => "x86_64".into(),
            "arm64" => "aarch64".into(),
            other => other.into(),
        }
    };
    // musl 静态精简版（Alpine 等）单独算一个平台，不能和 glibc 版互相更新
    if lower.starts_with("lemon-galaxy-worker-") && lower.contains("-linux-musl-") {
        return Some(("worker", "linux-musl", arch_of(&lower)));
    }
    if lower.starts_with("lemon-galaxy-worker-") && lower.contains("-linux-") {
        return Some(("worker", "linux", arch_of(&lower)));
    }
    // Windows XP 兼容版（32 位）与 Windows 7 兼容版（Vista / 7 / 8，x64 与 32 位）各算一个平台，
    // 不能和 Windows 10 起的正式版互相更新
    if lower.starts_with("lemon-galaxy-worker-") && lower.contains("-windowsxp-") && lower.ends_with(".exe") {
        return Some(("worker", "windowsxp", arch_of(&lower)));
    }
    if lower.starts_with("lemon-galaxy-worker-") && lower.contains("-windows7-") && lower.ends_with(".exe") {
        return Some(("worker", "windows7", arch_of(&lower)));
    }
    if lower.starts_with("lemon-galaxy-worker-") && lower.contains("-windows-") && lower.ends_with(".exe") {
        return Some(("worker", "windows", arch_of(&lower)));
    }
    if lower.starts_with("lemongalaxy-") && lower.contains("-windows7-") && lower.ends_with(".zip") {
        return Some(("control", "windows7", arch_of(&lower)));
    }
    if lower.starts_with("lemongalaxy-") && lower.contains("-windows-") && lower.ends_with(".zip") {
        return Some(("control", "windows", arch_of(&lower)));
    }
    if lower.starts_with("lemon-galaxy-server-") && lower.contains("-linux-") && lower.ends_with(".tar.gz") {
        return Some(("server", "linux", arch_of(lower.trim_end_matches(".tar.gz"))));
    }
    if lower.starts_with("lemon-galaxy-server-") && lower.contains("-windows-") && lower.ends_with(".zip") {
        return Some(("server", "windows", arch_of(&lower)));
    }
    // macOS 服务器只有一个 Apple 芯片与 Intel 通用的包
    if lower.starts_with("lemon-galaxy-server-") && lower.contains("-macos-") && lower.ends_with(".tar.gz") {
        return Some(("server", "macos", "universal".into()));
    }
    None
}

/// 被控端桌面端的包：`LemonGalaxyWorker-<版本>-<windows-x64|windows-arm64|windows7-x64|windows7-x86|windowsxp-x86>.zip`、
/// `lemon-galaxy-worker_<版本>_<amd64|arm64>.deb`、`lemon-galaxy-worker-<版本>.<x86_64|aarch64>.rpm`（参数已转小写）。
fn classify_worker_desktop(lower: &str) -> Option<(&'static str, &'static str, String)> {
    let norm = |a: &str| -> Option<String> {
        Some(match a {
            "x64" | "amd64" | "x86_64" => "x86_64".into(),
            "arm64" | "aarch64" => "aarch64".into(),
            "x86" => "x86".into(),
            _ => return None,
        })
    };
    if let Some(rest) = lower.strip_prefix("lemongalaxyworker-").and_then(|r| r.strip_suffix(".zip")) {
        // <版本>-<平台>-<架构>
        let mut it = rest.rsplitn(3, '-');
        let (arch, plat, ver) = (it.next()?, it.next()?, it.next()?);
        if ver.is_empty() || !ver.starts_with(|c: char| c.is_ascii_digit()) {
            return None;
        }
        let plat = match plat {
            "windows" => "windows",
            "windows7" => "windows7",
            "windowsxp" => "windowsxp",
            _ => return None,
        };
        return Some((WORKER_DESKTOP, plat, norm(arch)?));
    }
    if let Some(rest) = lower.strip_prefix("lemon-galaxy-worker_").and_then(|r| r.strip_suffix(".deb")) {
        let (ver, arch) = rest.rsplit_once('_')?;
        if ver.is_empty() || !ver.starts_with(|c: char| c.is_ascii_digit()) {
            return None;
        }
        return Some((WORKER_DESKTOP, "linux-deb", norm(arch)?));
    }
    if let Some(rest) = lower.strip_prefix("lemon-galaxy-worker-").and_then(|r| r.strip_suffix(".rpm")) {
        let (ver, arch) = rest.rsplit_once('.')?;
        if ver.is_empty() || !ver.starts_with(|c: char| c.is_ascii_digit()) {
            return None;
        }
        return Some((WORKER_DESKTOP, "linux-rpm", norm(arch)?));
    }
    None
}

/// 本机架构在发布文件里的写法（32 位 x86 写作 `x86`）。
pub fn this_arch() -> &'static str {
    match std::env::consts::ARCH {
        "x86_64" => "x86_64",
        "aarch64" => "aarch64",
        other => other,
    }
}

/// 版本号按点分段的数字比较（`0.1.0.12` > `0.1.0.5`），非数字段按 0 算。
pub fn version_newer(candidate: &str, current: &str) -> bool {
    let parse = |v: &str| -> Vec<u64> { v.trim_start_matches('v').split(['.', '-', '+']).map(|p| p.parse().unwrap_or(0)).collect() };
    let (a, b) = (parse(candidate), parse(current));
    for i in 0..a.len().max(b.len()) {
        let (x, y) = (a.get(i).copied().unwrap_or(0), b.get(i).copied().unwrap_or(0));
        if x != y {
            return x > y;
        }
    }
    false
}

/// 解析 `sha256sum` 格式的清单：返回 (文件名, 小写十六进制 SHA-256)。
pub fn parse_sums(text: &str) -> Vec<(String, String)> {
    text.lines()
        .filter_map(|l| {
            let l = l.trim();
            let (h, n) = l.split_once(char::is_whitespace)?;
            let n = n.trim().trim_start_matches('*');
            (h.len() == 64 && h.chars().all(|c| c.is_ascii_hexdigit())).then(|| (n.to_string(), h.to_ascii_lowercase()))
        })
        .collect()
}

/// 发布说明（GitHub 发布页的 Markdown）整理成应用里「更新说明」显示的纯文字：
/// 只取「更新内容」那一节（发布页前面是下载表格、快速开始、代码签名，对应用内升级没用），列表项换成「• 」，
/// 去掉标题井号、链接（留文字）、粗体与代码标记、表格行，合并多余空行。没有「更新内容」这一节、又像发布页原文
/// （有表格或「下载」标题）的返回空串，界面显示「暂无更新说明」。已经整理过的文字再整理一遍不变（服务器、客户端各整理一次）。
pub fn app_release_notes(md: &str) -> String {
    let lines: Vec<&str> = md.lines().collect();
    let heading = |l: &str| -> Option<(usize, String)> {
        let t = l.trim_start();
        let n = t.chars().take_while(|c| *c == '#').count();
        (n > 0 && n <= 6 && t[n..].starts_with(' ')).then(|| (n, t[n..].trim().to_string()))
    };
    let is_changes = |title: &str| {
        let t = title.to_ascii_lowercase();
        title.contains("更新内容") || title.contains("更新说明") || t.contains("what's changed") || t == "changes" || t == "changelog"
    };
    let body: Vec<&str> = match lines.iter().position(|l| heading(l).map(|(_, t)| is_changes(&t)).unwrap_or(false)) {
        Some(i) => {
            let level = heading(lines[i]).map(|(n, _)| n).unwrap_or(2);
            let end = lines[i + 1..].iter().position(|l| heading(l).map(|(n, _)| n <= level).unwrap_or(false)).map(|e| i + 1 + e).unwrap_or(lines.len());
            lines[i + 1..end].to_vec()
        }
        None => {
            let raw_release_page = lines.iter().any(|l| l.trim_start().starts_with('|')) || lines.iter().any(|l| heading(l).map(|(_, t)| t.contains("下载") || t.eq_ignore_ascii_case("downloads")).unwrap_or(false));
            if raw_release_page {
                return String::new();
            }
            lines
        }
    };
    let mut out: Vec<String> = Vec::new();
    for l in body {
        let t = l.trim_end();
        if t.trim_start().starts_with('|') {
            continue;
        }
        let indent = t.len() - t.trim_start().len();
        let mut s = t.trim_start().to_string();
        if let Some((_, title)) = heading(&s) {
            s = title;
        } else if let Some(rest) = s.strip_prefix("- ").or_else(|| s.strip_prefix("* ")).or_else(|| s.strip_prefix("+ ")) {
            s = format!("{}• {}", "  ".repeat(indent / 2), rest.trim_start());
        }
        out.push(strip_inline_markdown(&s));
    }
    // 合并空行、去掉首尾空行
    let mut text = String::new();
    let mut blank = false;
    for l in out {
        if l.trim().is_empty() {
            blank = !text.is_empty();
            continue;
        }
        if blank {
            text.push('\n');
            blank = false;
        }
        text.push_str(&l);
        text.push('\n');
    }
    text.trim_end().to_string()
}

/// 行内 Markdown：链接留文字，去掉粗体 / 斜体 / 代码标记
fn strip_inline_markdown(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let chars: Vec<char> = s.chars().collect();
    let mut i = 0;
    while i < chars.len() {
        let c = chars[i];
        // [文字](链接) → 文字；![图](链接) 整个去掉
        if c == '[' || (c == '!' && chars.get(i + 1) == Some(&'[')) {
            let img = c == '!';
            let start = if img { i + 2 } else { i + 1 };
            if let Some(close) = chars[start..].iter().position(|x| *x == ']').map(|p| start + p) {
                if chars.get(close + 1) == Some(&'(') {
                    if let Some(end) = chars[close + 2..].iter().position(|x| *x == ')').map(|p| close + 2 + p) {
                        if !img {
                            out.extend(&chars[start..close]);
                        }
                        i = end + 1;
                        continue;
                    }
                }
            }
        }
        if c == '`' {
            i += 1;
            continue;
        }
        if (c == '*' || c == '_') && chars.get(i + 1) == Some(&c) {
            i += 2;
            continue;
        }
        out.push(c);
        i += 1;
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classify() {
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.5-macOS.dmg"), Some(("control", "macos", "universal".into())));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-macOS.dmg"), Some(("worker", "macos", "universal".into())));
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.5-Android.apk"), Some(("mobile", "android", "universal".into())));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5-linux-aarch64"), Some(("worker", "linux", "aarch64".into())));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5-linux-musl-x86_64"), Some(("worker", "linux-musl", "x86_64".into())));
        // 被控端桌面端（界面 + 被控服务）：装了桌面端的机器整套更新
        let d = |p: &'static str, a: &str| Some(("worker-desktop", p, a.to_string()));
        assert_eq!(classify_asset("lemon-galaxy-worker_0.1.0.5_amd64.deb"), d("linux-deb", "x86_64"));
        assert_eq!(classify_asset("lemon-galaxy-worker_0.1.0.5_arm64.deb"), d("linux-deb", "aarch64"));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5.x86_64.rpm"), d("linux-rpm", "x86_64"));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5.aarch64.rpm"), d("linux-rpm", "aarch64"));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-windows-x64.zip"), d("windows", "x86_64"));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-windows-arm64.zip"), d("windows", "aarch64"));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.62-windows7-x64.zip"), d("windows7", "x86_64"));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.62-windows7-x86.zip"), d("windows7", "x86"));
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.62-windowsxp-x86.zip"), d("windowsxp", "x86"));
        // 认不出的平台、架构，以及 Mac 被控端（DMG，归 worker / macos）不算桌面端包
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-linux-x64.zip"), None);
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-windows-mips.zip"), None);
        assert_eq!(classify_asset("LemonGalaxyWorker-windows-x64.zip"), None);
        assert_eq!(classify_asset("lemon-galaxy-worker_0.1.0.5_i386.deb"), None);
        assert_eq!(classify_asset("lemon-galaxy-worker-debuginfo.x86_64.rpm"), None);
        assert_eq!(classify_asset("LemonGalaxyWorker-0.1.0.5-macOS.dmg"), Some(("worker", "macos", "universal".into())));
        // 主控端的 Windows 压缩包不受影响
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.5-windows-arm64.zip"), Some(("control", "windows", "aarch64".into())));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5-windows-x86_64.exe"), Some(("worker", "windows", "x86_64".into())));
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.5-windows-x64.zip"), Some(("control", "windows", "x86_64".into())));
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-linux-x86_64.tar.gz"), Some(("server", "linux", "x86_64".into())));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.5-windows7-x86_64.exe"), Some(("worker", "windows7", "x86_64".into())));
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.12-windows7-x64.zip"), Some(("control", "windows7", "x86_64".into())));
        // 32 位：Vista / 7 / 8 与 XP 各一份，架构都是 x86，平台名不同
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.40-windows7-x86.exe"), Some(("worker", "windows7", "x86".into())));
        assert_eq!(classify_asset("lemon-galaxy-worker-0.1.0.40-windowsxp-x86.exe"), Some(("worker", "windowsxp", "x86".into())));
        assert_eq!(classify_asset("LemonGalaxy-0.1.0.12-windows-x64.zip"), Some(("control", "windows", "x86_64".into())));
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-linux-aarch64.tar.gz"), Some(("server", "linux", "aarch64".into())));
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-windows-x86_64.zip"), Some(("server", "windows", "x86_64".into())));
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-windows-aarch64.zip"), Some(("server", "windows", "aarch64".into())));
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-macos-universal.tar.gz"), Some(("server", "macos", "universal".into())));
        // 服务器的 Windows 包只认 zip
        assert_eq!(classify_asset("lemon-galaxy-server-0.1.0.5-windows-x86_64.exe"), None);
        assert_eq!(classify_asset("SHA256SUMS.txt"), None);
    }

    /// 正式构建只认正式密钥；测试密钥只在打开 test-release-key 特性的测试构建里生效。
    #[test]
    fn release_key() {
        assert_ne!(OFFICIAL_RELEASE_SIGN_PUBKEY, TEST_RELEASE_SIGN_PUBKEY);
        assert_eq!(TEST_RELEASE_KEY, cfg!(feature = "test-release-key"));
        let want = if TEST_RELEASE_KEY { TEST_RELEASE_SIGN_PUBKEY } else { OFFICIAL_RELEASE_SIGN_PUBKEY };
        assert_eq!(RELEASE_SIGN_PUBKEY, want);
    }

    #[test]
    fn versions() {
        assert!(version_newer("0.1.0.12", "0.1.0.5"));
        assert!(!version_newer("0.1.0.5", "0.1.0.5"));
        assert!(version_newer("v0.2.0", "0.1.9.99"));
        assert!(!version_newer("0.1.0", "0.1.0.1"));
    }

    #[test]
    fn sums() {
        let t = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  a.bin\nbad line\n";
        assert_eq!(parse_sums(t), vec![("a.bin".to_string(), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855".to_string())]);
    }
    #[test]
    fn release_notes_for_app() {
        let page = "## 下载\n\n| 用途 | 系统 | 文件 |\n|---|---|---|\n| Mac | macOS | [a.dmg](https://x/a.dmg) |\n\n### 快速开始\n\n1. 装服务\n\n## 代码签名\n\n说明\n\n## 更新内容\n\n- 远程桌面光标：**本机**光标按远端形状显示\n- 中转按丢包选路（见 [协议](https://x/p.md)）`relay`\n";
        let t = app_release_notes(page);
        assert_eq!(t, "• 远程桌面光标：本机光标按远端形状显示\n• 中转按丢包选路（见 协议）relay");
        // 整理过的再整理一遍不变
        assert_eq!(app_release_notes(&t), t);
        let multi = "版本 0.1.0.88\n• 甲\n\n版本 0.1.0.85\n• 乙";
        assert_eq!(app_release_notes(multi), multi);
        // 只有下载表格的发布页：没有可显示的说明
        assert_eq!(app_release_notes("## 下载\n\n| a | b |\n|---|---|\n| x | y |\n"), "");
        // 「更新内容」后面还有同级标题时只取这一节；嵌套列表缩进保留
        let t = app_release_notes("## 更新内容\n\n- 甲\n  - 甲一\n\n## 其他\n\n- 丙\n");
        assert_eq!(t, "• 甲\n  • 甲一");
        assert_eq!(app_release_notes(""), "");
    }
}
