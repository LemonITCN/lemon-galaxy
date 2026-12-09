//! 远程文件：Peer.files() / SshPeer.files() → FileClient；上传下载 → Transfer（暂停 / 继续 / 取消 + 进度事件）。
//! 本地路径一律是应用沙箱里的真实路径（DocumentViewPicker 给的 URI 要先在 ArkTS 侧拷进 / 拷出沙箱）。

use crate::session::{Peer, SshPeer};
use crate::{core_err, emit, CoreResult, JsCallback};
use galaxy_ffi as g;
use napi_derive_ohos::napi;
use parking_lot::Mutex;
use std::sync::Arc;
use std::time::{Duration, Instant};

#[napi(object)]
pub struct FileEntryJs {
    pub name: String,
    pub path: String,
    /// file / dir / symlink / other
    pub kind: String,
    pub size: f64,
    /// Unix 权限位（含类型位时只看低 12 位）
    pub mode: u32,
    /// 修改时间（毫秒）
    pub modified_at: i64,
    pub owner: String,
    pub group: String,
    pub link_target: Option<String>,
}

fn entry_js(e: g::FileEntry) -> FileEntryJs {
    FileEntryJs {
        name: e.name,
        path: e.path,
        kind: match e.kind {
            g::FileKind::File => "file",
            g::FileKind::Dir => "dir",
            g::FileKind::Symlink => "symlink",
            g::FileKind::Other => "other",
        }
        .into(),
        size: e.size as f64,
        mode: e.mode,
        modified_at: e.modified_at,
        owner: e.owner,
        group: e.group,
        link_target: e.link_target,
    }
}

#[napi]
impl Peer {
    /// 这台设备的文件（要文件权限，见 info().canFiles）。
    #[napi]
    pub fn files(&self) -> FileClient {
        FileClient { inner: self.inner.files() }
    }
}

#[napi]
impl SshPeer {
    /// 这台 SSH 主机的文件（SFTP）。
    #[napi]
    pub fn files(&self) -> FileClient {
        FileClient { inner: self.inner.files() }
    }
}

/// 一台设备或 SSH 主机上的文件操作。
#[napi]
pub struct FileClient {
    inner: Arc<g::FileClient>,
}

#[napi]
impl FileClient {
    #[napi]
    pub async fn home(&self) -> CoreResult<String> {
        self.inner.home().await.map_err(core_err)
    }

    #[napi]
    pub async fn list(&self, path: String) -> CoreResult<Vec<FileEntryJs>> {
        Ok(self.inner.list(path).await.map_err(core_err)?.into_iter().map(entry_js).collect())
    }

    #[napi]
    pub async fn stat(&self, path: String) -> CoreResult<FileEntryJs> {
        Ok(entry_js(self.inner.stat(path).await.map_err(core_err)?))
    }

    #[napi]
    pub async fn realpath(&self, path: String) -> CoreResult<String> {
        self.inner.realpath(path).await.map_err(core_err)
    }

    /// 新建文件夹（含上级）。
    #[napi]
    pub async fn mkdir(&self, path: String) -> CoreResult<()> {
        self.inner.mkdir(path).await.map_err(core_err)
    }

    /// 改名与移动（目标已存在时报错，不覆盖）。
    #[napi]
    pub async fn rename(&self, from: String, to: String) -> CoreResult<()> {
        self.inner.rename(from, to).await.map_err(core_err)
    }

    #[napi]
    pub async fn remove(&self, path: String, recursive: bool) -> CoreResult<()> {
        self.inner.remove(path, recursive).await.map_err(core_err)
    }

    /// `mode` 是权限位（如 0o755 = 493）。
    #[napi]
    pub async fn chmod(&self, path: String, mode: u32) -> CoreResult<()> {
        self.inner.chmod(path, mode).await.map_err(core_err)
    }

    /// 在 `root` 下按文件名（`content` 为真时按内容）搜索，最多 500 条。
    #[napi]
    pub async fn search(&self, root: String, pattern: String, content: bool) -> CoreResult<Vec<FileEntryJs>> {
        Ok(self.inner.search(root, pattern, content).await.map_err(core_err)?.into_iter().map(entry_js).collect())
    }

    /// 读 UTF-8 文本；`max_bytes` 为 0 时上限 8 MB，超过上限或不是 UTF-8 报错。
    #[napi]
    pub async fn read_text(&self, path: String, max_bytes: f64) -> CoreResult<String> {
        self.inner.read_text(path, max_bytes.max(0.0) as u64).await.map_err(core_err)
    }

    /// 整个覆盖写入文本。
    #[napi]
    pub async fn write_text(&self, path: String, text: String) -> CoreResult<()> {
        self.inner.write_text(path, text).await.map_err(core_err)
    }

    /// 下载到本地文件（本地已有部分则续传），立即返回。事件见 Transfer。
    #[napi]
    pub fn download(&self, remote: String, local: String, listener: JsCallback) -> Transfer {
        Transfer { inner: self.inner.download(remote, local, TransferEvents::new(listener)) }
    }

    /// 上传本地文件（远端已有部分则续传），立即返回。事件见 Transfer。
    #[napi]
    pub fn upload(&self, local: String, remote: String, listener: JsCallback) -> Transfer {
        Transfer { inner: self.inner.upload(local, remote, TransferEvents::new(listener)) }
    }
}

/// 传输进度：最多 100 ms 通知一次（传完那一下一定通知），免得把 ArkTS 主线程淹没。
struct TransferEvents {
    cb: Arc<JsCallback>,
    last: Mutex<Option<Instant>>,
}

impl TransferEvents {
    fn new(listener: JsCallback) -> Arc<dyn g::TransferListener> {
        Arc::new(Self { cb: Arc::new(listener), last: Mutex::new(None) })
    }
}

impl g::TransferListener for TransferEvents {
    fn on_progress(&self, done: u64, total: u64) {
        {
            let mut last = self.last.lock();
            let due = last.map(|t| t.elapsed() >= Duration::from_millis(100)).unwrap_or(true);
            if !due && done < total {
                return;
            }
            *last = Some(Instant::now());
        }
        emit(&self.cb, serde_json::json!({ "type": "progress", "done": done, "total": total }));
    }

    fn on_finished(&self, error: Option<String>) {
        *self.last.lock() = None;
        emit(&self.cb, serde_json::json!({ "type": "finished", "error": error }));
    }
}

/// 一次上传或下载。事件：{"type":"progress","done":n,"total":n} / {"type":"finished","error":null|"..."}。
/// 暂停不发 finished；继续后从断点续传、接着发 progress；取消发 finished（error 为取消原因）。
#[napi]
pub struct Transfer {
    inner: Arc<g::Transfer>,
}

#[napi]
impl Transfer {
    #[napi]
    pub fn cancel(&self) {
        self.inner.cancel()
    }

    #[napi]
    pub fn pause(&self) {
        self.inner.pause()
    }

    #[napi]
    pub fn resume(&self) {
        self.inner.clone().resume()
    }
}
