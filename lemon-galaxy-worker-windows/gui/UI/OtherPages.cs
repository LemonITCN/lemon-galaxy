using System.Diagnostics;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Threading;
using LemonGalaxy.Ipc;
using LemonGalaxy.Setup;

namespace LemonGalaxy.UI;

internal static partial class Pages
{
    // ---------------- 设置 ----------------

    private static readonly string[] Sizes = { "1280x720", "1600x900", "1920x1080", "2560x1440", "3840x2160" };

    private static FrameworkElement SettingsPage(AppModel app)
    {
        var service = new Region(() => ServiceSettings(app)).On(app.StatusChanged, app.WorkerChanged).Keyed(() => (app.Worker, app.Rights));
        var update = new Region(() => UpdateSection(app)).On(app.StatusChanged).Keyed(() => (app.Rights, app.Status?.Version));
        return Frame(W.Title(L.T("page.settings")), service, update, PersonalSettings(app));
    }

    private static FrameworkElement ServiceSettings(AppModel app)
    {
        var r = app.Rights;
        var tray = W.Switch(app.Settings.TrayAtLogin, v => { Installer.SetUserTray(v); return Bg.Done(true); });
        var trayRow = W.Row(L.T("settings.tray"), tray, L.T("settings.tray.info"));
        if (!r.ViewConfig)
            return K.Col(8, W.Section(L.T("settings.startup")), W.Rows(trayRow), W.Banner("lock", Th.P.TertiaryText, L.T("denied.settings")));
        var w = app.Worker;
        if (w == null) return K.Col(8, W.Section(L.T("settings.startup")), W.Rows(trayRow), W.Busy(L.T("common.loading")));
        var m = r.CanManage;
        var boot = W.ReqSwitch(app, w.Autostart.Enabled, Req.SetAutostart, m && w.Autostart.Available);
        var lockEnd = W.ReqSwitch(app, w.LockOnEnd, Req.SetLockOnEnd, m);
        var au = W.ReqSwitch(app, w.AutoUpdate, Req.SetAutoUpdate, m);

        // 无头兜底屏：开关 + 分辨率
        var cur = w.HeadlessDisplay?.Id ?? "1920x1080";
        var sizes = Sizes.Contains(cur) ? Sizes.ToList() : Sizes.Concat(new[] { cur }).ToList();
        var picked = cur;
        var dd = K.Dropdown(sizes.Select(x => (x, Fmt.Size(x))), cur, v =>
        {
            picked = v;
            if (w.HeadlessDisplay != null) Ui.Run(async () => await app.Do(Req.SetHeadlessDisplay(v)));
        }, minWidth: 150);
        dd.IsEnabled = m && w.HeadlessDisplay != null;
        var vd = W.Switch(w.HeadlessDisplay != null, async on =>
        {
            var ok = await app.Do(Req.SetHeadlessDisplay(on ? picked : "off")) != null;
            if (ok) dd.IsEnabled = on;
            return ok;
        }, m, r.NeedsElevation);

        return K.Col(8,
            W.Section(L.T("settings.startup")),
            W.Rows(
                W.Row(L.T("settings.boot"), boot, L.T("settings.boot.info"), w.Autostart.Available ? null : w.Autostart.Detail),
                trayRow),
            K.Gap(6),
            W.Section(L.T("settings.security")),
            W.Rows(W.Row(L.T("settings.lockOnEnd"), lockEnd, L.T("settings.lockOnEnd.info"))),
            K.Gap(6),
            W.Section(L.T("settings.display")),
            W.Rows(W.Row(L.T("settings.headless"), K.Row(10, dd, vd), L.T("settings.headless.info"))),
            K.Gap(6),
            W.Section(L.T("settings.updates")),
            W.Rows(W.Row(L.T("settings.autoUpdate"), au, L.T("settings.autoUpdate.info"))));
    }

    /// <summary>
    /// 版本 + 检查更新 / 立即更新（服务按发布签名下载新版被控服务，装好后自己重启）。
    /// 页面显示期间每秒问一次服务的升级进度（谁发起的都有：这里的「立即更新」、主控端远程升级、定时自动更新）：
    /// 进行中显示阶段文字，下载时加进度条；失败显示原因。进度在服务里，离开页面再回来接着显示。
    /// 老服务不认识这个请求（回 bad_request）时不再问，「立即更新」等回复期间照旧只转圈。
    /// </summary>
    private static FrameworkElement UpdateSection(AppModel app)
    {
        var r = app.Rights;
        if (!r.ViewConfig) return new Border();
        var sub = K.Text("", 12, Th.Secondary, wrap: true);
        sub.Name = "UpdateText";
        var bar = new Border { Margin = new Thickness(0, 6, 0, 1), Visibility = Visibility.Collapsed };
        var right = new Border();
        string? note = null;      // 这一页刚检查 / 更新完的结果
        string? latest = null;    // 检查到的新版本：显示「立即更新」
        string? busy = null;      // 正在检查 / 等「立即更新」的回复：转圈旁的文字
        var supported = true;     // 服务认识 update_progress
        var polling = false;

        void Show()
        {
            var p = app.UpdateProgress;
            if (p is { Running: true })
            {
                sub.Text = ProgressText(p);
                sub.Foreground = Th.Secondary;
                var known = p.Stage == UpdateProgress.Downloading && p.Total > 0;
                var fill = known ? K.Progress((double)Math.Min(p.Done, p.Total) / p.Total, Th.Accent, 4) : null;
                if (fill != null) fill.Name = "UpdateProgressBar";
                bar.Child = fill;
                bar.Visibility = known ? Visibility.Visible : Visibility.Collapsed;
                // 每秒刷新时转圈不换新的（换了会从头转）
                if (right.Child is not FrameworkElement { Name: "UpdateSpinner" })
                {
                    var spin = K.Spinner(16);
                    spin.Name = "UpdateSpinner";
                    right.Child = spin;
                }
                return;
            }
            bar.Child = null;
            bar.Visibility = Visibility.Collapsed;
            // 服务报的失败（这一页没有更新的结果时）：显示原因
            var failed = note == null && busy == null && p is { Stage: UpdateProgress.Failed };
            sub.Text = note ?? (failed ? L.T("settings.updateFailed", p!.Error) : L.T("settings.versions", app.Status?.Version ?? "", AppInfo.Version));
            sub.Foreground = failed ? Th.Danger : Th.Secondary;
            if (busy != null)
            {
                right.Child = W.Busy(busy);
                return;
            }
            var check = K.SecondaryButton(L.T("settings.checkUpdate"), Check);
            var now = latest is { } v ? W.Primary(L.T("settings.updateNow"), () => Apply(v), shield: r.NeedsElevation, enabled: r.CanManage) : null;
            right.Child = K.Row(8, check, now);
        }
        void Poll()
        {
            if (!supported || polling || app.Client == null) return;
            polling = true;
            Ui.Run(async () =>
            {
                try
                {
                    // 只读，不弹 UAC
                    var x = await app.Client.Call(Req.UpdateProgress());
                    if (x.Type == "update_progress")
                    {
                        var p = x.J.O("progress") is { } pj ? UpdateProgress.From(pj) : null;
                        if (!Equals(p, app.UpdateProgress))
                        {
                            app.UpdateProgress = p;
                            Show();
                        }
                    }
                    else if (x.Code == ErrorCode.BadRequest) supported = false;
                }
                finally { polling = false; }
            });
        }
        void Check() => Ui.Run(async () =>
        {
            busy = L.T("settings.checking");
            Show();
            var x = await app.Call(Req.CheckUpdate());
            busy = null;
            if (x.Type == "update_check")
            {
                var l = x.J.O("latest");
                latest = l?.S("version");
                note = l == null ? L.T("settings.upToDate", x.J.S("current")) : L.T("settings.available", l.S("version"), x.J.S("current"));
            }
            else
            {
                latest = null;
                note = L.T("settings.checkFailed", x.Message);
            }
            Show();
        });
        void Apply(string version) => Ui.Run(async () =>
        {
            busy = L.T("settings.downloading");
            note = null;
            Show();
            Poll();
            var x = await app.Call(Req.ApplyUpdate());
            busy = null;
            if (x.Type == "updated")
            {
                var v = x.J.SOpt("version");
                note = v == null ? L.T("settings.upToDate", app.Status?.Version ?? "") : x.J.B("restarting") ? L.T("settings.updatedRestarting", v) : L.T("settings.updated", v);
                latest = null;
            }
            else
            {
                note = L.T("settings.updateFailed", x.Message);
                latest = version;
            }
            Show();
            Poll();
        });
        Show();
        var row = K.Pad(K.Row(12, K.Grow(K.Col(2, K.Row(6, K.Text(L.T("settings.version"), 13), K.Info(L.T("settings.version.info"))), sub, bar)), right), 14, 11, 14, 11);
        // 显示期间每秒问一次进度（窗口藏到托盘时不问）
        DispatcherTimer? timer = null;
        row.Loaded += (_, _) =>
        {
            Poll();
            timer ??= Ui.Every(1000, () => { if (row.IsVisible) Poll(); });
        };
        row.Unloaded += (_, _) =>
        {
            timer?.Stop();
            timer = null;
        };
        return W.Rows(row);
    }

    /// <summary>升级进度那一行：「更新到 0.2.0 · 正在下载 3.2 / 8.0 MB（40%）」「更新到 0.2.0 · 已装好，正在重启服务」</summary>
    private static string ProgressText(UpdateProgress p)
    {
        var text = p.Stage switch
        {
            UpdateProgress.Checking => L.T("settings.progress.checking"),
            UpdateProgress.Downloading when p.Total > 0 => DownloadText(p.Done, p.Total),
            UpdateProgress.Downloading => L.T("settings.progress.downloadingPlain", Bytes(p.Done)),
            UpdateProgress.Installing => L.T("settings.progress.installing"),
            UpdateProgress.Restarting => L.T("settings.progress.restarting"),
            _ => L.T("settings.updateFailed", p.Error),
        };
        return p.Version.Length > 0 ? L.T("settings.progress.to", p.Version) + " · " + text : text;
    }

    /// <summary>「正在下载 3.2 / 8.0 MB（40%）」：两个数按总大小取同一个单位</summary>
    private static string DownloadText(long done, long total)
    {
        done = Math.Max(0, Math.Min(done, total));
        var div = UnitOf(total);
        return L.T("settings.progress.downloading", Num(done, div), Num(total, div) + " " + UnitName(div), (int)(done * 100 / total));
    }

    /// <summary>「3.2 MB」</summary>
    private static string Bytes(long n) => Num(n, UnitOf(n)) + " " + UnitName(UnitOf(n));

    private static long UnitOf(long scale) => scale >= 1L << 30 ? 1L << 30 : scale >= 1L << 20 ? 1L << 20 : 1L << 10;
    private static string UnitName(long div) => div == 1L << 30 ? "GB" : div == 1L << 20 ? "MB" : "KB";
    /// <summary>MB、GB 带一位小数，KB 取整</summary>
    private static string Num(long n, long div) => ((double)n / div).ToString(div >= 1L << 20 ? "0.0" : "0", CultureInfo.InvariantCulture);

    /// <summary>只影响自己的设置：通知、语言、外观</summary>
    private static FrameworkElement PersonalSettings(AppModel app)
    {
        var s = app.Settings;
        var notify = W.Switch(s.Notifications, v =>
        {
            s.Notifications = v;
            s.Save();
            return Bg.Done(true);
        });
        var langs = new List<(string, string)> { ("system", L.T("settings.language.system")) };
        langs.AddRange(L.Packs.Select(p => (p.Code, p.Name)));
        var lang = K.Dropdown(langs, s.Language, v => s.SetLook(language: v), minWidth: 150);
        var look = K.Segmented(new[] { ("system", L.T("settings.appearance.system")), ("light", L.T("settings.appearance.light")), ("dark", L.T("settings.appearance.dark")) }, s.Appearance, v => s.SetLook(appearance: v));
        return K.Col(8,
            K.Gap(6),
            W.Section(L.T("settings.personal"), L.T("settings.personal.info")),
            W.Rows(
                W.Row(L.T("settings.notifications"), notify, L.T("settings.notifications.info")),
                W.Row(L.T("settings.language"), lang),
                W.Row(L.T("settings.appearance"), look)));
    }

    // ---------------- 事件日志 ----------------

    private static bool warningsOnly;

    private static FrameworkElement EventsPage(AppModel app)
        => new Region(() =>
        {
            if (!app.Rights.ViewConfig) return W.Placeholder("lock", L.T("denied.title"), L.T("denied.events"));
            var only = K.CheckBox(L.T("events.warnings"), warningsOnly, v =>
            {
                warningsOnly = v;
                app.EventsChanged.Notify();
            });
            var refresh = K.IconButton("refresh", L.T("common.refresh"), app.ReloadEvents);
            var list = app.Events;
            List<UIElement?> rows;
            if (list == null) rows = new() { K.Pad(W.Busy(L.T("common.loading")), 14) };
            else
            {
                var shown = list.AsEnumerable().Reverse().Where(e => !warningsOnly || e.Warning).ToList();
                rows = shown.Count == 0 ? new() { K.Pad(K.Text(L.T("events.empty"), 12.5, Th.Tertiary), 14, 14, 14, 14) } : shown.Select(e => (UIElement?)EventRow(e)).ToList();
            }
            return Frame(W.Title(L.T("page.events"), L.T("events.info"), only, refresh), W.Rows(rows));
        }).On(app.StatusChanged, app.EventsChanged).Keyed(() => (app.Events, app.Rights.ViewConfig, warningsOnly));

    private static FrameworkElement EventRow(LogEntry e)
    {
        var kind = K.Badge(Fmt.Kind(e.Kind), e.Warning ? Th.P.Danger : Th.P.SecondaryText);
        var time = K.Text(Fmt.Time(e.At, true), 11.5, Th.Tertiary, mono: true);
        time.Width = 130;
        time.VerticalAlignment = VerticalAlignment.Top;
        var head = K.Row(6, kind, e.Ai ? K.Badge("AI", Th.P.Warning) : null, e.User.Length == 0 ? null : K.Text(e.User, 12.5));
        var detail = e.Detail.Length == 0 ? null : K.Text(e.Detail, 12, Th.Secondary, wrap: true);
        return K.Pad(K.Row(12, time, K.Grow(K.Col(3, head, detail))), 14, 9, 14, 9);
    }

    // ---------------- 关于 ----------------

    private static FrameworkElement AboutPage(AppModel app)
        => new Region(() =>
        {
            var s = app.Status;
            string mode = s?.Service.Mode switch
            {
                "system" => L.T("about.mode.system"),
                "user" => L.T("about.mode.user"),
                "foreground" => L.T("about.mode.foreground"),
                _ => "—",
            };
            var head = K.Col(6, K.Center(Shell.AppMark(72)), K.Center(K.Semi(L.T("app.name"), 18)), K.Center(K.Text(L.T("about.tagline"), 12.5, Th.Secondary)));
            var rows = W.Rows(
                W.Row(L.T("about.appVersion"), W.Value(AppInfo.Version)),
                W.Row(L.T("about.serviceVersion"), W.Value(s?.Version ?? "—")),
                W.Row(L.T("about.runsAs"), W.Value(s == null ? "—" : L.T("about.runsAs.value", mode, s.Service.User))),
                W.Row(L.T("about.dataDir"), W.Value(s?.DataDir ?? "—")),
                W.Row(L.T("about.pipe"), W.Value(app.Client?.PipeName is { } p ? @"\\.\pipe\" + p : "—", mono: true)),
                W.Row(L.T("about.installDir"), W.Value(AppInfo.BaseDir.TrimEnd('\\'))),
                W.Row(L.T("about.system"), W.Value(AppInfo.OsName)));
            var links = K.Row(16, K.Spacer(),
                K.LinkButton(L.T("about.source"), () => OpenUrl(AppInfo.RepoUrl), Th.Accent, 12.5),
                K.LinkButton(L.T("about.license"), () => OpenUrl(AppInfo.LicenseUrl), Th.Accent, 12.5), K.Spacer());
            var uninstall = AppInfo.RunningInstalled || AppInfo.InstalledVersion != null
                ? K.Col(8, W.Section(L.T("about.uninstall")), W.Rows(W.Row(L.T("about.uninstall.row"), W.Secondary(L.T("about.uninstall.button"), () => Ui.Run(async () =>
                {
                    if (!await app.Confirm(L.T("about.uninstall.title"), L.T("about.uninstall.body", AppInfo.ServiceDataDir), L.T("about.uninstall.button"), true)) return;
                    if (!await app.RunElevated("uninstall", "--uninstall", "--confirmed", "--keep", Process.GetCurrentProcess().Id.ToString())) return;
                    MessageBox.Show(L.T("about.uninstall.done"), L.T("app.name"), MessageBoxButton.OK, MessageBoxImage.Information);
                    Program.Exit();
                }), shield: true, destructive: true), L.T("about.uninstall.info"))))
                : null;
            return Frame(head, rows, links, uninstall);
        }).On(app.StatusChanged).Keyed(() => (app.Status?.Version, app.Status?.Service, app.Client?.PipeName));

    private static void OpenUrl(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); }
        catch (Exception e) { AppModel.Current?.ShowError(e); }
    }
}
