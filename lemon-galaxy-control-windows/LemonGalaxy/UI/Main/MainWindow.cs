using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shell;

namespace LemonGalaxy.UI;

/// <summary>主窗口：自绘标题栏（WindowChrome），内容由 Shell.Root 构建；外观或语言变化时整体重建。</summary>
internal sealed class MainWindow : Window
{
    private readonly AppModel app;
    private readonly System.Windows.Controls.Border host = new();

    private static byte[]? appIconBytes;
    private static bool appIconRead;

    /// <summary>
    /// 窗口图标：文件只读一次进内存，每次从内存解码（各窗口可能在不同线程）。不能按地址加载（BitmapFrame.Create(Uri)）：那样 WPF 一直开着这个文件且不许删改、改名，
    /// 自动更新就换不掉它（别的会话里还开着的本程序会挡住更新）。
    /// </summary>
    public static ImageSource? AppIcon
    {
        get
        {
            if (!appIconRead)
            {
                appIconRead = true;
                try
                {
                    var path = IOPath.Combine(AppInfo.ResourcesDir, "LemonGalaxy.ico");
                    if (System.IO.File.Exists(path)) appIconBytes = System.IO.File.ReadAllBytes(path);
                }
                catch { }
            }
            if (appIconBytes == null) return null;
            try
            {
                var frame = BitmapFrame.Create(new System.IO.MemoryStream(appIconBytes, false), BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
                if (frame.CanFreeze) frame.Freeze();
                return frame;
            }
            catch { return null; }
        }
    }

    public MainWindow(AppModel app)
    {
        this.app = app;
        Title = "LemonGalaxy";
        var s = app.Settings;
        Width = Math.Max(960, s.WindowWidth);
        Height = Math.Max(600, s.WindowHeight);
        MinWidth = 900;
        MinHeight = 560;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        // 上次的位置（还在屏幕上才用；更新后重新打开也回到原处）
        if (s.WindowLeft != int.MinValue && s.WindowTop != int.MinValue && OnScreen(s.WindowLeft, s.WindowTop, Width, Height))
        {
            WindowStartupLocation = WindowStartupLocation.Manual;
            Left = s.WindowLeft;
            Top = s.WindowTop;
        }
        if (AppIcon is { } icon) Icon = icon;
        WindowChrome.SetWindowChrome(this, new WindowChrome
        {
            CaptionHeight = Shell.BarHeight,
            ResizeBorderThickness = new Thickness(6),
            GlassFrameThickness = new Thickness(0, 0, 0, 1),
            CornerRadius = new CornerRadius(0),
            UseAeroCaptionButtons = false,
        });
        Content = host;
        Rebuild();
        s.LookChanged.Watch(this, () => Ui.Coalesce(this, () =>
        {
            Th.Apply(s);
            L.Apply(s.Language);
            try { app.Client.SetLocale(L.Pack.CoreLocale); } catch { }
            Rebuild();
        }));
        StateChanged += (_, _) =>
        {
            FixMaximizedMargin();
            if (WindowState != WindowState.Minimized) restoreState = WindowState;
        };
        // 窗口级快捷键：只处理终端、远程画面没有占用的按键（它们自己标记了 Handled）
        KeyDown += (_, e) =>
        {
            var mods = System.Windows.Input.Keyboard.Modifiers;
            var ctrl = mods.HasFlag(System.Windows.Input.ModifierKeys.Control);
            if (ctrl && e.Key == System.Windows.Input.Key.W && app.ActiveTabId is { } id)
            {
                app.CloseTab(id);
                e.Handled = true;
            }
            else if (ctrl && e.Key == System.Windows.Input.Key.N && app.LoggedIn && app.Section == NavSection.Ai)
            {
                // AI 页：新对话
                app.SelectHome(NavSection.Ai);
                app.Ai.NewChat();
                e.Handled = true;
            }
            else if (ctrl && e.Key == System.Windows.Input.Key.Tab && app.LoggedIn)
            {
                // 首页 + 各标签循环切换
                var ids = new List<string?> { null };
                ids.AddRange(app.Tabs.Select(t => (string?)t.Id));
                var i = ids.IndexOf(app.ActiveTabId);
                var step = mods.HasFlag(System.Windows.Input.ModifierKeys.Shift) ? -1 : 1;
                app.ActivateTab(ids[((i + step) % ids.Count + ids.Count) % ids.Count]);
                e.Handled = true;
            }
        };
        if (s.WindowMaximized) WindowState = WindowState.Maximized;
        app.Mcp.Attention += OnMcpAttention;
        // 托盘图标：「点关闭隐藏到托盘」开着、或窗口没显示（开机启动只在托盘）时常驻，否则只在有通知时出现
        s.Watch(this, UpdateTrayVisible);
        IsVisibleChanged += (_, _) =>
        {
            if (IsVisible) shownOnce = true;
            UpdateTrayVisible();
        };
        UpdateTrayVisible();
        Closing += (_, e) =>
        {
            // 点关闭按钮 / Alt+F4：隐藏到托盘继续运行（端口映射、MCP 服务、已打开的连接都保持）。
            // 托盘菜单「退出」、更新、注销关机走 Quitting，照常退出
            if (!Quitting && s.CloseToTray)
            {
                e.Cancel = true;
                HideToTray();
                return;
            }
            Cleanup();
        };
        // 系统切换深浅色时跟随（外观设为「跟随系统」时）
        Microsoft.Win32.SystemEvents.UserPreferenceChanged += (_, e) =>
        {
            if (e.Category == Microsoft.Win32.UserPreferenceCategory.General && s.Appearance == "system")
                Dispatcher.BeginInvoke(new Action(() => s.LookChanged.Notify()));
        };
    }

    private bool shownOnce;
    private bool cleanedUp;

    /// <summary>退出前：记下窗口位置（显示过才记），断开所有标签、停掉端口映射、收起托盘图标。只做一次</summary>
    private void Cleanup()
    {
        if (cleanedUp) return;
        cleanedUp = true;
        var s = app.Settings;
        if (shownOnce)
        {
            s.WindowMaximized = WindowState == WindowState.Maximized;
            if (WindowState == WindowState.Normal)
            {
                s.WindowWidth = (int)ActualWidth;
                s.WindowHeight = (int)ActualHeight;
                s.WindowLeft = (int)Left;
                s.WindowTop = (int)Top;
            }
            else if (RestoreBounds is { IsEmpty: false } rb && !double.IsInfinity(rb.Left))
            {
                // 最大化 / 最小化时记还原后的位置（最大化在哪块屏幕上，下次就在哪块屏幕上最大化）
                s.WindowLeft = (int)rb.Left;
                s.WindowTop = (int)rb.Top;
                s.WindowWidth = (int)rb.Width;
                s.WindowHeight = (int)rb.Height;
            }
        }
        app.CloseAllTabs();
        app.Forwards.StopAll();
        app.Mcp.Attention -= OnMcpAttention;
        tray?.Dispose();
        tray = null;
    }

    // ---------- MCP 待批准提醒 ----------

    private System.Windows.Forms.NotifyIcon? tray;
    private McpAttention? lastAttention;
    private readonly object attentionKey = new();

    /// <summary>
    /// 外部智能体有新的待批准：窗口不在前台时闪任务栏按钮并发系统通知（托盘气泡，Windows 10 起显示为通知横幅），
    /// 在前台但不在 MCP 页时在窗口里提示；点开都跳到 MCP 页。
    /// </summary>
    private void OnMcpAttention(McpAttention a)
    {
        var onPage = app.Section == NavSection.Mcp && app.ActiveTabId == null && app.LoggedIn;
        if (IsActive && onPage) return;
        lastAttention = a;
        // 一下子来好几个只提醒一次
        Ui.Coalesce(attentionKey, () =>
        {
            if (lastAttention is not { } x) return;
            lastAttention = null;
            if (!IsActive || WindowState == WindowState.Minimized)
            {
                FlashTaskbar();
                ShowTrayNotice(x);
            }
            else app.ShowToast(NoticeText(x), false, L.T("mcp.notify.view"), app.OpenMcp);
        });
    }

    private static string NoticeText(McpAttention a)
        => a.Pending > 1 ? L.T("mcp.notify.many", a.Pending) : L.T("mcp.notify.body", a.ClientName, a.What);

    [StructLayout(LayoutKind.Sequential)]
    private struct FlashInfo
    {
        public uint Size;
        public IntPtr Hwnd;
        public uint Flags;
        public uint Count;
        public uint Timeout;
    }

    [DllImport("user32.dll")]
    private static extern bool FlashWindowEx(ref FlashInfo info);

    /// <summary>闪任务栏按钮，直到窗口回到前台（FLASHW_ALL | FLASHW_TIMERNOFG）</summary>
    private void FlashTaskbar()
    {
        try
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            if (hwnd == IntPtr.Zero) return;
            var info = new FlashInfo { Size = (uint)Marshal.SizeOf(typeof(FlashInfo)), Hwnd = hwnd, Flags = 3 | 12, Count = uint.MaxValue, Timeout = 0 };
            FlashWindowEx(ref info);
        }
        catch (Exception e) { Log.Error("闪任务栏按钮失败：" + e.Message); }
    }

    // ---------- 托盘 ----------

    /// <summary>真的要退出（托盘菜单「退出」、更新换文件、注销关机）：关闭时不再隐藏到托盘</summary>
    public static bool Quitting;

    /// <summary>托盘气泡正显示着</summary>
    private bool noticeShowing;
    /// <summary>点当前气泡要做的事（MCP 待批准 → 打开 MCP 页；隐藏提示 → 打开主窗口）</summary>
    private Action? balloonAction;

    private System.Windows.Forms.NotifyIcon EnsureTray()
    {
        if (tray != null) return tray;
        var t = new System.Windows.Forms.NotifyIcon { Text = "LemonGalaxy", Icon = TrayIconImage() };
        t.BalloonTipClicked += (_, _) => Dispatcher.BeginInvoke(new Action(() =>
        {
            var a = balloonAction ?? ShowFromTray;
            balloonAction = null;
            noticeShowing = false;
            a();
        }));
        t.BalloonTipClosed += (_, _) => Dispatcher.BeginInvoke(new Action(() =>
        {
            noticeShowing = false;
            balloonAction = null;
            UpdateTrayVisible();
        }));
        t.MouseClick += (_, e) =>
        {
            if (e.Button != System.Windows.Forms.MouseButtons.Left) return;
            Dispatcher.BeginInvoke(new Action(() =>
            {
                // 气泡还在时点图标等于点气泡（MCP 待批准直接到 MCP 页）
                var a = noticeShowing ? balloonAction ?? ShowFromTray : ShowFromTray;
                balloonAction = null;
                noticeShowing = false;
                a();
            }));
        };
        var menu = new System.Windows.Forms.ContextMenuStrip { RenderMode = System.Windows.Forms.ToolStripRenderMode.System, ShowImageMargin = false };
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var open = new System.Windows.Forms.ToolStripMenuItem(L.T("tray.open"));
            open.Font = new System.Drawing.Font(open.Font, System.Drawing.FontStyle.Bold);
            open.Click += (_, _) => Dispatcher.BeginInvoke(new Action(ShowFromTray));
            menu.Items.Add(open);
            menu.Items.Add(new System.Windows.Forms.ToolStripSeparator());
            var quit = new System.Windows.Forms.ToolStripMenuItem(L.T("tray.quit"));
            quit.Click += (_, _) => Dispatcher.BeginInvoke(new Action(Quit));
            menu.Items.Add(quit);
        };
        // Opening 里清空后再加，第一次打开前必须有一项，否则菜单不弹
        menu.Items.Add(new System.Windows.Forms.ToolStripMenuItem("LemonGalaxy"));
        t.ContextMenuStrip = menu;
        tray = t;
        return t;
    }

    /// <summary>托盘图标：从内存里的 ico 按系统小图标尺寸取（不按路径加载，免得占着文件挡住更新）</summary>
    private static System.Drawing.Icon TrayIconImage()
    {
        try
        {
            if (AppIcon != null && appIconBytes != null)
                return new System.Drawing.Icon(new System.IO.MemoryStream(appIconBytes, false), System.Windows.Forms.SystemInformation.SmallIconSize);
        }
        catch { }
        return System.Drawing.SystemIcons.Application;
    }

    private void UpdateTrayVisible()
    {
        // 已经在退出：图标已收起，别再建一个（不然退出后托盘里留个点不动的图标）
        if (cleanedUp) return;
        var want = app.Settings.CloseToTray || noticeShowing || !IsVisible;
        if (!want && tray == null) return;
        try { EnsureTray().Visible = want; }
        catch (Exception e) { Log.Error("显示托盘图标失败：" + e.Message); }
    }

    private void ShowBalloon(string title, string text, Action onClick)
    {
        if (cleanedUp) return;
        try
        {
            var t = EnsureTray();
            noticeShowing = true;
            balloonAction = onClick;
            t.Visible = true;
            t.ShowBalloonTip(8000, title, text, System.Windows.Forms.ToolTipIcon.Info);
        }
        catch (Exception e) { Log.Error("显示托盘通知失败：" + e.Message); }
    }

    /// <summary>MCP 待批准的系统通知：点通知或图标把窗口带到前台并打开 MCP 页</summary>
    private void ShowTrayNotice(McpAttention a) => ShowBalloon(L.T("mcp.notify.title"), NoticeText(a), BringToMcp);

    /// <summary>点关闭：隐藏到托盘。第一次告诉用户程序还在运行、怎么退出</summary>
    private void HideToTray()
    {
        Hide();
        UpdateTrayVisible();
        Log.Info("主窗口已隐藏到托盘");
        if (!app.Settings.TrayHintShown)
        {
            app.Settings.TrayHintShown = true;
            ShowBalloon(L.T("tray.hint.title"), L.T("tray.hint.body"), ShowFromTray);
        }
    }

    /// <summary>从托盘或再次打开程序时：显示主窗口并带到最前</summary>
    public void ShowFromTray()
    {
        if (!IsVisible) Show();
        if (WindowState == WindowState.Minimized) WindowState = restoreState;
        Activate();
        // 别的程序在前台时 Activate 可能只闪按钮：临时置顶一下把窗口带到最前
        Topmost = true;
        Topmost = false;
        Focus();
        UpdateTrayVisible();
    }

    /// <summary>托盘菜单「退出」：断开所有连接、停掉端口映射后退出</summary>
    public void Quit()
    {
        Quitting = true;
        Cleanup();
        // 没显示过的窗口（开机启动只在托盘）也一样：直接结束应用
        Application.Current?.Shutdown();
    }

    private void BringToMcp()
    {
        ShowFromTray();
        app.OpenMcp();
    }

    private WindowState restoreState = WindowState.Normal;

    /// <summary>外观或语言变化：常驻控件（终端、画面）保留在标签模型里，其余全部重建</summary>
    private void Rebuild()
    {
        Background = Th.Content;
        foreach (var t in app.Tabs) t.ResetView();
        host.Child = Shell.Root(app);
    }

    /// <summary>WindowChrome 最大化时窗口会超出屏幕一圈边框，内容要缩进回来</summary>
    private void FixMaximizedMargin()
    {
        if (WindowState != WindowState.Maximized)
        {
            host.Margin = new Thickness(0);
            return;
        }
        double px = 8;
        try { px = GetSystemMetrics(32) + GetSystemMetrics(92); } catch { }
        var scale = 1.0;
        try { scale = VisualTreeHelper.GetDpi(this).DpiScaleX; } catch { }
        host.Margin = new Thickness(px / scale);
    }

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int index);

    /// <summary>窗口标题栏一带落在虚拟屏幕（所有显示器）里</summary>
    private static bool OnScreen(double left, double top, double width, double height)
    {
        var vl = SystemParameters.VirtualScreenLeft;
        var vt = SystemParameters.VirtualScreenTop;
        var vr = vl + SystemParameters.VirtualScreenWidth;
        var vb = vt + SystemParameters.VirtualScreenHeight;
        return left + width - 80 > vl && left + 80 < vr && top >= vt - 8 && top + 40 < vb && height > 0;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        FixMaximizedMargin();
        // Windows 11：圆角窗口
        try
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            var pref = 2;
            DwmSetWindowAttribute(hwnd, 33, ref pref, sizeof(int));
        }
        catch { }
    }

    [DllImport("dwmapi.dll", PreserveSig = true)]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
