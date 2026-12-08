using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using LemonGalaxy.Ipc;

namespace LemonGalaxy.UI;

/// <summary>
/// 「本机被控」分区（与 Mac 主控端相同）：中间列是四个子页（概览、账号与权限、临时协助、事件日志）与底部的「允许远程」开关，
/// 右边是子页内容。被控由同机的系统服务 LemonGalaxyWorker 负责：服务没装时「允许远程」经 UAC 装上服务（WorkerServiceModel），
/// 装好后开关、设置、权限都经本机控制接口改（LocalHostModel）。
/// </summary>
internal static class LocalHostViews
{
    private static readonly LocalPage[] Pages = { LocalPage.Overview, LocalPage.Accounts, LocalPage.Assist, LocalPage.Events };

    private static string Key(LocalPage p) => p switch
    {
        LocalPage.Overview => "overview",
        LocalPage.Accounts => "accounts",
        LocalPage.Assist => "assist",
        _ => "events",
    };

    private static string Icon(LocalPage p) => p switch
    {
        LocalPage.Overview => "radio",
        LocalPage.Accounts => "key",
        LocalPage.Assist => "users",
        _ => "list",
    };

    private static bool Installed(WorkerServiceModel w) => w.State is WorkerState.Running or WorkerState.Stopped or WorkerState.Starting;

    // ---------- 中间列 ----------

    public static FrameworkElement Middle(AppModel app)
    {
        var h = app.Local;
        var list = new Region(() =>
        {
            var items = new List<UIElement?>();
            foreach (var p in Pages)
            {
                var sel = app.LocalPage == p && app.ActiveTabId == null;
                var b = new Btn
                {
                    Height = 34, CornerRadius = new CornerRadius(7), Padding = new Thickness(10, 0, 10, 0), Normal = sel ? Th.Selection : Brushes.Transparent, HoverBrush = sel ? Th.Selection : Th.Hover,
                    Child = K.Row(10, K.Width(K.Center(K.Icon(Icon(p), 15, sel ? Th.Accent : Th.Secondary)), 20),
                        K.Grow(K.Text(L.T("local.page." + Key(p)), 13.5, Th.Text, sel ? FontWeights.SemiBold : FontWeights.Normal)), PageBadge(h, p)),
                };
                b.UpdateLook();
                var page = p;
                b.Click += () =>
                {
                    app.LocalPage = page;
                    app.ActiveTabId = null;
                    app.Nav.Notify();
                    h.Refresh();
                };
                items.Add(b);
            }
            return K.Margin(K.Col(2, items), 8);
        }).On(app.Nav, h.Changed);
        var dock = new DockPanel();
        var top = K.Col(0, Shell.ColumnHeader(L.T("nav.local")), K.HLine());
        DockPanel.SetDock(top, Dock.Top);
        dock.Children.Add(top);
        var bottom = K.Margin(new Region(() => RemoteSwitch(app)).On(h.Changed, app.Worker.Changed, app.Data), 12);
        DockPanel.SetDock(bottom, Dock.Bottom);
        dock.Children.Add(bottom);
        dock.Children.Add(K.Scroll(list));
        return dock;
    }

    private static FrameworkElement? PageBadge(LocalHostModel h, LocalPage p)
    {
        if (p == LocalPage.Overview && h.Sessions.Count > 0)
        {
            var t = K.Text(h.Sessions.Count.ToString(), 11, Brushes.White, FontWeights.SemiBold);
            return new Border { CornerRadius = new CornerRadius(8), Padding = new Thickness(6, 0, 6, 1), Background = h.AiActive ? Th.Warning : Th.Success, Child = t };
        }
        if (p == LocalPage.Assist && h.Status?.Assist != null) return K.StatusDot(DotState.Online, 7);
        return null;
    }

    /// <summary>底部「允许远程」：服务没装时打开即经 UAC 装服务；装了没运行时打开即启动；运行中就是服务的远程开关</summary>
    private static FrameworkElement RemoteSwitch(AppModel app)
    {
        var w = app.Worker;
        var h = app.Local;
        var installed = Installed(w);
        bool on;
        string text;
        Brush color;
        if (w.Busy)
        {
            on = !installed;
            (text, color) = (L.T(installed ? "local.win.st.disabling" : "local.win.st.enabling"), Th.Accent);
        }
        else if (!installed)
        {
            on = false;
            (text, color) = w.LastError != null ? (L.T("local.win.st.failed"), Th.Danger) : (L.T("local.win.notInstalled"), Th.Tertiary);
        }
        else if (w.State == WorkerState.Stopped)
        {
            on = false;
            (text, color) = (L.T("local.win.st.notRunning"), Th.Warning);
        }
        else if (h.Status is not { } st)
        {
            on = true;
            (text, color) = (L.T("local.win.starting"), Th.Warning);
        }
        else
        {
            on = st.RemoteEnabled;
            (text, color) = !st.RemoteEnabled ? (L.T("local.state.disabled"), Th.Tertiary)
                : st.Online ? (L.T("local.state.online"), Th.Success) : (L.T("local.state.offline"), Th.Warning);
        }
        void Toggle(bool v)
        {
            if (!installed) { if (v) w.Enable(); }
            else if (w.State == WorkerState.Stopped) { if (v) w.Start(); }
            else if (h.Status != null) h.SetRemoteEnabled(v);
            // 开关先回到实际状态，改完按服务推送的状态刷新
            h.Changed.Notify();
        }
        var sw = K.Switch(on, Toggle);
        sw.IsEnabled = (w.WorkerPresent || app.SelfTest) && w.State != WorkerState.Unknown && !w.Busy && !h.Busy
            && !(installed && w.State != WorkerState.Stopped && h.Status == null);
        var card = K.Card(K.Row(8,
            K.Grow(K.Col(2, K.Text(L.T("local.remoteEnabled"), 12.5, Th.Text, FontWeights.Medium), K.Text(text, 11, color))),
            w.Busy || h.Busy ? K.Spinner(13) : null,
            sw), 12);
        card.Name = "LocalRemoteSwitch";
        var tip = w.LastError ?? (!w.WorkerPresent && !app.SelfTest ? L.T("local.win.noWorker") : null);
        if (tip != null) K.Tip(card, tip);
        return card;
    }

    // ---------- 右侧 ----------

    public static FrameworkElement Home(AppModel app)
    {
        var h = app.Local;
        return new Region(() => K.PageScroll(app.LocalPage switch
        {
            LocalPage.Overview => Overview(app),
            LocalPage.Accounts => Accounts(app),
            LocalPage.Assist => Assist(app),
            _ => Events(app),
        }, 860)).On(app.Nav, h.Changed, app.Worker.Changed);
    }

    private static FrameworkElement PageTitle(string text, string? info, params UIElement?[] trailing)
        => K.Row(8, new UIElement?[] { K.Semi(text, 21), info == null ? null : K.Info(info), K.Spacer() }.Concat(trailing).ToArray());

    /// <summary>服务没装、没运行、还没连上、没有查看权限时页面顶上的说明（带开启 / 启动按钮）；一切正常时 null</summary>
    private static FrameworkElement? Notice(AppModel app, bool needView)
    {
        var w = app.Worker;
        var h = app.Local;
        string text;
        Btn? action = null;
        if (w.Busy) return null;
        if (!Installed(w))
        {
            if (w.State == WorkerState.Unknown && !app.SelfTest) text = L.T("local.win.unknown");
            else
            {
                text = L.T("local.notice.off");
                action = K.PrimaryButton(L.T("local.notice.enable"), w.Enable, enabled: w.WorkerPresent || app.SelfTest);
            }
        }
        else if (w.State == WorkerState.Stopped)
        {
            text = L.T("local.notice.stopped");
            action = K.PrimaryButton(L.T("local.win.start"), w.Start);
        }
        else if (h.Status == null) text = L.T("local.notice.connecting");
        else if (w.NeedsMerge)
        {
            // 以前装的服务用的是自己的一份设备身份：设备列表里这台电脑是两台，再开启一次交给它主控端的身份
            text = L.T("local.notice.merge");
            action = K.PrimaryButton(L.T("local.notice.mergeAction"), w.Enable);
        }
        else if (needView && !h.Rights.ViewConfig) text = L.T("local.notice.noView");
        else return null;
        return new Border
        {
            Padding = new Thickness(12), CornerRadius = new CornerRadius(9), Background = Th.B(Palettes.A(Th.P.Warning, 0.1)), BorderBrush = Th.B(Palettes.A(Th.P.Warning, 0.35)), BorderThickness = new Thickness(1),
            Child = K.Row(10, K.Icon("warning", 15, Th.Warning), K.Grow(K.Text(text, 12.5, Th.Text, wrap: true)), action),
        };
    }

    // ---------- 概览 ----------

    private static FrameworkElement Overview(AppModel app)
    {
        var h = app.Local;
        var st = h.Status;
        var remote = st?.RemoteEnabled == true && Installed(app.Worker);
        var stats = new Grid();
        for (var i = 0; i < 3; i++) stats.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        void Stat(int col, string icon, string title, string value, Brush color)
        {
            var c = K.Card(K.Col(8, K.Left(K.Icon(icon, 15, Th.Secondary)), K.Text(title, 11.5, Th.Secondary), K.Text(value, 15, color, FontWeights.SemiBold)), 14);
            c.Margin = new Thickness(col == 0 ? 0 : 6, 0, col == 2 ? 0 : 6, 0);
            Grid.SetColumn(c, col);
            stats.Children.Add(c);
        }
        Stat(0, "power", L.T("local.remoteEnabled"), remote ? L.T("common.on") : L.T("common.off"), remote ? Th.Success : Th.Tertiary);
        Stat(1, "radio", L.T("local.server"), st?.Online == true ? L.T("local.state.online") : L.T("local.state.offline"), st?.Online == true ? Th.Success : Th.Warning);
        Stat(2, "userCircle", L.T("local.account"), h.AccountName, Th.Text);

        // 改设置要服务已连上、能看配置、不是被拒绝的普通用户（改的时候会弹 UAC）
        var editable = st != null && h.Worker != null && st.Rights.CanManage && !h.Busy;
        var lockSw = K.Switch(h.Worker?.LockOnEnd ?? false, h.SetLockOnEnd);
        lockSw.IsEnabled = editable;
        var lockCard = K.Card(K.Row(10, K.Width(K.Center(K.Icon("lockScreen", 15, Th.Secondary)), 20), K.Text(L.T("local.win.lockOnEnd"), 13.5), K.Info(L.T("local.win.lockOnEnd.info")), K.Spacer(), lockSw));
        lockCard.Name = "LocalLockOnEnd";

        return K.Col(18,
            PageTitle(L.T("local.page.overview"), L.T("local.overview.info")),
            Notice(app, false),
            stats,
            lockCard,
            K.Card(Headless(app, editable)),
            Sessions(app),
            K.Col(10, K.SectionLabel(L.T("local.recentEvents")), EventList(h.Events.Take(5).ToList()))).Also(e => e.Name = "LocalOverview");
    }

    /// <summary>无头兜底屏：关闭 / 默认（1920×1080@60）/ 自定义</summary>
    private static FrameworkElement Headless(AppModel app, bool editable)
    {
        var h = app.Local;
        var cur = h.Worker?.HeadlessDisplay;
        var server = cur == null ? "off" : cur is { Width: 1920, Height: 1080, Refresh: 60 } ? "default" : "custom";
        var choice = h.HeadlessPick ?? server;
        var seg = K.Segmented(new[] { ("off", L.T("headless.off")), ("default", L.T("headless.default")), ("custom", L.T("headless.custom")) }, choice, v =>
        {
            h.HeadlessInvalid = false;
            if (v == "custom")
            {
                h.HeadlessPick = "custom";
                var m = cur is { } c && server == "custom" ? c : new DisplayMode(1920, 1080, 60);
                (h.HeadlessWidth, h.HeadlessHeight, h.HeadlessRefresh) = (m.Width.ToString(), m.Height.ToString(), m.Refresh.ToString());
                h.Changed.Notify();
                return;
            }
            h.HeadlessPick = null;
            h.SetHeadlessDisplay(v == "off" ? "off" : "");
        }, 64);
        seg.IsEnabled = editable;
        var head = K.Row(6, K.Width(K.Center(K.Icon("display", 15, Th.Secondary)), 20), K.Gap(4), K.Text(L.T("headless.title"), 13.5), K.Info(L.T("headless.info")), K.Spacer(), seg);
        if (choice != "custom") return head;
        var fw = K.TextField("1920", h.HeadlessWidth, v => h.HeadlessWidth = v, mono: true, width: 64);
        var fh = K.TextField("1080", h.HeadlessHeight, v => h.HeadlessHeight = v, mono: true, width: 64);
        var fr = K.TextField("60", h.HeadlessRefresh, v => h.HeadlessRefresh = v, mono: true, width: 44);
        void Apply()
        {
            var ok = int.TryParse(h.HeadlessWidth.Trim(), out var wv) & int.TryParse(h.HeadlessHeight.Trim(), out var hv);
            var hz = 60;
            if (h.HeadlessRefresh.Trim().Length > 0 && !int.TryParse(h.HeadlessRefresh.Trim(), out hz)) ok = false;
            // 与内核 galaxy_proto::peer::virtual_display_mode_ok 相同的范围
            if (!ok || wv is < 640 or > 7680 || hv is < 480 or > 4320 || hz is < 24 or > 240)
            {
                h.HeadlessInvalid = true;
                h.Changed.Notify();
                return;
            }
            h.HeadlessInvalid = false;
            h.HeadlessPick = null;
            h.SetHeadlessDisplay($"{wv}x{hv}@{hz}");
        }
        foreach (var f in new[] { fw, fh, fr }) f.Submitted += Apply;
        var apply = K.SecondaryButton(L.T("headless.apply"), Apply, enabled: editable);
        var row = K.Row(6, K.Spacer(), fw, K.Text("×", 13, Th.Secondary), fh, K.Text("@", 13, Th.Secondary), fr, K.Text("Hz", 12.5, Th.Secondary), apply);
        return K.Col(10, head, row, h.HeadlessInvalid ? K.Row(0, K.Spacer(), K.Text(L.T("headless.range"), 11.5, Th.Danger)) : null);
    }

    private static FrameworkElement Sessions(AppModel app)
    {
        var h = app.Local;
        var list = h.Sessions;
        var header = K.Row(8, K.SectionLabel(L.T("local.sessions")), K.Spacer(),
            list.Count > 0 && h.AiActive ? K.SecondaryButton(L.T("local.stopAi"), h.StopAi, destructive: true) : null,
            list.Count > 0 ? K.PrimaryButton(L.T("local.disconnectAll"), h.DisconnectAll, destructive: true) : null);
        var items = new List<UIElement?> { header };
        if (list.Count == 0) items.Add(K.Card(K.Text(L.T("local.noSessions"), 12.5, Th.Secondary)));
        foreach (var s in list) items.Add(SessionRow(app, s));
        return K.Col(10, items);
    }

    private static FrameworkElement SessionRow(AppModel app, Ipc.Session s)
    {
        var tint = s.AiActive ? Th.P.Warning : Th.P.Accent;
        var avatar = new Border { Width = 34, Height = 34, CornerRadius = new CornerRadius(17), Background = Th.B(Palettes.A(tint, 0.15)), Child = K.Center(K.Icon(s.AiActive ? "sparkles" : "user", 16, Th.B(tint))) };
        var device = app.Devices.Any(d => d.Id == s.FromDevice) ? app.DeviceName(s.FromDevice) : s.FromDevice.Length > 12 ? s.FromDevice.Substring(0, 12) + "…" : s.FromDevice;
        var mode = L.T(s.Assist || s.Mode == "assist" ? "local.mode.assist" : "local.mode.control");
        var path = L.T(s.Path switch { "lan" => "path.lan", "direct" => "path.direct", "relay_tcp" => "path.relayTcp", _ => "path.relayUdp" });
        var meta = K.Row(6, K.Icon("display", 11, Th.Tertiary), K.Text(device, 11.5, Th.Secondary), K.Text("·", 11.5, Th.Tertiary), K.Text(mode, 11.5, Th.Secondary),
            K.Text("·", 11.5, Th.Tertiary), K.Text(path, 11.5, Th.Secondary));
        FrameworkElement? act = app.Local.AiActivity.TryGetValue(s.Id, out var a) ? K.Row(5, K.Icon("sparkles", 11, Th.Warning), K.Text(a, 11.5, Th.Warning)) : null;
        return K.Card(K.Row(12, avatar, K.Grow(K.Col(3, K.Text(s.FromUser, 13, Th.Text, FontWeights.Medium), meta, act)),
            K.Text(Fmt.Time(s.StartedAt), 11, Th.Tertiary)), 12);
    }

    /// <summary>事件列表（概览里最近 5 条、事件日志页全部）</summary>
    private static FrameworkElement EventList(List<LogEntry> list)
    {
        if (list.Count == 0) return K.Card(K.Text(L.T("local.events.empty"), 12.5, Th.Tertiary));
        var col = new List<UIElement?>();
        for (var i = 0; i < list.Count; i++)
        {
            if (i > 0) col.Add(K.HLine());
            col.Add(EventRow(list[i]));
        }
        return K.Card(K.Col(0, col), 0);
    }

    private static FrameworkElement EventRow(LogEntry e)
    {
        FrameworkElement mark = e.Warning ? K.Icon("warning", 11, Th.Warning) : new Ellipse { Width = 8, Height = 8, Fill = Th.B(Palettes.A(Th.P.TertiaryText, 0.6)) };
        var kindKey = "local.event." + e.Kind;
        var kind = L.T(kindKey) is var k && k != kindKey ? k : e.Kind;
        var date = K.Width(K.Text(Fmt.Date(e.At), 11.5, Th.Tertiary), 118);
        Border? ai = e.Ai
            ? new Border { CornerRadius = new CornerRadius(3), Padding = new Thickness(4, 0, 4, 1), Background = Th.B(Palettes.A(Th.P.Warning, 0.14)), Child = K.Text("AI", 9.5, Th.Warning, FontWeights.Bold) }
            : null;
        var detail = K.Text(e.Detail, 12.5, Th.Text);
        return K.Pad(K.Row(10, K.Width(K.Center(mark), 14), date, ai, K.Text(kind, 11.5, Th.Secondary, FontWeights.Medium), K.Grow(detail),
            e.User.Length > 0 ? K.Text(e.User, 11.5, Th.Secondary) : null), 14, 8, 14, 8);
    }

    // ---------- 账号与权限 ----------

    private static FrameworkElement Accounts(AppModel app)
    {
        var h = app.Local;
        var items = new List<UIElement?> { PageTitle(L.T("local.page.accounts"), L.T("local.accounts.info")), Notice(app, true) };
        if (h.Status != null && h.Rights.ViewConfig)
        {
            if (h.Accounts.Count == 0) items.Add(K.Card(K.Text(L.T("local.noAccounts"), 13, Th.Secondary)));
            foreach (var a in h.Accounts) items.Add(AccountCard(app, a));
        }
        return K.Col(18, items).Also(e => e.Name = "LocalAccounts");
    }

    private static FrameworkElement AccountCard(AppModel app, Account a)
    {
        var h = app.Local;
        var editable = h.Rights.CanManage && !h.Busy;
        FrameworkElement status = a.Active
            ? K.Text(L.T("local.account.active"), 11.5, Th.Tertiary)
            : K.Row(5, K.Icon("warning", 11, Th.Warning), K.Text(L.T("local.account.needsRelogin"), 11.5, Th.Warning));
        var name = a.DisplayName.Length == 0 || a.DisplayName == a.Username ? a.Username : $"{a.DisplayName} ({a.Username})";
        var header = K.Row(10, K.Avatar(a.DisplayName.Length > 0 ? a.DisplayName : a.Username, 34), K.Grow(K.Col(2, K.Semi(name, 13.5), status)),
            K.Text(L.T("local.controlOnlyOne"), 11, Th.Tertiary), K.Info(L.T("local.controlOnlyOne.info")));
        FrameworkElement Perm(string key, string icon, bool on, Func<Policy, bool, Policy> set)
        {
            var sw = K.Switch(on, v => h.UpdatePolicy(a, p => set(p, v)));
            sw.IsEnabled = editable;
            return K.Row(8, K.Width(K.Center(K.Icon(icon, 13, Th.Secondary)), 18), K.Grow(K.Text(L.T("local.perm." + key), 13)), sw);
        }
        var p0 = a.Policy;
        var perms = new Grid();
        perms.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        perms.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(28) });
        perms.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var left = K.Col(12, Perm("view", "eye", p0.View, (p, v) => p with { View = v }), Perm("files", "folder", p0.Files, (p, v) => p with { Files = v }),
            Perm("clipboard", "clipboard", p0.Clipboard, (p, v) => p with { Clipboard = v }));
        var right = K.Col(12, Perm("control", "cursor", p0.Control, (p, v) => p with { Control = v }), Perm("terminal", "terminal", p0.Terminal, (p, v) => p with { Terminal = v }),
            Perm("audio", "volume", p0.Audio, (p, v) => p with { Audio = v }));
        perms.Children.Add(left);
        Grid.SetColumn(right, 2);
        perms.Children.Add(right);

        var modes = new[] { "off", "read_only", "confirm_all", "confirm_dangerous", "full_trust" };
        string ModeLabel(string m) => L.T("ai.mode." + m switch { "read_only" => "readOnly", "confirm_all" => "confirmAll", "confirm_dangerous" => "confirmDangerous", "full_trust" => "fullTrust", _ => "off" });
        var aiDd = K.Dropdown(modes.Select(m => (m, ModeLabel(m))), p0.AiCap, v => h.UpdatePolicy(a, p => p with { AiCap = v }), 150);
        aiDd.IsEnabled = editable;
        var notify = K.Switch(p0.Notify, v => h.UpdatePolicy(a, p => p with { Notify = v }));
        notify.IsEnabled = editable;
        var user = K.TextField("", p0.SystemUser, width: 180);
        user.IsEnabled = editable;
        void SaveUser()
        {
            var v = user.Text.Trim();
            if (v.Length > 0 && v != p0.SystemUser) h.UpdatePolicy(a, p => p with { SystemUser = v });
        }
        user.Submitted += SaveUser;
        user.LostKeyboardFocus += (_, _) => SaveUser();

        return K.Card(K.Col(14,
            header,
            K.HLine(),
            perms,
            K.HLine(),
            K.Row(8, K.Text(L.T("local.perm.aiCap"), 13), K.Info(L.T("local.perm.aiCap.info")), K.Spacer(), aiDd),
            K.Row(8, K.Text(L.T("local.perm.notify"), 13), K.Info(L.T("local.perm.notify.info")), K.Spacer(), notify),
            K.Row(8, K.Text(L.T("local.systemUser"), 13), K.Info(L.T("local.systemUser.info")), K.Spacer(), user)));
    }

    // ---------- 临时协助 ----------

    private static FrameworkElement Assist(AppModel app)
    {
        var h = app.Local;
        var items = new List<UIElement?> { PageTitle(L.T("local.page.assist"), L.T("local.assist.info")), Notice(app, false) };
        var a = h.Status?.Assist;
        if (a != null && a.Mine)
        {
            var codes = K.Row(40, CodeBlock(L.T("assist.deviceCode"), Group(a.DeviceCode, 3)), CodeBlock(L.T("assist.verificationCode"), a.Code), K.Spacer());
            var refresh = K.SecondaryButton(L.T("local.assist.refresh"), h.RefreshCode, icon: "refresh", enabled: h.PendingRequest == null && !h.Busy);
            var copy = K.SecondaryButton(L.T("common.copy"), () =>
            {
                try { Clipboard.SetText(a.DeviceCode + " " + a.Code); app.ShowToast(L.T("common.copied")); }
                catch (Exception e) { app.ShowError(e); }
            }, icon: "copy");
            var custom = K.TextField("8–16", h.CustomCode, v => h.CustomCode = v, mono: true, width: 180);
            custom.Submitted += h.ApplyCustomCode;
            items.Add(K.Card(K.Col(18,
                codes,
                K.Row(8, refresh, copy, K.Spacer(), K.SecondaryButton(L.T("local.assist.stop"), h.StopAssist, destructive: true)),
                K.HLine(),
                K.Row(8, K.Text(L.T("local.assist.custom"), 12.5, Th.Secondary), K.Info(L.T("local.assist.custom.info")), custom,
                    K.SecondaryButton(L.T("common.apply"), h.ApplyCustomCode, enabled: !h.Busy)))));
            if (h.PendingRequest is { } r) items.Add(K.Left(K.Width(RequestCard(app, r.User, r.Device), 460)));
        }
        else if (a != null)
        {
            // 协助是从别的窗口（被控端自己的界面）开的：设备码与验证码只给开的人看
            items.Add(K.Card(K.Row(14, K.Icon("users", 26, Th.Accent, 1.4), K.Grow(K.Text(L.T("local.assist.elsewhere"), 13, Th.Secondary, wrap: true)))));
        }
        else
        {
            var start = K.PrimaryButton(L.T("local.assist.start"), h.StartAssist, enabled: h.Status != null && h.Rights.Operate && !h.Busy);
            items.Add(K.Card(K.Row(14, K.Icon("users", 26, Th.Accent, 1.4), K.Grow(K.Text(L.T("local.assist.idle"), 13, Th.Secondary)), start)));
        }
        return K.Col(18, items).Also(e => e.Name = "LocalAssist");
    }

    private static string Group(string s, int n)
    {
        var sb = new System.Text.StringBuilder();
        for (var i = 0; i < s.Length; i++)
        {
            if (i > 0 && i % n == 0 && s[i] != ' ' && s[i - 1] != ' ') sb.Append(' ');
            sb.Append(s[i]);
        }
        return sb.ToString();
    }

    private static FrameworkElement CodeBlock(string title, string value)
        => K.Col(6, K.Text(title, 12, Th.Secondary), K.Text(value, 28, Th.Text, FontWeights.SemiBold, mono: true, select: true));

    /// <summary>有人请求临时协助：允许 / 拒绝</summary>
    private static FrameworkElement RequestCard(AppModel app, string user, string device)
    {
        var h = app.Local;
        var name = app.Devices.Any(d => d.Id == device) ? app.DeviceName(device) : device;
        return K.Card(K.Col(14,
            K.Row(10, K.Icon("ask", 24, Th.Warning, 1.6), K.Grow(K.Col(3, K.Semi(L.T("assist.request.title"), 14), K.Text(L.T("assist.request.body", user, name), 12.5, Th.Secondary, wrap: true)))),
            K.Row(8, K.Info(L.T("assist.request.info")), K.Spacer(), K.SecondaryButton(L.T("assist.request.deny"), () => h.Respond(false)),
                K.PrimaryButton(L.T("assist.request.allow"), () => h.Respond(true)))), 16, Th.B(Palettes.A(Th.P.Warning, 0.5)));
    }

    // ---------- 事件日志 ----------

    private static FrameworkElement Events(AppModel app)
    {
        var h = app.Local;
        var filter = K.Segmented(new[]
        {
            ("all", L.T("local.events.all")), ("ai", "AI"), ("warning", L.T("local.events.warnings")), ("connect", L.T("local.events.connect")), ("file", L.T("local.events.file")),
        }, h.EventFilter, v => { h.EventFilter = v; h.Changed.Notify(); }, 56);
        var items = new List<UIElement?>
        {
            PageTitle(L.T("local.page.events"), L.T("local.events.info"), filter, K.IconButton("refresh", L.T("common.refresh"), h.Refresh)),
            Notice(app, true),
        };
        if (h.Status != null && h.Rights.ViewConfig) items.Add(EventList(h.FilteredEvents));
        return K.Col(16, items).Also(e => e.Name = "LocalEvents");
    }
}
