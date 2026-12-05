using LemonGalaxy.Ipc;

namespace LemonGalaxy.UI;

/// <summary>「本机被控」分区的四个子页（与 Mac 主控端相同）</summary>
internal enum LocalPage { Overview, Accounts, Assist, Events }

/// <summary>
/// 「本机被控」分区的数据：经本机控制接口（命名管道，docs/spec.md 3.0.2）连同机的被控服务 LemonGalaxyWorker，
/// 读状态、账号、设置、操作日志，做断开、协助、改权限等操作。服务装没装、开启 / 启动服务由 <see cref="WorkerServiceModel"/> 负责。
/// 改配置的请求服务回「要管理员授权」时弹 UAC（以管理员身份运行本程序 --elevate 把一次性钥匙交给服务），授权后重试一次；
/// 授权几分钟内有效，期间不再问。
/// </summary>
internal sealed class LocalHostModel
{
    private readonly AppModel app;
    private ControlClient? client;
    public readonly Observable Changed = new();

    /// <summary>最近一次状态；没连上服务时为 null</summary>
    public Ipc.Status? Status;
    public List<Account> Accounts = new();
    public WorkerSettings? Worker;
    public List<LogEntry> Events = new();
    /// <summary>session_id → AI 正在做什么</summary>
    public readonly Dictionary<string, string> AiActivity = new();
    /// <summary>别人请求临时协助，等本机允许 / 拒绝</summary>
    public (long Id, string User, string Device)? PendingRequest;
    public string EventFilter = "all";
    public string CustomCode = "";
    /// <summary>无头兜底屏：选了「自定义」还没应用时为 "custom"（输入框里的值），其余时候跟服务的设置走</summary>
    public string? HeadlessPick;
    public string HeadlessWidth = "", HeadlessHeight = "", HeadlessRefresh = "";
    public bool HeadlessInvalid;
    /// <summary>正在等 UAC 授权（开关显示转圈）</summary>
    public bool Busy;

    private (long rev, bool view, int accounts, int relogin)? lastSig;
    private bool eventsQueued;

    public LocalHostModel(AppModel app)
    {
        this.app = app;
        if (app.SelfTest) return;
        client = new ControlClient();
        client.Connected += OnConnected;
        client.Disconnected += OnDisconnected;
        client.EventReceived += OnEvent;
        client.Start();
    }

    public bool Connected => Status != null;
    public Rights Rights => Status?.Rights ?? new Rights(false, false, ManageRight.Denied);
    public bool RemoteEnabled => Status?.RemoteEnabled ?? false;
    public bool AiActive => Status?.AiActive ?? false;
    public List<Ipc.Session> Sessions => Status?.Sessions ?? new List<Ipc.Session>();

    /// <summary>概览「登录账号」：被控服务里的第一个账号</summary>
    public string AccountName => Accounts.FirstOrDefault()?.Username ?? "—";

    public List<LogEntry> FilteredEvents => EventFilter switch
    {
        "ai" => Events.Where(e => e.Ai).ToList(),
        "warning" => Events.Where(e => e.Warning).ToList(),
        "connect" => Events.Where(e => e.Kind is "connect" or "disconnect" or "reject").ToList(),
        "all" => Events,
        _ => Events.Where(e => e.Kind == EventFilter).ToList(),
    };

    // ---------------- 连接 ----------------

    private void OnConnected() => Ui.Run(async () =>
    {
        if (client == null) return;
        await client.Call(Req.Hello(L.Pack.CoreLocale));
        var r = await client.Call(Req.Status());
        if (r.Type == "status" && r.J.O("status") is { } s) SetStatus(Ipc.Status.From(s));
    });

    private void OnDisconnected()
    {
        Status = null;
        lastSig = null;
        PendingRequest = null;
        AiActivity.Clear();
        Changed.Notify();
    }

    private void SetStatus(Ipc.Status s)
    {
        Status = s;
        foreach (var id in AiActivity.Keys.Where(id => s.Sessions.All(x => x.Id != id)).ToList()) AiActivity.Remove(id);
        // 配置被改过（这里、被控端界面或命令行）、权限、账号数变了：重新读账号与设置
        var sig = (s.ConfigRev, s.Rights.ViewConfig, s.AccountCount, s.NeedsRelogin);
        if (lastSig != sig)
        {
            lastSig = sig;
            ReloadConfig();
        }
        ReloadEvents();
        Changed.Notify();
    }

    private void OnEvent(J ev)
    {
        switch (ev.S("type"))
        {
            case "status":
                if (ev.O("status") is { } s) SetStatus(Ipc.Status.From(s));
                break;
            case "session_started":
            case "session_ended":
                ReloadEvents();
                break;
            case "ai_activity":
                AiActivity[ev.S("session_id")] = ev.S("description");
                Changed.Notify();
                break;
            case "assist_request":
                PendingRequest = (ev.L("request_id"), ev.S("from_user"), ev.S("from_device"));
                app.Section = NavSection.Local;
                app.LocalPage = LocalPage.Assist;
                app.ActiveTabId = null;
                app.Nav.Notify();
                if (System.Windows.Application.Current?.MainWindow is MainWindow w) w.ShowFromTray();
                Changed.Notify();
                break;
            case "assist_request_closed":
                if (PendingRequest?.Id == ev.L("request_id")) PendingRequest = null;
                Changed.Notify();
                break;
            case "assist_ended":
                PendingRequest = null;
                Changed.Notify();
                break;
        }
    }

    /// <summary>进入分区时刷新一次（状态靠服务推送，账号、日志靠这里与状态变化）</summary>
    public void Refresh()
    {
        if (client == null || Status == null) return;
        ReloadConfig();
        ReloadEvents();
    }

    private void ReloadConfig()
    {
        if (client == null) return;
        if (Status?.Rights.ViewConfig != true)
        {
            Accounts = new();
            Worker = null;
            return;
        }
        Ui.Run(async () =>
        {
            var r = await client.Call(Req.Accounts());
            if (r.Type == "accounts") Accounts = r.J.A("accounts").Select(Account.From).ToList();
            var w = await client.Call(Req.Settings());
            if (w.Type == "settings" && w.J.O("settings") is { } s) Worker = WorkerSettings.From(s);
            Changed.Notify();
        });
    }

    /// <summary>重读操作日志（状态推送很密时合并成一次）</summary>
    private void ReloadEvents()
    {
        if (client == null || Status?.Rights.ViewConfig != true || eventsQueued) return;
        eventsQueued = true;
        Ui.After(300, () => Ui.Run(async () =>
        {
            eventsQueued = false;
            var r = await client.Call(Req.Events(200));
            if (r.Type != "events") return;
            // 服务按时间先后给；界面新的在上
            Events = r.J.A("events").Select(LogEntry.From).OrderByDescending(e => e.At).ToList();
            Changed.Notify();
        }));
    }

    // ---------------- 请求 ----------------

    /// <summary>发请求；服务要管理员授权时弹 UAC，授权后重试一次</summary>
    private async Task<Response> Call(Dictionary<string, object?> req)
    {
        if (client == null) return ControlClient.Gone();
        var r = await client.Call(req);
        if (r.Ok || r.Code != ErrorCode.ElevationRequired) return r;
        Busy = true;
        Changed.Notify();
        try
        {
            var a = await Elevation.Authorize(client);
            if (!a.Ok) return Response.Error(ErrorCode.AuthFailed, a.Cancelled ? L.T("common.cancelled") : L.T("local.uacFailed", a.Error ?? ""));
        }
        finally
        {
            Busy = false;
            Changed.Notify();
        }
        return await client.Call(req);
    }

    /// <summary>发请求，失败时提示；成功返回 true</summary>
    private async Task<bool> Do(Dictionary<string, object?> req)
    {
        var r = await Call(req);
        if (!r.Ok && !string.IsNullOrEmpty(r.Message)) app.ShowToast(r.Message, true);
        return r.Ok;
    }

    private void Run(Dictionary<string, object?> req, Action? ok = null) => Ui.Run(async () =>
    {
        if (await Do(req)) ok?.Invoke();
        Changed.Notify();
    });

    public void SetRemoteEnabled(bool on) => Run(Req.SetRemoteEnabled(on));

    public void DisconnectAll() => Run(Req.DisconnectAll(), () => AiActivity.Clear());

    public void StopAi() => Run(Req.StopAi(), () => AiActivity.Clear());

    public void SetLockOnEnd(bool on) => Run(Req.SetLockOnEnd(on), ReloadConfig);

    /// <summary>无头兜底屏："" = 默认，"off" = 关闭，"宽x高@刷新率" = 自定义</summary>
    public void SetHeadlessDisplay(string value) => Run(Req.SetHeadlessDisplay(value), ReloadConfig);

    public void StartAssist() => Run(Req.AssistStart(null));

    public void StopAssist() => Run(Req.AssistStop(), () => PendingRequest = null);

    /// <summary>换一个验证码（同时取消固定的自定义验证码，与 Mac 相同）</summary>
    public void RefreshCode() => Run(Req.SetAssistCode(null));

    public void ApplyCustomCode()
    {
        var c = CustomCode.Trim();
        if (c.Length is < 8 or > 16) return;
        Run(Req.SetAssistCode(c), () => CustomCode = "");
    }

    public void Respond(bool allow)
    {
        if (PendingRequest is not { } r) return;
        PendingRequest = null;
        Changed.Notify();
        Run(Req.AssistAnswer(r.Id, allow));
    }

    /// <summary>改一个账号的权限；改成 SYSTEM 时服务要求再确认一次。不管成没成都重读一次，开关回到服务里的实际值</summary>
    public void UpdatePolicy(Account a, Func<Policy, Policy> change) => SavePolicy(a.UserId, change(a.Policy), false);

    private void SavePolicy(long userId, Policy p, bool confirmRoot) => Ui.Run(async () =>
    {
        var r = await Call(Req.SetPolicy(userId, p, confirmRoot));
        if (!r.Ok && r.Code == ErrorCode.ConfirmRoot && !confirmRoot)
            app.Confirm(L.T("local.rootTitle"), r.Message, L.T("local.rootConfirm"), () => SavePolicy(userId, p, true));
        else if (!r.Ok && !string.IsNullOrEmpty(r.Message)) app.ShowToast(r.Message, true);
        ReloadConfig();
        Changed.Notify();
    });

    // ---------------- selftest ----------------

    /// <summary>selftest 用：显示一组固定的数据</summary>
    public void Fake(bool remoteEnabled = true, bool sessions = false, bool assist = false, bool request = false)
    {
        var t0 = Clock.NowMs;
        Status = new Ipc.Status
        {
            Version = AppInfo.Version, Hostname = "VRTALK", Online = true, RemoteEnabled = remoteEnabled, AccountCount = 1,
            Rights = new Rights(true, true, ManageRight.Elevate),
            Sessions = sessions
                ? new List<Ipc.Session> { new("s1", "柠檬（liuri）", "MacBook Pro", "control", "relay_udp", t0 - 12 * 60_000, true, false, true) }
                : new List<Ipc.Session>(),
            Assist = assist ? new Ipc.AssistInfo(true, "482913057", "K7MPQ2XD") : null,
        };
        AiActivity.Clear();
        if (sessions) AiActivity["s1"] = "点击「开始」菜单";
        PendingRequest = request ? (1, "王工（wang）", "ThinkPad-X1") : null;
        Accounts = new List<Account>
        {
            new(1, "liuri", "柠檬", true, t0, new Policy(@"VRTALK\liuri", true, true, true, true, true, false, "confirm_all", true)),
        };
        Worker = new WorkerSettings { LockOnEnd = false, HeadlessDisplay = new DisplayMode(1920, 1080, 60) };
        Events = new List<LogEntry>
        {
            new(t0 - 60_000, "s1", "柠檬（liuri）", "connect", "柠檬（liuri）连接（Control）", false),
            new(t0 - 50_000, "s1", "柠檬（liuri）", "display", "查看屏幕 1", false),
            new(t0 - 40_000, "s1", "柠檬（liuri）", "terminal", "打开终端", false),
            new(t0 - 30_000, "s1", "柠檬（liuri）", "ai", "点击「开始」菜单", true),
            new(t0 - 20_000, "", "unknown", "reject", "设备 ab12… 被拒绝：没有权限", false),
        };
        Changed.Notify();
    }
}
