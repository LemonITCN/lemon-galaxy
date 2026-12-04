using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LemonGalaxy.UI;

internal enum WorkerState { Unknown, NotInstalled, Stopped, Starting, Running }

/// <summary>
/// 本机被控：Windows 上由同目录附带的 lemon-galaxy-worker.exe 作为系统服务（LemonGalaxyWorker）负责（spec 3.0），
/// 不用内核自带的被控服务。这里查服务状态，开启 / 关闭时以管理员身份在后台（只弹 UAC）执行 login / install-service / uninstall-service；
/// 「远程结束后自动锁屏」以管理员身份在后台执行 lock-on-end on|off（服务每 2 秒检查 host.json，改完即生效）。
/// </summary>
internal sealed class WorkerServiceModel
{
    public const string ServiceName = "LemonGalaxyWorker";
    private readonly AppModel app;
    public readonly Observable Changed = new();
    public WorkerState State = WorkerState.Unknown;
    public string? Error;
    public DateTime CheckedAt;
    private System.Windows.Threading.DispatcherTimer? timer;

    public WorkerServiceModel(AppModel app)
    {
        this.app = app;
        if (app.SelfTest) return;
        Refresh();
        timer = Ui.Every(3000, Refresh);
    }

    public bool WorkerPresent => File.Exists(AppInfo.WorkerExe);

    /// <summary>远程结束后自动锁屏：执行中显示要改成的值，否则是本机最后一次设置成功的值</summary>
    public bool LockOnEnd => lockOnEndPending ?? app.Settings.WorkerLockOnEnd;
    public bool LockOnEndBusy => lockOnEndPending != null;
    private bool? lockOnEndPending;

    /// <summary>selftest 用：指定显示的状态</summary>
    public void Fake(WorkerState s)
    {
        State = s;
        CheckedAt = Fmt.Local(Clock.NowMs);
        Changed.Notify();
    }

    public void Refresh()
    {
        var old = State;
        try
        {
            using var sc = new ServiceController(ServiceName);
            State = sc.Status switch
            {
                ServiceControllerStatus.Running => WorkerState.Running,
                ServiceControllerStatus.StartPending or ServiceControllerStatus.ContinuePending => WorkerState.Starting,
                _ => WorkerState.Stopped,
            };
            Error = null;
        }
        catch (InvalidOperationException)
        {
            // 服务不存在
            State = WorkerState.NotInstalled;
            Error = null;
        }
        catch (Exception e)
        {
            State = WorkerState.Unknown;
            Error = e.Message;
        }
        CheckedAt = DateTime.Now;
        if (old != State) Changed.Notify();
    }

    private static string Q(string s) => "\"" + s.Replace("\"", "") + "\"";

    /// <summary>正在开启 / 关闭（UAC 之后在后台跑）</summary>
    public bool Busy { get; private set; }
    /// <summary>最近一次开启 / 关闭失败的原因（显示在设备详情的本机卡片上）</summary>
    public string? LastError { get; private set; }

    /// <summary>
    /// 开启本机被控：只弹一次 UAC，不开命令行、不要密码。以管理员身份在后台运行「被控端 login --qr-handoff 文件 && install-service」：
    /// 被控端把扫码登录的内容写进文件（不显示），这里用主控端已登录的账号直接授权（同手机扫码确认，账号机密用一次性密钥加密、
    /// 不经服务器），被控端核对授权的就是这个账号后装成系统服务。
    /// </summary>
    public void Enable()
    {
        if (Busy) return;
        if (!WorkerPresent) { app.ShowToast(L.T("local.win.noWorker"), true); return; }
        var server = app.Server?.Address;
        var user = app.User?.Username;
        if (string.IsNullOrEmpty(server) || string.IsNullOrEmpty(user)) { app.ShowToast(L.T("local.win.needLogin"), true); return; }
        var dir = IOPath.Combine(AppInfo.DataDir, "local-host");
        var tag = Guid.NewGuid().ToString("N");
        var handoff = IOPath.Combine(dir, "login-" + tag + ".txt");
        var log = IOPath.Combine(dir, "enable-" + tag + ".log");
        try { Directory.CreateDirectory(dir); } catch (Exception e) { app.ShowError(e); return; }
        var w = Q(AppInfo.WorkerExe);
        var cmd = $"{w} login --server {Q(server!)} --user {Q(user!)} --qr-handoff {Q(handoff)} > {Q(log)} 2>&1 && {w} install-service >> {Q(log)} 2>&1";
        var p = StartElevatedHidden(cmd);
        if (p == null) return;
        SetBusy(true);
        Ui.Run(async () =>
        {
            string? approved = null;
            string? error = null;
            var deadline = DateTime.UtcNow.AddMinutes(4);
            try
            {
                while (!p.HasExited && DateTime.UtcNow < deadline)
                {
                    // 二维码过期时被控端会换一张：内容变了就再授权一次
                    var text = ReadAll(handoff);
                    if (text != null && text != approved)
                    {
                        try
                        {
                            await app.Client.QrScan(text);
                            await app.Client.QrApprove();
                            approved = text;
                        }
                        catch (Exception e) { error = e.Message; break; }
                    }
                    await Task.Delay(300);
                }
                var code = await Task.Run(() => p.WaitForExit(error != null ? 1000 : 60_000) ? p.ExitCode : -2);
                if (error == null && code != 0) error = LastLines(log) ?? L.T("local.win.enableFailed.code", code);
            }
            catch (Exception e) { error ??= e.Message; }
            finally
            {
                p.Dispose();
                TryDelete(handoff);
                TryDelete(handoff + ".tmp");
                TryDelete(log);
            }
            LastError = error;
            SetBusy(false);
            Refresh();
            Ui.After(1500, Refresh);
            if (error == null) app.ShowToast(L.T("local.win.enabled.toast"));
            else app.ShowToast(L.T("local.win.enableFailed"), true);
        });
    }

    /// <summary>关闭本机被控：UAC 后在后台卸载系统服务</summary>
    public void Disable()
    {
        if (Busy) return;
        if (!WorkerPresent) { app.ShowToast(L.T("local.win.noWorker"), true); return; }
        var dir = IOPath.Combine(AppInfo.DataDir, "local-host");
        var log = IOPath.Combine(dir, "disable-" + Guid.NewGuid().ToString("N") + ".log");
        try { Directory.CreateDirectory(dir); } catch (Exception e) { app.ShowError(e); return; }
        var p = StartElevatedHidden($"{Q(AppInfo.WorkerExe)} uninstall-service > {Q(log)} 2>&1");
        if (p == null) return;
        SetBusy(true);
        Ui.Run(async () =>
        {
            var code = await Task.Run(() => { using (p) return p.WaitForExit(60_000) ? p.ExitCode : -2; });
            LastError = code == 0 ? null : LastLines(log) ?? L.T("local.win.enableFailed.code", code);
            TryDelete(log);
            SetBusy(false);
            Refresh();
            if (code != 0) app.ShowToast(L.T("local.win.disableFailed"), true);
        });
    }

    /// <summary>服务装了但没在运行：UAC 后启动它</summary>
    public void Start()
    {
        if (Busy) return;
        var p = StartElevatedHidden($"sc.exe start {ServiceName}");
        if (p == null) return;
        SetBusy(true);
        Ui.Run(async () =>
        {
            await Task.Run(() => { using (p) p.WaitForExit(30_000); });
            SetBusy(false);
            Refresh();
            Ui.After(1500, Refresh);
        });
    }

    private void SetBusy(bool b)
    {
        Busy = b;
        if (b) LastError = null;
        Changed.Notify();
    }

    /// <summary>以管理员身份在后台（不显示窗口）跑一段 cmd 命令；UAC 里点了「否」返回 null</summary>
    private Process? StartElevatedHidden(string command)
    {
        try
        {
            // cmd /c "…"：外层引号在执行时被去掉，里面的路径引号保持原样
            return Process.Start(new ProcessStartInfo("cmd.exe", "/c \"" + command + "\"")
            {
                UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden, WorkingDirectory = AppInfo.BaseDir,
            });
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 1223)
        {
            // 用户在 UAC 弹窗里点了「否」
            app.ShowToast(L.T("common.cancelled"));
        }
        catch (Exception e) { app.ShowError(e); }
        return null;
    }

    private static string? ReadAll(string path)
    {
        try { return File.Exists(path) ? File.ReadAllText(path).Trim() is { Length: > 0 } t ? t : null : null; }
        catch { return null; }
    }

    /// <summary>后台命令输出的最后几行（被控端命令行的报错），没有时 null</summary>
    private static string? LastLines(string path)
    {
        try
        {
            var lines = File.ReadAllLines(path, System.Text.Encoding.UTF8).Select(l => l.Trim()).Where(l => l.Length > 0).ToList();
            return lines.Count == 0 ? null : string.Join("\n", lines.Skip(Math.Max(0, lines.Count - 3)));
        }
        catch { return null; }
    }

    private static void TryDelete(string path)
    {
        try { File.Delete(path); } catch { }
    }

    /// <summary>以管理员身份在后台执行 lock-on-end on|off（写服务数据目录里的 host.json，服务自动重新读取）</summary>
    public void SetLockOnEnd(bool on)
    {
        if (LockOnEndBusy) return;
        if (app.SelfTest)
        {
            app.Settings.WorkerLockOnEnd = on;
            Changed.Notify();
            return;
        }
        if (!WorkerPresent)
        {
            app.ShowToast(L.T("local.win.noWorker"), true);
            Changed.Notify();
            return;
        }
        Process? p;
        try
        {
            p = Process.Start(new ProcessStartInfo(AppInfo.WorkerExe, $"--data-dir {Q(ServiceDataDir())} lock-on-end {(on ? "on" : "off")}")
            {
                UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden, WorkingDirectory = AppInfo.BaseDir,
            });
        }
        catch (Win32Exception e) when (e.NativeErrorCode == 1223)
        {
            // UAC 弹窗里点了「否」：开关回到原来的值
            app.ShowToast(L.T("common.cancelled"));
            Changed.Notify();
            return;
        }
        catch (Exception e)
        {
            app.ShowError(e);
            Changed.Notify();
            return;
        }
        lockOnEndPending = on;
        Changed.Notify();
        Ui.Run(async () =>
        {
            var code = await Task.Run(() =>
            {
                try
                {
                    using (p)
                    {
                        if (p == null) return -1;
                        return p.WaitForExit(20_000) ? p.ExitCode : -2;
                    }
                }
                catch (Exception e)
                {
                    Log.Error("等待 lock-on-end 结束失败：" + e.Message);
                    return -1;
                }
            });
            lockOnEndPending = null;
            if (code == 0)
            {
                app.Settings.WorkerLockOnEnd = on;
                app.ShowToast(on ? L.T("local.win.lockOnEnd.on") : L.T("local.win.lockOnEnd.off"));
            }
            else app.ShowToast(L.T("local.win.lockOnEnd.failed", code), true);
            Changed.Notify();
        });
    }

    /// <summary>服务的数据目录：取服务启动命令里的 --data-dir（install-service 时写入），取不到时用管理员默认目录</summary>
    private static string ServiceDataDir()
    {
        try
        {
            using var key = Microsoft.Win32.Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Services\" + ServiceName);
            if (key?.GetValue("ImagePath") is string cmd)
            {
                var args = SplitArgs(cmd);
                var i = args.IndexOf("--data-dir");
                // 去掉末尾的反斜杠：放进引号后 \" 会被当成转义的引号
                if (i >= 0 && i + 1 < args.Count && args[i + 1].TrimEnd('\\', '/') is { Length: > 2 } dir) return dir;
            }
        }
        catch (Exception e) { Log.Info("读取被控服务的启动命令失败：" + e.Message); }
        return IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData), "LemonGalaxy", "worker");
    }

    /// <summary>拆命令行：空白分隔，双引号里的空白不算</summary>
    private static List<string> SplitArgs(string cmd)
    {
        var list = new List<string>();
        var cur = new System.Text.StringBuilder();
        var quoted = false;
        var any = false;
        foreach (var c in cmd)
        {
            if (c == '"') { quoted = !quoted; any = true; continue; }
            if (char.IsWhiteSpace(c) && !quoted)
            {
                if (any) list.Add(cur.ToString());
                cur.Clear();
                any = false;
                continue;
            }
            cur.Append(c);
            any = true;
        }
        if (any) list.Add(cur.ToString());
        return list;
    }
}
