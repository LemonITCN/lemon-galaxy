namespace LemonGalaxy.UI;

internal enum UpgradePhase { Requesting, Started, Offline, Done, Failed }

/// <summary>一台被控端的远程升级进度（界面线程读写）</summary>
internal sealed class UpgradeProgress
{
    public UpgradePhase Phase = UpgradePhase.Requesting;
    /// <summary>点击时对方的版本</summary>
    public string FromVersion = "";
    /// <summary>要升级到的版本：点击时取设备列表里的新版本，对方开始升级后以它报的为准</summary>
    public string Target = "";
    /// <summary>结束后对方现在的版本</summary>
    public string? Version;
    public string? Error;
    /// <summary>对方查了一遍已是最新（没开始升级就结束）</summary>
    public bool AlreadyLatest;
    /// <summary>对方报的进度（「正在下载 3.2 / 8.0 MB（40%，85 KB/s）」「正在安装」）；对方断开后清掉</summary>
    public string? Detail;
    /// <summary>结束（完成 / 已是最新）的时刻：完成只显示 <see cref="UpgradeHub.DoneVisibleFor"/>，之后不再显示</summary>
    public DateTime FinishedAt;

    public bool Running => Phase is UpgradePhase.Requesting or UpgradePhase.Started or UpgradePhase.Offline;
}

internal enum ShownPhase { Requesting, Running, Restarting, Done, Latest, Failed }

/// <summary>
/// 界面显示的升级状态：被控端经服务器报的（DeviceInfo.UpdateState，谁发起的都有，关掉页面、重开程序都还在）优先，
/// 其次是本机发起后自己跟踪的（老服务器 / 老被控端没有服务器状态时就靠它）。设备列表的小标记与详情里的升级卡片都按它画。
/// </summary>
internal sealed class ShownUpgrade
{
    public ShownPhase Phase;
    /// <summary>要升级到 / 已升级到的版本（可能为空）</summary>
    public string Target = "";
    /// <summary>进度那一行（下载多少、速度、约剩多久，已按界面语言）；没有时界面按阶段给一句说明</summary>
    public string? Detail;
    /// <summary>失败原因</summary>
    public string? Error;
    /// <summary>当前在第几步：0 下载、1 安装、2 重启、3 以新版本上线</summary>
    public int Step;
    /// <summary>下载进度 0..1（服务器报的下载中且知道总大小时才有）</summary>
    public double? Fraction;
    /// <summary>下载百分比（同上）</summary>
    public int? Percent;
    /// <summary>服务器报的原始状态（来自本机跟踪时为空）</summary>
    public DeviceUpdateInfo? Server;

    public bool Running => Phase is ShownPhase.Requesting or ShownPhase.Running or ShownPhase.Restarting;
}

/// <summary>
/// 设备详情里的「升级被控端」（docs/auto-update.md）：点了直接调内核，不再确认；内核经服务器转给对方（老服务器退回端到端），
/// 对方自己下载、替换、重启，内核等它以新版本重新上线。
/// 本机发起的进度按设备记在这里，离开详情再回来还在；结束后刷新设备列表，不在看这台设备的详情时再弹一条提示。
/// 显示时以服务器报的状态为先（<see cref="Shown"/>）：别处发起的、被控端自己定时更新的升级也能看到，进行中时按钮一律不可用。
/// 状态变化通知 app.Data（设备列表、概览、详情都订阅了它；服务器推来新状态时内核回调设备列表变化，同样经它）。
/// </summary>
internal sealed class UpgradeHub
{
    private readonly AppModel app;
    private readonly Dictionary<string, UpgradeProgress> items = new();
    /// <summary>收起过的服务器结果（完成 / 失败）：设备 → 那条状态的更新时间，同一条不再显示</summary>
    private readonly Dictionary<string, long> dismissed = new();

    public UpgradeHub(AppModel app) { this.app = app; }

    /// <summary>
    /// 本机跟踪的完成（已升级 / 已是最新）只显示这么久，到时自动收起、刷新界面（失败不限时，等用户收起或重试）。
    /// 和服务器一致：服务器只保留完成状态 1 分钟，内核也只给界面 60 秒。selftest 会临时改短。
    /// </summary>
    public static TimeSpan DoneVisibleFor = TimeSpan.FromSeconds(60);

    /// <summary>
    /// 能远程升级的设备：被控端（worker），或 macOS 客户端（自带本机被控）；不含本机与手机。
    /// Windows 客户端不算：它的被控由同一台机器上的被控端系统服务负责，那个服务作为单独的被控端出现在列表里。
    /// </summary>
    public static bool Upgradable(DeviceInfo d) => !d.IsSelf && (d.Kind == DeviceKind.Worker || (d.Kind == DeviceKind.Control && d.Platform == Platform.Macos));

    /// <summary>服务器上有比它新的版本：设备列表标「可升级」，详情里显示「升级被控端」</summary>
    public static bool HasUpdate(DeviceInfo d) => Upgradable(d) && d.UpdateVersion.Length > 0;

    /// <summary>本机发起后自己跟踪的进度</summary>
    public UpgradeProgress? Of(string deviceId) => items.TryGetValue(deviceId, out var p) ? p : null;

    /// <summary>升级进行中（不管谁发起的）</summary>
    public bool IsRunning(string deviceId) => app.Device(deviceId) is { } d ? Shown(d)?.Running == true : Of(deviceId)?.Running == true;

    /// <summary>现在能不能点「检查更新」：能远程升级、在线、没有正在进行的升级（不管谁发起的）</summary>
    public bool CanStart(DeviceInfo d) => app.LoggedIn && Upgradable(d) && d.Online && Shown(d)?.Running != true;

    /// <summary>
    /// 显示的升级状态：服务器报的检查 / 下载 / 安装 = 进行中，正在重启 = 正在重启；
    /// 完成 / 失败时本机这一轮还在进行中就照本机的（服务器的是上一轮的结果），否则显示已升级到 x / 失败（原因 = error，空时用 text）。
    /// 没有服务器状态（老服务器）或服务器的结果已收起时用本机跟踪的。
    /// </summary>
    public ShownUpgrade? Shown(DeviceInfo d)
    {
        var local = Of(d.Id);
        // 本机的完成过了时限就不再显示（定时器到时会把它删掉并刷新，这里防定时器还没跑到）
        if (local is { Phase: UpgradePhase.Done } && DateTime.UtcNow - local.FinishedAt >= DoneVisibleFor) local = null;
        if (d.UpdateState is { } s && !Dismissed(d.Id, s))
        {
            // 服务器还没查到目标版本（刚开始检查）时，本机这一轮知道要升到哪个版本
            var target = s.Version.Length > 0 ? s.Version : local is { Running: true } ? local.Target : "";
            switch (s.Stage)
            {
                case DeviceUpdateStage.Checking or DeviceUpdateStage.Downloading or DeviceUpdateStage.Installing:
                    var downloading = s.Stage == DeviceUpdateStage.Downloading && s.Total > 0;
                    return new ShownUpgrade
                    {
                        Phase = ShownPhase.Running, Target = target, Server = s,
                        Detail = ServerDetail(s) ?? (local is { Running: true } ? local.Detail : null),
                        Step = s.Stage == DeviceUpdateStage.Installing ? 1 : 0,
                        Fraction = downloading ? (double)Math.Min(s.Done, s.Total) / s.Total : null,
                        Percent = downloading ? (int)Math.Min(100UL, s.Done * 100 / s.Total) : null,
                    };
                case DeviceUpdateStage.Restarting:
                    return new ShownUpgrade { Phase = ShownPhase.Restarting, Target = target, Server = s, Detail = s.Text.Length > 0 ? s.Text : null, Step = 2 };
                default:
                    if (local is { Running: true }) break;
                    return s.Stage == DeviceUpdateStage.Done
                        ? new ShownUpgrade { Phase = ShownPhase.Done, Target = s.Version.Length > 0 ? s.Version : d.AppVersion, Server = s, Step = 4 }
                        : new ShownUpgrade { Phase = ShownPhase.Failed, Target = target, Server = s, Error = s.Error.Length > 0 ? s.Error : s.Text };
            }
        }
        if (local == null) return null;
        return local.Phase switch
        {
            UpgradePhase.Requesting => new ShownUpgrade { Phase = ShownPhase.Requesting, Target = local.Target },
            UpgradePhase.Started => new ShownUpgrade { Phase = ShownPhase.Running, Target = local.Target, Detail = local.Detail },
            UpgradePhase.Offline => new ShownUpgrade { Phase = ShownPhase.Restarting, Target = local.Target, Step = 2 },
            UpgradePhase.Done when local.AlreadyLatest => new ShownUpgrade { Phase = ShownPhase.Latest, Target = local.Version ?? local.FromVersion },
            UpgradePhase.Done => new ShownUpgrade { Phase = ShownPhase.Done, Target = local.Version ?? local.Target, Step = 4 },
            _ => new ShownUpgrade { Phase = ShownPhase.Failed, Target = local.Target, Error = local.Error },
        };
    }

    /// <summary>服务器报的进度那一行，约剩多久时加上剩余时间</summary>
    private static string? ServerDetail(DeviceUpdateInfo s)
    {
        if (s.Text.Length == 0) return null;
        return s.EtaSecs > 0 ? s.Text + " · " + L.T("upgrade.eta", EtaText(s.EtaSecs)) : s.Text;
    }

    /// <summary>剩余时间：一分钟以内按秒，再长按分钟（进一）</summary>
    public static string EtaText(uint secs) => secs < 60 ? L.T("upgrade.eta.seconds", secs) : L.T("upgrade.eta.minutes", (secs + 59) / 60);

    private bool Dismissed(string id, DeviceUpdateInfo s)
        => s.Stage is DeviceUpdateStage.Done or DeviceUpdateStage.Failed && dismissed.TryGetValue(id, out var at) && s.UpdatedAtMs <= at;

    public void Start(string deviceId)
    {
        if (app.Device(deviceId) is not { } d || !CanStart(d)) return;
        var p = new UpgradeProgress { FromVersion = d.AppVersion, Target = d.UpdateVersion };
        items[deviceId] = p;
        app.Data.Notify();
        try { app.Client.UpgradeDevice(deviceId, new Listener(this, deviceId, p)); }
        catch (Exception e) { Finish(deviceId, p, null, Fmt.Error(e)); }
    }

    /// <summary>收起已结束的结果（本机跟踪的与服务器报的都收起；服务器之后报来新的一轮照常显示）</summary>
    public void Dismiss(string deviceId)
    {
        var shown = app.Device(deviceId) is { } d ? Shown(d) : null;
        if (shown?.Running == true) return;
        var changed = false;
        if (Of(deviceId) is { Running: false })
        {
            items.Remove(deviceId);
            changed = true;
        }
        if (shown?.Server is { Stage: DeviceUpdateStage.Done or DeviceUpdateStage.Failed } s)
        {
            dismissed[deviceId] = s.UpdatedAtMs;
            changed = true;
        }
        if (changed) app.Data.Notify();
    }

    /// <summary>退出登录：丢掉所有进度（之后到来的回调不再理会）</summary>
    public void Clear()
    {
        items.Clear();
        dismissed.Clear();
    }

    private bool Current(string id, UpgradeProgress p) => items.TryGetValue(id, out var cur) && ReferenceEquals(cur, p) && p.Running;

    private void Started(string id, UpgradeProgress p, string version)
    {
        if (!Current(id, p)) return;
        p.Phase = UpgradePhase.Started;
        if (version.Length > 0) p.Target = version;
        app.Data.Notify();
    }

    private void Progressed(string id, UpgradeProgress p, string text)
    {
        if (!Current(id, p) || p.Phase != UpgradePhase.Started || p.Detail == text) return;
        p.Detail = text;
        app.Data.Notify();
    }

    private void Offline(string id, UpgradeProgress p)
    {
        if (!Current(id, p)) return;
        p.Phase = UpgradePhase.Offline;
        p.Detail = null;
        app.Data.Notify();
    }

    private void Finish(string id, UpgradeProgress p, string? version, string? error)
    {
        if (!Current(id, p)) return;
        var name = app.DeviceName(id);
        string toast;
        if (!string.IsNullOrEmpty(error))
        {
            p.Phase = UpgradePhase.Failed;
            p.Error = error;
            toast = L.T("upgrade.toast.failed", name, error!);
        }
        else
        {
            p.AlreadyLatest = p.Phase == UpgradePhase.Requesting;
            p.Phase = UpgradePhase.Done;
            p.Version = string.IsNullOrEmpty(version) ? (p.AlreadyLatest ? p.FromVersion : p.Target) : version;
            p.FinishedAt = DateTime.UtcNow;
            toast = p.AlreadyLatest ? L.T("upgrade.toast.latest", name) : L.T("upgrade.toast.done", name, p.Version!);
            // 完成只显示一分钟：到时删掉这条并刷新列表与详情（期间又开始了新一轮、已收起的不动）
            Ui.After((int)Math.Ceiling(DoneVisibleFor.TotalMilliseconds), () => Expire(id, p));
        }
        app.Data.Notify();
        // 正在看这台设备的详情时结果已经就地显示，不再弹提示
        var viewing = app.Section == NavSection.Hosts && app.ActiveTabId == null && app.Selection == "dev:" + id;
        if (!viewing) app.ShowToast(toast, p.Phase == UpgradePhase.Failed);
        // 版本号、「可升级」标记跟着刷新
        Ui.Run(async () =>
        {
            try { await app.Client.RefreshDevices(); }
            catch (Exception e) { Log.Info("升级后刷新设备列表失败：" + Fmt.Error(e)); }
        });
    }

    private void Expire(string id, UpgradeProgress p)
    {
        if (!items.TryGetValue(id, out var cur) || !ReferenceEquals(cur, p) || p.Phase != UpgradePhase.Done) return;
        items.Remove(id);
        app.Data.Notify();
    }

    /// <summary>内核线程回调，回界面线程再改状态</summary>
    private sealed class Listener : UpgradeListener
    {
        private readonly UpgradeHub hub;
        private readonly string id;
        private readonly UpgradeProgress p;
        public Listener(UpgradeHub hub, string id, UpgradeProgress p) { this.hub = hub; this.id = id; this.p = p; }
        public void OnStarted(string version) => Ui.Post(() => hub.Started(id, p, version));
        public void OnProgress(string text) => Ui.Post(() => hub.Progressed(id, p, text));
        public void OnOffline() => Ui.Post(() => hub.Offline(id, p));
        public void OnFinished(string? version, string? error) => Ui.Post(() => hub.Finish(id, p, version, error));
    }
}
