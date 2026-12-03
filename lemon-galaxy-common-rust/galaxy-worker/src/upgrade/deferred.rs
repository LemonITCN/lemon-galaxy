//! 稍后再换的文件（docs/auto-update.md 第 3 节第 6 步）。
//!
//! Windows 桌面端换整套时，除被控服务以外的文件（界面、资源、许可证）如果被别的程序开着且不许改名（等了约 10 秒还不放），
//! 不让它挡住整次更新：新版本照常装上，这个文件先留着旧的，新内容放到 `update/deferred/`，记在 `update/deferred.json`，
//! 被控服务每隔一会再换一次，直到换上为止。新版本不再要的旧文件（如改了名的资源）也记在这里，确认后删掉。
//!
//! 单独放一个文件而不放进 state.json：更新守护进程是旧版本的程序，它改 state.json 时不认识的字段会被丢掉。
//! 记录里带着版本号，只有那个版本的被控服务才接着换（换回旧版本、或又装了别的版本时作废）。

use super::files;
use crate::VERSION;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Deferred {
    /// 这些文件属于哪个版本
    #[serde(default)]
    pub version: String,
    #[serde(default)]
    pub items: Vec<Item>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub(crate) struct Item {
    pub target: PathBuf,
    /// 要换上的新内容（`update/deferred/` 里）；为空表示删掉 `target`（新版本不再要的旧文件）
    #[serde(default)]
    pub src: Option<PathBuf>,
}

/// 同一进程里换文件与记账不交错（服务里定时重试与「立即更新」可能同时来）
static LOCK: parking_lot::Mutex<()> = parking_lot::Mutex::new(());

fn root(data: &Path) -> PathBuf {
    super::update_dir(data).join("deferred")
}

fn json(data: &Path) -> PathBuf {
    super::update_dir(data).join("deferred.json")
}

pub(crate) fn load(data: &Path) -> Deferred {
    std::fs::read(json(data)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}

fn save(data: &Path, d: &Deferred) -> std::io::Result<()> {
    if d.items.is_empty() {
        clear_unlocked(data);
        return Ok(());
    }
    let p = json(data);
    std::fs::create_dir_all(super::update_dir(data))?;
    let tmp = p.with_extension("json.tmp");
    std::fs::write(&tmp, serde_json::to_vec_pretty(d).unwrap_or_default())?;
    std::fs::rename(&tmp, &p)
}

fn clear_unlocked(data: &Path) {
    let _ = std::fs::remove_file(json(data));
    files::remove_dir_best_effort(&root(data));
}

/// 作废（换回旧版本、开始装别的版本时）
pub(crate) fn clear(data: &Path) {
    let _g = LOCK.lock();
    clear_unlocked(data);
}

/// 记下 `version` 要稍后再换的文件：(新内容, 目标)。新内容复制进 `update/deferred/`（暂存目录确认后会删）。
pub(crate) fn stash(data: &Path, version: &str, pairs: &[(PathBuf, PathBuf)]) -> std::io::Result<()> {
    let _g = LOCK.lock();
    let mut d = load(data);
    if d.version != version {
        clear_unlocked(data);
        d = Deferred { version: version.to_string(), items: vec![] };
    }
    let base = root(data);
    for (src, target) in pairs {
        d.items.retain(|i| &i.target != target);
        let n = (0..).find(|n: &usize| !base.join(n.to_string()).exists()).unwrap_or(0);
        let keep = base.join(n.to_string()).join(target.file_name().unwrap_or_default());
        std::fs::create_dir_all(keep.parent().unwrap_or(&base))?;
        std::fs::copy(src, &keep)?;
        d.items.push(Item { target: target.clone(), src: Some(keep) });
    }
    save(data, &d)
}

/// 记下 `version` 不再要、要删掉的旧文件（不存在的不记）
pub(crate) fn remove_later(data: &Path, version: &str, targets: &[PathBuf]) -> std::io::Result<()> {
    let _g = LOCK.lock();
    let mut d = load(data);
    if d.version != version {
        clear_unlocked(data);
        d = Deferred { version: version.to_string(), items: vec![] };
    }
    for t in targets.iter().filter(|t| t.exists()) {
        if !d.items.iter().any(|i| &i.target == t) {
            d.items.push(Item { target: t.clone(), src: None });
        }
    }
    save(data, &d)
}

/// 再换一次（每个文件只试一次，不等）；返回还剩几个。不是本版本的记录直接作废。
pub(crate) fn retry(data: &Path) -> usize {
    retry_as(data, VERSION)
}

fn retry_as(data: &Path, version: &str) -> usize {
    let _g = LOCK.lock();
    let d = load(data);
    if d.items.is_empty() {
        return 0;
    }
    if d.version != version {
        tracing::info!("稍后再换的文件属于 {}（现在是 {version}），作废", d.version);
        clear_unlocked(data);
        return 0;
    }
    let mut left = vec![];
    for it in d.items {
        let done = match &it.src {
            Some(src) if !src.exists() => true,
            Some(src) if files::same_content(src, &it.target) => true,
            Some(src) => match files::install_file(src, &it.target, 0o755) {
                Ok(()) => {
                    tracing::info!("稍后再换的文件已换上：{}", it.target.display());
                    files::clean_old_of(&it.target);
                    true
                }
                Err(e) => {
                    tracing::debug!("{} 还换不了：{e}", it.target.display());
                    false
                }
            },
            None if !it.target.exists() => true,
            None => match std::fs::remove_file(&it.target) {
                Ok(()) => {
                    tracing::info!("已删掉新版本不再用的旧文件：{}", it.target.display());
                    true
                }
                Err(_) => false,
            },
        };
        if done {
            if let Some(src) = &it.src {
                let _ = std::fs::remove_file(src);
            }
        } else {
            left.push(it);
        }
    }
    let n = left.len();
    if let Err(e) = save(data, &Deferred { version: version.to_string(), items: left }) {
        tracing::warn!("写不了稍后再换的文件记录：{e}");
    }
    n
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("lg-upd-deferred-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn stash_retry_and_remove() {
        let d = tmp("basic");
        let data = d.join("data");
        let inst = d.join("inst");
        std::fs::create_dir_all(inst.join("Resources")).unwrap();
        let (a, b, gone) = (inst.join("Resources/a.ico"), inst.join("LICENSE.txt"), inst.join("Resources/old.ico"));
        std::fs::write(&a, b"old-a").unwrap();
        std::fs::write(&b, b"old-b").unwrap();
        std::fs::write(&gone, b"x").unwrap();
        let staged = d.join("staged");
        std::fs::create_dir_all(&staged).unwrap();
        std::fs::write(staged.join("a.ico"), b"new-a").unwrap();
        std::fs::write(staged.join("LICENSE.txt"), b"new-b").unwrap();
        stash(&data, "2.0", &[(staged.join("a.ico"), a.clone()), (staged.join("LICENSE.txt"), b.clone())]).unwrap();
        remove_later(&data, "2.0", &[gone.clone(), inst.join("Resources/missing.ico")]).unwrap();
        // 暂存目录没了也不影响（已复制进 update/deferred）
        std::fs::remove_dir_all(&staged).unwrap();
        let rec = load(&data);
        assert_eq!(rec.version, "2.0");
        assert_eq!(rec.items.len(), 3, "不存在的旧文件不记");
        assert_eq!(retry_as(&data, "2.0"), 0);
        assert_eq!(std::fs::read(&a).unwrap(), b"new-a");
        assert_eq!(std::fs::read(&b).unwrap(), b"new-b");
        assert!(!gone.exists());
        assert!(!json(&data).exists() && !root(&data).exists(), "都换完后记录与目录删掉");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[test]
    fn other_version_is_dropped() {
        let d = tmp("version");
        let data = d.join("data");
        let t = d.join("t.txt");
        std::fs::write(&t, b"old").unwrap();
        let s = d.join("s.txt");
        std::fs::write(&s, b"new").unwrap();
        stash(&data, "2.0", &[(s.clone(), t.clone())]).unwrap();
        // 换回了旧版本（或装了别的版本）：不再换
        assert_eq!(retry_as(&data, "1.0"), 0);
        assert_eq!(std::fs::read(&t).unwrap(), b"old");
        assert!(!json(&data).exists());
        // 新版本的记录盖掉旧版本的
        stash(&data, "2.0", &[(s.clone(), t.clone())]).unwrap();
        stash(&data, "3.0", &[(s.clone(), d.join("u.txt"))]).unwrap();
        let rec = load(&data);
        assert_eq!((rec.version.as_str(), rec.items.len()), ("3.0", 1));
        clear(&data);
        assert!(load(&data).items.is_empty());
        let _ = std::fs::remove_dir_all(&d);
    }

    /// Windows：被开着且不许改名的文件先留着，放开后再换上
    #[cfg(windows)]
    #[test]
    fn locked_file_waits_until_released() {
        use std::os::windows::fs::OpenOptionsExt;
        let d = tmp("locked");
        let data = d.join("data");
        let t = d.join("app.ico");
        std::fs::write(&t, b"old").unwrap();
        let s = d.join("new.ico");
        std::fs::write(&s, b"new").unwrap();
        // 只许读共享（不许删改），与 WPF 按地址加载图片时一样
        let held = std::fs::OpenOptions::new().read(true).share_mode(1).open(&t).unwrap();
        let err = files::install_file(&s, &t, 0o644).unwrap_err();
        assert!(err.to_string().contains("app.ico"), "{err}");
        assert!(!files::holders(&t).is_empty(), "查不到占用的程序");
        stash(&data, "2.0", &[(s.clone(), t.clone())]).unwrap();
        assert_eq!(retry_as(&data, "2.0"), 1);
        assert_eq!(std::fs::read(&t).unwrap(), b"old");
        drop(held);
        assert_eq!(retry_as(&data, "2.0"), 0);
        assert_eq!(std::fs::read(&t).unwrap(), b"new");
        files::clean_old_files(&d);
        let _ = std::fs::remove_dir_all(&d);
    }
}
