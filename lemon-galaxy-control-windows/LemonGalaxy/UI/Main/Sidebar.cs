using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LemonGalaxy.UI;

/// <summary>左侧导航：标志、六个分区（文件管理不单独占分区，在设备、主机的「文件」里打开）、底部「本机被控」开关与账号</summary>
internal static class Sidebar
{
    private static readonly NavSection[] Sections = { NavSection.Hosts, NavSection.Ai, NavSection.Mcp, NavSection.Forwards, NavSection.Snippets, NavSection.Settings };

    public static FrameworkElement Build(AppModel app)
    {
        var s = app.Settings;
        return new Region(() =>
        {
            var compact = s.SidebarCompact;
            var items = new List<UIElement?>();
            // 顶部：标志 + 收起按钮（这一条也是窗口的拖动区）
            if (compact)
                items.Add(new Border { Height = Shell.BarHeight, Child = K.Center(K.AppMark(22)) });
            else
                items.Add(new Border
                {
                    Height = Shell.BarHeight, Padding = new Thickness(4, 0, 0, 0),
                    Child = K.Row(8, K.AppMark(20), K.Grow(K.Semi("LemonGalaxy", 13.5)), K.IconButton("sidebar", L.T("nav.collapse"), () => s.SidebarCompact = true, size: 14)),
                });
            if (compact)
                items.Add(K.Margin(K.Center(K.IconButton("sidebar", L.T("nav.expand"), () => s.SidebarCompact = false, size: 14)), 0, 0, 0, 4));
            items.Add(K.Gap(4));
            foreach (var sec in Sections) items.Add(Item(app, sec, compact));
            items.Add(K.Spacer());
            items.Add(LocalHost(app, compact));
            items.Add(AccountChip(app, compact));
            var col = K.Col(2, items);
            return new Border
            {
                Width = compact ? 58 : 200, Background = Th.Sidebar, Padding = new Thickness(compact ? 7 : 10, 0, compact ? 7 : 10, 10), Child = col,
            };
        }).On(app.Nav, app.Data, s, app.Worker.Changed, app.Forwards.Changed, app.Mcp.Changed, app.Updater);
    }

    private static FrameworkElement Item(AppModel app, NavSection sec, bool compact)
    {
        var selected = app.Section == sec && app.ActiveTabId == null;
        var current = app.Section == sec;
        var fg = selected ? Th.Accent : Th.SidebarText;
        var icon = K.Width(K.Center(K.Icon(Shell.SectionIcon(sec), 16, fg, 1.9)), 22);
        // 收起的侧栏没有地方放数字：MCP 有待批准时在图标右上角叠一个小角标
        if (compact && sec == NavSection.Mcp && app.Mcp.PendingCount > 0)
        {
            var bubble = CountBubble(app.Mcp.PendingCount, 9.5);
            bubble.HorizontalAlignment = HorizontalAlignment.Right;
            bubble.VerticalAlignment = VerticalAlignment.Top;
            bubble.Margin = new Thickness(0, -6, -9, 0);
            icon = new Grid { Width = 22, Children = { icon, bubble } };
        }
        // 收起的侧栏：有新版本时「设置」图标右上角一个小点
        if (compact && sec == NavSection.Settings && app.Updater.HasUpdate)
        {
            var dot = UpdateDot();
            dot.HorizontalAlignment = HorizontalAlignment.Right;
            dot.VerticalAlignment = VerticalAlignment.Top;
            dot.Margin = new Thickness(0, -3, -5, 0);
            icon = new Grid { Width = 22, Children = { icon, dot } };
        }
        var content = new List<UIElement?> { icon };
        if (!compact)
        {
            content.Add(K.Grow(K.Text(L.T(Shell.SectionKey(sec)), 13.5, selected ? Th.Accent : Th.SidebarText, selected ? FontWeights.SemiBold : FontWeights.Normal)));
            content.Add(Badge(app, sec));
        }
        var b = new Btn
        {
            Height = 34, CornerRadius = new CornerRadius(7), Padding = new Thickness(compact ? 0 : 10, 0, compact ? 0 : 8, 0),
            Normal = selected ? Th.SidebarSelection : current ? Th.Hover : Brushes.Transparent,
            HoverBrush = selected ? Th.SidebarSelection : Th.Hover2,
            Child = compact ? K.Center(content[0]!) : K.Row(10, content),
        };
        b.UpdateLook();
        K.Tip(b, L.T(Shell.SectionKey(sec)));
        b.Click += () => app.SelectHome(sec);
        return b;
    }

    private static FrameworkElement? Badge(AppModel app, NavSection sec)
    {
        if (sec == NavSection.Hosts)
        {
            var n = app.Devices.Count(d => d.Online && !d.IsSelf && d.Kind != DeviceKind.Mobile);
            return n > 0 ? K.Text(n.ToString(), 11.5, Th.Tertiary, FontWeights.Medium) : null;
        }
        if (sec == NavSection.Mcp)
        {
            // 等用户批准的步骤（含要输入密码的）
            var n = app.Mcp.PendingCount;
            if (n > 0) return CountBubble(n, 10.5);
            return app.Mcp.Running ? K.StatusDot(DotState.Online, 7, Th.Sidebar) : null;
        }
        if (sec == NavSection.Forwards)
        {
            // 正在运行的端口映射数
            var n = app.Forwards.RunningCount;
            return n > 0 ? K.Text(n.ToString(), 11.5, Th.Success, FontWeights.Medium) : null;
        }
        if (sec == NavSection.Settings)
        {
            // 有新版本（后台已检查到或已下载好）
            return app.Updater.HasUpdate ? UpdateDot() : null;
        }
        return null;
    }

    /// <summary>有新版本的小圆点</summary>
    public static FrameworkElement UpdateDot() => new System.Windows.Shapes.Ellipse { Width = 8, Height = 8, Fill = Th.Accent, IsHitTestVisible = false };

    /// <summary>醒目的数字角标（待批准）</summary>
    private static Border CountBubble(int n, double size)
    {
        var t = K.Text(n > 99 ? "99+" : n.ToString(), size, Brushes.White, FontWeights.SemiBold);
        t.TextAlignment = TextAlignment.Center;
        return new Border
        {
            MinWidth = size + 7, Height = size + 7, CornerRadius = new CornerRadius((size + 7) / 2), Padding = new Thickness(4, 0, 4, 0),
            Background = Th.Danger, Child = K.Center(t), IsHitTestVisible = false,
        };
    }

    /// <summary>
    /// 本机被控开关（头像上面）。Windows 上被控由系统服务 LemonGalaxyWorker 负责：打开只弹一次 UAC，后台用当前账号授权并装服务
    /// （见 WorkerServiceModel.Enable），不开命令行、不要密码。收起的侧栏只放一个按钮，点了开启或关闭。
    /// </summary>
    private static FrameworkElement LocalHost(AppModel app, bool compact)
    {
        var w = app.Worker;
        var installed = w.State is WorkerState.Running or WorkerState.Stopped or WorkerState.Starting;
        var (text, color) = w.Busy ? (L.T(installed ? "local.win.st.disabling" : "local.win.st.enabling"), Th.P.Accent)
            : w.LastError != null ? (L.T("local.win.st.failed"), Th.P.Danger)
            : w.State switch
            {
                WorkerState.Running => (L.T("local.win.st.running"), Th.P.Success),
                WorkerState.Starting => (L.T("local.win.starting"), Th.P.Warning),
                WorkerState.Stopped => (L.T("local.win.st.notRunning"), Th.P.Warning),
                WorkerState.NotInstalled => (L.T("local.win.st.offShort"), Th.P.TertiaryText),
                _ => (L.T("local.win.unknown"), Th.P.TertiaryText),
            };
        var usable = (w.WorkerPresent || app.SelfTest) && w.State != WorkerState.Unknown && !w.Busy;
        void Toggle(bool on)
        {
            if (on) w.Enable();
            else app.Confirm(L.T("local.win.disable"), L.T("local.win.disable.message"), L.T("local.win.disable"), w.Disable);
            // 开关先回到实际状态，开启 / 关闭完成后按服务状态刷新
            w.Changed.Notify();
        }
        var tip = w.LastError ?? (!w.WorkerPresent && !app.SelfTest ? L.T("local.win.noWorker") : L.T("local.win.allow") + " · " + text);
        var dot = K.StatusDot(w.State == WorkerState.Running ? DotState.Online : installed ? DotState.Busy : DotState.Offline, 7, Th.Sidebar);
        if (compact)
        {
            var icon = new Grid { Width = 22, Children = { K.Center(K.Icon("power", 16, installed ? Th.Accent : Th.SidebarText, 1.9)) } };
            dot.HorizontalAlignment = HorizontalAlignment.Right;
            dot.VerticalAlignment = VerticalAlignment.Bottom;
            dot.Margin = new Thickness(0, 0, -4, -2);
            icon.Children.Add(dot);
            var b = new Btn { Height = 34, CornerRadius = new CornerRadius(7), HoverBrush = Th.Hover2, Child = K.Center(w.Busy ? K.Spinner(14) : icon) };
            b.UpdateLook();
            b.IsEnabled = usable;
            K.Tip(b, tip);
            b.Click += () =>
            {
                if (w.State == WorkerState.Stopped) w.Start();
                else Toggle(!installed);
            };
            return b;
        }
        var sw = K.Switch(installed, Toggle);
        sw.IsEnabled = usable;
        FrameworkElement status = w.State == WorkerState.Stopped && !w.Busy && w.LastError == null
            ? K.Left(K.LinkButton(L.T("local.win.start"), w.Start, Th.Warning, 11))
            : K.Text(text, 11, Th.B(color));
        var row = new Border
        {
            Padding = new Thickness(10, 6, 6, 6), CornerRadius = new CornerRadius(7), Background = Brushes.Transparent,
            Child = K.Row(10,
                K.Width(K.Center(K.Icon("power", 16, installed ? Th.Accent : Th.SidebarText, 1.9)), 22),
                K.Grow(K.Col(1, K.Text(L.T("nav.local"), 13, Th.SidebarText, FontWeights.Medium), status)),
                w.Busy ? K.Spinner(13) : null,
                sw),
        };
        K.Tip(row, tip);
        return row;
    }

    private static FrameworkElement AccountChip(AppModel app, bool compact)
    {
        var name = app.User?.DisplayName ?? "";
        var avatar = new Grid { Width = 28, Height = 28 };
        avatar.Children.Add(K.Avatar(name, 28));
        var dot = K.StatusDot(app.ClientState == ClientState.Online ? DotState.Online : app.ClientState == ClientState.Offline ? DotState.Busy : DotState.Offline, 7, Th.Sidebar);
        dot.HorizontalAlignment = HorizontalAlignment.Right;
        dot.VerticalAlignment = VerticalAlignment.Bottom;
        dot.Margin = new Thickness(0, 0, -2, -2);
        avatar.Children.Add(dot);
        var state = app.ClientState switch
        {
            ClientState.Online => app.Server?.Name ?? L.T("state.online"),
            ClientState.Offline => L.T("state.offline"),
            ClientState.Connecting => L.T("state.connecting"),
            _ => L.T("state.loggedOut"),
        };
        var b = new Btn
        {
            CornerRadius = new CornerRadius(8), Padding = new Thickness(compact ? 0 : 6, 6, compact ? 0 : 6, 6), HoverBrush = Th.Hover2,
            Child = compact ? K.Center(avatar) : K.Row(9, avatar, K.Grow(K.Col(1, K.Text(name, 12.5, Th.Text, FontWeights.Medium), K.Text(state, 11, Th.Tertiary)))),
        };
        b.UpdateLook();
        K.Tip(b, L.T("account.settings"));
        b.Click += () => { app.SettingsPage = SettingsPage.Account; app.SelectHome(NavSection.Settings); };
        return b;
    }
}
