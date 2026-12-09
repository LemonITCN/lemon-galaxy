using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Web.Script.Serialization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LemonGalaxy.Core;
using LemonGalaxy.Core.Mock;
using LemonGalaxy.UI;
using ComTypes = System.Runtime.InteropServices.ComTypes;

namespace LemonGalaxy;

/// <summary>
/// --selftest &lt;输出目录&gt; [--scale 1.5] [--only 名称片段] [--lang zh-Hans|en] [--theme light|dark]
/// 用模拟内核把主要界面离屏渲染成 PNG：浅色 / 深色 × 中文 / 英文。不显示窗口（元素不挂到任何窗口上，直接 RenderTargetBitmap），
/// 不连网络、不读写用户设置与系统安全存储。退出码：0 全部成功；1 有问题（见输出目录里的 report.txt）。
/// </summary>
internal static class SelfTest
{
    private static readonly Size WindowSize = new(1280, 800);
    private static double scale = 1;
    private static string dir = "selftest";
    private static string? only;
    private static int count;
    private static readonly List<string> Problems = new();
    /// <summary>本机一侧的假主目录（复制粘贴文件从这里取文件）</summary>
    private static string fakeHomeDir = "";

    public static int Run(string outputDir, string[] args)
    {
        string? Arg(string name)
        {
            var i = Array.IndexOf(args, name);
            return i >= 0 && i + 1 < args.Length ? args[i + 1] : null;
        }
        try
        {
            scale = double.TryParse(Arg("--scale"), NumberStyles.Float, CultureInfo.InvariantCulture, out var sc) && sc > 0 ? sc : 1;
            only = Arg("--only");
            dir = IOPath.GetFullPath(outputDir);
            Directory.CreateDirectory(dir);
            Log.FilePath = IOPath.Combine(dir, "ui.log");
            if (File.Exists(Log.FilePath)) File.Delete(Log.FilePath);

            var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
            L.LoadPacks();
            if (L.Packs.Count == 0) Problems.Add("没有找到语言包（Resources\\Locales）");
            if (TerminalTheme.All.Count < 2) Problems.Add("终端主题少于 2 个（Resources\\TerminalThemes）");
            var settings = AppSettings.Shared;
            settings.ResetForSelfTest();
            AutoStart.Fake = false;
            Th.Apply(settings);
            Styles.Install(app);
            if (Styles.LoadError != null) Problems.Add("控件模板解析失败：" + Styles.LoadError);
            CheckIcons();
            CheckForwardDraft();
            CheckMcpConfigs();
            CheckSingleInstance();
            CheckMarkdown();
            CheckRemoteCursorMath();
            Clock.FrozenMs = 1_795_225_692_000;      // 2026-11-21 09:48:12（北京时间）
            VirtualDisplayMode.LocalOverride = (2736, 1824);
            // 本机光标按 125% 换算（离屏渲染不挂窗口，取不到显示器 DPI；固定下来尺寸断言才确定）
            RemoteCursors.DpiOverride = 1.25;
            McpConfigs.ExePathOverride = @"C:\Program Files\LemonGalaxy\LemonGalaxy.exe";
            var fakeHome = MakeFakeHome();
            LocalFileSource.HomeOverride = fakeHome;
            fakeHomeDir = fakeHome;
            // 复制粘贴文件下载到临时目录，不碰 %LOCALAPPDATA%；系统剪贴板 selftest 不读不写
            ClipFiles.RootOverride = IOPath.Combine(IOPath.GetDirectoryName(fakeHome)!, "clipboard-cache");
            CheckClipboardCacheCleanup();
            // 在线更新的安装部分：临时目录里换文件、换回、恢复、改装到用户目录（不启动真的程序）
            var updateGroups = UpdateSelfTest.Run(Problems);
            Console.WriteLine($"selftest: 在线更新检查 {updateGroups} 组");

            var langs = Arg("--lang") is { } l ? new[] { l } : new[] { "zh-Hans", "en" };
            var themes = Arg("--theme") is { } t ? new[] { t } : new[] { "light", "dark" };
            foreach (var lang in langs)
                foreach (var theme in themes)
                {
                    try { RenderAll(settings, lang, theme); }
                    catch (Exception e) { Problems.Add($"渲染 {lang}-{theme} 出错：{e}"); }
                }
            IconSheet();
            try { Directory.Delete(IOPath.GetDirectoryName(fakeHome)!, true); } catch { }
        }
        catch (Exception e) { Problems.Add("自测出错：" + e); }

        var missing = L.MissingKeys;
        if (missing.Length > 0) Problems.Add("缺失的语言键：" + string.Join(", ", missing));
        if (Log.ErrorCount > 0) Problems.Add($"界面日志里有 {Log.ErrorCount} 条错误（见 ui.log）");
        var report = new StringBuilder();
        report.AppendLine("LemonGalaxy Windows selftest");
        report.AppendLine($"输出 {count} 张，尺寸 {WindowSize.Width}×{WindowSize.Height} @{scale.ToString(CultureInfo.InvariantCulture)}x");
        report.AppendLine($"系统 {AppInfo.OsVersion}，.NET {Environment.Version}");
        report.AppendLine();
        report.AppendLine($"问题（{Problems.Count}）：");
        foreach (var p in Problems) report.AppendLine(p);
        try { File.WriteAllText(IOPath.Combine(dir, "report.txt"), report.ToString(), new UTF8Encoding(false)); } catch { }
        Console.WriteLine($"selftest: 输出 {count} 张到 {dir}；问题 {Problems.Count} 个");
        foreach (var p in Problems) Console.WriteLine("问题：" + p);
        return Problems.Count == 0 && count > 0 ? 0 : 1;
    }

    private static void CheckIcons()
    {
        foreach (var n in Icons.AllNames)
        {
            try { _ = Icons.Get(n); }
            catch (Exception e) { Problems.Add($"图标 {n} 解析失败：{e.Message}"); }
        }
    }

    /// <summary>端口映射编辑草稿的校验：经由恰好一个、目标主机必填、端口 1–65535、本机端口 0（或留空）为自动</summary>
    private static void CheckForwardDraft()
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("端口映射草稿：" + what); }
        var d = new ForwardDraft { RemoteHost = "10.0.0.5", RemotePort = "5432" };
        Expect(!d.IsValid, "没选经由也通过了校验");
        d.Via = "dev:dev-build";
        Expect(d.IsValid, "合法的规则没通过校验");
        Expect(d.LocalPortValue == 0, "本机端口留空应为 0（自动）");
        d.RemotePort = "70000";
        Expect(!d.IsValid, "目标端口 70000 通过了校验");
        d.RemotePort = "0";
        Expect(!d.IsValid, "目标端口 0 通过了校验");
        d.RemotePort = "5432";
        d.LocalPort = "abc";
        Expect(!d.IsValid, "本机端口 abc 通过了校验");
        d.LocalPort = "65536";
        Expect(!d.IsValid, "本机端口 65536 通过了校验");
        d.LocalPort = "0";
        Expect(d.IsValid && d.LocalPortValue == 0, "本机端口 0 应表示自动");
        d.RemoteHost = "  ";
        Expect(!d.IsValid, "目标主机为空也通过了校验");
        d.RemoteHost = "db.internal";
        Expect(d.Build().Data is VaultData.PortForward { ViaDeviceId: "dev-build", ViaSshHostId: null, LocalPort: 0, RemotePort: 5432, Label: "db.internal:5432" }, "经由设备的规则组装不对");
        d.Via = "ssh:s-web1";
        d.LocalPort = "15432";
        Expect(d.Build().Data is VaultData.PortForward { ViaDeviceId: null, ViaSshHostId: "s-web1", LocalPort: 15432 }, "经由 SSH 主机的规则组装不对");
    }

    /// <summary>外部智能体配置片段：四种写法、JSON 能解析、Windows 路径里的反斜杠转义、TOML 字符串转义</summary>
    private static void CheckMcpConfigs()
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("MCP 配置片段：" + what); }
        const string url = "http://127.0.0.1:47821/mcp", token = "lgm_AbC-123_xyz";
        Expect(McpConfigs.ClaudeCode(url, token) == "claude mcp add --transport http --scope user lemongalaxy http://127.0.0.1:47821/mcp --header \"Authorization: Bearer lgm_AbC-123_xyz\"",
            "Claude Code 命令不对：" + McpConfigs.ClaudeCode(url, token));
        Expect(McpConfigs.Codex(url, token) == "[mcp_servers.lemongalaxy]\r\nurl = \"http://127.0.0.1:47821/mcp\"\r\nhttp_headers = { \"Authorization\" = \"Bearer lgm_AbC-123_xyz\" }",
            "Codex 配置不对：" + McpConfigs.Codex(url, token));
        var js = new JavaScriptSerializer();
        try
        {
            var cursor = (Dictionary<string, object>)((Dictionary<string, object>)((Dictionary<string, object>)js.DeserializeObject(McpConfigs.Cursor(url, token)))["mcpServers"])["lemongalaxy"];
            Expect((string)cursor["url"] == url && (string)((Dictionary<string, object>)cursor["headers"])["Authorization"] == "Bearer " + token, "Cursor JSON 内容不对");
            const string exe = @"D:\Apps\LemonGalaxy 2026\LemonGalaxy.exe";
            var stdioText = McpConfigs.Stdio(exe);
            Expect(stdioText.Contains(@"""D:\\Apps\\LemonGalaxy 2026\\LemonGalaxy.exe"""), "stdio JSON 里的反斜杠没转义：" + stdioText);
            var stdio = (Dictionary<string, object>)((Dictionary<string, object>)((Dictionary<string, object>)js.DeserializeObject(stdioText))["mcpServers"])["lemongalaxy"];
            Expect((string)stdio["command"] == exe && stdio["args"] is object[] { Length: 1 } a && (string)a[0] == "--mcp-stdio", "stdio JSON 内容不对");
        }
        catch (Exception e) { Problems.Add("MCP 配置片段：JSON 解析失败 " + e.Message); }
        Expect(McpConfigs.Str("a\tb\u0001\"c\\") == "\"a\\tb\\u0001\\\"c\\\\\"", "引号、反斜杠、控制字符转义不对：" + McpConfigs.Str("a\tb\u0001\"c\\"));
        Expect(McpConfigs.Mask("lgm_secret-token-value").StartsWith("lgm_", StringComparison.Ordinal) && !McpConfigs.Mask("lgm_secret-token-value").Contains("secret"), "令牌遮挡不对");
        Expect(McpHub.ParsePort("47821") == 47821 && McpHub.ParsePort("0") == null && McpHub.ParsePort("65536") == null && McpHub.ParsePort("abc") == null && McpHub.ParsePort(" 8080 ") == 8080, "端口解析不对");
    }

    private static T? FindNamed<T>(DependencyObject root, string name) where T : FrameworkElement
    {
        if (root is T fe && fe.Name == name) return fe;
        var n = VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < n; i++)
            if (FindNamed<T>(VisualTreeHelper.GetChild(root, i), name) is { } hit) return hit;
        return null;
    }

    /// <summary>界面上所有文字（TextBlock 与只读文本框）</summary>
    private static List<string> AllText(DependencyObject root)
    {
        var list = new List<string>();
        void Walk(DependencyObject d)
        {
            if (d is TextBlock tb) list.Add(tb.Text);
            else if (d is TextBox tx) list.Add(tx.Text);
            var n = VisualTreeHelper.GetChildrenCount(d);
            for (var i = 0; i < n; i++) Walk(VisualTreeHelper.GetChild(d, i));
        }
        Walk(root);
        return list;
    }

    /// <summary>MCP 页滚到某一块（null 回到顶部）</summary>
    private static void ScrollMcp(FrameworkElement root, string? section) => ScrollPage(root, "McpPage", section, "MCP");

    /// <summary>名为 page 的页面滚动区滚到名为 section 的一块（null 回到顶部）；what 是出问题时报告里的前缀</summary>
    private static void ScrollPage(FrameworkElement root, string page, string? section, string what)
    {
        Settle(root, WindowSize);
        if (FindNamed<ScrollViewer>(root, page) is not { } sv)
        {
            Problems.Add(what + "：找不到页面的滚动区");
            return;
        }
        double y = 0;
        if (section != null && sv.Content is UIElement content)
        {
            if (FindNamed<FrameworkElement>(sv, section) is { } el) y = Math.Max(0, el.TranslatePoint(new Point(0, 0), content).Y - 16);
            else Problems.Add(what + "：页面里找不到 " + section);
        }
        sv.ScrollToVerticalOffset(y);
        Settle(root, WindowSize);
    }

    /// <summary>
    /// MCP 页（docs/mcp.md 第 5 节）：未开启；开启后（一个客户端 claude-code、一条待批准的危险命令、几条记录）；展开的记录；
    /// 连接确认、操作应用确认（第二个客户端）与要密码；拒绝填理由；完全信任限时；端口被占用。
    /// 核对：默认设置、令牌默认遮住、批准 / 拒绝 / 密码 / 调用方取消 / 停止客户端的结果、提醒次数、档位传到内核、完全信任到时回退、
    /// 补齐历史、记录上限、换端口重启、重新生成令牌、登录后自动开启、关闭。
    /// </summary>
    private static void RenderMcp(AppModel app, FrameworkElement root, string prefix, bool zh)
    {
        var m = app.Mcp;
        if ((app.Client as MockClient)?.Mcp is not { } mock)
        {
            Problems.Add("MCP：不是模拟内核");
            return;
        }
        void Expect(bool ok, string what) { if (!ok) Problems.Add("MCP：" + what); }
        var attention = 0;
        m.Attention += _ => attention++;
        var s = app.Settings;

        // 1. 默认关闭、端口 47821、危险操作确认
        Expect(!s.McpEnabled && s.McpPort == 0 && s.McpMode == AiMode.ConfirmDangerous && s.McpTrustMinutes == 0, "默认设置不对");
        Expect(m.DefaultPort == 47821 && m.EffectivePort == 47821 && m.Url == "http://127.0.0.1:47821/mcp", "默认端口或地址不对：" + m.Url);
        app.SelectHome(NavSection.Mcp);
        Expect(!m.Running && m.PendingCount == 0 && m.Records.Count == 0, "开启前不应在运行、不应有记录");
        ScrollMcp(root, null);
        Capture($"{prefix}-72-mcp-off", root);

        // 2. 开启：一个客户端、一条待批准的危险命令、七条已结束的记录
        m.SetEnabled(true);
        Wait("MCP 开启", () => m.Running && !m.Busy && m.PendingCount == 1 && m.Records.Count == 8 && m.Records.All(r => r.Phase is McpPhase.Pending or McpPhase.Finished)
            && m.Clients is [{ PendingApprovals: 1 }]);
        Expect(s.McpEnabled, "开启后设置没记住");
        Expect(m.Clients is [{ Key: "claude-code", PendingApprovals: 1 }], "客户端列表不对");
        Expect(attention == 1, $"新的待批准应提醒一次（实际 {attention}）");
        Expect(m.Approvals is [{ Call.Risk: RiskLevel.Dangerous, Call.Tool: "run_command" }] && ReferenceEquals(m.Records[0], m.Approvals[0]), "待批准卡片不对或不在记录最上面");
        Expect(m.Records.Count(r => r.Outcome == McpOutcome.Success) == 4 && m.Records.Count(r => r.Outcome == McpOutcome.Denied) == 1
            && m.Records.Count(r => r.Outcome == McpOutcome.Failed) == 1 && m.Records.Count(r => r.Outcome == McpOutcome.Cancelled) == 1, "记录的结果分类不对");
        // 截图里的时间错开（模拟内核一次性回放，时间都一样）
        for (var i = 0; i < m.Records.Count; i++)
        {
            m.Records[i].Time = Clock.NowMs - i * 47_000L;
            m.Records[i].Notify();
        }
        var token = m.Token;
        Expect(token.StartsWith("lgm_", StringComparison.Ordinal) && token.Length > 20, "令牌不对：" + token);
        ScrollMcp(root, null);
        Capture($"{prefix}-73-mcp-running", root);
        ScrollMcp(root, "McpConnection");
        Expect(!AllText(root).Any(t => t.Contains(token)), "令牌默认应遮住（配置片段里也是）");
        Capture($"{prefix}-74-mcp-connection", root);
        m.TokenVisible = true;
        m.Changed.Notify();
        Settle(root, WindowSize);
        Expect(AllText(root).Any(t => t == token), "显示令牌后应能看到");
        m.TokenVisible = false;
        m.Changed.Notify();
        m.Copy(McpConfigs.Stdio(McpConfigs.ExePath));
        Expect(m.LastCopied == "{\"mcpServers\":{\"lemongalaxy\":{\"command\":\"C:\\\\Program Files\\\\LemonGalaxy\\\\LemonGalaxy.exe\",\"args\":[\"--mcp-stdio\"]}}}", "复制的 stdio 配置不对：" + m.LastCopied);
        ClearToast(app);

        // 3. 展开一条记录（命令、输出、结果）
        var df = m.Records.FirstOrDefault(r => r.Call.Summary == "df -h");
        if (df != null)
        {
            df.Expanded = true;
            df.Notify();
        }
        ScrollMcp(root, "McpClients");
        Capture($"{prefix}-75-mcp-records", root);
        if (df != null)
        {
            df.Expanded = false;
            df.Notify();
        }

        // 4. 批准危险命令：卡片收起、执行完、输出到了
        var first = m.Approvals[0];
        m.Decide(first, new ApprovalDecision.AllowOnce());
        Expect(m.PendingCount == 0, "批准后卡片应立即收起");
        Wait("批准后执行完", () => first.Outcome == McpOutcome.Success && m.Clients is [{ PendingApprovals: 0, Running: false }]);
        Expect(first.Output.Contains("23"), "批准后的输出没收到");

        // 5. 连接确认、操作应用确认（第二个客户端）、要密码
        mock.SimulateUseTarget();
        mock.SimulateUseApp();
        mock.SimulateSecret();
        Wait("三张待批准卡片", () => m.Approvals.Count == 2 && m.Secrets.Count == 1 && m.Clients.Length == 2);
        Expect(attention == 4, $"三个新的待批准应各提醒一次（实际共 {attention}）");
        Expect(m.PendingItems() is [McpCall { IsUseTarget: true }, McpCall { IsUseApp: true }, McpSecret], "待批准卡片顺序不对");
        ScrollMcp(root, null);
        Capture($"{prefix}-76-mcp-approvals", root);
        // 拒绝连接并填理由：理由交给内核（回给智能体）
        var ut = m.Approvals.First(a => a.IsUseTarget);
        ut.Denying = true;
        ut.DenyReason = zh ? "先别动办公室电脑" : "Leave the office PC alone";
        ut.Notify();
        Capture($"{prefix}-77-mcp-deny-reason", root);
        m.Decide(ut, new ApprovalDecision.Deny(ut.DenyReason));
        Wait("拒绝连接", () => ut.Outcome == McpOutcome.Denied);
        Expect(ut.Result?.Output == ut.DenyReason, "拒绝理由没交给内核");
        var ua = m.Approvals.FirstOrDefault(a => a.IsUseApp);
        if (ua != null) m.Decide(ua, new ApprovalDecision.AllowOnce());
        Wait("允许操作应用", () => ua?.Outcome == McpOutcome.Success);
        // 密码：送到内核，不进记录
        const string secret = "s3cret-Pass!";
        m.ProvideSecret(m.Secrets[0], secret);
        Wait("密码送到内核", () => mock.LastSecret == secret && m.PendingCount == 0 && m.Records.FirstOrDefault(r => r.Call.Tool == "request_secret")?.Outcome == McpOutcome.Success);
        Expect(!m.Records.Any(r => r.Output.Contains(secret) || r.Call.Summary.Contains(secret) || (r.Result?.Summary.Contains(secret) ?? false)), "密码不应出现在操作记录里");

        // 6. 调用方取消（客户端断开）：卡片收起，记录标成已取消
        var cancelled = mock.SimulatePending("tail -f /var/log/syslog");
        Wait("待取消的命令", () => m.Approvals.Count == 1);
        mock.SimulateCallerCancel(cancelled);
        Wait("调用方取消", () => m.Approvals.Count == 0 && m.Records[0].Outcome == McpOutcome.Cancelled);

        // 7. 停止客户端：拒绝它等批准的步骤
        mock.SimulatePending("rm -rf /tmp/build-cache");
        Wait("待停止的命令", () => m.Approvals.Count == 1);
        m.StopClient("claude-code");
        Expect(m.PendingCount == 0, "停止客户端后卡片应收起");
        Wait("停止客户端", () => m.Records[0].Outcome == McpOutcome.Denied && m.Clients.All(c => !c.Running));

        // 8. 档位：立即传给内核并记进设置；完全信任限时，到时回到之前的档位
        m.SetMode(AiMode.FullTrust, 60);
        Expect(s.McpMode == AiMode.FullTrust && s.McpTrustMinutes == 60 && mock.LastMode == AiMode.FullTrust && mock.LastTrust == 60, "档位没传到内核或没记住");
        Wait("完全信任到期时间", () => m.TrustUntilMs == Clock.NowMs + 60 * 60_000L);
        ScrollMcp(root, "McpPermissions");
        Capture($"{prefix}-78-mcp-full-trust", root);
        m.HandleEvent("claude-code", new AgentEvent.ModeChanged(AiMode.ConfirmDangerous, AiMode.ConfirmDangerous, null));
        Expect(s.McpMode == AiMode.ConfirmDangerous && mock.LastMode == AiMode.ConfirmDangerous && mock.LastTrust == null && m.TrustUntilMs == null, "完全信任到时没回到之前的档位");
        m.SetMode(AiMode.ReadOnly, 0);
        Expect(s.McpMode == AiMode.ReadOnly && mock.LastMode == AiMode.ReadOnly && mock.LastTrust == null, "只读档没传到内核");
        m.SetMode(AiMode.ConfirmDangerous, 0);

        // 9. 补齐：界面漏收的记录从 mcp_history 补回来（没有时间），已有的不重复
        var total = m.Clients.Sum(c => mock.History(c.Key).Length);
        m.SyncHistory();
        Expect(m.Records.Count == Math.Min(total, McpHub.MaxLog), $"补齐不应重复加记录（{m.Records.Count} / {total}）");
        m.ForgetRecordsForSelfTest();
        m.SyncHistory();
        Expect(m.Records.Count == Math.Min(total, McpHub.MaxLog) && m.Records.All(r => r.Time == null && r.Result != null), $"补齐历史不对（{m.Records.Count} / {total}）");

        // 10. 记录上限 200，最新在上
        mock.SimulateMany(230);
        Wait("记录上限", () => m.Records.Count == McpHub.MaxLog && m.Records[0].Call.Summary == "/var/log/app-229");
        Expect(m.Records[McpHub.MaxLog - 1].Call.Summary == "/var/log/app-30", "挤掉的不是最旧的记录");

        // 11. 端口被占用：显示原因；换端口重启（客户端作废）；恢复默认
        m.PortDraft = "80";
        m.ApplyPort();
        Wait("端口被占用", () => !m.Busy && m.ShownError != null);
        Expect(!m.Running && s.McpPort == 80 && s.McpEnabled, "端口被占用时状态不对");
        ScrollMcp(root, null);
        Capture($"{prefix}-79-mcp-port-error", root);
        m.PortDraft = "47900";
        m.ApplyPort();
        Wait("换端口重启", () => m.Running && !m.Busy && m.Status.Port == 47900);
        Expect(m.Url == "http://127.0.0.1:47900/mcp" && m.Clients.Length == 0 && m.ShownError == null, "换端口后地址、客户端或错误不对");
        m.ResetPort();
        Wait("恢复默认端口", () => m.Running && !m.Busy && m.Status.Port == 47821);
        Expect(s.McpPort == 0, "恢复默认端口后设置应为 0");

        // 12. 重新生成令牌：先确认；之后服务用新令牌继续运行
        m.AskRegenerateToken();
        Expect(app.Modal != null, "重新生成令牌应先确认");
        app.CloseModal();
        var old = m.Token;
        m.RegenerateToken();
        Wait("重新生成令牌", () => !m.Busy && m.Running && m.Token.Length > 20 && m.Token != old);
        ClearToast(app);

        // 13. 关闭；开关开着时登录后自动开启
        m.SetEnabled(false);
        Expect(!m.Running && !s.McpEnabled && m.PendingCount == 0, "关闭后状态不对");
        s.McpEnabled = true;
        m.OnLogin();
        Wait("登录后自动开启", () => m.Running && !m.Busy);
        m.SetEnabled(false);
        Wait("关闭", () => !m.Running);
    }

    private static void ClearToast(AppModel app)
    {
        app.CurrentToast = null;
        app.Overlay.Notify();
    }

    /// <summary>启动时清理复制粘贴文件缓存：一天前的目录删掉，新的留着</summary>
    private static void CheckClipboardCacheCleanup()
    {
        var root = ClipFiles.Root;
        var old = IOPath.Combine(root, "1795000000000-123456");
        var fresh = IOPath.Combine(root, "1795225692000-654321");
        foreach (var d in new[] { old, fresh })
        {
            Directory.CreateDirectory(d);
            File.WriteAllText(IOPath.Combine(d, "a.txt"), "x");
        }
        var past = DateTime.Now.AddDays(-2);
        Directory.SetCreationTime(old, past);
        Directory.SetLastWriteTime(old, past);
        var removed = ClipFiles.CleanStale(root);
        if (removed != 1 || Directory.Exists(old) || !Directory.Exists(fresh))
            Problems.Add($"复制粘贴文件缓存清理不对：删了 {removed} 个，旧目录还在 {Directory.Exists(old)}，新目录还在 {Directory.Exists(fresh)}");
        try { Directory.Delete(fresh, true); } catch { }
    }

    /// <summary>
    /// 远程桌面复制粘贴文件（protocol.md 8.4.1，复制时只交换清单，粘贴时才传）：
    /// 本机复制 → 只发清单（文件夹展开、不显示进度条）；对方复制 → 虚拟文件数据对象（复制时不读内容，核对描述表、按项读、Seek、各格式）；
    /// 老被控端整批上传的进度条、取消、完成与失败提示，推过去的暂存文件不再放回本机。selftest 不碰系统剪贴板，直接调。
    /// </summary>
    private static void CheckFileClip(RemoteTab r, FrameworkElement root, string prefix)
    {
        if (r.Peer?.Session is not MockPeer session)
        {
            Problems.Add("复制粘贴文件：没有模拟会话");
            return;
        }
        if (!r.FileClipSupported) Problems.Add("复制粘贴文件：模拟的 Windows 设备应支持");
        if (!r.ClipOfferSupported) Problems.Add("复制粘贴文件：模拟的 Windows 设备应支持只发清单（clipboard_offer）");
        var home = fakeHomeDir;
        var report = IOPath.Combine(home, "report-2026Q3.pdf");
        var notes = IOPath.Combine(home, "deploy-notes.md");
        var held = IOPath.Combine(home, "Desktop", "assets-hold.zip");
        var failing = IOPath.Combine(home, "Desktop", "upload-fail.bin");
        File.WriteAllBytes(held, new byte[2_000_000]);
        File.WriteAllBytes(failing, new byte[300_000]);
        // 要发清单的文件夹放在假主目录外面，不影响文件列表截图
        var folder = IOPath.Combine(IOPath.GetDirectoryName(home)!, "offer", "handoff");
        Directory.CreateDirectory(IOPath.Combine(folder, "assets"));
        File.WriteAllText(IOPath.Combine(folder, "readme.txt"), "handoff");
        File.WriteAllBytes(IOPath.Combine(folder, "assets", "logo.png"), new byte[4096]);
        bool Failed() => r.FileClip?.State == FileClipState.Failed;

        // 1. 本机复制 → 只发清单：不传内容、不显示进度条，对方剪贴板换成清单（拉取时不会再放回本机）
        r.SendLocalFiles(new[] { report, notes, folder });
        Wait("复制文件只发清单", () => session.LastOffer != null || Failed());
        if (session.LastOffer is { } offered)
        {
            var paths = offered.Entries.Select(e => e.Path).ToArray();
            var want = new[] { "report-2026Q3.pdf", "deploy-notes.md", "handoff", "handoff/assets", "handoff/assets/logo.png", "handoff/readme.txt" };
            if (!paths.SequenceEqual(want) || !offered.Entries[2].IsDir || offered.Entries[4].Size != 4096)
                Problems.Add("复制粘贴文件：发出去的清单不对 " + string.Join(", ", paths));
        }
        else Problems.Add("复制粘贴文件：本机复制后没有发清单（" + r.FileClip?.Error + "）");
        if (r.FileClip != null || r.ClipTransfer != null) Problems.Add("复制粘贴文件：只发清单时不应上传或显示进度条");
        if (session.RemoteClipboard != null) Problems.Add("复制粘贴文件：发清单后对方剪贴板应是这份清单");
        r.PullRemoteClipboard();
        Ui.Pump(150);
        if (r.PasteData != null) Problems.Add("复制粘贴文件：对方剪贴板是自己发的清单时不应放回本机");

        // 2. 对方复制 → 虚拟文件放进本机剪贴板，复制时不读内容；同一批不重复放
        var remote = MockClipboardTransfer.RemoteSampleFiles(session.Device, session.Client.Zh);
        session.RemoteClipboard = new ClipboardData.Files(remote);
        r.PullRemoteClipboard();
        Wait("对方文件放进本机剪贴板", () => r.PasteData != null || Failed());
        var placed = r.PasteData;
        if (placed == null) Problems.Add("复制粘贴文件：对方复制的文件没有放进本机剪贴板（" + r.FileClip?.Error + "）");
        else CheckPasteData(placed, remote);
        if (r.FileClip != null) Problems.Add("复制粘贴文件：对方文件放进本机剪贴板时不应显示进度条");
        r.PullRemoteClipboard();
        Ui.Pump(150);
        if (!ReferenceEquals(r.PasteData, placed)) Problems.Add("复制粘贴文件：同一批对方文件又放了一遍");

        // 3. 老被控端整批上传：进度条（其中一项名字带 hold，模拟传输停在 45%）、取消
        r.PushFiles(new[] { report, IOPath.Combine(home, "screenshot.png"), held });
        Wait("复制文件进度到 45%", () => r.FileClip?.Percent == 45);
        var heldTransfer = r.ClipTransfer as MockClipboardTransfer;
        if (r.FileClip is not { Direction: FileClipDirection.Push, Names.Length: 3 }) Problems.Add("复制粘贴文件：进度条内容不对");
        Capture($"{prefix}-44-remote-files-pushing", root);
        r.CancelFileClip();
        Ui.Pump(30);
        if (r.FileClip != null || heldTransfer?.Cancelled != true) Problems.Add("复制粘贴文件：取消后进度条没收起或传输没停");

        // 4. 完成提示：对方剪贴板变成暂存区里的这两项；推过去的暂存文件不再放回本机
        r.PushFiles(new[] { report, notes });
        Wait("复制文件到对方", () => r.FileClip?.State == FileClipState.Done || Failed());
        if (session.RemoteClipboard is ClipboardData.Files staged)
        {
            var names = staged.Paths.Select(ClipFiles.BaseName).ToArray();
            if (!names.SequenceEqual(new[] { "report-2026Q3.pdf", "deploy-notes.md" }) || !staged.Paths.All(x => x.StartsWith("/C:/Users/alice/.lemon-galaxy/clipboard/", StringComparison.Ordinal)))
                Problems.Add("复制粘贴文件：对方剪贴板里的暂存路径不对 " + string.Join(", ", staged.Paths));
        }
        else Problems.Add("复制粘贴文件：推送完成后对方剪贴板不是文件");
        Capture($"{prefix}-45-remote-files-pushed", root);
        var pushed = r.FileClip;
        r.PullRemoteClipboard();
        Ui.Pump(150);
        if (!ReferenceEquals(r.FileClip, pushed) || !ReferenceEquals(r.PasteData, placed)) Problems.Add("复制粘贴文件：推过去的文件又被放回本机");
        r.DismissFileClip();

        // 5. 失败：名字带 fail 的在 60% 处失败，显示原因
        r.PushFiles(new[] { failing });
        Wait("复制文件失败", Failed);
        Capture($"{prefix}-47-remote-files-failed", root);
        r.DismissFileClip();
        if (r.FileClip != null) Problems.Add("复制粘贴文件：失败提示收不起来");
    }

    /// <summary>虚拟文件数据对象：复制时没读内容；描述表（FILEGROUPDESCRIPTORW）路径、属性、大小、标志；按项读出的内容、Seek、Stat；其余格式</summary>
    private static void CheckPasteData(RemoteFileData d, string[] remote)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("复制粘贴文件（对方 → 本机）：" + what); }
        if (d.Offer is not MockRemoteClipOffer mock)
        {
            Problems.Add("复制粘贴文件（对方 → 本机）：没有模拟清单");
            return;
        }
        Expect(mock.Opened == 0, "复制时就读了文件内容");
        var info = mock.Info();
        var top = remote.Select(ClipFiles.BaseName).ToArray();
        var want = new[] { top[0], top[1], top[1] + "\\README.md", top[1] + "\\deploy.ps1" };
        Expect(d.Names.SequenceEqual(want), "描述表路径不对 " + string.Join(", ", d.Names));

        ComTypes.FORMATETC Etc(short cf, ComTypes.TYMED tymed, int lindex = -1) => new() { cfFormat = cf, dwAspect = ComTypes.DVASPECT.DVASPECT_CONTENT, lindex = lindex, tymed = tymed };
        // 描述表
        var f = Etc(RemoteFileData.CfDescriptor, ComTypes.TYMED.TYMED_HGLOBAL);
        if (d.GetData(ref f, out var m) == 0 && m.tymed == ComTypes.TYMED.TYMED_HGLOBAL)
        {
            var p = NativeClip.GlobalLock(m.unionmember);
            var n = Marshal.ReadInt32(p);
            Expect(n == want.Length && (ulong)NativeClip.GlobalSize(m.unionmember) >= (ulong)(4 + RemoteFileData.DescriptorSize * n), $"描述表项数或大小不对（{n}）");
            for (var i = 0; i < Math.Min(n, info.Entries.Length); i++)
            {
                var at = p + 4 + i * RemoteFileData.DescriptorSize;
                var flags = (uint)Marshal.ReadInt32(at);
                var attrs = (uint)Marshal.ReadInt32(at + 36);
                var write = Marshal.ReadInt64(at + 56);
                var sizeHigh = (uint)Marshal.ReadInt32(at + 64);
                var sizeLow = (uint)Marshal.ReadInt32(at + 68);
                var name = Marshal.PtrToStringUni(at + 72);
                var e = info.Entries[i];
                var okFlags = (flags & RemoteFileData.FdProgressUi) != 0 && (flags & RemoteFileData.FdAttributes) != 0 && (flags & RemoteFileData.FdWriteTime) != 0
                    && ((flags & RemoteFileData.FdFileSize) != 0) == !e.IsDir;
                Expect(okFlags, $"第 {i} 项标志不对 0x{flags:X}");
                Expect(attrs == (e.IsDir ? RemoteFileData.AttrDirectory : RemoteFileData.AttrNormal), $"第 {i} 项属性不对 0x{attrs:X}");
                Expect(e.IsDir || ((ulong)sizeHigh << 32 | sizeLow) == e.Size, $"第 {i} 项大小不对");
                Expect(write == RemoteFileData.FileTime(e.Mtime), $"第 {i} 项修改时间不对");
                Expect(name == want[i], $"第 {i} 项名字不对 {name}");
            }
            NativeClip.GlobalUnlock(m.unionmember);
            NativeClip.ReleaseStgMedium(ref m);
        }
        else Problems.Add("复制粘贴文件（对方 → 本机）：取不到描述表");

        // 其余格式：首选复制、我们的标记；没有 CF_HDROP、文件夹没有内容
        f = Etc(RemoteFileData.CfDropEffect, ComTypes.TYMED.TYMED_HGLOBAL);
        if (d.GetData(ref f, out m) == 0)
        {
            Expect(Marshal.ReadInt32(NativeClip.GlobalLock(m.unionmember)) == 1, "Preferred DropEffect 不是复制");
            NativeClip.GlobalUnlock(m.unionmember);
            NativeClip.ReleaseStgMedium(ref m);
        }
        else Problems.Add("复制粘贴文件（对方 → 本机）：取不到 Preferred DropEffect");
        f = Etc(RemoteFileData.CfMarker, ComTypes.TYMED.TYMED_HGLOBAL);
        Expect(d.QueryGetData(ref f) == 0, "没有私有标记格式");
        f = Etc(15 /* CF_HDROP */, ComTypes.TYMED.TYMED_HGLOBAL);
        Expect(d.QueryGetData(ref f) != 0, "不应提供 CF_HDROP");
        f = Etc(RemoteFileData.CfContents, ComTypes.TYMED.TYMED_ISTREAM, 1);
        Expect(d.GetData(ref f, out _) == Hr.Lindex, "文件夹不应给内容");
        f = Etc(RemoteFileData.CfContents, ComTypes.TYMED.TYMED_ISTREAM);
        Expect(d.QueryGetData(ref f) == 0, "没有 FileContents");
        Expect(d.EnumFormatEtc(ComTypes.DATADIR.DATADIR_GET, out var en) == 0 && en != null, "列不出格式");
        if (en != null)
        {
            var got = new ComTypes.FORMATETC[8];
            var fetched = new int[1];
            en.Next(8, got, fetched);
            Expect(fetched[0] == 4, $"格式个数不对（{fetched[0]}）");
        }

        // 按项读：第 0 项约 300 KB，读取器每次最多给 64 KB，流要读满再返回
        f = Etc(RemoteFileData.CfContents, ComTypes.TYMED.TYMED_ISTREAM, 0);
        if (d.GetData(ref f, out m) != 0 || m.tymed != ComTypes.TYMED.TYMED_ISTREAM)
        {
            Problems.Add("复制粘贴文件（对方 → 本机）：取不到第 0 项内容");
            return;
        }
        Expect(mock.Opened == 0, "取到内容流时就向对方打开了（应等第一次读）");
        var stream = (IOleStream)Marshal.GetObjectForIUnknown(m.unionmember);
        var expect = mock.Content(0);
        var buf = Marshal.AllocHGlobal(100_000);
        var cnt = Marshal.AllocHGlobal(8);
        try
        {
            var all = new List<byte>();
            var shortRead = false;
            while (true)
            {
                if (stream.Read(buf, 100_000, cnt) != 0) { Problems.Add("复制粘贴文件（对方 → 本机）：读内容出错"); break; }
                var n = Marshal.ReadInt32(cnt);
                if (n == 0) break;
                var chunk = new byte[n];
                Marshal.Copy(buf, chunk, 0, n);
                all.AddRange(chunk);
                if (n < 100_000 && all.Count < expect.Length) shortRead = true;
            }
            Expect(all.SequenceEqual(expect), $"读出来的内容不对（{all.Count} / {expect.Length} 字节）");
            Expect(!shortRead, "没到末尾就少给了数据");
            Expect(stream.Stat(out var st, 1) == 0 && st.cbSize == expect.Length, "Stat 大小不对");
            // Seek 回去从中间读
            Expect(stream.Seek(10, 0, IntPtr.Zero) == 0 && stream.Read(buf, 5, cnt) == 0 && Marshal.ReadInt32(cnt) == 5, "Seek 后读不对");
            var mid = new byte[5];
            Marshal.Copy(buf, mid, 0, 5);
            Expect(mid.SequenceEqual(expect.Skip(10).Take(5)), "Seek 后读出的内容不对");
            Expect(mock.Opened == 2, $"打开次数不对（{mock.Opened}，应为第一次读与 Seek 后各一次）");
        }
        finally
        {
            Marshal.FreeHGlobal(buf);
            Marshal.FreeHGlobal(cnt);
            NativeClip.ReleaseStgMedium(ref m);
        }
    }

    /// <summary>
    /// 虚拟屏（docs/protocol.md 8.6）：加一块 2560×1440 → 屏幕列表多一块我加的虚拟屏并切过去看；弹出层（我加的列表、自定义值不合法时的范围提示）；
    /// 删掉正在看的虚拟屏 → 切回主屏。离屏渲染不了 Popup，弹出层单独渲染。
    /// </summary>
    private static void CheckVirtualDisplay(AppModel app, RemoteTab r, FrameworkElement root, string prefix)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("虚拟屏：" + what); }
        Expect(r.VirtualSupported && r.VirtualMax == MockData.VirtualDisplayMax, $"模拟的 Windows 设备应能加 {MockData.VirtualDisplayMax} 块，实际 {r.VirtualMax}");
        if (!r.VirtualSupported) return;
        var physical = r.Displays.Length;
        ClearToast(app);

        // 1. 加一块：记进我加的、列表多一块、切过去看
        bool? added = null;
        Ui.Run(async () => added = await r.AddVirtualDisplay(new VirtualDisplayMode(2560, 1440, 60)));
        if (!Wait("加虚拟屏", () => added != null && !r.VirtualBusy)) return;
        var id = r.DisplayId;
        Expect(added == true, "加屏失败（" + app.CurrentToast?.Text + "）");
        Expect(r.Displays.Length == physical + 1 && r.Display is { IsVirtual: true, Width: 2560, Height: 1440 } && r.IsMyVirtual(id), "加好后没有切到新加的虚拟屏");
        Expect(app.CurrentToast?.Text == L.T("remote.vd.added", "2560×1440"), "加好后的提示不对（" + app.CurrentToast?.Text + "）");
        Wait("虚拟屏画面", () => r.Phase == RemotePhase.Streaming);
        Capture($"{prefix}-48-remote-virtual-display", root);
        ClearToast(app);

        // 2. 弹出层：表单 + 我加的虚拟屏；自定义宽 500 不合法时按钮置灰并提示范围
        Capture($"{prefix}-49-remote-virtual-display-panel", RemoteVirtualDisplayView.Preview(r), new Size(376, 500));
        var form = r.VirtualForm;
        form.PickSize(VdSizeKind.Custom);
        form.Width = "500";
        form.Notify();
        Expect(form.Mode == null, "宽 500 应不合法");
        Capture($"{prefix}-49b-remote-virtual-display-custom", RemoteVirtualDisplayView.Preview(r), new Size(376, 560));
        form.Reset();

        // 3. 删掉正在看的这块：先切回主屏，列表里没了
        var removed = false;
        Ui.Run(async () =>
        {
            await r.RemoveVirtualDisplay(id);
            removed = true;
        });
        if (!Wait("删虚拟屏", () => removed && !r.VirtualBusy)) return;
        Expect(!r.IsMyVirtual(id) && r.Displays.Length == physical && r.Displays.All(d => d.Id != id), "删掉后列表里还有这块屏");
        Expect(r.Display?.Primary == true, "删掉正在看的虚拟屏后没有切回主屏");
        Expect(app.CurrentToast?.Text == L.T("remote.vd.removed"), "删掉后的提示不对（" + app.CurrentToast?.Text + "）");
        Wait("切回主屏的画面", () => r.Phase == RemotePhase.Streaming);
        ClearToast(app);
    }

    /// <summary>
    /// 断线自动重连：画面被被控端结束 → 最后一帧压暗、显示「正在重新连接」，会话还在就在同一会话、同一块屏上重开画面；
    /// 会话断开 → 经连接池重新建会话、回到原来那块屏，声音照设置恢复；一直连不上 → 按间隔重试，次数用完显示失败与重试按钮，点重试从头再来。
    /// </summary>
    private static void CheckReconnect(AppModel app, RemoteTab r, FrameworkElement root, string prefix, bool zh)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("断线重连：" + what); }
        if (!Wait("重连前的画面", () => r.Phase == RemotePhase.Streaming)) return;
        if (app.Client is not MockClient mock || r.Channel is not MockDisplayChannel ch || r.Peer is not { Session: MockPeer peer } oldPeer)
        {
            Problems.Add("断线重连：拿不到模拟的画面通道或会话");
            return;
        }
        var display = r.DisplayId;

        // 1. 画面被被控端结束、会话还在：同一会话、同一块屏重开画面
        var frames = r.FramesDecoded;
        ch.SimulateEnded(zh ? "画面没有响应" : "The display stopped responding");
        if (!Wait("画面断了转入重连", () => r.Phase == RemotePhase.Reconnecting)) return;
        Expect(r.Channel == null && r.Live == false, "重连中还留着旧画面通道");
        Capture($"{prefix}-50-remote-reconnecting", root);
        if (!Wait("重开画面", () => r.Phase == RemotePhase.Streaming)) return;
        Expect(ReferenceEquals(r.Peer, oldPeer) && r.DisplayId == display && r.Channel != null && !ReferenceEquals(r.Channel, ch) && r.FramesDecoded > frames,
            "会话还在时应在同一会话、同一块屏上重开画面");
        ExpectCursorResent(r, "重开画面后");

        // 2. 会话断开：重新建会话，回到原来那块屏，声音照设置恢复
        peer.SimulateClosed(zh ? "连接已断开" : "Connection closed");
        if (!Wait("会话断了转入重连", () => r.Phase == RemotePhase.Reconnecting)) return;
        Expect(!r.AudioOn, "会话断了声音没有停");
        if (!Wait("重新建会话", () => r.Phase == RemotePhase.Streaming)) return;
        Expect(r.Peer is { ClosedReason: null } p2 && !ReferenceEquals(p2, oldPeer) && r.DisplayId == display, "会话断开后没有重新建会话、回到原来那块屏");
        ExpectCursorResent(r, "重新建会话后");
        if (r.AudioSupported && app.Settings.RemoteAudio) Wait("重连后声音恢复", () => r.AudioOn, 5000);

        // 3. 一直连不上：间隔改短，次数用完显示最后一次的原因与重试按钮；点重试从头再来
        var delays = RemoteTab.ReconnectDelays;
        var offline = zh ? "设备离线" : "The device is offline";
        RemoteTab.ReconnectDelays = new[] { 10, 10, 10 };
        mock.ConnectFailure = offline;
        try
        {
            if (r.Peer?.Session is MockPeer peer2) peer2.SimulateClosed(zh ? "连接已断开" : "Connection closed");
            if (Wait("重连放弃", () => r.Phase == RemotePhase.Failed))
            {
                Expect(r.FailReason == offline, "放弃后显示的原因不对（" + r.FailReason + "）");
                Capture($"{prefix}-51-remote-reconnect-failed", root);
            }
        }
        finally
        {
            mock.ConnectFailure = null;
            RemoteTab.ReconnectDelays = delays;
        }
        r.Start();
        if (Wait("点重试后重新连上", () => r.Phase == RemotePhase.Streaming)) ExpectCursorResent(r, "点重试重新连上后");
        ClearToast(app);
    }

    /// <summary>新的画面流（换屏、重连）重新下发了本机光标的两个设置，并收到了当前形状</summary>
    private static void ExpectCursorResent(RemoteTab r, string when)
    {
        if (Ui.WaitFor(() => r.Channel is MockDisplayChannel { ClientCursor: true, CursorShapes: true } && r.CursorMode == LocalCursorMode.Shape && r.ShapeCursor != null, 3000)) return;
        var ch = r.Channel as MockDisplayChannel;
        Problems.Add($"本机光标：{when}没有重新下发设置或没收到形状（{r.CursorMode}，ClientCursor={ch?.ClientCursor}，CursorShapes={ch?.CursorShapes}，形状 {r.ShapeCursor?.Id}）");
    }

    /// <summary>
    /// 本机光标的纯计算（docs/protocol.md 8.3.1）：什么时候用远端形状、什么时候隐藏本机光标；尺寸与热点换算（像素 ÷ 远端缩放 × 本机缩放）；
    /// 缩放按预乘插值（透明像素的颜色不掺进来）；做光标再释放后 GDI / USER 对象不增加，缓存满了把没在用的释放
    /// </summary>
    private static void CheckRemoteCursorMath()
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("本机光标换算：" + what); }
        var full = new[] { "display", "input", "client_cursor", "cursor_shape" };
        Expect(RemoteCursors.Decide(false, full, false) == LocalCursorMode.Normal, "只看时应维持原样（本机光标照常）");
        Expect(RemoteCursors.Decide(true, full, false) == LocalCursorMode.Shape, "能报形状的被控端应改用本机光标换远端形状");
        Expect(RemoteCursors.Decide(true, full, true) == LocalCursorMode.Hidden, "录像时应把光标画回画面、本机光标隐藏");
        Expect(RemoteCursors.Decide(true, new[] { "display", "client_cursor" }, false) == LocalCursorMode.Hidden, "只有 client_cursor 的老被控端应隐藏本机光标");
        Expect(RemoteCursors.Decide(true, new[] { "display" }, false) == LocalCursorMode.Hidden, "两个都没有的被控端画面里有光标，应隐藏本机光标");
        Expect(RemoteCursors.Decide(true, new[] { "display", "cursor_shape" }, false) == LocalCursorMode.Hidden, "没有 client_cursor 时不能开形状");

        void Size(uint w, uint h, uint hx, uint hy, double remote, double local, (int, int, int, int) want, string what)
        {
            var got = RemoteCursors.TargetSize(w, h, hx, hy, remote, local);
            Expect(got == want, $"{what}：{w}×{h} 热点 ({hx},{hy}) 远端 {remote} 本机 {local} → {got}，应为 {want}");
        }
        Size(48, 48, 24, 24, 1.5, 1.25, (40, 40, 20, 20), "150% → 125%");
        Size(32, 32, 0, 0, 1, 2, (64, 64, 0, 0), "100% → 200% 放大一倍，箭头尖不偏");
        Size(64, 64, 10, 6, 2, 1, (32, 32, 5, 3), "Retina 2× → 100% 缩一半");
        Size(256, 128, 255, 127, 1, 2, (256, 128, 255, 127), "放大后超过 256 按比例缩回，热点留在图内");
        Size(5, 3, 4, 2, 0, double.NaN, (5, 3, 4, 2), "缩放不对时按 1 算");

        // 一个不透明红点 + 三个透明白点缩成 1 像素：纯红、alpha 四分之一（按预乘插值，不掺白也不发黑）
        var rgba = new byte[] { 255, 0, 0, 255, 255, 255, 255, 0, 255, 255, 255, 0, 255, 255, 255, 0 };
        var o = RemoteCursors.ScaleToBgra(rgba, 2, 2, 1, 1);
        Expect(o[0] == 0 && o[1] == 0 && o[2] == 255 && o[3] == 64, $"缩小时透明像素的颜色掺进来了（BGRA {o[0]},{o[1]},{o[2]},{o[3]}）");
        var same = RemoteCursors.ScaleToBgra(rgba, 2, 2, 2, 2);
        Expect(same[0] == 0 && same[1] == 0 && same[2] == 255 && same[3] == 255 && same.Skip(4).All(b => b == 0), "等大时应只换通道顺序、透明像素颜色清零");
        var up = RemoteCursors.ScaleToBgra(new byte[] { 10, 20, 30, 128 }, 1, 1, 3, 3);
        Expect(Enumerable.Range(0, 9).All(i => up[i * 4] == 30 && up[i * 4 + 1] == 20 && up[i * 4 + 2] == 10 && up[i * 4 + 3] == 128), "放大单色半透明像素后颜色或 alpha 变了");

        // 真的做光标：尺寸、热点；做了再释放不泄漏 GDI / USER 对象；缓存满了释放没在用的
        try
        {
            var hand = MockCursors.Shape(MockCursorKind.Hand, 1.5f);
            var shapes = new[] { MockCursorKind.Arrow, MockCursorKind.IBeam, MockCursorKind.Hand }.Select(k => MockCursors.Shape(k, 1.5f)).ToArray();
            using (var c = RemoteCursors.Create(hand, 1.5, 1.25))
                Expect(c is { Width: 40, Height: 40, HotX: 15, HotY: 2 } && c.Id == hand.Id, $"手形光标换算不对（{c?.Width}×{c?.Height} 热点 ({c?.HotX},{c?.HotY})）");
            var before = RemoteCursors.GuiResources();
            for (var i = 0; i < 60; i++) RemoteCursors.Create(shapes[i % 3], 1.5, 1 + i % 5 * 0.25)?.Dispose();
            var cache = new RemoteCursorCache();
            var inUse = cache.Get(hand, 1.5, 1.25, null)?.Cursor;
            for (var i = 0; i < 40; i++) cache.Get(shapes[i % 3], 1.5, 0.5 + i * 0.05, inUse);
            Expect(cache.Count <= 32, $"缓存没有上限（{cache.Count}）");
            Expect(ReferenceEquals(cache.Get(hand, 1.5, 1.25, inUse)?.Cursor, inUse), "腾地方时把正在用的光标释放了");
            cache.Dispose();
            Expect(cache.Count == 0, "关标签后缓存没清空");
            var after = RemoteCursors.GuiResources();
            Expect(after.Gdi - before.Gdi <= 2 && after.User - before.User <= 2, $"做光标再释放后对象数涨了（GDI {before.Gdi} → {after.Gdi}，USER {before.User} → {after.User}）");
        }
        catch (Exception e) { Problems.Add("本机光标换算：做光标出错：" + e.Message); }
    }

    /// <summary>
    /// 本机光标（docs/protocol.md 8.3.1）：Windows 被控端报光标形状 → 开 ClientCursor + CursorShapes，画面上的光标按远端形状做
    /// （本机按 125%：150% 的屏 48 像素 → 40，100% 的屏 32 → 40，热点同比）；移到记事本正文换 I 形、任务栏图标换手形；在正文里打字远端藏光标 →
    /// 画面上隐藏，鼠标一动恢复；录像时被控端把光标画回画面、本机隐藏，录完恢复；换屏后新画面流重新下发；macOS 被控端（不报形状）只隐藏本机光标、一条设置都不发。
    /// 离屏截图里没有系统光标，所以核对画面元素的 Cursor 是用哪个形状、多大做的；另截三种形状换算后的样子
    /// </summary>
    private static void CheckRemoteCursor(AppModel app, RemoteTab r, FrameworkElement root, string prefix, bool zh)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("本机光标：" + what); }
        if (!Wait("光标检查前的画面", () => r.Phase == RemotePhase.Streaming)) return;
        if (r.Channel is not MockDisplayChannel ch)
        {
            Problems.Add("本机光标：拿不到模拟的画面通道");
            return;
        }
        Expect(r.CursorMode == LocalCursorMode.Shape && ch.ClientCursor && ch.CursorShapes,
            $"Windows 被控端应开本机光标与形状（{r.CursorMode}，ClientCursor={ch.ClientCursor}，CursorShapes={ch.CursorShapes}）");

        void ExpectShape(string where, MockCursorKind kind, int size, int hotX, int hotY)
        {
            var want = MockCursors.Shape(kind, r.Display?.Scale ?? 1f);
            if (!Ui.WaitFor(() => r.ShapeCursor is { } c && c.Id == want.Id && ReferenceEquals(r.PictureCursor, c.Cursor), 3000))
            {
                Problems.Add($"本机光标：{where}画面上的光标不是远端的 {kind}（用法 {r.CursorMode}，形状 {r.ShapeCursor?.Id}，应为 {want.Id}）");
                return;
            }
            var s = r.ShapeCursor!;
            Expect(s.Width == size && s.Height == size && s.HotX == hotX && s.HotY == hotY,
                $"{where}{kind} 换算不对：远端 {want.Width}×{want.Height} 热点 ({want.HotX},{want.HotY}) → 本机 {s.Width}×{s.Height} 热点 ({s.HotX},{s.HotY})，应为 {size}×{size} ({hotX},{hotY})");
        }
        void Move(MockDisplayChannel c, MockCursorKind kind)
        {
            var (x, y) = c.PointFor(kind);
            c.SendInput(new InputEvent.MouseMove(x, y));
        }

        // 1. 主屏（2560×1440，150%）：箭头、I 形、手形
        ExpectShape("打开画面后", MockCursorKind.Arrow, 40, 0, 0);
        Move(ch, MockCursorKind.IBeam);
        ExpectShape("移到记事本正文", MockCursorKind.IBeam, 40, 20, 20);
        Move(ch, MockCursorKind.Hand);
        ExpectShape("移到任务栏图标", MockCursorKind.Hand, 40, 15, 2);

        // 2. 在正文里打字：远端藏光标 → 画面上隐藏；鼠标一动恢复（退格键，不改模拟画面里的文字）
        Move(ch, MockCursorKind.IBeam);
        ExpectShape("回到正文", MockCursorKind.IBeam, 40, 20, 20);
        ch.SendInput(new InputEvent.Key(0x2A, true));
        ch.SendInput(new InputEvent.Key(0x2A, false));
        Expect(Ui.WaitFor(() => ReferenceEquals(r.PictureCursor, System.Windows.Input.Cursors.None) && r.ShapeCursor == null, 3000), "远端打字藏起光标后，画面上的本机光标没有隐藏");
        Move(ch, MockCursorKind.IBeam);
        ExpectShape("打字后鼠标一动", MockCursorKind.IBeam, 40, 20, 20);

        // 3. 录像：被控端把光标画回画面，本机隐藏；录完恢复
        r.ToggleRecording();
        if (Wait("光标检查里开始录像", () => r.Recording))
        {
            Expect(r.CursorMode == LocalCursorMode.Hidden && ReferenceEquals(r.PictureCursor, System.Windows.Input.Cursors.None) && !ch.ClientCursor && !ch.CursorShapes,
                $"录像时应让画面里画光标、本机隐藏（{r.CursorMode}，ClientCursor={ch.ClientCursor}，CursorShapes={ch.CursorShapes}）");
            var frames = r.FramesDecoded;
            Move(ch, MockCursorKind.IBeam);
            Wait("录像时画面里的光标", () => r.FramesDecoded > frames);
            Ui.Pump(150);
            Capture($"{prefix}-44-remote-cursor-recording", root);
            r.ToggleRecording();
            Expect(!r.Recording && r.CursorMode == LocalCursorMode.Shape && ch.ClientCursor && ch.CursorShapes, $"录完没有改回本机光标（{r.CursorMode}，ClientCursor={ch.ClientCursor}）");
            ExpectShape("录完", MockCursorKind.IBeam, 40, 20, 20);
            ClearToast(app);
        }

        // 4. 换到第二块屏（1920×1080，100%）：新画面流重新下发，形状按这块屏的缩放换算；再换回主屏
        var primary = r.DisplayId;
        if (r.Displays.FirstOrDefault(d => d.Id != primary && !d.IsVirtual) is { } second)
        {
            Ui.Run(() => r.Open(second.Id));
            if (Wait("换屏后的画面", () => r.Phase == RemotePhase.Streaming && r.DisplayId == second.Id && r.Channel is MockDisplayChannel c2 && !ReferenceEquals(c2, ch)))
            {
                ExpectCursorResent(r, "换屏后");
                ExpectShape("换屏后", MockCursorKind.Arrow, 40, 1, 1);
                if (r.Channel is MockDisplayChannel c2)
                {
                    Move(c2, MockCursorKind.IBeam);
                    ExpectShape("第二块屏的正文", MockCursorKind.IBeam, 40, 20, 20);
                }
            }
            Ui.Run(() => r.Open(primary));
            if (Wait("换回主屏的画面", () => r.Phase == RemotePhase.Streaming && r.DisplayId == primary)) ExpectCursorResent(r, "换回主屏后");
        }

        // 5. 三种形状换成本机光标后的样子（远端 150%；本机 100% / 125% / 200%）
        Capture($"{prefix}-45-remote-cursor-shapes", CursorPreview(zh), new Size(1080, 520));

        // 6. macOS 被控端只报 client_cursor、不报形状：不发任何光标设置（老版本会关流），画面里照旧画着远端光标，本机光标在画面上隐藏
        var officeTab = r.Id;
        app.OpenRemoteDesktop("dev-imac");
        if (app.ActiveTab is RemoteTab mac && !ReferenceEquals(mac, r))
        {
            if (Wait("macOS 被控端的画面", () => mac.Phase == RemotePhase.Streaming) && mac.Channel is MockDisplayChannel mc)
            {
                Expect(mac.CursorMode == LocalCursorMode.Hidden && ReferenceEquals(mac.PictureCursor, System.Windows.Input.Cursors.None) && !mc.ClientCursor && !mc.CursorShapes,
                    $"不报形状的被控端应只隐藏本机光标（{mac.CursorMode}，ClientCursor={mc.ClientCursor}，CursorShapes={mc.CursorShapes}）");
                var frames = mac.FramesDecoded;
                Move(mc, MockCursorKind.Hand);
                Wait("macOS 画面里的光标", () => mac.FramesDecoded > frames);
                Ui.Pump(150);
                Capture($"{prefix}-46-remote-cursor-legacy-host", root);
            }
            app.CloseTab(mac.Id);
        }
        else Problems.Add("本机光标：没有打开 macOS 被控端的远程画面");
        app.ActivateTab(officeTab);
        Wait("回到 Windows 被控端的画面", () => app.ActiveTab is RemoteTab { Phase: RemotePhase.Streaming });
    }

    /// <summary>三种远端形状换成本机光标后的像素（远端 150% 的屏；本机 100% / 125% / 200%），放大 2 倍、最近邻，红点是热点</summary>
    private static FrameworkElement CursorPreview(bool zh)
    {
        const int zoom = 2;
        var panel = new StackPanel { Margin = new Thickness(24) };
        foreach (var dpi in new[] { 1.0, 1.25, 2.0 })
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 16) };
            row.Children.Add(new TextBlock
            {
                Text = (zh ? "本机 " : "Local ") + (dpi * 100).ToString(CultureInfo.InvariantCulture) + "%", Width = 110, FontSize = 13,
                Foreground = Th.Text, VerticalAlignment = VerticalAlignment.Center,
            });
            foreach (var kind in new[] { MockCursorKind.Arrow, MockCursorKind.IBeam, MockCursorKind.Hand })
            {
                var shape = MockCursors.Shape(kind, 1.5f);
                var (w, h, hx, hy) = RemoteCursors.TargetSize(shape.Width, shape.Height, shape.HotX, shape.HotY, 1.5, dpi);
                foreach (var bg in new[] { Colors.White, Color.FromRgb(0x24, 0x24, 0x28) })
                {
                    var img = new Image { Source = RemoteCursors.Preview(shape, 1.5, dpi), Width = w * zoom, Height = h * zoom, Stretch = Stretch.Fill };
                    RenderOptions.SetBitmapScalingMode(img, BitmapScalingMode.NearestNeighbor);
                    var cell = new Grid { Width = w * zoom, Height = h * zoom };
                    cell.Children.Add(img);
                    cell.Children.Add(new System.Windows.Shapes.Rectangle
                    {
                        Width = zoom, Height = zoom, Fill = Brushes.Red, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top,
                        Margin = new Thickness(hx * zoom, hy * zoom, 0, 0),
                    });
                    row.Children.Add(new Border { Background = new SolidColorBrush(bg), Padding = new Thickness(8), Margin = new Thickness(0, 0, 10, 0), VerticalAlignment = VerticalAlignment.Top, Child = cell });
                }
            }
            panel.Children.Add(row);
        }
        return new Border { Background = Th.Content, Child = panel };
    }

    /// <summary>本机一侧用的假主目录（文件名、时间都固定）</summary>
    private static string MakeFakeHome()
    {
        var baseDir = IOPath.Combine(IOPath.GetTempPath(), "lemongalaxy-selftest-" + Environment.TickCount);
        var home = IOPath.Combine(baseDir, "alice");
        Directory.CreateDirectory(home);
        var t = DateTimeOffset.FromUnixTimeMilliseconds(1_795_225_692_000).LocalDateTime;
        var items = new (string name, bool dir, int size, double daysAgo)[]
        {
            ("Desktop", true, 0, 2), ("Documents", true, 0, 5), ("Downloads", true, 0, 0.2), ("Projects", true, 0, 9), (".ssh", true, 0, 40), ("Pictures", true, 0, 60),
            ("deploy-notes.md", false, 2430, 1), ("galaxy-server.toml", false, 812, 3), ("report-2026Q3.pdf", false, 1_284_112, 12),
            ("screenshot.png", false, 482_330, 0.5), ("backup-2026-11-01.tar.gz", false, 3_412_000, 20),
        };
        foreach (var (name, isDir, size, days) in items)
        {
            var p = IOPath.Combine(home, name);
            if (isDir)
            {
                Directory.CreateDirectory(p);
                Directory.SetLastWriteTime(p, t.AddDays(-days));
            }
            else
            {
                File.WriteAllBytes(p, new byte[size]);
                File.SetLastWriteTime(p, t.AddDays(-days));
            }
        }
        return home;
    }

    // ---------- 渲染 ----------

    private static void Settle(FrameworkElement root, Size size)
    {
        for (var i = 0; i < 4; i++)
        {
            Ui.DoEvents();
            root.Measure(size);
            root.Arrange(new Rect(size));
            root.UpdateLayout();
        }
        Ui.Pump(40);
        root.Measure(size);
        root.Arrange(new Rect(size));
        root.UpdateLayout();
    }

    private static void Capture(string name, FrameworkElement root, Size? sizeOpt = null)
    {
        if (only != null && !name.Contains(only)) return;
        var size = sizeOpt ?? WindowSize;
        try
        {
            Settle(root, size);
            var rtb = new RenderTargetBitmap((int)Math.Round(size.Width * scale), (int)Math.Round(size.Height * scale), 96 * scale, 96 * scale, PixelFormats.Pbgra32);
            var bg = new DrawingVisual();
            using (var dc = bg.RenderOpen()) dc.DrawRectangle(Th.Content, null, new Rect(size));
            rtb.Render(bg);
            rtb.Render(root);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(rtb));
            using var fs = File.Create(IOPath.Combine(dir, name + ".png"));
            enc.Save(fs);
            count++;
        }
        catch (Exception e) { Problems.Add($"渲染 {name} 失败：{e.Message}"); }
    }

    private static bool Wait(string what, Func<bool> cond, int timeoutMs = 8000)
    {
        if (Ui.WaitFor(cond, timeoutMs)) return true;
        Problems.Add("等待超时：" + what);
        return false;
    }

    /// <summary>
    /// AI 页面：不可用的四种提示（加载中、失败、没开通、没模型）、新对话、Markdown 回复、连接设备确认、危险命令确认、提问与密码、
    /// 图形界面目标、引用标签、文件选择器、对话列表分组。
    /// </summary>
    private static void RenderAi(AppModel app, FrameworkElement root, string prefix, bool zh)
    {
        var ai = app.Ai;
        var mock = app.Client as MockClient;
        app.SelectHome(NavSection.Ai);

        // 不可用时的提示
        if (mock != null)
        {
            ai.Models = null;
            ai.ModelsError = null;
            ai.LoadingModels = true;
            ai.Changed.Notify();
            Capture($"{prefix}-50-ai-loading", root);
            ai.LoadingModels = false;
            foreach (var (state, name) in new[] { (MockAiState.Error, "51-ai-failed"), (MockAiState.Disabled, "52-ai-disabled"), (MockAiState.NoModels, "53-ai-no-models") })
            {
                mock.AiState = state;
                ai.Retry();
                Wait("AI 模型列表 " + state, () => !ai.LoadingModels);
                if (ai.Availability.ToString() != state switch { MockAiState.Error => "Failed", MockAiState.Disabled => "Disabled", _ => "NoModels" })
                    Problems.Add($"AI 不可用提示：模拟 {state} 时状态是 {ai.Availability}");
                Capture($"{prefix}-{name}", root);
            }
            mock.AiState = MockAiState.Ready;
        }
        ai.Retry();
        Wait("AI 模型列表", () => ai.Availability == AiAvailability.Ready);
        if (ai.DraftMode != AiMode.ConfirmDangerous) Problems.Add("AI：新对话默认档位应为危险操作确认，实际 " + ai.DraftMode);
        if (ai.DraftModel != "1:kimi-k2") Problems.Add("AI：没有上次的选择时应取列表第一个模型，实际 " + ai.DraftModel);
        CheckMention(ai);

        // 新对话：问候 + 输入框居中，输入框里有一个设备引用
        ai.NewChat();
        ai.NewDraft.Refs.Clear();
        ai.NewDraft.AddRef(AiHub.DeviceRef(app, "dev-build"));
        ai.NewDraft.Text = zh ? "/data 快满了，帮我看看是什么占的空间" : "/data is almost full, find out what uses the space";
        ai.NewDraft.Notify();
        Capture($"{prefix}-54-ai-new", root);

        // 没引用设备的问答：账号查询（只读工具行）+ Markdown 回复
        ai.NewDraft.Refs.Clear();
        ai.NewDraft.Text = zh ? "我的账号里有哪些设备？" : "Which devices are in my account?";
        ai.SendNew();
        Wait("AI 回答", () => ai.Current is { Running: false, Items.Count: > 2 });
        if (ai.Current?.Items.OfType<ToolItem>().FirstOrDefault() is not { Call.Tool: "list_devices", Phase: ToolPhase.Finished })
            Problems.Add("AI：没引用设备时应先用 list_devices 查账号");
        if (ai.NewDraft.Text.Length != 0) Problems.Add("AI：发出后输入框应清空");
        if (ai.Current?.Items.OfType<ToolItem>().FirstOrDefault() is { } listTool) { listTool.Expanded = true; listTool.Notify(); }
        Capture($"{prefix}-55-ai-markdown", root);

        // 消息里点名了没引用的设备：先弹「AI 想连接」卡片（只有允许与拒绝）
        var chat = ai.Current;
        if (chat != null)
        {
            chat.Draft.Text = zh ? "看看 build-server-01 的 /data 为什么满了，清理一下旧备份" : "Find out why /data on build-server-01 is full and clean up old backups";
            ai.Send(chat);
            if (Wait("AI 想连接设备", () => chat.HasPendingApproval))
            {
                var use = chat.Items.OfType<ToolItem>().Last();
                if (!use.IsUseTarget) Problems.Add("AI：点名没引用的设备时第一张卡片应是 use_target");
                Capture($"{prefix}-56-ai-use-target", root);
                chat.Decide(use, new ApprovalDecision.AllowOnce());
                // 危险命令确认
                if (Wait("AI 危险命令确认", () => chat.Items.OfType<ToolItem>().Any(c => c.Decision == ToolDecision.Pending && c.Call.Risk == RiskLevel.Dangerous)))
                    Capture($"{prefix}-57-ai-approval", root);
                var card = chat.Items.OfType<ToolItem>().FirstOrDefault(c => c.Decision == ToolDecision.Pending);
                if (card != null)
                {
                    chat.Decide(card, new ApprovalDecision.AllowOnce());
                    if (Wait("AI 提问", () => chat.Items.OfType<AskItem>().Any()))
                    {
                        Capture($"{prefix}-58-ai-ask", root);
                        var ask = chat.Items.OfType<AskItem>().First();
                        chat.Answer(ask, ask.Options[0]);
                        Wait("AI 请求密码", () => chat.Items.OfType<SecretItem>().Any());
                    }
                }
                Capture($"{prefix}-59-ai-secret", root);
                if (chat.Items.OfType<SecretItem>().FirstOrDefault() is { } sec) chat.CancelSecret(sec);
                Wait("AI 任务结束", () => !chat.Running);
            }
        }

        // 图形界面目标（引用了 Windows 设备）：截图 + 点击标注图，每步确认档，模型换成能看图的
        ai.NewChat();
        ai.SetModel(null, ai.Models!.Items.First(m => m.Vision));
        ai.SetMode(null, AiMode.ConfirmAll, 0);
        ai.NewDraft.AddRef(AiHub.DeviceRef(app, "dev-office"));
        ai.NewDraft.Text = zh ? "把记事本里的内容保存一下" : "Save the Notepad content";
        ai.SendNew();
        if (Wait("AI 图形界面确认", () => ai.Current is { HasPendingApproval: true }))
        {
            var shot = ai.Current!.Items.OfType<ToolItem>().FirstOrDefault(c => c.Call.Tool == "screenshot");
            if (shot != null) { shot.Expanded = true; shot.Notify(); }
        }
        Capture($"{prefix}-60-ai-gui", root);
        if (app.Settings.AiLastModel != "1:qwen3-vl-plus" || app.Settings.AiMode != AiMode.ConfirmAll)
            Problems.Add("AI：选过的模型与档位应记到本机设置里");
        ai.Current?.Stop();
        if (ai.Current is { } gui) RenderAiLocalPlan(ai, gui, root, prefix, zh);

        // 引用了文件、片段、端口映射、连接记录的消息 + 历史列表分组
        ai.NewChat();
        foreach (var r in new[]
        {
            new ContextRef(ContextRefKind.File, "dev-build", "/var/log/nginx/error.log", "error.log"),
            new ContextRef(ContextRefKind.Snippet, "", "n-df", zh ? "磁盘占用" : "Disk usage"),
            new ContextRef(ContextRefKind.PortForward, "", "p-db", zh ? "生产数据库" : "Production database"),
            AiPickers.ActivityRef(),
        }) ai.NewDraft.AddRef(r);
        ai.NewDraft.Text = zh ? "最近有没有异常登录？" : "Any unusual sign-ins lately?";
        ai.SendNew();
        Wait("AI 连接记录", () => ai.Current is { Running: false, Items.Count: > 2 });
        Capture($"{prefix}-61-ai-refs", root);

        // 文件选择器：选设备后浏览主目录
        var listed = AiPickers.PickFileOn(app, ai.NewDraft, "dev-build");
        Wait("文件选择器列出主目录", listed);
        Capture($"{prefix}-62-ai-file-picker", root);
        app.CloseModal(true);

        // 历史对话：重新打开时用 messages() 恢复
        var first = ai.Rows().LastOrDefault();
        if (first != null)
        {
            ai.Live.Clear();
            ai.Select(first.Id);
            Wait("AI 打开历史对话", () => ai.Current is { Opening: false });
            if (ai.Current is not { Items.Count: > 0 }) Problems.Add("AI：打开历史对话后消息流是空的");
            Capture($"{prefix}-63-ai-history", root);
        }
        ai.NewChat();
    }

    /// <summary>本机目标、任务清单（update_plan，同一轮只展开最新一份）、应用操作确认（use_app）、应用工具行、连续执行暂停后的「继续」</summary>
    private static void RenderAiLocalPlan(AiHub ai, AiChat chat, FrameworkElement root, string prefix, bool zh)
    {
        Wait("AI 停止", () => !chat.Running);
        var local = ai.LocalRef;
        var img = chat.Items.OfType<ToolItem>().Select(c => c.Result?.Image ?? c.Call.Image).FirstOrDefault(i => i != null);
        ToolCallView Call(string id, string tool, string summary, string detail, RiskLevel risk = RiskLevel.Read, string[]? reasons = null, string reason = "")
            => new(id, tool, AiHub.LocalId, local.Label, summary, detail, risk, reasons ?? Array.Empty<string>(), reason, null);
        void Done(ToolCallView c, string summary, string output = "", ImageData? image = null)
        {
            chat.Handle(new AgentEvent.ToolProposed(c, false));
            chat.Handle(new AgentEvent.ToolFinished(c.CallId, new ToolResultView(true, summary, output, image, false)));
        }
        Done(Call("st-p1", "update_plan", zh ? "任务清单 0/3：打开 Safari" : "Task list 0/3: Open Safari",
            zh ? "[>] 打开 Safari\n[ ] 进入内网首页\n[ ] 找到值班表\n" : "[>] Open Safari\n[ ] Go to the intranet home page\n[ ] Find the on-call rota\n"), "0/3");
        Done(Call("st-a1", "app_open", zh ? "打开 Safari" : "Open Safari", "Safari"), zh ? "已打开" : "Opened");
        Done(Call("st-a2", "app_state", zh ? "读取 Safari 界面" : "Read the Safari window", "Safari"), zh ? "142 个控件" : "142 elements", "[1] AXWindow \"Safari\"\n  [2] AXTextField", img);
        if (chat.Items.OfType<ToolItem>().LastOrDefault(c => c.Call.Tool == "app_state") is { } st) { st.Expanded = true; st.Notify(); }
        Done(Call("st-p2", "update_plan", zh ? "任务清单 1/3：进入内网首页" : "Task list 1/3: Go to the intranet home page",
            zh ? "[x] 打开 Safari\n[>] 进入内网首页\n[ ] 找到值班表\n" : "[x] Open Safari\n[>] Go to the intranet home page\n[ ] Find the on-call rota\n"), "1/3");
        Done(Call("st-w", "web_fetch", "https://intranet.example.com/oncall", ""), "200");
        Done(Call("st-s", "system_info", zh ? "查看系统信息" : "System info", ""), "Windows 11");
        var plans = chat.Items.OfType<ToolItem>().Where(c => c.IsPlan).ToList();
        if (plans.Count != 2 || !plans[0].PlanSuperseded || plans[1].PlanSuperseded) Problems.Add("AI：同一轮里只有最新的任务清单展开");
        var parsed = AiViews.ParsePlan("[x] a\n[>] b\n[ ] c\n");
        if (parsed.Count != 3 || parsed[0].Status != AiViews.PlanStatus.Done || parsed[1].Status != AiViews.PlanStatus.Active || parsed[2].Status != AiViews.PlanStatus.Pending)
            Problems.Add("AI：任务清单解析不对");
        chat.Handle(new AgentEvent.ToolProposed(Call("st-ua-app", "use_app", zh ? "AI 想操作「Safari」" : "AI wants to use “Safari”",
            zh ? "允许后，本对话里 AI 可以读取「Safari」的界面并在里面点击、输入（不会占用你的鼠标键盘）" : "Once allowed, the agent can read Safari's window and click and type in it during this conversation (without taking over your mouse and keyboard)",
            RiskLevel.Normal, new[] { zh ? "本对话第一次操作这个应用" : "First time this conversation uses this app" }, zh ? "要在地址栏输入内网地址" : "Needs to type the intranet address"), true));
        Capture($"{prefix}-60a-ai-local-plan-app", root);
        if (chat.Items.OfType<ToolItem>().LastOrDefault() is { IsUseApp: true } ua)
        {
            ua.Decision = ToolDecision.Approved;
            chat.Handle(new AgentEvent.ToolFinished(ua.Call.CallId, new ToolResultView(true, zh ? "已允许" : "Allowed", "", null, false)));
        }
        else Problems.Add("AI：use_app 没有成为确认卡片");
        chat.Handle(new AgentEvent.Error("已连续执行 40 步，先暂停一下。回复「继续」可以接着做"));
        Capture($"{prefix}-60b-ai-continue", root);
        if (WirePathOk() is { } bad) Problems.Add("AI：本机路径换算不对：" + bad);
    }

    private static string? WirePathOk()
    {
        foreach (var (a, b) in new[] { (@"C:\Users\alice\a.txt", "/C:/Users/alice/a.txt"), (@"d:\", "/D:/"), (@"\\nas\share\x", "//nas/share/x"), (@"\\?\C:\x", "/C:/x") })
            if (AiPickers.WirePath(a) != b) return a + " → " + AiPickers.WirePath(a);
        return null;
    }

    /// <summary>@ 引用：光标前的 @ 片段识别（开头或空白后才算，邮件地址不算）与候选过滤</summary>
    private static void CheckMention(AiHub ai)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("@ 引用：" + what); }
        Expect(Mention.Find("@bu", 3) is { at: 0, query: "bu" }, "开头的 @bu 没识别");
        Expect(Mention.Find("看看 @gpu", 7) is { at: 3, query: "gpu" }, "空格后的 @gpu 没识别");
        Expect(Mention.Find("a@b.com", 7) == null, "邮件地址被当成了引用");
        Expect(Mention.Find("@bu ild", 7) == null, "@ 片段里有空格还被识别");
        var c = ai.TargetCandidates("build");
        Expect(c.Count == 1 && c[0].Kind == ContextRefKind.Device && c[0].Id == "dev-build", "按 build 过滤的候选不对");
        Expect(!ai.TargetCandidates("").Any(r => r.Id is "dev-self" or "dev-phone"), "候选里不应有本机设备记录与手机");
        Expect(ai.TargetCandidates("").FirstOrDefault() is { Kind: ContextRefKind.Device, TargetId: "", Id: AiHub.LocalId }, "第一项应是本机");
        Expect(ai.WhereName(AiHub.LocalId) == ai.LocalRef.Label, "本机的显示名不对");
        Expect(ai.TargetCandidates("db-").All(r => r.Kind == ContextRefKind.SshHost) && ai.TargetCandidates("db-").Count == 2, "按 db- 过滤应只有两台 SSH 主机");
    }

    /// <summary>Markdown 解析：标题、列表嵌套、代码块（含未闭合）、表格</summary>
    private static void CheckMarkdown()
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("Markdown：" + what); }
        var b = Md.Parse("# 标题\n\n段落 **粗体** `code`\n\n- a\n  - b\n- c\n\n1. x\n2. y\n\n| A | B |\n|---|:-:|\n| 1 | 2 |\n\n```bash\nls -la\n```\n\n> 引用\n\n---\n\n```py\nprint(1)");
        Expect(b.Count == 9, "块数应为 9，实际 " + b.Count);
        Expect(b.ElementAtOrDefault(0) is Md.Heading { Level: 1, Text: "标题" }, "标题");
        Expect(b.ElementAtOrDefault(2) is Md.ListBlock { Ordered: false, Items.Count: 2 } l && l.Items[0].Child is { Items.Count: 1 }, "无序列表与嵌套");
        Expect(b.ElementAtOrDefault(3) is Md.ListBlock { Ordered: true, Items.Count: 2 }, "有序列表");
        Expect(b.ElementAtOrDefault(4) is Md.Table { Header.Length: 2, Rows.Count: 1 } t && t.Align[1] == TextAlignment.Center, "表格");
        Expect(b.ElementAtOrDefault(5) is Md.Code { Lang: "bash", Text: "ls -la" }, "代码块");
        Expect(b.ElementAtOrDefault(8) is Md.Code { Lang: "py", Text: "print(1)" }, "流式输出中未闭合的代码块");
        var inl = Md.Inlines("a **b** `c` [d](https://e.example) *f*");
        Expect(inl.OfType<System.Windows.Documents.Bold>().Count() == 1 && inl.OfType<System.Windows.Documents.Hyperlink>().Count() == 1 && inl.OfType<System.Windows.Documents.Italic>().Count() == 1, "行内粗体 / 链接 / 斜体");
        Expect(Md.Inlines("snake_case_name").Count == 1, "下划线不应当成斜体");
    }

    /// <summary>模拟内核的扫码登录：拿到真二维码，轮询依次 已扫码 → 已登录（LatencyScale 为 0 时每次前进一步）；取消后再轮询报错</summary>
    private static void CheckQrMock(AppModel app, string server)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("扫码登录（模拟内核）：" + what); }
        string? result = null;
        Ui.Run(async () =>
        {
            try
            {
                var img = await app.Client.QrLoginStart(server);
                var a = await app.Client.QrLoginPoll(1000);
                var b = await app.Client.QrLoginPoll(1000);
                var online = app.Client.State() == ClientState.Online && app.Client.CurrentUser()?.Username == "alice";
                await app.Client.QrLoginStart(server);
                app.Client.QrLoginCancel();
                var cancelled = false;
                try { await app.Client.QrLoginPoll(1000); }
                catch (GalaxyException) { cancelled = true; }
                await app.Client.Logout();
                result = string.Join("|", img.Size >= 21 && img.Modules.Length == img.Size * img.Size && img.Text.StartsWith("lemongalaxy://login?v=1&", StringComparison.Ordinal),
                    a is QrLoginState.Scanned { DisplayName: "Alice" }, b is QrLoginState.Done { Username: "alice" }, online, cancelled);
            }
            catch (Exception e) { result = "异常 " + e.Message; }
        });
        Wait("扫码登录（模拟内核）", () => result != null);
        Expect(result == "True|True|True|True|True", "二维码 → 已扫码 → 已登录 → 取消后不能再轮询：" + result);
    }

    /// <summary>
    /// 同一会话只开一个主控端：第一个拿到锁；第二个拿不到，通知第一个显示主窗口；开机启动撞上的不通知；第一个退出后又能拿到
    /// </summary>
    private static void CheckSingleInstance()
    {
        var name = "LemonGalaxy.SelfTest." + Guid.NewGuid().ToString("N");
        var shown = 0;
        using var done = new ManualResetEventSlim(false);
        var first = SingleInstance.Acquire(name, 0, notify: true);
        if (first == null)
        {
            Problems.Add("单实例：第一个进程没拿到锁");
            return;
        }
        first.OnShowRequested(() => { Interlocked.Increment(ref shown); done.Set(); });
        // 锁按线程归属：第二个、第三个在别的线程上抢，模拟另一个进程
        SingleInstance? second = null, quiet = null;
        var t = new Thread(() =>
        {
            second = SingleInstance.Acquire(name, 0, notify: true);
            quiet = SingleInstance.Acquire(name, 0, notify: false);
        });
        t.Start();
        t.Join();
        if (second != null || quiet != null) Problems.Add("单实例：已有一个在运行时又拿到了锁");
        if (!done.Wait(3000)) Problems.Add("单实例：再次打开时没有通知已在运行的那个显示主窗口");
        Thread.Sleep(200);
        if (shown != 1) Problems.Add($"单实例：显示主窗口的通知次数是 {shown}，开机启动撞上的不应通知");
        first.Dispose();
        SingleInstance? again = null;
        var t2 = new Thread(() => { again = SingleInstance.Acquire(name, 0, notify: false); again?.Dispose(); });
        t2.Start();
        t2.Join();
        if (again == null) Problems.Add("单实例：第一个退出后再打开拿不到锁");
    }

    /// <summary>设置 → 通用：开机启动打开、点关闭退出程序的样子；开关改的是开机启动本身（selftest 不碰注册表）</summary>
    private static void RenderLocal(AppModel app, FrameworkElement root, string prefix)
    {
        app.Worker.Fake(WorkerState.Running);
        app.Local.Fake(sessions: true);
        app.LocalPage = LocalPage.Overview;
        app.SelectHome(NavSection.Local);
        Capture($"{prefix}-70-local-overview", root);
        if (FindNamed<FrameworkElement>(root, "LocalOverview") == null) Problems.Add("本机被控：概览页没有显示");
        if (FindNamed<FrameworkElement>(root, "LocalRemoteSwitch") == null) Problems.Add("本机被控：中间列底部没有「允许远程」开关");
        if (FindNamed<FrameworkElement>(root, "LocalLockOnEnd") == null) Problems.Add("本机被控：概览里没有「远程结束后自动锁屏」");
        app.LocalPage = LocalPage.Accounts;
        app.Nav.Notify();
        Capture($"{prefix}-71-local-accounts", root);
        if (FindNamed<FrameworkElement>(root, "LocalAccounts") == null) Problems.Add("本机被控：账号与权限页没有显示");
        app.Local.Fake(assist: true, request: true);
        app.LocalPage = LocalPage.Assist;
        app.Nav.Notify();
        Capture($"{prefix}-72-local-assist", root);
        app.LocalPage = LocalPage.Events;
        app.Nav.Notify();
        Capture($"{prefix}-73-local-events", root);
        // 服务没装：「允许远程」关着，概览顶上有「开启」
        app.Local.Fake(remoteEnabled: false);
        app.Local.Status = null;
        app.Worker.Fake(WorkerState.NotInstalled);
        app.LocalPage = LocalPage.Overview;
        app.Nav.Notify();
        Capture($"{prefix}-74-local-not-installed", root);
        // 设备详情里的本机：说明去「本机被控」里设置
        app.Worker.Fake(WorkerState.Running);
        app.Local.Fake();
        app.SelectHome(NavSection.Hosts);
        app.Selection = "dev:dev-self";
        app.Nav.Notify();
        Capture($"{prefix}-75-local-self-device", root);
        app.Selection = null;
        app.Nav.Notify();
    }

    private static void RenderGeneral(AppModel app, FrameworkElement root, string prefix)
    {
        app.SettingsPage = SettingsPage.General;
        app.SelectHome(NavSection.Settings);
        if (AutoStart.Enabled) Problems.Add("通用：开机启动默认应是关的");
        if (!app.Settings.CloseToTray) Problems.Add("通用：点关闭默认应隐藏到托盘");
        AutoStart.Set(true);
        app.Settings.CloseToTray = false;
        Capture($"{prefix}-81b-settings-general-on", root);
        if (!AutoStart.Enabled) Problems.Add("通用：打开开机启动后读回来不是开的");
        AutoStart.Set(false);
        app.Settings.CloseToTray = true;
    }

    private static void RenderAll(AppSettings settings, string lang, string theme)
    {
        settings.ResetForSelfTest();
        AutoStart.Fake = false;
        settings.Language = lang;
        settings.Appearance = theme;
        settings.Palette = "galaxy";
        settings.TerminalTheme = theme == "dark" ? "galaxy-dark" : "galaxy-light";
        L.Apply(lang);
        Th.Apply(settings);
        var prefix = (lang == "en" ? "en" : "zh") + "-" + theme;
        var zh = lang != "en";
        MockTerminalRegistry.Shared.Reset();
        var app = new AppModel(settings, selfTest: true, forceMock: true, new MockOptions { LatencyScale = 0, LiveSimulation = false });
        app.Worker.Fake(WorkerState.Running);
        const string server = "galaxy.lemonit.cn:7443#sha256-Q2F0Y2hNZUlmWW91Q2FuX0xlbW9uR2FsYXh5X1Rlc3Q";

        // 1. 登录三步
        Capture($"{prefix}-01-login", LoginView.Build(app, m => { m.Server = server; m.Username = "alice"; m.Password = "password"; }));
        Capture($"{prefix}-02-login-totp", LoginView.Build(app, m => { m.Server = server; m.Username = "alice-totp"; m.Password = "x"; m.Step = LoginStep.Totp; m.Totp = "48213"; }));
        Capture($"{prefix}-03-login-change-password", LoginView.Build(app, m => { m.Server = server; m.Username = "new-user"; m.Step = LoginStep.ChangePassword; m.NewPassword = "Galaxy-2026"; m.ConfirmPassword = "Galaxy-202"; }));
        Capture($"{prefix}-04-login-invalid-server", LoginView.Build(app, m => { m.Server = "galaxy.lemonit.cn:7443"; m.Username = "alice"; m.Error = zh ? "用户名或密码错误" : "Incorrect username or password"; }));
        // 扫码登录：真能扫的码（内容是演示地址）与各状态
        var qrM = QrCode.Encode("lemongalaxy://login?v=1&s=" + Uri.EscapeDataString(server) + "&t=0123456789abcdef0123456789abcdef&k=fedcba9876543210fedcba9876543210");
        var qrN = qrM.GetLength(0);
        var qrBits = new bool[qrN * qrN];
        for (var y = 0; y < qrN; y++)
            for (var x = 0; x < qrN; x++)
                qrBits[y * qrN + x] = qrM[y, x];
        void QrShot(string name, QrPhase phase, string? error = null)
            => Capture($"{prefix}-{name}", LoginView.Build(app, m =>
            {
                m.Server = server;
                m.Qr = true;
                m.QrPhase = phase;
                m.QrModules = phase is QrPhase.Idle or QrPhase.Loading ? null : qrBits;
                m.QrSize = qrN;
                m.QrScanned = "Alice";
                m.Error = error;
            }));
        QrShot("05-login-qr", QrPhase.Waiting);
        QrShot("05-login-qr-scanned", QrPhase.Scanned);
        QrShot("05-login-qr-expired", QrPhase.Expired);
        QrShot("05-login-qr-rejected", QrPhase.Rejected);
        QrShot("05-login-qr-failed", QrPhase.Failed, zh ? "无法连接服务器：连接超时" : "Cannot reach the server: connection timed out");
        QrShot("05-login-qr-idle", QrPhase.Idle);
        QrShot("05-login-qr-loading", QrPhase.Loading);
        CheckQrMock(app, server);

        // 登录（模拟内核立即返回）
        var loggedIn = false;
        Ui.Run(async () =>
        {
            await app.Client.Login(server, "alice", "pw", null);
            app.DidLogin();
            loggedIn = true;
        });
        Wait("登录", () => loggedIn);
        var root = Shell.Root(app);

        // 2. 设备与主机
        app.SelectHome(NavSection.Hosts);
        Capture($"{prefix}-10-hosts", root);
        app.Selection = "dev:dev-office";
        app.Nav.Notify();
        Capture($"{prefix}-11-hosts-device", root);
        app.Selection = "s-dbp";
        app.Editing = new EditTarget.Vault("s-dbp");
        app.Nav.Notify();
        Capture($"{prefix}-12-hosts-ssh-editor", root);
        app.Editing = null;
        app.Selection = "dev:dev-office";
        app.Nav.Notify();
        app.ActivateDevice("dev-office");
        Capture($"{prefix}-13-hosts-connect-chooser", root);
        app.CloseModal();
        app.HostsTab = HostsListTab.Credentials;
        app.Selection = "c-deploy";
        app.Editing = new EditTarget.Vault("c-deploy");
        app.Nav.Notify();
        Capture($"{prefix}-14-hosts-credential", root);
        app.Editing = null;
        app.HostsTab = HostsListTab.Hosts;
        app.Selection = null;
        app.SearchText = "web";
        app.Nav.Notify();
        Capture($"{prefix}-15-hosts-search", root);
        app.SearchText = "";
        app.Nav.Notify();
        app.ShowTerminalSessions("dev-build", MockTerminalRegistry.Shared.Sessions("dev-build").Where(s => !s.Attached).ToArray());
        Capture($"{prefix}-16-terminal-reattach", root);
        app.ShowModal(new ModalSpec { Width = 460, Build = () => Modals.HostKeyCard(app, "10.0.2.10", 22, "ssh-ed25519", "SHA256:Lm9uR2FsYXh5TW9ja0hvc3RLZXlGaW5nZXJwcmludA", true, _ => { }) });
        Capture($"{prefix}-17-ssh-hostkey-changed", root);
        app.ShowModal(new ModalSpec { Width = 420, Build = () => Modals.AssistConnectCard(app) });
        Capture($"{prefix}-18-assist-connect", root);
        app.CloseModal();
        // 离线设备远程开机：详情里的远程开机、右键菜单、发出后的提示
        if (!app.CanWake("dev-reception")) Problems.Add("远程开机：离线且上报过网卡地址的前台电脑应能远程开机");
        if (app.CanWake("dev-nas")) Problems.Add("远程开机：没有上报网卡地址的 NAS 不应显示远程开机");
        if (app.CanWake("dev-office")) Problems.Add("远程开机：在线设备不应显示远程开机");
        if (app.Nodes().FirstOrDefault(n => n.Id == "dev:dev-reception") is not { } wakeNode || !app.ContextMenu(wakeNode).Any(m => m.Title == L.T("wake.action")))
            Problems.Add("远程开机：离线设备的右键菜单里没有远程开机");
        app.Selection = "dev:dev-reception";
        app.Nav.Notify();
        app.WakeDevice("dev-reception");
        Wait("远程开机", () => !app.IsWaking("dev-reception") && app.CurrentToast != null);
        if (app.CurrentToast is not { IsError: false }) Problems.Add("远程开机：没有成功提示（" + app.CurrentToast?.Text + "）");
        Capture($"{prefix}-19-hosts-device-wake", root);
        ClearToast(app);
        app.Selection = null;
        app.Nav.Notify();
        // 远程升级被控端：可升级标记、详情里的按钮、进行中、失败、成功
        RenderUpgrade(app, root, prefix, zh);

        // 3. 终端
        app.OpenTerminal("dev-build");
        if (app.ActiveTab is TerminalTab term)
        {
            term.Term.ForceFocusedLook = true;
            Wait("终端打开", () => term.Phase == TerminalPhase.Running);
            Ui.Pump(80);
            foreach (var cmd in new[] { "ls -la\r", "df -h\r", "colors\r" })
            {
                term.SendText(cmd);
                Ui.Pump(80);
            }
        }
        Capture($"{prefix}-20-terminal", root);
        app.OpenSshTerminal("s-web1");
        if (app.ActiveTab is TerminalTab ssh)
        {
            ssh.Term.ForceFocusedLook = true;
            Wait("SSH 终端打开", () => ssh.Phase == TerminalPhase.Running);
            ssh.SendText("top\r");
            Ui.Pump(120);
        }
        Capture($"{prefix}-21-terminal-ssh", root);

        // 4. 文件
        app.OpenSftp("dev-build");
        if (app.ActiveTab is SftpTab sftp)
        {
            Wait("文件远端列表", () => sftp.RightPane.Items.Count > 0 && !sftp.RightPane.Loading);
            Wait("文件本机列表", () => !sftp.LeftPane.Loading);
            // 演示传输队列：一个完成、一个失败
            if (sftp.RightPane.Source is RemoteFileSource r)
            {
                var tmp = IOPath.Combine(IOPath.GetTempPath(), "lemongalaxy-selftest-dl-" + Environment.TickCount);
                Directory.CreateDirectory(tmp);
                app.Transfers.Start("config.yaml", false, r.Client, IOPath.Combine(tmp, "config.yaml"), r.Join(sftp.RightPane.Path, "app/config.yaml"), sftp.RightPane.EndpointName);
                app.Transfers.Start("backup-fail.tar.gz", false, r.Client, IOPath.Combine(tmp, "b.tgz"), r.Join(sftp.RightPane.Path, "backup-fail.tar.gz"), sftp.RightPane.EndpointName);
                Wait("传输完成", () => app.Transfers.Items.All(i => i.State is not (TransferState.Running or TransferState.Queued)));
                try { Directory.Delete(tmp, true); } catch { }
            }
            var deploy = sftp.RightPane.Items.FirstOrDefault(i => i.Name == "deploy.sh");
            if (deploy != null) { sftp.RightPane.Selection = new HashSet<string> { deploy.Path }; sftp.RightPane.Notify(); }
        }
        Capture($"{prefix}-30-sftp", root);
        if (app.ActiveTab is SftpTab sftp2 && sftp2.RightPane.Items.FirstOrDefault(i => i.Name == "deploy.sh") is { } item)
        {
            SftpViews.ShowChmod(app, sftp2.RightPane, item);
            Capture($"{prefix}-31-sftp-chmod", root);
            app.CloseModal();
        }

        // 5. 远程桌面
        app.OpenRemoteDesktop("dev-office");
        if (app.ActiveTab is RemoteTab remote)
        {
            Wait("远程画面解码", () => remote.FramesDecoded > 0, 10000);
            // 声音默认开：画面打开后自动开始
            if (!remote.AudioSupported) Problems.Add("远程桌面：对端能力里没有 audio，工具栏不显示声音开关");
            else Wait("远端声音开始播放", () => remote.AudioOn, 5000);
            remote.MeasuredFps = 30;
            remote.MeasuredKbps = 8400;
            remote.Notify();
        }
        Capture($"{prefix}-40-remote-desktop", root);
        if (app.ActiveTab is RemoteTab remote2 && remote2.AudioOn)
        {
            // 关掉声音：记进设置、停掉播放（模拟声音少一路），再打开恢复
            var playing = MockAudio.Playing;
            remote2.ToggleAudio();
            if (remote2.AudioOn || app.Settings.RemoteAudio || MockAudio.Playing != playing - 1)
                Problems.Add($"远程桌面：关掉声音后状态不对（AudioOn={remote2.AudioOn}，设置={app.Settings.RemoteAudio}，播放路数 {playing} → {MockAudio.Playing}）");
            Capture($"{prefix}-41-remote-sound-off", root);
            remote2.ToggleAudio();
            Wait("远端声音重新开始", () => remote2.AudioOn, 5000);
        }
        // 录像：工具栏红点与计时；停止后提示保存位置并可在资源管理器中显示
        if (app.ActiveTab is RemoteTab remote3)
        {
            remote3.ToggleRecording();
            if (Wait("开始录像", () => remote3.Recording))
            {
                if (!remote3.ChannelRecording) Problems.Add("录像：界面显示在录，画面通道没有在录");
                remote3.RecordingSinceMs = Clock.NowMs - 157_000;
                remote3.Notify();
                Capture($"{prefix}-42-remote-recording", root);
                remote3.ToggleRecording();
                if (remote3.Recording || remote3.ChannelRecording) Problems.Add("录像：停止后状态不对");
                if (app.CurrentToast is not { IsError: false, ActionTitle: not null })
                    Problems.Add("录像：停止后没有带「在资源管理器中显示」的提示（" + app.CurrentToast?.Text + "）");
                Capture($"{prefix}-43-remote-recording-saved", root);
                ClearToast(app);
            }
        }

        // 本机光标（远端光标形状）
        if (app.ActiveTab is RemoteTab remoteCursor) CheckRemoteCursor(app, remoteCursor, root, prefix, zh);

        // 复制粘贴文件
        if (app.ActiveTab is RemoteTab remote4) CheckFileClip(remote4, root, prefix);

        // 虚拟屏
        if (app.ActiveTab is RemoteTab remote5) CheckVirtualDisplay(app, remote5, root, prefix);

        // 断线自动重连
        if (app.ActiveTab is RemoteTab remote6) CheckReconnect(app, remote6, root, prefix, zh);

        // 6. AI 聊天（docs/ai-chat-ui.md）
        RenderAi(app, root, prefix, zh);

        // 7. 片段
        app.SelectedSnippet = "n-docker";
        app.SelectHome(NavSection.Snippets);
        Capture($"{prefix}-60-snippets", root);

        // 7b. 端口映射：登录后自动开启（经由离线设备的会失败）、手动开启（自动选端口）、详情、编辑、经由 SSH 主机时问主机密钥
        app.SelectedForward = null;
        app.Editing = null;
        app.SelectHome(NavSection.Forwards);
        Wait("端口映射自动开启", () => app.Forwards.StateOf("p-db") == ForwardState.Running && app.Forwards.StateOf("p-nas") == ForwardState.Failed);
        if (app.Forwards.StateOf("p-grafana") != ForwardState.Stopped || app.Forwards.StateOf("p-redis") != ForwardState.Stopped)
            Problems.Add("端口映射：没勾「登录后自动开启」的规则被自动开启了");
        app.Forwards.Start("p-grafana");
        Wait("端口映射手动开启", () => app.Forwards.StateOf("p-grafana") == ForwardState.Running);
        if (app.Forwards.Run("p-grafana") is not { Port: > 0 }) Problems.Add("端口映射：自动选的本机端口没有显示");
        Capture($"{prefix}-65-forwards", root);
        app.SelectedForward = "p-db";
        app.Nav.Notify();
        Capture($"{prefix}-66-forwards-detail", root);
        app.SelectedForward = "p-redis";
        app.Editing = new EditTarget.Forward("p-redis");
        app.Nav.Notify();
        Capture($"{prefix}-67-forwards-editor", root);
        app.Editing = null;
        app.Nav.Notify();
        if (app.Modal != null) app.CloseModal();
        app.Forwards.Start("p-redis");
        if (Wait("端口映射经 SSH 主机确认主机密钥", () => app.Modal != null && app.Forwards.StateOf("p-redis") == ForwardState.Starting))
        {
            Capture($"{prefix}-68-forwards-ssh-prompt", root);
            app.CloseModal(true);
            Wait("取消后端口映射回到已停止", () => app.Forwards.StateOf("p-redis") == ForwardState.Stopped);
        }
        ClearToast(app);
        app.SelectedForward = null;
        app.Nav.Notify();

        // 7c. 本机 MCP 服务
        RenderMcp(app, root, prefix, zh);

        // 8. 本机被控（与 Mac 相同的分区）：概览、账号与权限、临时协助、事件日志，中间列底部是「允许远程」开关
        RenderLocal(app, root, prefix);

        // 9. 设置
        var pages = new[] { SettingsPage.Account, SettingsPage.General, SettingsPage.Appearance, SettingsPage.Terminal, SettingsPage.Connection, SettingsPage.Ai, SettingsPage.About };
        for (var i = 0; i < pages.Length; i++)
        {
            app.SettingsPage = pages[i];
            app.SelectHome(NavSection.Settings);
            Capture($"{prefix}-8{i}-settings-{pages[i].ToString().ToLowerInvariant()}", root);
        }
        RenderGeneral(app, root, prefix);
        RenderUpdate(app, root, prefix, zh);
        RenderTotp(app, root, prefix, zh);

        // 10. 文本编辑器、紧凑侧栏
        if (app.Tabs.OfType<SftpTab>().FirstOrDefault()?.RightPane.Source is { } src)
        {
            var model = new TextEditorModel(src, "/home/deploy/app/config.yaml");
            Ui.Run(model.Load);
            Wait("编辑器读入", () => !model.Loading);
            model.Text += "  timeout: 30s\n";
            model.Notify();
            Capture($"{prefix}-90-text-editor", TextEditorWindow.Build(app, model), new Size(760, 480));
        }
        settings.SidebarCompact = true;
        settings.AutoHideList = false;
        app.Section = NavSection.Hosts;
        if (app.Tabs.OfType<TerminalTab>().FirstOrDefault() is { } t2) app.ActivateTab(t2.Id);
        Capture($"{prefix}-91-compact-terminal", root);
        settings.SidebarCompact = false;
        settings.AutoHideList = true;

        app.CloseAllTabs();
        app.Forwards.StopAll();
        Ui.Pump(50);
    }

    /// <summary>
    /// 设置 → 关于里的更新：有新版本（后台已下载好）、点了「立即更新」正在下载、正在安装、上次没装上；侧栏「设置」上的标记。
    /// 再核对更新前记下的界面状态（分区、设置页、标签页、终端会话）能存能读。
    /// </summary>
    private static void RenderUpdate(AppModel app, FrameworkElement root, string prefix, bool zh)
    {
        var u = app.Updater;
        var info = new UpdateInfo("0.1.0.72", "LemonGalaxy-0.1.0.72-windows-x64.zip", 26_214_400, "9b1c0f2e7d4a6c8e0b2d4f6a8c0e2b4d6f8a0c2e4b6d8f0a2c4e6b8d0f2a4c6e",
            "/api/v1/updates/files/72", zh ? "- 在线更新改为一键完成\n- 修复若干问题" : "- One-click updates\n- Bug fixes");
        app.SettingsPage = SettingsPage.About;
        app.SelectHome(NavSection.Settings);
        u.Fake(UpdateState.Downloaded, info);
        Capture($"{prefix}-87-settings-update-ready", root);
        if (!AllText(root).Any(t => t == L.T("update.now"))) Problems.Add("更新：已下载好时没有「立即更新」按钮");
        u.Fake(UpdateState.Downloading, info, 9_437_184, requested: true);
        Capture($"{prefix}-88-settings-update-downloading", root);
        if (AllText(root).Any(t => t == L.T("update.now"))) Problems.Add("更新：点了「立即更新」下载中还显示按钮");
        u.Fake(UpdateState.Installing, info);
        Capture($"{prefix}-89-settings-update-installing", root);
        u.LastFailure = new UpdateResult { Ok = false, Code = "startup", Sha256 = info.Sha256 };
        u.Fake(UpdateState.Downloaded, info);
        Capture($"{prefix}-8a-settings-update-last-failed", root);
        u.LastFailure = null;
        // 收起的侧栏上「设置」的新版本标记
        app.Settings.SidebarCompact = true;
        Capture($"{prefix}-8b-settings-update-compact", root);
        app.Settings.SidebarCompact = false;
        u.Fake(UpdateState.Idle, null);
        ClearToast(app);

        // 更新前记下的界面状态
        var resume = UpdateResume.Capture(app);
        var expected = app.Tabs.Count(t => !(t.DeviceId?.StartsWith("assist:", StringComparison.Ordinal) ?? false) && (t.DeviceId != null || t.SshHostId != null));
        if (resume.Tabs.Count != expected || resume.Tabs.Count == 0) Problems.Add($"更新：记下的标签页数不对（{resume.Tabs.Count}，应为 {expected}）");
        var path = IOPath.Combine(IOPath.GetTempPath(), "lemongalaxy-selftest-resume-" + Guid.NewGuid().ToString("N") + ".json");
        resume.Save(path);
        var back = UpdateResume.Take(path);
        if (back == null || back.Section != "Settings" || back.SettingsPage != "About" || back.Tabs.Count != resume.Tabs.Count
            || back.Tabs.Where(t => t.Kind == "Terminal" && t.Device != null).Any(t => string.IsNullOrEmpty(t.Session)))
            Problems.Add("更新：记下的界面状态读回来不对");
        if (File.Exists(path)) Problems.Add("更新：界面状态读过后没删");
        app.Section = NavSection.Hosts;
        back?.ApplyNav(app);
        if (app.Section != NavSection.Settings || app.SettingsPage != SettingsPage.About) Problems.Add("更新：恢复分区与设置页不对");
        // 老版本更新前停在已去掉的「SFTP」分区、开着本机 ↔ 本机的文件标签：分区回「设备与主机」，那个标签不恢复
        var old = new UpdateResume { Section = "Sftp", SettingsPage = "About", Tabs = { new ResumeTab { Kind = nameof(TabKind.Sftp) } } };
        old.ApplyNav(app);
        if (app.Section != NavSection.Hosts) Problems.Add($"更新：老版本停在 SFTP 分区，恢复后应回到设备与主机（{app.Section}）");
        var tabsBefore = app.Tabs.Count;
        var restoring = old.RestoreSessions(app);
        if (Wait("更新：恢复老版本记下的标签页", () => restoring.IsCompleted, 70_000) && app.Tabs.Count != tabsBefore)
            Problems.Add("更新：老版本记下的本机 ↔ 本机文件标签不该再恢复");
        app.SelectHome(NavSection.Settings);
    }

    /// <summary>
    /// 远程升级被控端（设备详情的「升级被控端」）：哪些设备能升级、列表与概览上的「可升级」标记、离线时按钮不可用、点了不弹确认、
    /// 失败原因就地显示、进行中（四步、按钮不可用、列表上「升级中」、离开详情再回来还在）、成功后版本与标记刷新、不在详情时弹提示；
    /// 被控端经服务器报的四种状态（下载中 40%、正在重启、已完成、失败）在列表与详情的显示、进行中按钮不可用、本机这一轮优先于服务器上一轮的结果。
    /// </summary>
    private static void RenderUpgrade(AppModel app, FrameworkElement root, string prefix, bool zh)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("远程升级：" + what); }
        void Shot(string name)
        {
            Settle(root, WindowSize);
            Capture(name, root);
        }
        bool Shows(string text) => AllText(root).Any(t => t == text);
        if (app.Client is not MockClient mock)
        {
            Problems.Add("远程升级：不是模拟内核");
            return;
        }
        var up = app.Upgrades;
        DeviceInfo Dev(string id) => app.Device(id)!;
        const string v = MockData.UpgradeVersion;

        // 哪些设备能升级：被控端与 Mac 客户端；本机、手机、Windows 客户端（被控由系统服务负责）不能
        Expect(UpgradeHub.HasUpdate(Dev("dev-build")) && UpgradeHub.HasUpdate(Dev("dev-imac")) && UpgradeHub.HasUpdate(Dev("dev-nas")), "有新版本的被控端没标「可升级」");
        Expect(!UpgradeHub.HasUpdate(Dev("dev-gpu")), "没有新版本的被控端标了「可升级」");
        Expect(!UpgradeHub.Upgradable(Dev("dev-self") with { UpdateVersion = v }) && !UpgradeHub.Upgradable(Dev("dev-phone") with { UpdateVersion = v }), "本机、手机不应能远程升级");
        Expect(!UpgradeHub.HasUpdate(Dev("dev-office") with { UpdateVersion = v }), "Windows 客户端不应标「可升级」（它的被控由系统服务负责）");
        Expect(UpgradeHub.HasUpdate(Dev("dev-office") with { Platform = Platform.Macos, UpdateVersion = v }), "Mac 客户端（带本机被控）应能远程升级");
        Expect(!up.CanStart(Dev("dev-nas")), "离线设备不应能开始升级");

        // 1. 列表与概览上的「可升级」标记
        app.SelectHome(NavSection.Hosts);
        app.Selection = null;
        app.Nav.Notify();
        Shot($"{prefix}-1a-hosts-upgrade-marks");
        var marks = AllText(root).Count(t => t == L.T("upgrade.mark"));
        Expect(marks >= 4, $"列表与概览上的「可升级」标记太少（{marks}）");

        // 2. 离线设备：按钮不可用，提示要在线
        app.Selection = "dev:dev-nas";
        app.Nav.Notify();
        Shot($"{prefix}-1b-hosts-upgrade-offline");
        Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.action")) is { IsEnabled: false }, "离线设备的「检查更新」应不可用");
        Expect(AllText(root).Any(t => t.Contains(L.T("upgrade.needOnline"))), "离线设备没有提示要在线");

        // 3. 在线设备：点了直接开始，不弹确认；对方拒绝时就地显示原因（正在看详情，不再弹提示）
        app.Selection = "dev:dev-build";
        app.Nav.Notify();
        Shot($"{prefix}-1c-hosts-upgrade-available");
        var start = ButtonIn(root, "UpgradeCard", L.T("upgrade.action"));
        Expect(start is { IsEnabled: true }, "在线设备的「检查更新」应可用");
        Expect(Shows(L.T("upgrade.available", v)) && AllText(root).Any(t => t.StartsWith(L.T("upgrade.current", "0.1.0.68"), StringComparison.Ordinal)), "详情里没有当前版本与新版本");
        var refusal = zh ? "对方的被控端不支持远程升级（版本太旧）" : "The host does not support remote updates (version too old)";
        mock.UpgradeFailure = refusal;
        start?.PerformClick();
        Expect(app.Modal == null, "点了「检查更新」不应再弹确认");
        Expect(up.IsRunning("dev-build"), "点了之后没有进入升级中");
        Wait("远程升级失败", () => up.Of("dev-build") is { Phase: UpgradePhase.Failed });
        Shot($"{prefix}-1d-hosts-upgrade-failed");
        Expect(Shows(L.T("upgrade.failed", refusal)), "失败原因没有显示在详情里");
        Expect(Shows(L.T("upgrade.badge.failed")), "列表上没有显示「升级失败」");
        Expect(app.CurrentToast == null, "正在看这台设备的详情时不应再弹提示");
        mock.UpgradeFailure = null;

        // 4. 进行中：每一步停下来截图；按钮不可用，列表上显示「升级中」
        var steps = new SemaphoreSlim(0);
        mock.UpgradeSteps = steps;
        var retry = ButtonIn(root, "UpgradeCard", L.T("upgrade.retry"));
        Expect(retry is { IsEnabled: true }, "失败后没有可用的「重试」");
        retry?.PerformClick();
        Wait("对方开始升级", () => up.Of("dev-build") is { Phase: UpgradePhase.Started, Detail: not null });
        Shot($"{prefix}-1e-hosts-upgrade-started");
        Expect(Shows(L.T("upgrade.installingTo", v) + " · " + up.Of("dev-build")!.Detail!), "进行中没有显示「升级到 x · 对方报的下载进度」");
        Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.running")) is { IsEnabled: false }, "升级进行中按钮应不可用");
        Expect(FindNamed<FrameworkElement>(root, "UpgradeSteps") != null && Shows(L.T("upgrade.step.install")) && Shows(L.T("upgrade.step.online")), "进行中没有显示四步");
        Expect(Shows(L.T("upgrade.mark.running")), "列表上没有显示「升级中」");
        steps.Release();
        Wait("对方离线", () => up.Of("dev-build") is { Phase: UpgradePhase.Offline } && app.Device("dev-build") is { Online: false });
        // 离开详情再回来，进度还在
        app.SelectHome(NavSection.Settings);
        Settle(root, WindowSize);
        app.SelectHome(NavSection.Hosts);
        Shot($"{prefix}-1f-hosts-upgrade-restarting");
        Expect(Shows(L.T("upgrade.installingTo", v) + " · " + L.T("upgrade.progress.offline")) && Shows(L.T("upgrade.step.restart")), "离开详情再回来没看到「正在替换并重启」");
        Expect(Shows(L.T("upgrade.badge.restarting")), "列表上没有显示「正在重启」");
        Expect(!Shows(L.T("wake.action")), "升级中途离线（替换重启）时不应显示远程开机");
        steps.Release();
        Wait("以新版本重新上线", () => up.Of("dev-build") is { Phase: UpgradePhase.Done } && app.Device("dev-build") is { Online: true, UpdateVersion.Length: 0 });
        mock.UpgradeSteps = null;
        Shot($"{prefix}-1g-hosts-upgrade-done");
        Expect(Dev("dev-build").AppVersion == v, "升级后设备列表里的版本没刷新");
        Expect(Shows(L.T("upgrade.done", v)), "详情里没有显示「已升级到」");
        Expect(Shows(L.T("upgrade.badge.done")), "列表上没有显示「已升级」");
        Expect(app.CurrentToast == null, "正在看这台设备的详情时不应再弹提示");
        up.Dismiss("dev-build");
        Settle(root, WindowSize);
        Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.action")) is { IsEnabled: true } && !Shows(L.T("upgrade.done", v)), "收起结果后应只剩可用的「检查更新」");

        // 4b. 服务器还没镜像到新版本（列表里没有「可升级」）的在线设备：照样有「检查更新」，对方查了已是最新就显示当前版本
        app.Selection = "dev:dev-gpu";
        app.Nav.Notify();
        Settle(root, WindowSize);
        var check = ButtonIn(root, "UpgradeCard", L.T("upgrade.action"));
        Expect(check is { IsEnabled: true }, "没有新版本的在线设备也应有可用的「检查更新」");
        check?.PerformClick();
        Wait("检查更新：已是最新", () => up.Of("dev-gpu") is { Phase: UpgradePhase.Done, AlreadyLatest: true });
        Settle(root, WindowSize);
        Shot($"{prefix}-1g2-hosts-check-latest");
        Expect(Shows(L.T("upgrade.latest", Dev("dev-gpu").AppVersion)), "检查更新后没有显示「已是最新」");
        Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.action")) is { IsEnabled: true }, "已是最新后应还能再检查");
        up.Dismiss("dev-gpu");

        // 5. 不在看那台设备时结束：弹一条提示
        app.Selection = null;
        app.Nav.Notify();
        up.Start("dev-imac");
        Wait("后台升级完成", () => up.Of("dev-imac") is { Phase: UpgradePhase.Done });
        var done = L.T("upgrade.toast.done", app.DeviceName("dev-imac"), v);
        Expect(app.CurrentToast is { IsError: false } toast && toast.Text == done, "不在详情页时升级完成没有提示（" + app.CurrentToast?.Text + "）");
        ClearToast(app);
        up.Dismiss("dev-imac");

        // 5b. 本机跟踪的「已升级」只显示一段时间（正式 60 秒，这里改短），到时自己收起、列表跟着刷新，不用用户点
        var visibleFor = UpgradeHub.DoneVisibleFor;
        UpgradeHub.DoneVisibleFor = TimeSpan.FromMilliseconds(1500);
        mock.UpdateDevice("dev-imac", x => x with { AppVersion = "0.1.0.68", UpdateVersion = v });
        Wait("恢复可升级", () => UpgradeHub.HasUpdate(Dev("dev-imac")));
        up.Start("dev-imac");
        Wait("后台升级完成（限时）", () => up.Of("dev-imac") is { Phase: UpgradePhase.Done });
        ClearToast(app);
        Settle(root, WindowSize);
        Expect(up.Shown(Dev("dev-imac")) is { Phase: ShownPhase.Done }, "刚升级完应显示「已升级」");
        Expect(Shows(L.T("upgrade.badge.done")), "刚升级完列表上没有「已升级」");
        Wait("「已升级」到时收起", () => up.Of("dev-imac") == null);
        Settle(root, WindowSize);
        Expect(up.Shown(Dev("dev-imac")) == null, "「已升级」过了时限还在显示");
        Expect(!Shows(L.T("upgrade.badge.done")), "「已升级」过了时限列表上还有标记（没刷新）");
        UpgradeHub.DoneVisibleFor = visibleFor;

        // 6. 被控端经服务器报的升级状态（谁发起的都有，本机没跟踪也显示）：下载中 40%、正在重启、已完成、失败，列表与详情各一张
        const string oldVersion = "0.1.0.68";
        var now = MockData.Now;
        const ulong mb = 1_048_576;
        DeviceUpdateInfo Server(DeviceUpdateStage stage, long at, ulong got = 0, string error = "", string text = "")
            => new(stage, v, got, 32 * mb, error, now - 40_000, at, stage == DeviceUpdateStage.Downloading ? 2_400_000UL : 0, stage == DeviceUpdateStage.Downloading ? 9u : 0, text);
        var stalled = zh ? "下载更新包停住了" : "The download stalled";
        var cases = new (string name, DeviceUpdateInfo info, bool upgraded)[]
        {
            ("1h-hosts-upgrade-server-downloading", Server(DeviceUpdateStage.Downloading, now - 4000, 13 * mb, text: zh ? "正在下载 13.0 / 32.0 MB（40%，2.3 MB/s）" : "Downloading 13.0 / 32.0 MB (40%, 2.3 MB/s)"), false),
            ("1i-hosts-upgrade-server-restarting", Server(DeviceUpdateStage.Restarting, now - 3000, text: zh ? "已装好，正在重启被控端" : "Installed, restarting the host"), false),
            ("1j-hosts-upgrade-server-done", Server(DeviceUpdateStage.Done, now - 2000, text: zh ? $"已升级到 {v}" : $"Updated to {v}"), true),
            ("1k-hosts-upgrade-server-failed", Server(DeviceUpdateStage.Failed, now - 1000, error: stalled), false),
        };
        foreach (var (caseName, info, upgraded) in cases)
        {
            mock.UpdateDevice("dev-build", x => x with { AppVersion = upgraded ? v : oldVersion, UpdateVersion = upgraded ? "" : v, UpdateState = info });
            if (!Wait("服务器升级状态 " + caseName, () => app.Device("dev-build")?.UpdateState?.UpdatedAtMs == info.UpdatedAtMs)) continue;
            var dev = Dev("dev-build");
            var shown = up.Shown(dev);
            var running = info.Stage is DeviceUpdateStage.Downloading or DeviceUpdateStage.Restarting;
            var want = info.Stage switch
            {
                DeviceUpdateStage.Downloading => ShownPhase.Running,
                DeviceUpdateStage.Restarting => ShownPhase.Restarting,
                DeviceUpdateStage.Done => ShownPhase.Done,
                _ => ShownPhase.Failed,
            };
            Expect(shown?.Phase == want, $"服务器升级状态显示不对：{caseName} → {shown?.Phase}");
            // 「检查更新」一直显示：不在进行中（含升级完、失败）都能点，进行中不管谁发起的都不能点
            Expect(up.CanStart(dev) == !running, $"{caseName}：「检查更新」可不可用不对（进行中不管谁发起的都不可用）");
            // 列表与概览
            app.Selection = null;
            app.Nav.Notify();
            Shot($"{prefix}-{caseName}-list");
            var mark = info.Stage switch
            {
                DeviceUpdateStage.Downloading => L.T("upgrade.badge.percent", 40),
                DeviceUpdateStage.Restarting => L.T("upgrade.badge.restarting"),
                DeviceUpdateStage.Done => L.T("upgrade.badge.done"),
                _ => L.T("upgrade.badge.failed"),
            };
            Expect(Shows(mark), $"{caseName}：列表上没有「{mark}」");
            // 详情
            app.Selection = "dev:dev-build";
            app.Nav.Notify();
            Shot($"{prefix}-{caseName}");
            switch (info.Stage)
            {
                case DeviceUpdateStage.Downloading:
                    Expect(Shows(L.T("upgrade.installingTo", v) + " · " + info.Text + " · " + L.T("upgrade.eta", UpgradeHub.EtaText(9))), "下载中：没有「升级到 x · 进度 · 约剩 9 秒」");
                    Expect(FindNamed<FrameworkElement>(root, "UpgradeProgressBar") != null, "下载中：没有进度条");
                    Expect(FindNamed<FrameworkElement>(root, "UpgradeSteps") != null, "下载中：没有四步");
                    break;
                case DeviceUpdateStage.Restarting:
                    Expect(Shows(L.T("upgrade.installingTo", v) + " · " + info.Text), "正在重启：没有显示服务器报的文字");
                    Expect(FindNamed<FrameworkElement>(root, "UpgradeProgressBar") == null, "正在重启：不应有下载进度条");
                    break;
                case DeviceUpdateStage.Done:
                    Expect(Shows(L.T("upgrade.done", v)), "已完成：没有「已升级到」");
                    break;
                default:
                    Expect(Shows(L.T("upgrade.failed", stalled)), "失败：没有「升级失败：原因」");
                    Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.retry")) is { IsEnabled: true }, "失败：没有可用的「重试」");
                    break;
            }
            if (running)
                Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.running")) is { IsEnabled: false } && ButtonIn(root, "UpgradeCard", L.T("upgrade.action")) == null,
                    $"{caseName}：别处发起的升级进行中时按钮应不可用");
        }

        // 本机这一轮还在进行中时，服务器报的上一轮结果（失败）不盖住本机的进度
        var hold = new SemaphoreSlim(0);
        mock.UpgradeSteps = hold;
        up.Start("dev-build");
        Expect(up.Shown(Dev("dev-build")) is { Running: true }, "本机这一轮进行中时应照本机的显示（服务器的是上一轮的失败）");
        Expect(!up.CanStart(Dev("dev-build")), "本机这一轮进行中时按钮应不可用");
        Wait("本机这一轮开始", () => up.Of("dev-build") is { Phase: UpgradePhase.Started });
        hold.Release();
        hold.Release();
        Wait("本机这一轮结束", () => up.Of("dev-build") is { Running: false });
        mock.UpgradeSteps = null;
        // 收起：本机的与服务器的结果一起收起，卡片不再显示
        up.Dismiss("dev-build");
        Settle(root, WindowSize);
        Expect(up.Shown(Dev("dev-build")) == null, "收起后服务器报的结果不应再显示");
        Expect(ButtonIn(root, "UpgradeCard", L.T("upgrade.action")) is { IsEnabled: true }, "收起后应只剩可用的「检查更新」");
        mock.SetUpdateState("dev-build", null);
        Wait("清掉服务器升级状态", () => app.Device("dev-build")?.UpdateState == null);
        ClearToast(app);
        app.Selection = null;
        app.Nav.Notify();
    }

    /// <summary>
    /// 设置 → 账号 → 两步验证（一个账号多个验证器，模拟内核验证码 123456 算对）：已开启有 2 个验证器、添加面板（含已有验证器的验证码不对）、
    /// 删除确认（普通 / 最后一个）、关闭确认、未开启、第一次开启的添加面板、读列表失败。
    /// 核对：打开页面就读列表、状态文字与条数、验证码不对时只清空对应一栏、添加 / 删除 / 关闭 / 开启后的列表、提示与用户状态、改密码一节的验证码行跟着显示 / 隐藏。
    /// </summary>
    private static void RenderTotp(AppModel app, FrameworkElement root, string prefix, bool zh)
    {
        void Expect(bool ok, string what) { if (!ok) Problems.Add("两步验证：" + what); }
        if (app.Client is not MockClient mock)
        {
            Problems.Add("两步验证：不是模拟内核");
            return;
        }
        T? Find<T>(string name) where T : FrameworkElement
        {
            Settle(root, WindowSize);
            return FindNamed<T>(root, name);
        }
        List<string> TextOf(string name) => Find<FrameworkElement>(name) is { } e ? AllText(e) : new List<string>();
        List<string> Section() => TextOf("TotpSection");
        void Click(string scope, string label)
        {
            Settle(root, WindowSize);
            if (ButtonIn(root, scope, label) is { IsEnabled: true } b) b.PerformClick();
            else Problems.Add($"两步验证：{scope} 里找不到可点的「{label}」");
        }
        void ClickNamed(string name)
        {
            if (Find<Btn>(name) is { IsEnabled: true } b) b.PerformClick();
            else Problems.Add("两步验证：找不到可点的 " + name);
        }
        void Type(string name, string text)
        {
            if (Find<Field>(name) is { } f) f.Text = text;
            else Problems.Add("两步验证：找不到输入框 " + name);
        }
        string FieldText(string name) => Find<Field>(name)?.Text ?? "(无)";
        string Count(int n) => n == 1 ? L.T("account.totp.onCount.one") : L.T("account.totp.onCount", n);
        bool CodeRowShown() => Find<FrameworkElement>("PasswordTotpRow") is { Visibility: Visibility.Visible };
        void Scroll() => ScrollPage(root, "AccountPage", "TotpSection", "两步验证");
        string? Toast() => app.CurrentToast?.Text;

        // 1. 打开账号页即读列表：已开启、2 个示例验证器；改密码一节要两步验证码
        app.SettingsPage = SettingsPage.Account;
        app.SelectHome(NavSection.Settings);
        Wait("两步验证：读列表", () => Section().Contains(Count(2)));
        // 「还没用来登录过」和添加日期在同一行里，按包含查
        Expect(Section().Contains("iPhone") && Section().Any(t => t.Contains(L.T("account.totp.neverUsed"))), "列表里没有示例验证器：" + string.Join(" / ", Section()));
        Expect(CodeRowShown(), "开着两步验证时改密码一节没有验证码一行");
        Scroll();
        Capture($"{prefix}-86a-settings-totp-list", root);

        // 2. 添加面板：已有验证器的验证码不对 → 提示并只清空那一栏；新验证码不对 → 只清空新验证码；都对 → 已添加、3 个
        Click("TotpSection", L.T("account.totp.add"));
        Wait("两步验证：添加面板", () => Find<Field>("TotpCurrentCode") != null);
        Expect(Find<FrameworkElement>("TotpSecret") != null, "添加面板没有密钥");
        Type("TotpName", "iPad");
        Type("TotpNewCode", "123456");
        Type("TotpCurrentCode", "123456");
        Scroll();
        Capture($"{prefix}-86b-settings-totp-add", root);
        Type("TotpCurrentCode", "000000");
        Click("TotpSection", L.T("account.totp.finishAdd"));
        Wait("两步验证：已有验证器的验证码不对", () => FieldText("TotpCurrentCode") == "");
        Expect(FieldText("TotpNewCode") == "123456", "已有验证器的验证码不对时不该清空新验证码");
        Expect(Section().Contains(L.T("account.totp.err.totp_current_invalid")), "没提示已有验证器的验证码不对");
        Capture($"{prefix}-86c-settings-totp-add-error", root);
        Type("TotpCurrentCode", "123456");
        Type("TotpNewCode", "111111");
        Click("TotpSection", L.T("account.totp.finishAdd"));
        Wait("两步验证：新验证码不对", () => FieldText("TotpNewCode") == "");
        Expect(FieldText("TotpCurrentCode") == "123456" && FieldText("TotpName") == "iPad", "新验证码不对时不该清空别的栏");
        Expect(Section().Contains(L.T("account.totp.err.totp_invalid")), "没提示新验证码不对");
        Type("TotpNewCode", "123456");
        Click("TotpSection", L.T("account.totp.finishAdd"));
        Wait("两步验证：添加后 3 个", () => Section().Contains(Count(3)));
        Expect(Section().Contains("iPad") && Find<Field>("TotpNewCode") == null, "添加后列表里没有新验证器或面板没收起");
        Expect(Toast() == L.T("account.totp.added"), "添加后没有提示「已添加验证器」：" + Toast());
        ClearToast(app);

        // 3. 删除确认：验证码对 → 删掉、回到 2 个
        ClickNamed("TotpRemove3");
        Wait("两步验证：删除确认", () => Find<FrameworkElement>("TotpRemoveCard") != null);
        Expect(TextOf("TotpRemoveCard").Contains(L.T("account.totp.removeTitle", "iPad")) && TextOf("TotpRemoveCard").Contains(L.T("account.totp.removeMessage")), "删除确认的文案不对");
        Type("TotpRemoveCardCode", "123456");
        Capture($"{prefix}-86d-settings-totp-remove", root);
        Click("TotpRemoveCard", L.T("common.delete"));
        Wait("两步验证：删除后 2 个", () => app.Modal == null && Section().Contains(Count(2)));
        Expect(Toast() == L.T("account.totp.removed"), "删除后没有提示「已删除验证器」：" + Toast());
        ClearToast(app);

        // 4. 关闭两步验证（次要位置）：验证码不对 → 提示并清空；对 → 未开启，改密码一节不再要验证码
        Click("TotpSection", L.T("account.totp.turnOff"));
        Wait("两步验证：关闭确认", () => Find<FrameworkElement>("TotpDisableCard") != null);
        Type("TotpDisableCardCode", "654321");
        Click("TotpDisableCard", L.T("account.totp.turnOff"));
        Wait("两步验证：关闭时验证码不对", () => FieldText("TotpDisableCardCode") == "");
        Expect(TextOf("TotpDisableCard").Contains(L.T("account.totp.err.totp_invalid")) && app.Modal != null, "关闭时验证码不对没有提示");
        Capture($"{prefix}-86e-settings-totp-disable", root);
        Type("TotpDisableCardCode", "123456");
        Click("TotpDisableCard", L.T("account.totp.turnOff"));
        Wait("两步验证：已关闭", () => app.Modal == null && Section().Contains(L.T("account.totp.off")));
        Expect(app.Client.CurrentUser()?.TotpEnabled == false && app.User?.TotpEnabled == false, "关闭后用户仍显示开启");
        Expect(!CodeRowShown(), "关闭后改密码一节还要验证码");
        ClearToast(app);
        Scroll();
        Capture($"{prefix}-86f-settings-totp-off", root);

        // 5. 第一次开启：没有「已有验证器的验证码」；完成后已开启、1 个验证器
        Click("TotpSection", L.T("account.totp.turnOn"));
        Wait("两步验证：开启面板", () => Find<Field>("TotpNewCode") != null);
        Expect(Find<Field>("TotpCurrentCode") == null, "第一次开启不该要已有验证器的验证码");
        Type("TotpName", zh ? "我的手机" : "My phone");
        Type("TotpNewCode", "123456");
        Scroll();
        Capture($"{prefix}-86g-settings-totp-enable", root);
        Click("TotpSection", L.T("account.totp.finishAdd"));
        Wait("两步验证：开启后 1 个", () => Section().Contains(Count(1)));
        Expect(Toast() == L.T("account.totp.enabled") && app.User?.TotpEnabled == true, "开启后提示或用户状态不对：" + Toast());
        ClearToast(app);

        // 6. 删除最后一个：提示会关闭两步验证（这里只看文案，取消）
        ClickNamed("TotpRemove4");
        Wait("两步验证：删除最后一个", () => Find<FrameworkElement>("TotpRemoveCard") != null);
        Expect(TextOf("TotpRemoveCard").Contains(L.T("account.totp.removeLastMessage")), "删除最后一个时没有说明会关闭两步验证");
        Capture($"{prefix}-86h-settings-totp-remove-last", root);
        app.CloseModal(true);

        // 7. 读列表失败：本节显示错误 + 重试（不整页报错）；重试成功后恢复
        mock.TotpListFails = true;
        app.SettingsPage = SettingsPage.Appearance;
        app.Nav.Notify();
        Settle(root, WindowSize);
        app.SettingsPage = SettingsPage.Account;
        app.Nav.Notify();
        var failed = L.T("account.totp.loadFailed", "");
        Wait("两步验证：读列表失败", () => Section().Any(t => t.StartsWith(failed, StringComparison.Ordinal)));
        Expect(AllText(root).Contains(L.T("account.changePassword")), "读列表失败时整页没了");
        Scroll();
        Capture($"{prefix}-86i-settings-totp-load-failed", root);
        mock.TotpListFails = false;
        Click("TotpSection", L.T("common.retry"));
        Wait("两步验证：重试后恢复", () => Section().Contains(Count(1)) && !Section().Any(t => t.StartsWith(failed, StringComparison.Ordinal)));
    }

    /// <summary>按名字找到一块界面，再在里面找文字为 label 的按钮</summary>
    private static Btn? ButtonIn(FrameworkElement root, string name, string label)
    {
        if (FindNamed<FrameworkElement>(root, name) is not { } scope) return null;
        Btn? hit = null;
        void Walk(DependencyObject d)
        {
            if (hit != null) return;
            if (d is Btn b && AllText(b).Contains(label))
            {
                hit = b;
                return;
            }
            var n = VisualTreeHelper.GetChildrenCount(d);
            for (var i = 0; i < n; i++) Walk(VisualTreeHelper.GetChild(d, i));
        }
        Walk(scope);
        return hit;
    }

    /// <summary>全部矢量图标一览（核对图标画得对不对）</summary>
    private static void IconSheet()
    {
        var names = Icons.AllNames.Distinct().OrderBy(n => n, StringComparer.Ordinal).ToList();
        var wrap = new WrapPanel { Width = 1000, Margin = new Thickness(16) };
        foreach (var n in names)
            wrap.Children.Add(new Border
            {
                Width = 118, Height = 72, Margin = new Thickness(4), Background = Th.Card, BorderBrush = Th.Border, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(8),
                Child = K.Center(K.Col(6, K.Center(K.Icon(n, 22, Th.Text)), K.Center(K.Text(n, 11, Th.Secondary)))),
            });
        var root = new Border { Background = Th.Content, Child = wrap };
        var rows = (names.Count + 7) / 8;
        Capture("99-icons", root, new Size(1032, rows * 80 + 40));
    }
}
