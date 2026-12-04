using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LemonGalaxy.UI;

/// <summary>设置：账号（改密码、两步验证）、通用（开机启动、关闭窗口）、外观（主题、配色、语言、布局）、终端、连接、AI、关于</summary>
internal static class SettingsViews
{
    private static readonly SettingsPage[] Pages = { SettingsPage.Account, SettingsPage.General, SettingsPage.Appearance, SettingsPage.Terminal, SettingsPage.Connection, SettingsPage.Ai, SettingsPage.About };

    private static string Key(SettingsPage p) => p switch
    {
        SettingsPage.Account => "account",
        SettingsPage.General => "general",
        SettingsPage.Appearance => "appearance",
        SettingsPage.Terminal => "terminal",
        SettingsPage.Connection => "connection",
        SettingsPage.Ai => "ai",
        _ => "about",
    };

    private static string Icon(SettingsPage p) => p switch
    {
        SettingsPage.Account => "userCircle",
        SettingsPage.General => "sliders",
        SettingsPage.Appearance => "palette",
        SettingsPage.Terminal => "terminal",
        SettingsPage.Connection => "network",
        SettingsPage.Ai => "sparkles",
        _ => "info",
    };

    public static FrameworkElement Middle(AppModel app)
    {
        var list = new Region(() =>
        {
            var items = new List<UIElement?>();
            foreach (var p in Pages)
            {
                var sel = app.SettingsPage == p && app.ActiveTabId == null;
                var b = new Btn
                {
                    Height = 34, CornerRadius = new CornerRadius(7), Padding = new Thickness(10, 0, 10, 0), Normal = sel ? Th.Selection : Brushes.Transparent, HoverBrush = sel ? Th.Selection : Th.Hover,
                    Child = K.Row(10, K.Width(K.Center(K.Icon(Icon(p), 15, sel ? Th.Accent : Th.Secondary)), 20), K.Grow(K.Text(L.T("settings.page." + Key(p)), 13.5, Th.Text, sel ? FontWeights.SemiBold : FontWeights.Normal)),
                        p == SettingsPage.About && app.Updater.HasUpdate ? Sidebar.UpdateDot() : null),
                };
                b.UpdateLook();
                var page = p;
                b.Click += () => { app.SettingsPage = page; app.ActiveTabId = null; app.Nav.Notify(); };
                items.Add(b);
            }
            return K.Margin(K.Col(2, items), 8);
        }).On(app.Nav, app.Updater);
        var dock = new DockPanel();
        var top = K.Col(0, Shell.ColumnHeader(L.T("nav.settings")), K.HLine());
        DockPanel.SetDock(top, Dock.Top);
        dock.Children.Add(top);
        dock.Children.Add(K.Scroll(list));
        return dock;
    }

    public static FrameworkElement Home(AppModel app)
        => new Region(() => app.SettingsPage switch
        {
            SettingsPage.Account => Account(app),
            SettingsPage.General => new Region(() => General(app)).On(app.Settings, app.Worker.Changed),
            SettingsPage.Appearance => new Region(() => Appearance(app)).On(app.Settings),
            SettingsPage.Terminal => new Region(() => Terminal(app)).On(app.Settings),
            SettingsPage.Connection => new Region(() => Connection(app)).On(app.Settings),
            SettingsPage.Ai => new Region(() => Ai(app)).On(app.Settings),
            _ => About(app),
        }).Keyed(() => app.SettingsPage).On(app.Nav);

    private static FrameworkElement PageTitle(string t) => K.Semi(t, 21);

    private static FrameworkElement Section(string title, string? info, params UIElement?[] content)
        => K.Col(10, K.Row(5, K.SectionLabel(title), info == null ? null : K.Info(info)), K.Card(K.Col(14, content)));

    private static FrameworkElement ToggleRow(string label, bool on, Action<bool> set, string? info = null)
        => K.Row(6, K.Text(label, 13.5), info == null ? null : K.Info(info), K.Spacer(), K.Switch(on, set));

    private static FrameworkElement FormRow(string label, UIElement content, double labelWidth = 170)
        => K.Row(12, K.Width(K.Text(label, 13, Th.Secondary).Also(t => t.TextAlignment = TextAlignment.Right), labelWidth), content);

    // ---------- 账号 ----------

    private static FrameworkElement Account(AppModel app)
    {
        var u = app.User;
        var s = app.Server;
        var header = K.Row(14, K.Avatar(u?.DisplayName ?? "", 50), K.Grow(K.Col(3, K.Semi(u?.DisplayName ?? "", 16), K.Text("@" + (u?.Username ?? ""), 13, Th.Secondary))),
            K.SecondaryButton(L.T("account.logout"), () => app.Confirm(L.T("account.logout"), L.T("account.logout.message"), L.T("account.logout"), () => Ui.Run(app.Logout)), destructive: true, icon: "logout"));
        var info = HostsViews.InfoGrid(new[]
        {
            (L.T("account.server"), s?.Name ?? "—"), (L.T("account.address"), s?.Address ?? "—"), (L.T("account.serverVersion"), s?.Version ?? "—"),
            (L.T("account.ai"), u?.AiEnabled == true ? L.T("common.on") : L.T("common.off")),
        });
        var totp = new TotpState { Enabled = (app.Client.CurrentUser() ?? u)?.TotpEnabled ?? false };
        return K.PageScroll(K.Col(22, PageTitle(L.T("settings.page.account")), header, info, ChangePassword(app, totp), Totp(app, totp)), 780).Also(e => e.Name = "AccountPage");
    }

    private static FrameworkElement ChangePassword(AppModel app, TotpState totp)
    {
        var oldPw = K.PasswordField(width: 260);
        var newPw = K.PasswordField(width: 260);
        var confirm = K.PasswordField(width: 260);
        var code = K.TextField("000000", mono: true, width: 120);
        // 开着两步验证时才要验证码；在下面一节开启 / 关闭后跟着显示 / 隐藏
        var codeRow = FormRow(L.T("account.totpCode"), code);
        codeRow.Name = "PasswordTotpRow";
        void SyncCodeRow() => codeRow.Visibility = totp.Enabled ? Visibility.Visible : Visibility.Collapsed;
        SyncCodeRow();
        totp.Watch(codeRow, SyncCodeRow);
        var message = K.Text("", 12.5, Th.Success);
        var busy = false;
        Btn? submit = null;
        void Update()
        {
            confirm.Invalid = confirm.Text.Length > 0 && confirm.Text != newPw.Text;
            if (submit != null) submit.IsEnabled = !busy && oldPw.Text.Length > 0 && newPw.Text.Length >= 8 && newPw.Text == confirm.Text;
        }
        submit = K.PrimaryButton(L.T("account.changePassword"), () =>
        {
            busy = true;
            Update();
            Ui.Run(async () =>
            {
                try
                {
                    var c = totp.Enabled ? code.Text.Trim() : "";
                    await app.Client.ChangePassword(oldPw.Text, newPw.Text, c.Length == 0 ? null : c);
                    message.Text = L.T("account.passwordChanged");
                    message.Foreground = Th.Success;
                    oldPw.Text = newPw.Text = confirm.Text = code.Text = "";
                }
                catch (Exception e)
                {
                    message.Text = Fmt.Error(e);
                    message.Foreground = Th.Danger;
                }
                busy = false;
                Update();
            });
        });
        foreach (var f in new[] { oldPw, newPw, confirm }) f.Changed += _ => Update();
        Update();
        return Section(L.T("account.changePassword"), L.T("account.changePassword.info"),
            FormRow(L.T("account.oldPassword"), oldPw),
            FormRow(L.T("account.newPassword"), newPw),
            FormRow(L.T("account.confirmPassword"), confirm),
            codeRow,
            K.Row(10, K.Gap(170), submit, K.Grow(message)));
    }

    // ---------- 两步验证：一个账号多个验证器（每台手机上的验证器 App 各扫一个二维码） ----------

    private sealed class TotpState : Observable
    {
        public bool Enabled;
        /// <summary>验证器列表；null = 还没读到</summary>
        public TotpAuthenticator[]? List;
        public bool Loading;
        public string? LoadError;
        /// <summary>添加面板（第一次开启或再加一台）用的二维码与密钥；null = 没在添加</summary>
        public TotpSetup? Setup;
        public bool SetupBusy;
    }

    private static FrameworkElement Totp(AppModel app, TotpState st)
    {
        async Task Load()
        {
            st.Loading = true;
            st.Notify();
            try
            {
                var list = await app.Client.TotpList();
                st.List = list;
                st.Enabled = list.Length > 0;
                st.LoadError = null;
            }
            catch (Exception e) { st.LoadError = Fmt.Error(e); }
            st.Loading = false;
            if (app.Client.CurrentUser() is { } u) app.User = u;
            st.Notify();
        }

        void StartAdd() => Ui.Run(async () =>
        {
            if (st.SetupBusy) return;
            st.SetupBusy = true;
            st.Notify();
            try { st.Setup = await app.Client.TotpSetup(); }
            catch (Exception e) { app.ShowToast(TotpErrorText(e), true); }
            st.SetupBusy = false;
            st.Notify();
        });

        // 添加面板按「这次的二维码 + 是不是第一次开启」缓存：列表在后台刷新导致整节重建时，已经填的名字和验证码不丢
        (TotpSetup setup, bool first, FrameworkElement panel)? panelCache = null;

        var body = new Region(() =>
        {
            var count = st.List?.Length ?? 0;
            var statusText = !st.Enabled ? L.T("account.totp.off")
                : st.List == null ? L.T("account.totp.on")
                : count == 1 ? L.T("account.totp.onCount.one") : L.T("account.totp.onCount", count);
            UIElement? action = null;
            if (st.Setup == null && st.List != null)
            {
                action = st.Enabled
                    ? K.SecondaryButton(L.T("account.totp.add"), StartAdd, icon: "plus", enabled: !st.SetupBusy)
                    : K.PrimaryButton(L.T("account.totp.turnOn"), StartAdd, icon: "shield", enabled: !st.SetupBusy);
            }
            var status = K.Row(8,
                K.Icon(st.Enabled ? "shieldCheck" : "shield", 16, st.Enabled ? Th.Success : Th.Secondary),
                K.Text(statusText, 13.5, st.Enabled ? Th.Success : Th.Secondary, FontWeights.Medium),
                st.Loading || st.SetupBusy ? K.Spinner(13) : null,
                K.Spacer(), action);

            var items = new List<UIElement?> { status };
            if (st.LoadError != null)
            {
                items.Add(K.Box(K.Row(10, K.Icon("alertCircle", 15, Th.Danger), K.Grow(K.Text(L.T("account.totp.loadFailed", st.LoadError), 12.5, Th.Danger, wrap: true)),
                        K.SecondaryButton(L.T("common.retry"), () => Ui.Run(Load), icon: "refresh", enabled: !st.Loading)),
                    Th.B(Th.P.Danger, 0.08), 8, Th.B(Th.P.Danger, 0.3), 1, new Thickness(12, 8, 8, 8)));
            }
            if (st.Setup is { } setup)
            {
                var first = !st.Enabled;
                if (panelCache is not { } c || !ReferenceEquals(c.setup, setup) || c.first != first)
                    panelCache = (setup, first, TotpAddPanel(app, st, setup, first, Load));
                items.Add(K.HLine());
                items.Add(panelCache.Value.panel);
            }
            else
            {
                panelCache = null;
                if (st.Enabled && st.List is { Length: > 0 } list)
                {
                    items.Add(TotpList(app, list, Load));
                    items.Add(K.Left(K.LinkButton(L.T("account.totp.turnOff"), () => ConfirmTotpDisable(app, Load), Th.Danger, 12.5)));
                }
            }
            return K.Col(14, items);
        }).On(st);
        Ui.Run(Load);
        return Section(L.T("account.totp"), L.T("account.totp.info"), body).Also(e => e.Name = "TotpSection");
    }

    private static string TotpName(TotpAuthenticator a) => a.Name.Trim().Length == 0 ? L.T("account.totp.unnamed") : a.Name.Trim();

    private static string Digits(string s) => new(s.Where(c => c is >= '0' and <= '9').ToArray());

    private static void SetError(TextBlock t, string? message)
    {
        t.Text = message ?? "";
        t.Visibility = string.IsNullOrEmpty(message) ? Visibility.Collapsed : Visibility.Visible;
    }

    /// <summary>
    /// 两步验证接口的错误码。真内核里 400（验证码不对）与 429（太频繁）只带服务器的提示文字（GalaxyException.Other，没有错误码），
    /// 按服务器固定的中英文提示认回来；409（最后一个不能删）等是 Auth，直接带错误码。
    /// </summary>
    private static string? TotpErrorCode(Exception e)
    {
        if (e is AggregateException ag && ag.InnerException != null) e = ag.InnerException;
        if (e is GalaxyException.Auth a) return a.code;
        var msg = Fmt.Error(e);
        if (msg.Contains("已有验证器的验证码不正确") || msg.Contains("existing authenticator is incorrect")) return "totp_current_invalid";
        if (msg.Contains("两步验证码不正确") || msg.Contains("Invalid two-factor code")) return "totp_invalid";
        if (msg.Contains("操作太频繁") || msg.Contains("Too many requests")) return "rate_limited";
        return null;
    }

    /// <summary>出错提示：认得的错误码用界面自己的文案（中英文都有），其余用内核给的提示</summary>
    private static string TotpErrorText(Exception e)
    {
        var code = TotpErrorCode(e);
        return code is "totp_invalid" or "totp_current_invalid" or "rate_limited" or "totp_last" ? L.T("account.totp.err." + code) : Fmt.Error(e);
    }

    /// <summary>验证器列表：每行 手机图标、名字、添加日期与最近使用、删除</summary>
    private static FrameworkElement TotpList(AppModel app, TotpAuthenticator[] list, Func<Task> reload)
    {
        var rows = new List<UIElement?>();
        foreach (var a in list)
        {
            var parts = new List<string>();
            if (a.CreatedAtMs > 0) parts.Add(L.T("account.totp.addedAt", Fmt.Local(a.CreatedAtMs).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)));
            if (a.LastUsedAtMs > 0) parts.Add(L.T("account.totp.lastUsed", Fmt.Relative(a.LastUsedAtMs)));
            else if (a.Id != 0) parts.Add(L.T("account.totp.neverUsed"));
            var icon = new Border
            {
                Width = 32, Height = 32, CornerRadius = new CornerRadius(8), Background = Th.B(Th.P.Accent, 0.12),
                Child = K.Center(K.Icon("phone", 16, Th.Accent, 1.8)),
            };
            var item = a;
            var remove = K.IconButton("trash", L.T("account.totp.remove"), () => ConfirmTotpRemove(app, item, list.Length == 1, reload), size: 14, w: 30, h: 28);
            remove.Name = "TotpRemove" + a.Id.ToString(CultureInfo.InvariantCulture);
            if (rows.Count > 0) rows.Add(K.Margin(K.HLine(), 56, 0, 0, 0));
            // 英文的「last used …」「not used …」排在开头时首字母大写
            var sub = string.Join(" · ", parts);
            if (sub.Length > 0) sub = char.ToUpper(sub[0], CultureInfo.CurrentCulture) + sub.Substring(1);
            rows.Add(K.Pad(K.Row(12, icon,
                K.Grow(K.Col(3, K.Text(TotpName(a), 13.5, Th.Text, FontWeights.Medium), sub.Length == 0 ? null : K.Text(sub, 12, Th.Secondary))),
                remove), 12, 9, 8, 9));
        }
        return K.Box(K.Col(0, rows), Th.Elevated, 8, Th.Border);
    }

    /// <summary>
    /// 添加面板：二维码（白底黑块、留白边、整数倍放大不糊）+ 分组显示的密钥（可复制）+ 名字 + 新验证器的验证码
    /// +（已开启时）已有验证器的验证码 + 完成 / 取消
    /// </summary>
    private static FrameworkElement TotpAddPanel(AppModel app, TotpState st, TotpSetup setup, bool first, Func<Task> reload)
    {
        var name = K.TextField(L.T("account.totp.namePlaceholder"), width: 260);
        name.Name = "TotpName";
        if (name.Box != null) name.Box.MaxLength = 40;
        var newCode = K.TextField("000000", mono: true, width: 150, fontSize: 14);
        newCode.Name = "TotpNewCode";
        Field? current = null;
        if (!first)
        {
            current = K.TextField("000000", mono: true, width: 150, fontSize: 14);
            current.Name = "TotpCurrentCode";
        }
        var error = K.Text("", 12.5, Th.Danger, wrap: true);
        error.Name = "TotpAddError";
        SetError(error, null);
        var busy = false;
        Btn? done = null;
        void Update()
        {
            if (done != null) done.IsEnabled = !busy && Digits(newCode.Text).Length == 6 && (current == null || Digits(current.Text).Length == 6);
        }
        void Submit()
        {
            if (done is not { IsEnabled: true }) return;
            busy = true;
            Update();
            SetError(error, null);
            Ui.Run(async () =>
            {
                try
                {
                    var n = name.Text.Trim();
                    await app.Client.TotpAdd(Digits(newCode.Text), n.Length == 0 ? null : n, current == null ? null : Digits(current.Text));
                    busy = false;
                    st.Setup = null;
                    app.ShowToast(L.T(first ? "account.totp.enabled" : "account.totp.added"));
                    await reload();
                }
                catch (Exception e)
                {
                    busy = false;
                    SetError(error, TotpErrorText(e));
                    switch (TotpErrorCode(e))
                    {
                        case "totp_current_invalid" when current != null:
                            current.Text = "";
                            current.FocusInput();
                            break;
                        case "totp_invalid":
                            newCode.Text = "";
                            newCode.FocusInput();
                            break;
                    }
                    Update();
                }
            });
        }
        done = K.PrimaryButton(L.T("account.totp.finishAdd"), Submit);
        var cancel = K.SecondaryButton(L.T("common.cancel"), () => { st.Setup = null; st.Notify(); });
        newCode.Changed += _ => Update();
        newCode.Submitted += Submit;
        if (current != null)
        {
            current.Changed += _ => Update();
            current.Submitted += Submit;
        }
        name.Submitted += () => newCode.FocusInput();
        Update();

        var secret = setup.Secret.Replace(" ", "");
        var grouped = string.Join(" ", Enumerable.Range(0, (secret.Length + 3) / 4).Select(i => secret.Substring(i * 4, Math.Min(4, secret.Length - i * 4))));
        var copy = K.IconButton("copy", L.T("common.copy"), () =>
        {
            if (!app.SelfTest) SysClipboard.SetText(secret);
            app.ShowToast(L.T("common.copied"));
        }, size: 13);
        FrameworkElement Labeled(string label, UIElement content) => K.Col(6, K.Text(label, 12.5, Th.Secondary), content);
        var codes = K.Row(16, K.Top(Labeled(L.T("account.totp.newCode"), newCode)), current == null ? null : K.Top(Labeled(L.T("account.totp.currentCode"), current)));
        codes.HorizontalAlignment = HorizontalAlignment.Left;
        return K.Col(14,
            K.Row(6, K.Semi(first ? L.T("account.totp.turnOn") : L.T("account.totp.add"), 14), K.Info(L.T("account.totp.scan"))),
            K.Row(22,
                K.Top(TotpQr(setup.OtpauthUri, 184)),
                K.Grow(K.Col(14,
                    Labeled(L.T("account.totp.secret"), K.Row(4, K.SelectableText(grouped, 14, Th.Text, mono: true, wrap: false).Also(t => t.Name = "TotpSecret"), copy).Also(r => r.HorizontalAlignment = HorizontalAlignment.Left)),
                    Labeled(L.T("account.totp.name"), K.Left(name)),
                    codes,
                    K.Row(8, done, cancel),
                    error))));
    }

    /// <summary>二维码：沿用扫码登录的点阵（按设备像素整数倍放大、不抗锯齿、四周至少 4 格白边），白底在深色主题下也不变</summary>
    private static FrameworkElement TotpQr(string text, double side)
    {
        FrameworkElement? matrix = null;
        try
        {
            var m = QrCode.Encode(text);
            var n = m.GetLength(0);
            var bits = new bool[n * n];
            for (var y = 0; y < n; y++)
                for (var x = 0; x < n; x++)
                    bits[y * n + x] = m[y, x];
            matrix = new QrMatrix(bits, n);
        }
        catch (Exception e) { Log.Error("两步验证二维码生成失败：" + e.Message); }
        return new Border
        {
            Width = side, Height = side, Background = Brushes.White, BorderBrush = Th.Border, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10),
            Padding = new Thickness(3), UseLayoutRounding = true, SnapsToDevicePixels = true, Child = matrix,
        };
    }

    /// <summary>验证码输入 + 出错提示 + 危险按钮的确认卡片（删除一个验证器、关闭两步验证共用）</summary>
    private static FrameworkElement TotpCodeCard(AppModel app, string cardName, string icon, string title, string message, string button, Func<string, Task> run, string done, Func<Task> reload)
    {
        var code = K.TextField(L.T("account.totp.anyCode"), mono: true, width: 220, fontSize: 14);
        code.Name = cardName + "Code";
        var error = K.Text("", 12.5, Th.Danger, wrap: true);
        SetError(error, null);
        var busy = false;
        Btn? confirm = null;
        void Update()
        {
            if (confirm != null) confirm.IsEnabled = !busy && Digits(code.Text).Length == 6;
        }
        void Submit()
        {
            if (confirm is not { IsEnabled: true }) return;
            busy = true;
            Update();
            SetError(error, null);
            Ui.Run(async () =>
            {
                try
                {
                    await run(Digits(code.Text));
                    app.CloseModal();
                    app.ShowToast(done);
                    await reload();
                }
                catch (Exception e)
                {
                    busy = false;
                    SetError(error, TotpErrorText(e));
                    if (TotpErrorCode(e) is "totp_invalid" or "totp_current_invalid")
                    {
                        code.Text = "";
                        code.FocusInput();
                    }
                    Update();
                }
            });
        }
        confirm = K.PrimaryButton(button, Submit, destructive: true);
        code.Changed += _ => Update();
        code.Submitted += Submit;
        code.Escaped += () => app.CloseModal(true);
        code.Loaded += (_, _) => code.FocusInput();
        Update();
        return K.Col(12,
            K.Row(10, K.Icon(icon, 18, Th.Danger), K.Grow(K.Semi(title, 15))),
            K.Text(message, 13, Th.Secondary, wrap: true),
            K.Margin(K.Col(6, K.Text(L.T("account.totp.code"), 12.5, Th.Secondary), K.Left(code)), 0, 4, 0, 0),
            error,
            K.Margin(Modals.Buttons(K.SecondaryButton(L.T("common.cancel"), () => app.CloseModal()), confirm), 0, 6, 0, 0)).Also(c => c.Name = cardName);
    }

    private static void ConfirmTotpRemove(AppModel app, TotpAuthenticator a, bool last, Func<Task> reload)
        => app.ShowModal(new ModalSpec
        {
            Width = 420,
            Build = () => TotpCodeCard(app, "TotpRemoveCard", "trash", L.T("account.totp.removeTitle", TotpName(a)),
                L.T(last ? "account.totp.removeLastMessage" : "account.totp.removeMessage"), L.T("common.delete"),
                code => app.Client.TotpRemove(a.Id, code), L.T("account.totp.removed"), reload),
        });

    private static void ConfirmTotpDisable(AppModel app, Func<Task> reload)
        => app.ShowModal(new ModalSpec
        {
            Width = 420,
            Build = () => TotpCodeCard(app, "TotpDisableCard", "shield", L.T("account.totp.turnOff"), L.T("account.totp.disableMessage"), L.T("account.totp.turnOff"),
                code => app.Client.TotpDisable(code), L.T("account.totp.disabled"), reload),
        });

    // ---------- 通用 ----------

    private static FrameworkElement General(AppModel app)
    {
        var s = app.Settings;
        var auto = AutoStart.Enabled;
        void SetAuto(bool on)
        {
            try { AutoStart.Set(on); }
            catch (Exception e)
            {
                Log.Error("设置开机启动失败：" + e.Message);
                app.ShowToast(L.T("settings.general.autostart.failed", e.Message), true);
            }
            s.Notify();
        }
        return K.PageScroll(K.Col(22,
            PageTitle(L.T("settings.page.general")),
            Section(L.T("settings.general.startup"), null,
                ToggleRow(L.T("settings.general.autostart"), auto, SetAuto, L.T("settings.general.autostart.info"))),
            Section(L.T("settings.general.window"), null,
                K.Row(6, K.Text(L.T("settings.general.close"), 13.5), K.Info(L.T("settings.general.close.info")), K.Spacer(),
                    K.Segmented(new[] { (true, L.T("settings.general.close.tray")), (false, L.T("settings.general.close.quit")) }, s.CloseToTray, v => s.CloseToTray = v, 96))),
            LocalHostSettings(app)), 780)
            .Also(e => e.Name = "GeneralPage");
    }

    /// <summary>本机被控的设置（开关在侧栏左下角）：开启后才显示「远程结束后自动锁屏」</summary>
    private static FrameworkElement? LocalHostSettings(AppModel app)
    {
        var w = app.Worker;
        if (w.State is not (WorkerState.Running or WorkerState.Stopped or WorkerState.Starting)) return null;
        var sw = K.Switch(w.LockOnEnd, w.SetLockOnEnd);
        sw.IsEnabled = !w.LockOnEndBusy && !w.Busy;
        return Section(L.T("nav.local"), null,
            K.Row(6, K.Text(L.T("local.win.lockOnEnd"), 13.5), K.Info(L.T("local.win.lockOnEnd.info")), K.Spacer(), w.LockOnEndBusy ? K.Spinner(14) : null, sw));
    }

    // ---------- 外观 ----------

    private static FrameworkElement Appearance(AppModel app)
    {
        var s = app.Settings;
        FrameworkElement ModeTile(string mode, string title)
        {
            var sel = s.Appearance == mode;
            var preview = new Border { Width = 156, Height = 96, CornerRadius = new CornerRadius(8), ClipToBounds = true, Child = ThemePreview(mode, s.Palette) };
            var b = new Btn
            {
                CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(sel ? 2 : 1), NormalBorder = sel ? Th.Accent : Th.Border, Padding = new Thickness(2),
                Child = preview,
            };
            b.UpdateLook();
            b.Click += () => s.Appearance = mode;
            return K.Col(8, b, K.Center(K.Text(title, 12.5, Th.Text, sel ? FontWeights.SemiBold : FontWeights.Normal)));
        }
        var swatches = new StackPanel { Orientation = Orientation.Horizontal };
        foreach (var f in Palettes.Families)
        {
            var sel = s.Palette == f.Id;
            var dot = new Border { Width = 28, Height = 28, CornerRadius = new CornerRadius(14), Background = Th.Hex(f.Swatch), Child = sel ? K.Center(K.Icon("check", 13, Brushes.White, 3)) : null };
            var ring = new Border { Width = 36, Height = 36, CornerRadius = new CornerRadius(18), BorderThickness = new Thickness(sel ? 2 : 0), BorderBrush = Th.Text, Child = K.Center(dot) };
            var b = new Btn { Child = K.Col(6, K.Center(ring), K.Center(K.Text(L.T(f.NameKey), 12, sel ? Th.Text : Th.Secondary))), Margin = new Thickness(0, 0, 14, 0), Padding = new Thickness(2) };
            var id = f.Id;
            b.Click += () => s.Palette = id;
            swatches.Children.Add(b);
        }
        var langs = new List<(string, string)> { ("system", L.T("settings.language.system")) };
        langs.AddRange(L.Packs.Select(p => (p.Code, p.Name)));
        return K.PageScroll(K.Col(22,
            PageTitle(L.T("settings.page.appearance")),
            Section(L.T("settings.theme"), null, K.Row(16, ModeTile("system", L.T("settings.theme.system")), ModeTile("light", L.T("settings.theme.light")), ModeTile("dark", L.T("settings.theme.dark")))),
            Section(L.T("settings.palette"), null, swatches),
            Section(L.T("settings.language"), L.T("settings.language.info"), K.Row(8, K.Text(L.T("settings.language"), 13.5), K.Spacer(), K.Dropdown(langs, s.Language, v => s.Language = v, 180))),
            Section(L.T("settings.layout"), null,
                ToggleRow(L.T("settings.compactSidebar"), s.SidebarCompact, v => s.SidebarCompact = v),
                ToggleRow(L.T("settings.hideList"), s.ListHidden, v => s.ListHidden = v),
                ToggleRow(L.T("settings.autoHideList"), s.AutoHideList, v => s.AutoHideList = v, L.T("settings.autoHideList.info")))), 780);
    }

    /// <summary>主题缩略图：画一个迷你窗口</summary>
    private static FrameworkElement ThemePreview(string mode, string palette)
    {
        FrameworkElement Mini(Palette q)
        {
            var side = new StackPanel { Margin = new Thickness(8) };
            for (var i = 0; i < 4; i++)
                side.Children.Add(new Border { Height = 4, Width = 22, CornerRadius = new CornerRadius(2), Margin = new Thickness(0, 0, 0, 5), HorizontalAlignment = HorizontalAlignment.Left, Background = Th.B(i == 0 ? q.Accent : Palettes.A(q.SidebarText, 0.3)) });
            var main = new StackPanel { Margin = new Thickness(8) };
            for (var i = 0; i < 3; i++)
                main.Children.Add(new Border { Height = 13, CornerRadius = new CornerRadius(3), Margin = new Thickness(0, 0, 0, 5), Background = Th.B(i == 1 ? q.Selection : q.Card), BorderBrush = Th.B(q.Border), BorderThickness = new Thickness(0.5) });
            var g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(40) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.Children.Add(new Border { Background = Th.B(q.Sidebar), Child = side });
            var m = new Border { Background = Th.B(q.Content), Child = main };
            Grid.SetColumn(m, 1);
            g.Children.Add(m);
            return g;
        }
        if (mode != "system") return Mini(Palettes.Make(palette, mode == "dark"));
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var a = new Border { ClipToBounds = true, Child = Mini(Palettes.Make(palette, false)) };
        var b = new Border { ClipToBounds = true, Child = Mini(Palettes.Make(palette, true)) };
        Grid.SetColumn(b, 1);
        grid.Children.Add(a);
        grid.Children.Add(b);
        return grid;
    }

    // ---------- 终端 ----------

    private static FrameworkElement Stepper(int value, int min, int max, int step, Func<int, string> format, Action<int> set)
    {
        var minus = K.IconButton("minus", null, () => set(Math.Max(min, value - step)), size: 12, w: 28, h: 28);
        var plus = K.IconButton("plus", null, () => set(Math.Min(max, value + step)), size: 12, w: 28, h: 28);
        minus.IsEnabled = value > min;
        plus.IsEnabled = value < max;
        var text = K.Text(format(value), 13, Th.Text, FontWeights.Medium);
        text.TextAlignment = TextAlignment.Center;
        text.Width = 70;
        return new Border { BorderBrush = Th.Border, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(7), Background = Th.Elevated, Child = K.Row(0, minus, text, plus) };
    }

    private static FrameworkElement TerminalPreview(TerminalTheme t, string font, int size)
    {
        var ff = TerminalFonts.Family(font);
        TextBlock T(string s, Color c) => new() { Text = s, Foreground = Th.B(c), FontFamily = ff, FontSize = size };
        var line1 = new StackPanel { Orientation = Orientation.Horizontal, Children = { T("deploy@web-01", t.Ansi[10]), T(":", t.Foreground), T("~/app", t.Ansi[12]), T("$ ls --color", t.Foreground) } };
        var line2 = new StackPanel { Orientation = Orientation.Horizontal, Children = { T("config.yaml   ", t.Foreground), T("deploy.sh   ", t.Ansi[10]), T("logs   ", t.Ansi[12]), T("backup.tar.gz", t.Ansi[1]) } };
        var swatches = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 6, 0, 0) };
        for (var i = 0; i < 16; i++) swatches.Children.Add(new Border { Width = 16, Height = 12, CornerRadius = new CornerRadius(2), Margin = new Thickness(0, 0, 3, 0), Background = Th.B(t.Ansi[i]) });
        return new Border
        {
            Background = Th.B(t.Background), CornerRadius = new CornerRadius(10), BorderBrush = Th.Border, BorderThickness = new Thickness(1), Padding = new Thickness(14),
            Child = new StackPanel { Children = { line1, K.Margin(line2, 0, 3, 0, 0), swatches } },
        };
    }

    private static FrameworkElement Terminal(AppModel app)
    {
        var s = app.Settings;
        var grid = new AdaptiveGrid { MinItem = 150, Spacing = 10 };
        foreach (var t in TerminalTheme.All)
        {
            var sel = s.TerminalTheme == t.Id;
            var dots = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 0) };
            foreach (var i in new[] { 1, 2, 3, 4, 5, 6 }) dots.Children.Add(new Border { Width = 12, Height = 8, CornerRadius = new CornerRadius(1.5), Margin = new Thickness(0, 0, 2, 0), Background = Th.B(t.Ansi[i]) });
            var sample = new Border
            {
                Background = Th.B(t.Background), CornerRadius = new CornerRadius(6), BorderBrush = Th.Border, BorderThickness = new Thickness(1), Padding = new Thickness(8),
                Child = new StackPanel { Children = { new TextBlock { Text = "$ ls", FontFamily = Th.MonoFont, FontSize = 10.5, Foreground = Th.B(t.Foreground) }, dots } },
            };
            var b = new Btn
            {
                Padding = new Thickness(6), CornerRadius = new CornerRadius(9), BorderThickness = new Thickness(2), NormalBorder = sel ? Th.Accent : Brushes.Transparent,
                Child = K.Col(6, sample, K.Text(t.Name, 12, sel ? Th.Text : Th.Secondary, sel ? FontWeights.SemiBold : FontWeights.Normal)),
            };
            b.UpdateLook();
            var id = t.Id;
            b.Click += () => s.TerminalTheme = id;
            grid.Children.Add(b);
        }
        var fonts = new List<(string, string)> { ("", L.T("settings.terminal.defaultFont", TerminalFonts.Default)) };
        fonts.AddRange(TerminalFonts.Families.Select(f => (f, f)));
        return K.PageScroll(K.Col(22,
            PageTitle(L.T("settings.page.terminal")),
            TerminalPreview(TerminalTheme.Named(s.TerminalTheme), s.TerminalFont, s.TerminalFontSize),
            Section(L.T("settings.terminal.theme"), L.T("settings.terminal.theme.info"), grid),
            Section(L.T("settings.terminal.font"), null,
                K.Row(8, K.Text(L.T("settings.terminal.family"), 13.5), K.Spacer(), K.Dropdown(fonts, s.TerminalFont, v => s.TerminalFont = v, 240)),
                K.Row(8, K.Text(L.T("settings.terminal.size"), 13.5), K.Spacer(), Stepper(s.TerminalFontSize, 9, 28, 1, v => v + " pt", v => s.TerminalFontSize = v)),
                ToggleRow(L.T("settings.terminal.blink"), s.TerminalCursorBlink, v => s.TerminalCursorBlink = v)),
            Section(L.T("settings.terminal.behavior"), null,
                ToggleRow(L.T("settings.terminal.copyOnSelect"), s.TerminalCopyOnSelect, v => s.TerminalCopyOnSelect = v),
                ToggleRow(L.T("settings.terminal.rightClickPaste"), s.TerminalRightClickPaste, v => s.TerminalRightClickPaste = v, L.T("settings.terminal.rightClickPaste.info")),
                K.Row(6, K.Icon("keyboard", 14), K.Grow(K.Text(L.T("settings.terminal.shortcuts"), 12.5, Th.Secondary, wrap: true))))), 780);
    }

    // ---------- 连接 ----------

    private static FrameworkElement Connection(AppModel app)
    {
        var s = app.Settings;
        return K.PageScroll(K.Col(22,
            PageTitle(L.T("settings.page.connection")),
            Section(L.T("settings.connection.display"), L.T("settings.connection.display.info"),
                K.Row(8, K.Text(L.T("remote.quality"), 13.5), K.Spacer(), K.Segmented(new[]
                {
                    ("smooth", L.T("remote.quality.smooth")), ("balanced", L.T("remote.quality.balanced")), ("sharp", L.T("remote.quality.sharp")), ("custom", L.T("remote.quality.custom")),
                }, s.DisplayQuality, q =>
                {
                    var (fps, kbps) = AppSettings.Quality(q);
                    s.DisplayQuality = q;
                    if (q != "custom") { s.DisplayFps = fps; s.DisplayBitrateKbps = kbps; }
                })),
                K.Row(8, K.Text(L.T("remote.fps"), 13.5), K.Spacer(), K.Dropdown(new[] { 30, 60, 90, 120, 144 }.Select(f => (f, f + " fps")), s.DisplayFps, v => { s.DisplayFps = v; s.DisplayQuality = "custom"; }, 120)),
                K.Row(8, K.Text(L.T("remote.bitrate"), 13.5), K.Spacer(), Stepper(s.DisplayBitrateKbps, 2000, 50000, 2000, v => (v / 1000).ToString(CultureInfo.InvariantCulture) + " Mbps",
                    v => { s.DisplayBitrateKbps = v; s.DisplayQuality = "custom"; })),
                K.Row(6, K.Icon("info", 14), K.Grow(K.Text(L.T("settings.connection.h264only"), 12.5, Th.Secondary, wrap: true))),
                ToggleRow(L.T("remote.clipboard"), s.ClipboardSync, v => s.ClipboardSync = v)),
            Section(L.T("settings.connection.terminal"), null,
                ToggleRow(L.T("settings.connection.reattach"), s.ReattachTerminals, v => s.ReattachTerminals = v, L.T("settings.connection.reattach.info")))), 780);
    }

    // ---------- AI ----------

    private static FrameworkElement Ai(AppModel app)
    {
        var s = app.Settings;
        return K.PageScroll(K.Col(22,
            PageTitle(L.T("settings.page.ai")),
            Section(L.T("settings.ai.defaultMode"), L.T("ai.mode.info"), AiViews.ModePicker(s.AiMode, AiMode.FullTrust, m => s.AiMode = m)),
            Section(L.T("settings.ai.behavior"), null, ToggleRow(L.T("ai.planFirst"), s.AiPlanFirst, v => s.AiPlanFirst = v, L.T("ai.planFirst.info")))), 780);
    }

    // ---------- 关于 ----------

    private static FrameworkElement UpdateSection(AppModel app)
    {
        var u = app.Updater;
        var body = new Region(() =>
        {
            var check = K.SecondaryButton(L.T("update.check"), u.Check, icon: "refresh", enabled: !u.Busy);
            switch (u.State)
            {
                case UpdateState.Checking:
                    return K.Row(8, K.Spinner(14), K.Text(L.T("update.checking"), 13, Th.Secondary), K.Spacer(), check);
                case UpdateState.UpToDate:
                    return K.Row(8, K.Icon("checkCircle", 15, Th.Success), K.Text(L.T("update.upToDate", AppInfo.Version), 13, Th.Text), K.Spacer(), check);
                case UpdateState.Failed when u.Info == null:
                    return K.Row(8, K.Icon("alertCircle", 15, Th.Danger), K.Grow(K.Text(u.Error ?? "", 13, Th.Danger, wrap: true)), check);
                case UpdateState.Available or UpdateState.Downloading or UpdateState.Downloaded or UpdateState.Installing or UpdateState.Failed when u.Info is { } info:
                    // 「立即更新」一路自动：没下载好先下载，下载好就退出、替换、重新打开
                    var action = u.State switch
                    {
                        UpdateState.Installing => null,
                        UpdateState.Downloading when u.InstallRequested => null,
                        _ => K.PrimaryButton(L.T("update.now"), u.InstallNow, icon: "refresh"),
                    };
                    var sub = u.State switch
                    {
                        UpdateState.Downloaded => L.T("update.ready", Fmt.Bytes(info.Size)),
                        _ => $"{info.FileName} · {Fmt.Bytes(info.Size)}",
                    };
                    var col = new List<UIElement?>
                    {
                        K.Row(8, K.Icon("sparkles", 15, Th.Accent), K.Grow(K.Col(2, K.Semi(L.T("update.available", info.Version), 13.5), K.Text(sub, 12, Th.Tertiary))), action),
                    };
                    if (u.State == UpdateState.Downloading)
                        col.Add(K.Col(4, K.Progress(u.Total == 0 ? 0 : (double)u.Done / u.Total, Th.Accent, 5),
                            K.Text((u.InstallRequested ? L.T("update.downloadingInstall") + " · " : "") + $"{Fmt.Bytes(u.Done)} / {Fmt.Bytes(u.Total)}", 11.5, Th.Tertiary)));
                    if (u.State == UpdateState.Installing)
                        col.Add(K.Row(8, K.Spinner(14), K.Grow(K.Text(L.T("update.installing"), 12.5, Th.Secondary, wrap: true))));
                    if (u.State == UpdateState.Failed && u.Error is { Length: > 0 } err)
                        col.Add(K.Row(8, K.Icon("alertCircle", 14, Th.Danger), K.Grow(K.Text(err, 12.5, Th.Danger, wrap: true))));
                    else if (u.LastFailure is { } last && last.Sha256 == info.Sha256 && u.State != UpdateState.Installing)
                        col.Add(K.Row(8, K.Icon("alertCircle", 14, Th.Warning), K.Grow(K.Text(L.T("update.lastFailed", L.T("update.fail." + (last.Code.Length > 0 ? last.Code : "other"))), 12.5, Th.Secondary, wrap: true))));
                    if (info.Notes.Trim().Length > 0) col.Add(K.Box(K.Text(info.Notes.Trim(), 12.5, Th.Secondary, wrap: true), Th.CodeBg, 7, null, 0, new Thickness(10, 8, 10, 8)));
                    return K.Col(10, col);
                default:
                    return K.Row(8, K.Text(L.T("update.current", AppInfo.Version), 13, Th.Text), K.Spacer(), check);
            }
        }).On(u, u.Progress);
        return Section(L.T("update.title"), L.T("update.info"), body);
    }

    private static readonly (string name, string desc, string file)[] Licenses =
    {
        ("LemonGalaxy", "MIT · github.com/LemonITCN/lemon-galaxy", "LemonGalaxy-LICENSE.txt"),
    };

    private static FrameworkElement About(AppModel app)
    {
        var license = new Region(() => null);
        string? shown = null;
        var rows = new List<UIElement?>();
        foreach (var (name, desc, file) in Licenses)
        {
            var f = file;
            rows.Add(K.Row(8, K.Grow(K.Col(2, K.Text(name, 13.5, Th.Text, FontWeights.Medium), K.Text(desc, 12, Th.Tertiary))), K.SecondaryButton(L.T("about.viewLicense"), () =>
            {
                shown = shown == f ? null : f;
                string? text = null;
                if (shown != null) try { text = File.ReadAllText(IOPath.Combine(AppInfo.ResourcesDir, "Licenses", shown)); } catch { }
                license.Child = text == null ? null : K.Box(K.SelectableText(text, 11.5, Th.Secondary, mono: true), Th.Elevated, 6, null, 0, new Thickness(10));
            })));
        }
        rows.Add(license);
        var core = new List<UIElement?> { K.Text(L.T("about.core", app.Client.CoreVersion), 12.5, Th.Tertiary) };
        if (app.Client.IsMock)
        {
            core.Add(K.Badge(L.T("about.mock"), Th.P.Warning));
            core.Add(K.Info(L.T("about.mock.info") + (app.CoreFallbackReason != null ? "\n\n" + L.T("about.mock.fallback", app.CoreFallbackReason) : "")));
        }
        return K.PageScroll(K.Col(22,
            K.Row(16, K.AppMark(64), K.Col(4, K.Semi("LemonGalaxy", 22), K.Text(L.T("about.version", AppInfo.Version, AppInfo.Build), 13, Th.Secondary), K.Row(6, core))),
            UpdateSection(app),
            Section(L.T("about.licenses"), null, rows.ToArray()),
            K.Text(L.T("about.system", AppInfo.OsVersion, Environment.Is64BitProcess ? "x64" : "x86", Environment.Version.ToString()), 12, Th.Tertiary),
            K.Text("Copyright © 2026 LemonIT.CN · MIT License", 12, Th.Tertiary)), 780);
    }
}
