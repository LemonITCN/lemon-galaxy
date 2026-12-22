//! 把文件拖进终端：查终端现在的目录，再把本机文件 / 文件夹传进去（docs/protocol.md 8.2.1）。
//!
//! 查目录不往终端里敲任何东西：
//! - 设备：被控端直接看终端前台进程的工作目录（`MgmtReq::TerminalCwd`）；
//! - SSH 主机：同一条连接上另开一个命令通道跑 [`SSH_CWD_SCRIPT`]，它与终端的 shell 是同一个 sshd 进程的子进程，据此找到终端；
//! - Windows（设备与 SSH 主机）：PowerShell 换目录不改进程的工作目录，看屏幕上的提示符（`PS C:\x>`、`C:\x>`）。

use crate::clipfiles::Sum;
use crate::clipoffer::numbered;
use crate::error::{ClientError, Result};
use crate::session::{PeerSession, TransferProgress};
use crate::ssh::SshSession;
use galaxy_proto::peer::{FileEntry, FileKind, FileOp, Origin};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicU64;
use std::sync::Arc;
use tokio::sync::watch;

// ---------------- 终端现在的目录 ----------------

/// 从屏幕末尾几行（到光标所在行为止，`\n` 分隔）认出 Windows 提示符里的目录，返回协议格式路径（`/C:/x`）。
/// 目录很长、提示符折成几行时把上面的行接起来再认。
pub fn windows_prompt_dir(screen_tail: &str) -> Option<String> {
    let rows: Vec<&str> = screen_tail.split('\n').collect();
    (1..=rows.len().min(4)).find_map(|k| prompt_dir(&rows[rows.len() - k..].concat()))
}

fn prompt_dir(line: &str) -> Option<String> {
    let mut t = line.trim_start();
    // conda / venv 的环境名：(base) PS C:\x>
    while let Some(r) = t.strip_prefix('(') {
        t = r.split_once(") ")?.1.trim_start();
    }
    let t = t.strip_prefix("PS ").unwrap_or(t);
    let b = t.as_bytes();
    if b.len() < 4 || !b[0].is_ascii_alphabetic() || b[1] != b':' || b[2] != b'\\' {
        return None;
    }
    // 路径里不会有 >，第一个就是提示符的结尾
    let (path, _) = t.split_once('>')?;
    Some(format!("/{}:{}", (b[0] as char).to_ascii_uppercase(), path[2..].replace('\\', "/")))
}

/// 参数 `@N@`（第几个还开着的终端，从 0 数）、`@T@`（一共开着几个）。输出一行 `LGCWD:<目录>` 或 `LGERR:<原因>:<补充>`。
const SSH_CWD_SCRIPT: &str = r#"PATH=$PATH:/usr/bin:/bin:/usr/sbin:/sbin
fail() { printf '\nLGERR:%s:%s\n' "$1" "$2"; exit 0; }
s=; p=$$
if [ -r /proc/self/stat ]; then
  st() { { read -r l < "/proc/$1/stat"; } 2>/dev/null || return 1; set -- ${l##*) }; ST=$1 PP=$2 TT=$5 FG=$6; shift 19; SG=$1; }
  name() { C=; { read -r C < "/proc/$1/comm"; } 2>/dev/null; }
  while [ "$p" -gt 1 ]; do
    name "$p"; case $C in sshd*|dropbear*) s=$p; break;; esac
    st "$p" || break; p=$PP
  done
  [ -n "$s" ] || fail unknown
  list=$(for d in /proc/[0-9]*; do q=${d#/proc/}; st "$q" || continue; [ "$PP" = "$s" ] && [ "$TT" != 0 ] && [ "$ST" != Z ] && echo "$SG $q"; done | sort -k1,1n -k2,2n)
elif [ "$(uname -s)" = Darwin ]; then
  tab=$(ps -axo pid=,ppid=,tpgid=,tty=,ucomm=)
  st() { set -- $(printf '%s\n' "$tab" | awk -v p="$1" '$1==p{print $2,$3,$4,$5;exit}'); [ -n "$1" ] || return 1; PP=$1 FG=$2 C=$4; }
  name() { C=; st "$1"; }
  while [ "$p" -gt 1 ]; do
    st "$p" || break; case $C in sshd*) s=$p; break;; esac; p=$PP
  done
  [ -n "$s" ] || fail unknown
  list=$(printf '%s\n' "$tab" | awk -v s="$s" '$2==s && $4!="??" {print 0,$1}' | sort -k2,2n)
else
  fail unsupported
fi
set -- $list
[ $# -eq $((@T@ * 2)) ] || fail unknown
shift $((@N@ * 2)); pid=$2
st "$pid" || fail unknown
fg=$FG; { [ "$fg" -gt 0 ]; } 2>/dev/null || fg=$pid
name "$fg"; [ -n "$C" ] || { fg=$pid; name "$fg"; }
c=
case $C in
  ssh|mosh*|telnet|docker|podman|nerdctl|kubectl|screen|SCREEN|zellij|machinectl|nsenter|sudo|su) fail nested "$C";;
  tmux*)
    tty=$(readlink "/proc/$pid/fd/0" 2>/dev/null) || tty=/dev/$(ps -o tty= -p "$pid" | tr -d ' ')
    c=$(tmux list-clients -F '#{client_tty} #{pane_current_path}' 2>/dev/null | while read -r a b; do [ "$a" = "$tty" ] && printf '%s' "$b" && break; done)
    [ -n "$c" ] || fail nested tmux;;
  *)
    if [ -r /proc/self/stat ]; then c=$(readlink "/proc/$fg/cwd" 2>/dev/null)
    else c=$(LC_ALL=en_US.UTF-8 lsof -a -p "$fg" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p'); fi
    [ -n "$c" ] || fail denied "$C";;
esac
[ -d "$c" ] || fail gone "$c"
[ -w "$c" ] || fail readonly "$c"
printf '\nLGCWD:%s\n' "$c""#;

fn parse_cwd_output(out: &str) -> Result<String> {
    for l in out.lines() {
        if let Some(p) = l.strip_prefix("LGCWD:") {
            return Ok(p.to_string());
        }
        if let Some(e) = l.strip_prefix("LGERR:") {
            let (code, detail) = e.split_once(':').unwrap_or((e, ""));
            return Err(cwd_err(code, detail));
        }
    }
    Err(cwd_err("unsupported", ""))
}

fn cwd_err(code: &str, detail: &str) -> ClientError {
    match code {
        "nested" => ClientError::Other(format!("终端里正在运行 {detail}，读不到里面的当前目录；退出它再拖")),
        "denied" => ClientError::Permission("读不到当前目录：终端里换成了别的用户（如 sudo、su）".into()),
        "gone" => ClientError::NotFound(format!("当前目录已经不存在：{detail}")),
        "readonly" => ClientError::Permission(format!("登录用户没有写入 {detail} 的权限")),
        "unsupported" => ClientError::Other("读不到这台主机终端的当前目录".into()),
        _ => ClientError::Other("没能认出这个终端的当前目录，请再拖一次；还不行就新开一个终端".into()),
    }
}

/// 设备上的终端现在在哪个目录。
pub async fn peer_cwd(s: &PeerSession, terminal_id: &str, screen_tail: &str) -> Result<String> {
    use galaxy_proto::peer::{MgmtReq, MgmtResp, CAP_TERMINAL_CWD};
    if !s.ack.permissions.files {
        return Err(ClientError::Permission("对方没有开放文件权限，不能上传".into()));
    }
    if s.ack.host.platform == galaxy_proto::model::Platform::Windows {
        return check_dir(s.fs_stat(&need_prompt(screen_tail)?).await?);
    }
    if !s.ack.capabilities.iter().any(|c| c == CAP_TERMINAL_CWD) {
        return Err(ClientError::Other("对方的被控端版本太旧，升级后才能把文件拖进终端".into()));
    }
    match s.mgmt(MgmtReq::TerminalCwd { id: terminal_id.into() }).await? {
        MgmtResp::Text(p) => Ok(p),
        MgmtResp::Error(e) => Err(crate::session::peer_err(e)),
        _ => Err(ClientError::Protocol("应答错误".into())),
    }
}

/// SSH 主机上的终端现在在哪个目录。
pub async fn ssh_cwd(s: &SshSession, terminal: u64, screen_tail: &str) -> Result<String> {
    if let Some(p) = windows_prompt_dir(screen_tail) {
        return check_dir(s.fs_stat(&p).await?);
    }
    let (index, total) = s.terminal_position(terminal).ok_or_else(|| ClientError::Other("终端已经关闭".into()))?;
    let script = SSH_CWD_SCRIPT.replace("@N@", &index.to_string()).replace("@T@", &total.to_string());
    let mut out = Vec::new();
    // 登录 shell 可能是 fish、csh，一律交给 sh
    let cmd = format!("sh -c '{}'", script.replace('\'', "'\\''"));
    s.exec(&cmd, std::time::Duration::from_secs(15), |err, d| if !err { out.extend_from_slice(d) }, None).await?;
    parse_cwd_output(&String::from_utf8_lossy(&out))
}

fn need_prompt(tail: &str) -> Result<String> {
    windows_prompt_dir(tail).ok_or_else(|| ClientError::Other("读不到当前目录：请等命令结束、回到提示符（如 PS C:\\>）再拖".into()))
}

fn check_dir(e: FileEntry) -> Result<String> {
    if e.kind == FileKind::Dir {
        Ok(e.path)
    } else {
        Err(ClientError::Other(format!("{} 不是文件夹", e.path)))
    }
}

// ---------------- 上传 ----------------

/// 传到哪种机器
#[derive(Clone)]
pub enum Target {
    Peer(Arc<PeerSession>),
    Ssh(Arc<SshSession>),
}

impl Target {
    async fn kind(&self, path: &str) -> Result<Option<FileKind>> {
        let r = match self {
            Target::Peer(s) => s.fs_stat(path).await,
            Target::Ssh(s) => s.fs_stat(path).await,
        };
        match r {
            Ok(e) => Ok(Some(e.kind)),
            Err(ClientError::NotFound(_)) => Ok(None),
            Err(e) => Err(e),
        }
    }
    async fn mkdir(&self, path: &str) -> Result<()> {
        match self {
            Target::Peer(s) => s.fs_op(FileOp::Mkdir { path: path.into(), parents: true }).await,
            Target::Ssh(s) => s.fs_mkdir(path).await,
        }
    }
    async fn upload(&self, local: &Path, remote: &str, p: Arc<dyn TransferProgress>, cancel: watch::Receiver<bool>) -> Result<()> {
        match self {
            Target::Peer(s) => s.upload_from(local, remote, false, p, cancel).await,
            Target::Ssh(s) => s.upload_from(local, remote, false, p, cancel).await,
        }
    }
    async fn remove_file(&self, path: &str) {
        let _ = match self {
            Target::Peer(s) => s.fs_op(FileOp::Remove { path: path.into(), recursive: false, origin: Origin::User }).await,
            Target::Ssh(s) => s.fs_remove(path, false).await,
        };
    }
    async fn make_executable(&self, path: &str) {
        let _ = match self {
            Target::Peer(s) => s.fs_op(FileOp::Chmod { path: path.into(), mode: 0o755 }).await,
            Target::Ssh(s) => s.fs_chmod(path, 0o755).await,
        };
    }
}

fn join(dir: &str, name: &str) -> String {
    format!("{}/{name}", dir.trim_end_matches('/'))
}

fn name_of(p: &Path) -> Result<String> {
    p.file_name().map(|n| n.to_string_lossy().to_string()).ok_or_else(|| ClientError::Other(format!("不能上传 {}", p.display())))
}

/// `names` 里哪些在远端目录 `dir` 里已经有了。
pub async fn existing(t: &Target, dir: &str, names: &[String]) -> Result<Vec<String>> {
    let mut v = vec![];
    for n in names {
        if t.kind(&join(dir, n)).await?.is_some() {
            v.push(n.clone());
        }
    }
    Ok(v)
}

#[derive(Default)]
struct Plan {
    dirs: Vec<String>,
    files: Vec<PlanFile>,
    total: u64,
}

struct PlanFile {
    local: PathBuf,
    rel: String,
    size: u64,
    executable: bool,
    /// 顶层项远端原来没有：传到一半失败时可以放心删掉残件
    fresh: bool,
}

#[cfg(unix)]
fn is_executable(md: &std::fs::Metadata) -> bool {
    use std::os::unix::fs::PermissionsExt;
    md.permissions().mode() & 0o111 != 0
}
#[cfg(not(unix))]
fn is_executable(_: &std::fs::Metadata) -> bool {
    false
}

/// 展开一项（符号链接跟随；指回上级的循环链接跳过）。`parents` 是一路下来的真实目录。
fn walk(p: &Path, rel: String, fresh: bool, parents: &mut Vec<PathBuf>, plan: &mut Plan) -> Result<()> {
    let err = |e: std::io::Error| ClientError::Other(format!("读不了 {}：{e}", p.display()));
    let md = match std::fs::metadata(p) {
        Ok(m) => m,
        // 文件夹里断掉的符号链接不挡住其余内容
        Err(e) if !parents.is_empty() && e.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(e) => return Err(err(e)),
    };
    if md.is_dir() {
        let real = std::fs::canonicalize(p).map_err(err)?;
        if parents.contains(&real) {
            return Ok(());
        }
        plan.dirs.push(rel.clone());
        let mut list = std::fs::read_dir(p).map_err(err)?.collect::<std::io::Result<Vec<_>>>().map_err(err)?;
        list.sort_by_key(|e| e.file_name());
        parents.push(real);
        for e in list {
            walk(&e.path(), format!("{rel}/{}", e.file_name().to_string_lossy()), fresh, parents, plan)?;
        }
        parents.pop();
    } else if md.is_file() {
        plan.total += md.len();
        plan.files.push(PlanFile { local: p.to_path_buf(), rel, size: md.len(), executable: is_executable(&md), fresh });
    }
    Ok(())
}

/// 把本机文件 / 文件夹传进远端目录 `dir`。同名的：`overwrite` 时覆盖（文件夹合并），否则改名为「名字 2」。
/// 返回远端上的顶层路径。
pub async fn upload(t: &Target, locals: &[PathBuf], dir: &str, overwrite: bool, progress: Arc<dyn TransferProgress>, cancel: watch::Receiver<bool>) -> Result<Vec<String>> {
    let mut tops: Vec<(PathBuf, String, bool)> = vec![];
    for p in locals {
        let name = name_of(p)?;
        let mut top = name.clone();
        let mut n = 2;
        let fresh = loop {
            let taken = tops.iter().any(|x| x.1 == top);
            let there = t.kind(&join(dir, &top)).await?;
            if !taken && there.is_none() {
                break true;
            }
            if let (false, true, Some(k)) = (taken, overwrite, there) {
                if (k == FileKind::Dir) != p.is_dir() {
                    return Err(ClientError::Other(format!("远端已有同名的{}「{top}」，不能覆盖", if k == FileKind::Dir { "文件夹" } else { "文件" })));
                }
                break false;
            }
            top = numbered(&name, n);
            n += 1;
        };
        tops.push((p.clone(), top, fresh));
    }
    let list = tops.clone();
    let plan = tokio::task::spawn_blocking(move || {
        let mut plan = Plan::default();
        for (p, top, fresh) in list {
            walk(&p, top, fresh, &mut vec![], &mut plan)?;
        }
        Ok::<_, ClientError>(plan)
    })
    .await
    .map_err(|e| ClientError::Other(e.to_string()))??;

    progress.on_progress(0, plan.total);
    for d in &plan.dirs {
        if *cancel.borrow() {
            return Err(ClientError::Cancelled);
        }
        t.mkdir(&join(dir, d)).await?;
    }
    let done = Arc::new(AtomicU64::new(0));
    let mut base = 0u64;
    for f in &plan.files {
        if *cancel.borrow() {
            return Err(ClientError::Cancelled);
        }
        let remote = join(dir, &f.rel);
        let p = Arc::new(Sum { outer: progress.clone(), base, total: plan.total, done: done.clone() });
        if let Err(e) = t.upload(&f.local, &remote, p, cancel.clone()).await {
            if f.fresh {
                t.remove_file(&remote).await;
            }
            return Err(e);
        }
        if f.executable && f.fresh {
            t.make_executable(&remote).await;
        }
        base += f.size;
    }
    progress.on_progress(plan.total, plan.total);
    Ok(tops.iter().map(|x| join(dir, &x.1)).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn windows_prompts() {
        let d = |s: &str| windows_prompt_dir(s);
        assert_eq!(d("PS C:\\Users\\a b> git st").as_deref(), Some("/C:/Users/a b"));
        assert_eq!(d("输出\nd:\\>").as_deref(), Some("/D:/"));
        assert_eq!(d("(base) PS C:\\x>").as_deref(), Some("/C:/x"));
        assert_eq!(d("PS C:\\very\\lo\nng\\dir>").as_deref(), Some("/C:/very/long/dir"));
        assert_eq!(d("root@host:/tmp# "), None);
        assert_eq!(d("Copying C:\\x>"), None);
        assert_eq!(d(""), None);
    }

    #[test]
    fn cwd_output() {
        assert_eq!(parse_cwd_output("欢迎登录\n\nLGCWD:/srv/a:b c\n").unwrap(), "/srv/a:b c");
        assert!(parse_cwd_output("LGERR:nested:docker\n").unwrap_err().to_string().contains("docker"));
        assert!(parse_cwd_output("sh: not found").is_err());
    }

    #[cfg(unix)]
    #[test]
    fn walk_skips_loops_and_dangling_links() {
        let d = std::env::temp_dir().join(format!("lg-termdrop-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(d.join("a/b")).unwrap();
        std::fs::write(d.join("a/b/1.txt"), b"hello").unwrap();
        std::os::unix::fs::symlink(d.join("a"), d.join("a/b/loop")).unwrap();
        std::os::unix::fs::symlink(d.join("none"), d.join("a/dangling")).unwrap();
        let mut plan = Plan::default();
        walk(&d.join("a"), "a 2".into(), true, &mut vec![], &mut plan).unwrap();
        assert_eq!(plan.dirs, vec!["a 2", "a 2/b"]);
        assert_eq!(plan.files.iter().map(|f| f.rel.as_str()).collect::<Vec<_>>(), vec!["a 2/b/1.txt"]);
        assert_eq!(plan.total, 5);
        let _ = std::fs::remove_dir_all(&d);
    }
}
