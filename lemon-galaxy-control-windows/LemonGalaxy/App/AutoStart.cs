using Microsoft.Win32;

namespace LemonGalaxy;

/// <summary>
/// 开机自动启动：当前用户的 HKCU\...\CurrentVersion\Run 里写一项「"exe" --autostart」，不用管理员权限。
/// 带 --autostart 启动时只在托盘运行、不打开主窗口（Program.cs）。
/// 任务管理器「启动应用」里禁用的记在 Explorer\StartupApproved\Run（首字节为奇数表示禁用），读状态时算作关闭；
/// 在这里重新打开时把那条禁用记录一并删掉，否则写了 Run 也不会启动。
/// selftest 不碰注册表（Fake 不为空时读写它）。
/// </summary>
internal static class AutoStart
{
    public const string Arg = "--autostart";
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string Name = "LemonGalaxy";

    /// <summary>selftest：不为空时用它代替注册表</summary>
    public static bool? Fake;

    private static string Command(string exe) => "\"" + exe + "\" " + Arg;

    public static bool Enabled
    {
        get
        {
            if (Fake is { } f) return f;
            try
            {
                using var run = Registry.CurrentUser.OpenSubKey(RunKey);
                if (run?.GetValue(Name) is not string { Length: > 0 }) return false;
                using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
                return !(approved?.GetValue(Name) is byte[] { Length: > 0 } b && (b[0] & 1) == 1);
            }
            catch (Exception e)
            {
                Log.Error("读取开机启动失败：" + e.Message);
                return false;
            }
        }
    }

    /// <summary>打开或关闭；失败时抛出（界面上提示）</summary>
    public static void Set(bool on)
    {
        if (Fake != null)
        {
            Fake = on;
            return;
        }
        using (var run = Registry.CurrentUser.CreateSubKey(RunKey))
        {
            if (on) run!.SetValue(Name, Command(UpdateEnv.CurrentExe), RegistryValueKind.String);
            else run!.DeleteValue(Name, false);
        }
        try
        {
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, true);
            approved?.DeleteValue(Name, false);
        }
        catch (Exception e) { Log.Error("清除任务管理器里的启动禁用记录失败：" + e.Message); }
        Log.Info(on ? "已打开开机自动启动" : "已关闭开机自动启动");
    }

    /// <summary>
    /// 启动时调用：开着开机启动、但记的程序位置不是现在这一份（换了安装目录、更新装到了用户目录）时改成现在的位置。
    /// 开发版不改（免得调试时把正式版的开机启动指到开发目录）。
    /// </summary>
    public static void Refresh()
    {
        if (Fake != null || AppInfo.Build == "dev") return;
        try
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey, true);
            if (run?.GetValue(Name) is not string { Length: > 0 } old) return;
            var want = Command(UpdateEnv.CurrentExe);
            if (string.Equals(old, want, StringComparison.OrdinalIgnoreCase)) return;
            run.SetValue(Name, want, RegistryValueKind.String);
            Log.Info("开机启动的程序位置更新为 " + UpdateEnv.CurrentExe);
        }
        catch (Exception e) { Log.Error("更新开机启动位置失败：" + e.Message); }
    }
}

/// <summary>
/// 同一个 Windows 会话里只开一个主控端：关掉窗口后程序在托盘里继续运行，再从开始菜单或桌面打开时，
/// 把已经在运行的那个的主窗口叫出来，自己退出。
/// </summary>
internal sealed class SingleInstance : IDisposable
{
    private readonly Mutex mutex;
    private readonly EventWaitHandle show;
    private readonly bool owned;
    private RegisteredWaitHandle? wait;

    private SingleInstance(Mutex mutex, EventWaitHandle show, bool owned)
    {
        this.mutex = mutex;
        this.show = show;
        this.owned = owned;
    }

    /// <summary>
    /// 拿到单实例锁返回实例；已有一个在运行时（等 waitMs 仍拿不到）通知它显示主窗口（notify 为 true 时）并返回 null。
    /// 刚更新完由辅助程序打开的新程序要多等一会儿：旧程序可能还没完全退出。
    /// </summary>
    public static SingleInstance? Acquire(string name, int waitMs, bool notify)
    {
        var mutex = new Mutex(false, @"Local\" + name);
        var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\" + name + ".Show");
        bool got;
        try { got = mutex.WaitOne(waitMs); }
        catch (AbandonedMutexException) { got = true; }
        if (got) return new SingleInstance(mutex, show, true);
        if (notify)
        {
            // 本进程是用户刚打开的、有前台权限：让给在运行的那个，它的窗口才能真正到最前面（否则只闪任务栏按钮）
            NativeProcess.AllowForeground();
            try { show.Set(); }
            catch (Exception e) { Log.Error("通知已在运行的主控端失败：" + e.Message); }
        }
        mutex.Dispose();
        show.Dispose();
        return null;
    }

    /// <summary>别的实例要求显示主窗口时调用（在线程池线程上）</summary>
    public void OnShowRequested(Action action)
        => wait = ThreadPool.RegisterWaitForSingleObject(show, (_, _) => action(), null, Timeout.Infinite, false);

    public void Dispose()
    {
        wait?.Unregister(null);
        if (owned) try { mutex.ReleaseMutex(); } catch { }
        mutex.Dispose();
        show.Dispose();
    }
}
