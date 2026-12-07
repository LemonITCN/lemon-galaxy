//! 语音输入模型分发：手机端第一次按住说话时从这里下 sherpa-onnx 模型（`GET /api/v1/voice-models/<模型>/<文件>`，
//! 支持 Range 续传）。模型与文件清单、每个文件的 SHA-256 在 galaxy-proto 的 voice 模块里写死，只发清单里的文件。
//!
//! 文件放在 `<数据目录>/voice-models/<模型>/`。可以由管理员手动放（内网、连不上官网时），
//! 没有时服务器回 404（客户端改从官网取），同时在后台从官网 product.lemonit.cn 补齐（逐个核对 SHA-256），下次就有了。
//! `LEMON_GALAXY_UPDATE_PORTAL=off` 时不去官网补（与自动更新一致）。

use crate::error::{AppError, AppResult};
use crate::state::St;
use axum::extract::{Path, State};
use axum::http::{HeaderMap, StatusCode};
use axum::response::Response;
use galaxy_proto::voice::{model, VoiceModel, PORTAL_BASE};
use parking_lot::Mutex;
use std::collections::HashMap;
use std::path::PathBuf;
use std::time::{Duration, Instant};

/// 补齐失败后多久再试
const MIRROR_RETRY: Duration = Duration::from_secs(10 * 60);

fn models_dir(st: &St) -> PathBuf {
    st.data_dir.join("voice-models")
}

/// 只认清单里的模型与文件，返回 (模型, 文件在磁盘上的位置)
fn resolve(root: &std::path::Path, model_id: &str, file: &str) -> Option<(&'static VoiceModel, PathBuf)> {
    let m = model(model_id)?;
    let f = m.file(file)?;
    Some((m, root.join(m.id).join(f.name)))
}

pub async fn file(State(st): State<St>, _u: crate::auth::User, Path((model_id, name)): Path<(String, String)>, headers: HeaderMap) -> AppResult<Response> {
    let Some((m, path)) = resolve(&models_dir(&st), &model_id, &name) else {
        return Err(AppError::new(StatusCode::NOT_FOUND, "not_found"));
    };
    let want = m.file(&name).map(|f| f.size).unwrap_or(0);
    // 大小不对的（手动放错、补到一半）当没有
    let ok = tokio::fs::metadata(&path).await.is_ok_and(|md| md.len() == want);
    if !ok {
        start_mirror(&st, m);
        return Err(AppError::new(StatusCode::NOT_FOUND, "not_found").detail("服务器上还没有这个语音模型，正在从官网补齐"));
    }
    crate::update::serve_file(&path, &name, &headers).await
}

/// 正在补齐的模型，与上次失败的时间
static MIRROR: Mutex<Option<HashMap<&'static str, MirrorState>>> = Mutex::new(None);

#[derive(Clone, Copy)]
enum MirrorState {
    Running,
    Failed(Instant),
}

fn portal_enabled() -> bool {
    !matches!(std::env::var("LEMON_GALAXY_UPDATE_PORTAL").as_deref(), Ok("off" | "0" | "false"))
}

/// 后台从官网补齐整个模型（同一个模型同时只有一个在补，失败后 10 分钟内不再试）
fn start_mirror(st: &St, m: &'static VoiceModel) {
    if !portal_enabled() {
        return;
    }
    {
        let mut g = MIRROR.lock();
        let map = g.get_or_insert_with(HashMap::new);
        match map.get(m.id) {
            Some(MirrorState::Running) => return,
            Some(MirrorState::Failed(at)) if at.elapsed() < MIRROR_RETRY => return,
            _ => {}
        }
        map.insert(m.id, MirrorState::Running);
    }
    let st = st.clone();
    tokio::spawn(async move {
        let r = mirror(&st, m).await;
        let mut g = MIRROR.lock();
        let map = g.get_or_insert_with(HashMap::new);
        match r {
            Ok(()) => {
                tracing::info!("语音模型 {} 已从官网补齐", m.id);
                map.remove(m.id);
            }
            Err(e) => {
                tracing::warn!("从官网补语音模型 {} 失败：{e:#}", m.id);
                map.insert(m.id, MirrorState::Failed(Instant::now()));
            }
        }
    });
}

async fn mirror(st: &St, m: &'static VoiceModel) -> anyhow::Result<()> {
    let dir = models_dir(st).join(m.id);
    tokio::fs::create_dir_all(&dir).await?;
    for f in m.files {
        let dest = dir.join(f.name);
        if tokio::fs::metadata(&dest).await.is_ok_and(|md| md.len() == f.size) {
            continue;
        }
        tracing::info!("从官网补语音模型文件 {}/{}（{} 字节）", m.id, f.name, f.size);
        crate::update::download(st, &format!("{PORTAL_BASE}{}/{}", m.id, f.name), &dest, f.sha256).await?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use galaxy_proto::voice::DEFAULT_MODEL;

    #[test]
    fn only_listed_files() {
        let root = std::path::Path::new("/data/voice-models");
        let (m, p) = resolve(root, DEFAULT_MODEL, "tokens.txt").unwrap();
        assert_eq!(m.id, DEFAULT_MODEL);
        assert_eq!(p, root.join(DEFAULT_MODEL).join("tokens.txt"));
        assert!(resolve(root, DEFAULT_MODEL, "../../keys/server.key").is_none());
        assert!(resolve(root, DEFAULT_MODEL, "nope.onnx").is_none());
        assert!(resolve(root, "..", "tokens.txt").is_none());
        assert!(resolve(root, "unknown-model", "tokens.txt").is_none());
    }
}
