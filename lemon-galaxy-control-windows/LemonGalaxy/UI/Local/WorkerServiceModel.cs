using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.ServiceProcess;

namespace LemonGalaxy.UI;

internal enum WorkerState { Unknown, NotInstalled, Stopped, Starting, Running }

/// <summary>
/// 本机被控：Windows 上由同目录附带的 lemon-galaxy-worker.exe 作为系统服务（LemonGalaxyWorker）负责（spec 3.0），
/// 不用内核自带的被控服务。这里查服务状态；「本机被控」页的「允许远程」在服务没装时以管理员身份在后台（只弹 UAC）执行
/// login / install-service，装好后的开关、设置、账号权限都经本机控制接口改（<see cref="LocalHostModel"/>）。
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
    private static string Hex(byte[] b) => BitConverter.ToString(b).Replace("-", "").ToLowerInvariant();

    /// <summary>服务在运行、连得上，但用的不是主控端的设备身份（以前装的）：设备列表里这台电脑是两台，需要再开启一次来合并</summary>
    public bool NeedsMerge => State == WorkerState.Running && app.Local.Status is { DeviceId.Length: > 0 } s && app.User != null
        && !string.Equals(s.DeviceId, app.Client.DeviceId(), StringComparison.OrdinalIgnoreCase);

    /// <summary>正在开启 / 关闭（UAC 之后在后台跑）</summary>
    public bool Busy { get; private set; }
    /// <summary>最近一次开启 / 关闭失败的原因（显示在设备详情的本机卡片上）</summary>
    public string? LastError { get; private set; }

    /// <summary>
    /// 开启本机被控：只弹一次 UAC，不开命令行、不要密码。以管理员身份在后台运行「被控端 login --qr-handoff 文件 --adopt-identity 文件 && install-service」：
    /// 被控端接管主控端的设备身份（与 Mac 主控端一样，这台电脑在设备列表里只有一台设备：主控端连信令的主控连接、服务连被控连接），
    /// 把扫码登录的内容写进文件（不显示），这里用主控端已登录的账号直接授权（同手机扫码确认，账号机密用一次性密钥加密、
    /// 不经服务器），被控端核对授权的就是这个账号后装成系统服务。服务已在运行时先停下，免得它把旧的登录状态写回去。
    /// 以前装的服务用的是自己的一份身份（设备列表里同一台电脑两行）：再走一遍这里就合并，原来那台被控设备从账号里退出。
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
        var identity = IOPath.Combine(dir, "identity-" + tag + ".txt");
        try
        {
            Directory.CreateDirectory(dir);
            var id = app.Store.Get("device_id");
            var key = app.Store.Get("device_key");
            if (id is not { Length: 16 } || key is not { Length: 32 }) { app.ShowToast(L.T("local.win.needLogin"), true); return; }
            // 一次性文件，被控端读完即删；放在只有本人与管理员能读的本机数据目录里
            File.WriteAllText(identity, Hex(id) + "\n" + Hex(key) + "\n");
        }
        catch (Exception e) { TryDelete(identity); app.ShowError(e); return; }
        var w = Q(AppInfo.WorkerExe);
        var cmd = $"net stop {ServiceName} >nul 2>&1 & {w} login --server {Q(server!)} --user {Q(user!)} --qr-handoff {Q(handoff)} --adopt-identity {Q(identity)} > {Q(log)} 2>&1 && {w} install-service >> {Q(log)} 2>&1";
        var p = StartElevatedHidden(cmd);
        if (p == null) { TryDelete(identity); return; }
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
                TryDelete(identity);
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
}
