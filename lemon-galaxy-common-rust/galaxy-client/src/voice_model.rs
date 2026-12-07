//! 语音输入模型的下载（手机端第一次按住说话时）：先从自己的服务器取，取不到再从官网取，
//! 每个文件按 galaxy-proto 里写死的 SHA-256 核对（服务器与官网都只是转发）。
//! 断点续传、断线重试与更新包共用（`update::download_retrying`）：没下完的部分留在 `<文件名>.<SHA 前 16 位>.part`。
//!
//! 为什么先服务器：私有化部署的手机多半连得上自己的服务器（内网也行），官网不一定；服务器上没有时
//! 服务器会自己从官网补上，下次就有了。两边都不行才报错。

use crate::api::Api;
use crate::error::{ClientError, Result};
use crate::update::{download_retrying, UpdateInfo};
use galaxy_proto::voice::{ModelFile, VoiceModel, PORTAL_BASE, SERVER_PATH};
use std::path::Path;

/// 下好、核对过之后写的标记文件（内容是模型 ID）；有它且各文件大小对得上就算可用
const READY_MARK: &str = ".ready";

/// 模型目录里的文件是否齐全可用（只看标记与大小，不重算摘要，打开远程桌面时调用要快）
pub fn is_ready(model: &VoiceModel, dir: &Path) -> bool {
    let mark_ok = std::fs::read_to_string(dir.join(READY_MARK)).is_ok_and(|s| s.trim() == model.id);
    mark_ok && model.files.iter().all(|f| std::fs::metadata(dir.join(f.name)).is_ok_and(|m| m.len() == f.size))
}

/// 下载来源
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Source {
    Server,
    Portal,
}

/// 官网来源；`LEMON_GALAXY_UPDATE_PORTAL=off`（不想有对外请求的内网）时不查官网，与自动更新一致
fn portal_enabled() -> bool {
    !matches!(std::env::var("LEMON_GALAXY_UPDATE_PORTAL").as_deref(), Ok("off" | "0" | "false"))
}

fn url_of(source: Source, model: &VoiceModel, f: &ModelFile) -> String {
    match source {
        Source::Server => format!("{SERVER_PATH}{}/{}", model.id, f.name),
        Source::Portal => format!("{PORTAL_BASE}{}/{}", model.id, f.name),
    }
}

/// 把模型下到 `dir`（没有就建），全部核对通过后写标记。已经下好的文件（大小对、摘要对）不再下。
/// `progress(已下载, 总数)` 按整个模型算。
pub async fn ensure(api: &Api, model: &VoiceModel, dir: &Path, progress: &(dyn Fn(u64, u64) + Send + Sync)) -> Result<()> {
    if is_ready(model, dir) {
        let t = model.total_size();
        progress(t, t);
        return Ok(());
    }
    tokio::fs::create_dir_all(dir).await.map_err(|e| ClientError::Other(format!("建不了模型目录：{e}")))?;
    let _ = tokio::fs::remove_file(dir.join(READY_MARK)).await;
    let total = model.total_size();
    let mut base = 0u64;
    // 先服务器；服务器取某个文件失败后，这个和后面的文件都改从官网取
    let mut source = Source::Server;
    let mut server_err: Option<String> = None;
    for f in model.files {
        let dest = dir.join(f.name);
        if file_ok(&dest, f).await {
            base += f.size;
            progress(base, total);
            continue;
        }
        let _ = tokio::fs::remove_file(&dest).await;
        let at = base;
        let p = move |d: u64, _t: u64| progress(at + d.min(f.size), total);
        loop {
            let info = UpdateInfo { version: model.id.into(), file_name: f.name.into(), size: f.size, sha256: f.sha256.into(), url: url_of(source, model, f), notes: String::new() };
            match download_retrying(api, &info, &dest, &p).await {
                Ok(()) => break,
                Err(e) if source == Source::Server && portal_enabled() => {
                    tracing::info!("语音模型 {} 从服务器取不到（{e}），改从官网取", f.name);
                    server_err = Some(e.to_string());
                    source = Source::Portal;
                }
                Err(e) => {
                    let msg = match &server_err {
                        Some(s) if source == Source::Portal => format!("服务器：{s}；官网：{e}"),
                        _ => e.to_string(),
                    };
                    return Err(match e {
                        ClientError::Network(_) | ClientError::NotFound(_) => ClientError::Network(format!("语音模型下载失败（{msg}）")),
                        _ => ClientError::Other(format!("语音模型下载失败（{msg}）")),
                    });
                }
            }
        }
        base += f.size;
        progress(base, total);
    }
    tokio::fs::write(dir.join(READY_MARK), model.id).await.map_err(|e| ClientError::Other(e.to_string()))?;
    Ok(())
}

/// 已有的文件大小对、摘要也对（上次下完但没写标记就被打断时）
async fn file_ok(path: &Path, f: &ModelFile) -> bool {
    let Ok(m) = tokio::fs::metadata(path).await else { return false };
    if m.len() != f.size {
        return false;
    }
    let p = path.to_path_buf();
    let want = f.sha256;
    tokio::task::spawn_blocking(move || {
        use sha2::{Digest, Sha256};
        use std::io::Read;
        let Ok(mut file) = std::fs::File::open(&p) else { return false };
        let mut h = Sha256::new();
        let mut buf = vec![0u8; 256 * 1024];
        loop {
            match file.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => h.update(&buf[..n]),
                Err(_) => return false,
            }
        }
        hex::encode(h.finalize()) == want
    })
    .await
    .unwrap_or(false)
}

#[cfg(test)]
mod tests {
    use super::*;

    const DATA: &[u8] = b"hello voice";
    // is_ready 只看标记与大小，摘要随便填
    const FILES: &[ModelFile] = &[ModelFile { name: "a.txt", size: 11, sha256: "0000000000000000000000000000000000000000000000000000000000000000" }];
    const M: VoiceModel = VoiceModel { id: "test-model", files: FILES };

    fn tmpdir(tag: &str) -> std::path::PathBuf {
        let d = std::env::temp_dir().join(format!("lg-voice-{tag}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn urls() {
        assert_eq!(url_of(Source::Server, &M, &FILES[0]), "/api/v1/voice-models/test-model/a.txt");
        assert_eq!(url_of(Source::Portal, &M, &FILES[0]), "https://product.lemonit.cn/lemon-galaxy/voice-models/test-model/a.txt");
    }

    #[test]
    fn ready_needs_mark_and_sizes() {
        let d = tmpdir("ready");
        assert!(!is_ready(&M, &d));
        std::fs::write(d.join("a.txt"), DATA).unwrap();
        assert!(!is_ready(&M, &d), "没有标记");
        std::fs::write(d.join(READY_MARK), "other-model").unwrap();
        assert!(!is_ready(&M, &d), "标记是别的模型");
        std::fs::write(d.join(READY_MARK), "test-model").unwrap();
        assert!(is_ready(&M, &d));
        std::fs::write(d.join("a.txt"), b"short").unwrap();
        assert!(!is_ready(&M, &d), "大小不对");
        let _ = std::fs::remove_dir_all(&d);
    }

    #[tokio::test]
    async fn existing_file_checked_by_hash() {
        use sha2::{Digest, Sha256};
        let want = hex::encode(Sha256::digest(DATA));
        let f = ModelFile { name: "a.txt", size: DATA.len() as u64, sha256: Box::leak(want.into_boxed_str()) };
        let d = tmpdir("hash");
        assert!(!file_ok(&d.join("a.txt"), &f).await);
        std::fs::write(d.join("a.txt"), DATA).unwrap();
        assert!(file_ok(&d.join("a.txt"), &f).await);
        std::fs::write(d.join("a.txt"), b"hello VOICE").unwrap();
        assert!(!file_ok(&d.join("a.txt"), &f).await, "大小一样内容不同");
        let _ = std::fs::remove_dir_all(&d);
    }
}
