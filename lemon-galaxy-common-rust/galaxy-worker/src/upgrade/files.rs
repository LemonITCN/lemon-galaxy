//! 换文件、留备份、按备份换回。与系统无关的部分，各系统都能跑单元测试。
//!
//! 换一个文件：先把新内容复制到目标旁边（同一个目录，改名是原子的），再改名换上。Windows 上运行中的程序
//! 不能覆盖、不能删，但能改名：改名失败时把旧的挪成 `*.old.exe`（或 `*.old-N.exe`）再换上，之后清理。

use std::io;
use std::path::{Path, PathBuf};

fn with_suffix(p: &Path, suffix: &str) -> PathBuf {
    let mut s = p.as_os_str().to_owned();
    s.push(suffix);
    PathBuf::from(s)
}

/// 挪开旧文件用的名字：`a.exe` → `a.old.exe`、`a.old-1.exe`…；`a.json` → `a.json.old`、`a.json.old-1`…
fn old_name(target: &Path, n: u32) -> PathBuf {
    let name = target.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    let tag = if n == 0 { "old".to_string() } else { format!("old-{n}") };
    let new = match name.len().checked_sub(4).filter(|&i| name[i..].eq_ignore_ascii_case(".exe")) {
        Some(i) => format!("{}.{tag}{}", &name[..i], &name[i..]),
        None => format!("{name}.{tag}"),
    };
    target.with_file_name(new)
}

/// 是不是挪开的旧文件（清理时删）
pub fn is_old_name(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    n.contains(".old.") || n.ends_with(".old") || n.contains(".old-")
}

fn set_mode(p: &Path, mode: u32) -> io::Result<()> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(p, std::fs::Permissions::from_mode(mode))
    }
    #[cfg(not(unix))]
    {
        let _ = (p, mode);
        Ok(())
    }
}

/// 两个文件内容完全一样（先比大小，再逐块比）。读不了的算不一样。
pub fn same_content(a: &Path, b: &Path) -> bool {
    use std::io::Read;
    let (Ok(ma), Ok(mb)) = (std::fs::metadata(a), std::fs::metadata(b)) else { return false };
    if !ma.is_file() || !mb.is_file() || ma.len() != mb.len() {
        return false;
    }
    let (Ok(mut fa), Ok(mut fb)) = (std::fs::File::open(a), std::fs::File::open(b)) else { return false };
    let (mut ba, mut bb) = (vec![0u8; 64 * 1024], vec![0u8; 64 * 1024]);
    loop {
        let Ok(n) = fa.read(&mut ba) else { return false };
        if n == 0 {
            return fb.read(&mut bb[..1]).is_ok_and(|m| m == 0);
        }
        if fb.read_exact(&mut bb[..n]).is_err() || ba[..n] != bb[..n] {
            return false;
        }
    }
}

/// 这个错误是不是「文件正被别的程序开着」（Windows：拒绝访问、共享冲突、锁冲突）：等一会可能就好了
fn in_use(e: &io::Error) -> bool {
    if cfg!(windows) {
        matches!(e.raw_os_error(), Some(5 | 32 | 33))
    } else {
        false
    }
}

/// 换一次。失败时返回（是不是被占用，错误）。
fn try_install(src: &Path, target: &Path, mode: u32) -> Result<(), (bool, io::Error)> {
    if let Some(dir) = target.parent() {
        std::fs::create_dir_all(dir).map_err(|e| (false, e))?;
    }
    let tmp = with_suffix(target, ".lgnew");
    let _ = std::fs::remove_file(&tmp);
    if let Err(e) = std::fs::copy(src, &tmp).and_then(|_| set_mode(&tmp, mode)) {
        let _ = std::fs::remove_file(&tmp);
        return Err((false, e));
    }
    let first = match std::fs::rename(&tmp, target) {
        Ok(()) => return Ok(()),
        Err(e) => e,
    };
    if !target.exists() {
        let _ = std::fs::remove_file(&tmp);
        return Err((false, first));
    }
    // 被占用（Windows 上正在运行的程序）：把旧的改名挪开，再换上
    let Some(old) = (0..50).map(|n| old_name(target, n)).find(|o| !o.exists() || std::fs::remove_file(o).is_ok()) else {
        let _ = std::fs::remove_file(&tmp);
        return Err((false, io::Error::other(format!("{}：挪不开旧文件", target.display()))));
    };
    if let Err(e) = std::fs::rename(target, &old) {
        let _ = std::fs::remove_file(&tmp);
        // 运行中的程序能改名；改名也不行说明有程序开着它且不许删改（如 WPF 按地址加载的图片）
        let busy = in_use(&e);
        return Err((busy, io::Error::new(e.kind(), format!("{}：{first}；改名也失败：{e}", target.display()))));
    }
    if let Err(e) = std::fs::rename(&tmp, target) {
        let _ = std::fs::rename(&old, target);
        let _ = std::fs::remove_file(&tmp);
        return Err((in_use(&e), e));
    }
    Ok(())
}

/// 把 `src` 的内容换到 `target`（`mode` 是 Unix 权限，如 0o755）。只试一次。
pub fn install_file(src: &Path, target: &Path, mode: u32) -> io::Result<()> {
    try_install(src, target, mode).map_err(|(_, e)| e)
}

/// 被占用时多等几次的间隔（毫秒，合计约 10 秒）：杀毒软件扫描、资源管理器读图标等很快就放开
const BUSY_WAITS_MS: [u64; 7] = [250, 500, 1000, 2000, 2000, 2000, 2000];

/// 同 [`install_file`]，但文件被别的程序开着时等一会再试；最后还不行就在错误里写上占用它的程序（Windows 能查到时）。
pub fn install_file_patient(src: &Path, target: &Path, mode: u32) -> io::Result<()> {
    install_file_waiting(src, target, mode, &BUSY_WAITS_MS)
}

fn install_file_waiting(src: &Path, target: &Path, mode: u32, waits: &[u64]) -> io::Result<()> {
    let mut waits = waits.iter();
    loop {
        match try_install(src, target, mode) {
            Ok(()) => return Ok(()),
            Err((true, e)) => match waits.next() {
                Some(ms) => std::thread::sleep(std::time::Duration::from_millis(*ms)),
                None => {
                    let who = holders(target);
                    if who.is_empty() {
                        return Err(e);
                    }
                    return Err(io::Error::new(e.kind(), format!("{e}（{}：{}）", crate::t!("占用它的程序", "held open by"), who.join("、"))));
                }
            },
            Err((false, e)) => return Err(e),
        }
    }
}

/// 现在开着这个文件的程序（「名字（进程 号）」）。Windows 用重启管理器查（Vista 起才有，动态加载，XP 上返回空）；别的系统返回空。
#[cfg(windows)]
pub fn holders(path: &Path) -> Vec<String> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::System::LibraryLoader::{GetProcAddress, LoadLibraryW};
    #[repr(C)]
    struct UniqueProcess {
        pid: u32,
        start_low: u32,
        start_high: u32,
    }
    #[repr(C)]
    struct ProcessInfo {
        process: UniqueProcess,
        app_name: [u16; 256],
        service: [u16; 64],
        app_type: i32,
        status: u32,
        session: u32,
        restartable: i32,
    }
    type Start = unsafe extern "system" fn(*mut u32, u32, *mut u16) -> u32;
    type Register = unsafe extern "system" fn(u32, u32, *const *const u16, u32, *const UniqueProcess, u32, *const *const u16) -> u32;
    type GetList = unsafe extern "system" fn(u32, *mut u32, *mut u32, *mut ProcessInfo, *mut u32) -> u32;
    type End = unsafe extern "system" fn(u32) -> u32;
    const ERROR_MORE_DATA: u32 = 234;
    fn text(w: &[u16]) -> String {
        String::from_utf16_lossy(&w[..w.iter().position(|&c| c == 0).unwrap_or(w.len())])
    }
    unsafe {
        let lib: Vec<u16> = "rstrtmgr.dll\0".encode_utf16().collect();
        let m = LoadLibraryW(lib.as_ptr());
        if m.is_null() {
            return vec![];
        }
        let (Some(s), Some(r), Some(g), Some(e)) = (
            GetProcAddress(m, b"RmStartSession\0".as_ptr()),
            GetProcAddress(m, b"RmRegisterResources\0".as_ptr()),
            GetProcAddress(m, b"RmGetList\0".as_ptr()),
            GetProcAddress(m, b"RmEndSession\0".as_ptr()),
        ) else {
            return vec![];
        };
        let (start, register, get_list, end): (Start, Register, GetList, End) =
            (std::mem::transmute(s), std::mem::transmute(r), std::mem::transmute(g), std::mem::transmute(e));
        let mut session = 0u32;
        let mut key = [0u16; 33];
        if start(&mut session, 0, key.as_mut_ptr()) != 0 {
            return vec![];
        }
        let wide: Vec<u16> = path.as_os_str().encode_wide().chain(Some(0)).collect();
        let files = [wide.as_ptr()];
        let mut out = vec![];
        if register(session, 1, files.as_ptr(), 0, std::ptr::null(), 0, std::ptr::null()) == 0 {
            let (mut needed, mut count, mut reasons) = (0u32, 0u32, 0u32);
            let mut infos: Vec<ProcessInfo> = vec![];
            let mut rc = get_list(session, &mut needed, &mut count, std::ptr::null_mut(), &mut reasons);
            if rc == ERROR_MORE_DATA && needed > 0 {
                infos = (0..needed).map(|_| std::mem::zeroed()).collect();
                count = needed;
                rc = get_list(session, &mut needed, &mut count, infos.as_mut_ptr(), &mut reasons);
            }
            if rc == 0 {
                for i in infos.iter().take(count as usize) {
                    let name = text(&i.app_name);
                    let name = if name.is_empty() { text(&i.service) } else { name };
                    out.push(format!("{name}（{} {}）", crate::t!("进程", "PID"), i.process.pid));
                }
            }
        }
        end(session);
        out
    }
}

#[cfg(not(windows))]
pub fn holders(_path: &Path) -> Vec<String> {
    vec![]
}

/// 删掉一个文件；正在运行删不掉时改名挪开（回滚时删新版本新加的文件用）。
pub fn remove_file(target: &Path) -> io::Result<()> {
    match std::fs::remove_file(target) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(()),
        Err(e) => {
            let old = (0..50).map(|n| old_name(target, n)).find(|o| !o.exists() || std::fs::remove_file(o).is_ok()).ok_or(e)?;
            std::fs::rename(target, old)
        }
    }
}

/// 目录里的文件（相对路径，按名字排序，不含目录本身）
pub fn list_files(root: &Path) -> io::Result<Vec<PathBuf>> {
    fn walk(root: &Path, rel: &Path, out: &mut Vec<PathBuf>) -> io::Result<()> {
        let mut entries: Vec<_> = std::fs::read_dir(root.join(rel))?.collect::<Result<_, _>>()?;
        entries.sort_by_key(|e| e.file_name());
        for e in entries {
            let r = rel.join(e.file_name());
            if e.file_type()?.is_dir() {
                walk(root, &r, out)?;
            } else {
                out.push(r);
            }
        }
        Ok(())
    }
    let mut out = vec![];
    walk(root, Path::new(""), &mut out)?;
    Ok(out)
}

/// 删掉目录里挪开的旧文件（`*.old*`），删不掉的（还在运行）留着下次再删。
pub fn clean_old_files(dir: &Path) {
    let Ok(files) = list_files(dir) else { return };
    for rel in files {
        let name = rel.file_name().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
        if is_old_name(&name) || name.ends_with(".lgnew") {
            let _ = std::fs::remove_file(dir.join(&rel));
        }
    }
}

/// 删掉换 `target` 时挪开的旧文件（`target` 同目录下的 `*.old*`，只认由它的名字派生出来的），删不掉的留着下次再删。
pub fn clean_old_of(target: &Path) {
    for n in 0..50 {
        let o = old_name(target, n);
        if o.exists() {
            let _ = std::fs::remove_file(&o);
        }
    }
    let _ = std::fs::remove_file(with_suffix(target, ".lgnew"));
}

/// 尽量删掉整个目录（Windows 上还在运行的程序删不掉，留着）
pub fn remove_dir_best_effort(dir: &Path) {
    if std::fs::remove_dir_all(dir).is_err() {
        if let Ok(files) = list_files(dir) {
            for f in files {
                let _ = std::fs::remove_file(dir.join(f));
            }
        }
        let _ = std::fs::remove_dir_all(dir);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("lg-upd-files-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        std::fs::create_dir_all(&d).unwrap();
        d
    }

    #[test]
    fn old_names() {
        let p = Path::new("/x/LemonGalaxyWorker.exe");
        assert_eq!(old_name(p, 0), Path::new("/x/LemonGalaxyWorker.old.exe"));
        assert_eq!(old_name(p, 2), Path::new("/x/LemonGalaxyWorker.old-2.exe"));
        assert_eq!(old_name(Path::new("/x/a.EXE"), 0), Path::new("/x/a.old.EXE"));
        assert_eq!(old_name(Path::new("/x/LemonGalaxyWorker.exe.config"), 0), Path::new("/x/LemonGalaxyWorker.exe.config.old"));
        assert_eq!(old_name(Path::new("/x/lemon-galaxy-worker"), 1), Path::new("/x/lemon-galaxy-worker.old-1"));
        for n in ["a.old.exe", "a.old-3.exe", "a.json.old", "a.json.old-1", "LemonGalaxyWorker.OLD.exe"] {
            assert!(is_old_name(n), "{n}");
        }
        for n in ["a.exe", "older.txt", "bold.json", "lemon-galaxy-worker"] {
            assert!(!is_old_name(n), "{n}");
        }
    }

    #[test]
    fn install_and_list() {
        let d = tmp("install");
        let src = d.join("src.bin");
        std::fs::write(&src, b"new").unwrap();
        // 目标目录不存在时建好
        let t = d.join("inst/sub/x.bin");
        install_file(&src, &t, 0o755).unwrap();
        assert_eq!(std::fs::read(&t).unwrap(), b"new");
        assert!(!with_suffix(&t, ".lgnew").exists());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(std::fs::metadata(&t).unwrap().permissions().mode() & 0o777, 0o755);
        }
        // 覆盖已有的
        std::fs::write(&src, b"newer").unwrap();
        install_file(&src, &t, 0o644).unwrap();
        assert_eq!(std::fs::read(&t).unwrap(), b"newer");
        std::fs::write(d.join("inst/a.txt"), b"a").unwrap();
        assert_eq!(list_files(&d.join("inst")).unwrap(), vec![PathBuf::from("a.txt"), PathBuf::from("sub").join("x.bin")]);
        // 源文件不存在：目标不动
        assert!(install_file(&d.join("nope"), &t, 0o644).is_err());
        assert_eq!(std::fs::read(&t).unwrap(), b"newer");
        // 清理挪开的旧文件
        std::fs::write(d.join("inst/x.old.exe"), b"o").unwrap();
        std::fs::write(d.join("inst/sub/y.json.old-2"), b"o").unwrap();
        clean_old_files(&d.join("inst"));
        assert_eq!(list_files(&d.join("inst")).unwrap(), vec![PathBuf::from("a.txt"), PathBuf::from("sub").join("x.bin")]);
        std::fs::write(d.join("inst/sub/x.bin.old-3"), b"o").unwrap();
        std::fs::write(d.join("inst/sub/other.old"), b"o").unwrap();
        clean_old_of(&d.join("inst/sub/x.bin"));
        assert!(!d.join("inst/sub/x.bin.old-3").exists());
        // 别的文件挪开的旧文件不动（clean_old_of 只认自己的）
        assert!(d.join("inst/sub/other.old").exists());
        remove_file(&d.join("inst/a.txt")).unwrap();
        std::fs::write(d.join("inst/sub/x.bin.old-3"), b"o").unwrap();
        std::fs::write(d.join("inst/sub/other.old"), b"o").unwrap();
        clean_old_of(&d.join("inst/sub/x.bin"));
        assert!(!d.join("inst/sub/x.bin.old-3").exists());
        // 别的文件挪开的旧文件不动（clean_old_of 只认自己的）
        assert!(d.join("inst/sub/other.old").exists());
        remove_file(&d.join("inst/a.txt")).unwrap();
        assert!(!d.join("inst/a.txt").exists());
        remove_dir_best_effort(&d);
        assert!(!d.exists());
    }

    /// Windows：运行中的程序不能覆盖，换的时候把它挪成 .old.exe（系统允许直接替换时就直接换）
    #[cfg(windows)]
    #[test]
    fn replace_running_exe() {
        let d = tmp("running");
        let exe = d.join("probe.exe");
        std::fs::copy(std::env::var_os("COMSPEC").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(r"C:\Windows\System32\cmd.exe")), &exe).unwrap();
        let mut child = std::process::Command::new(&exe).args(["/c", "ping -n 5 127.0.0.1 >nul"]).spawn().unwrap();
        std::thread::sleep(std::time::Duration::from_millis(300));
        let src = d.join("new.exe");
        std::fs::write(&src, b"MZ new").unwrap();
        install_file(&src, &exe, 0o755).unwrap();
        assert_eq!(std::fs::read(&exe).unwrap(), b"MZ new");
        let _ = child.kill();
        let _ = child.wait();
        clean_old_files(&d);
        assert!(!d.join("probe.old.exe").exists());
        let _ = std::fs::remove_dir_all(&d);
    }
}
