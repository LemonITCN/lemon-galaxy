using System.IO;
using System.Text;

namespace LemonGalaxy.Core.Mock;

// 模拟内核：假账号、假设备、假加密库。只给开发与 selftest 用。
// 登录规则（便于手动演示各个步骤，与 Mac 端一致）：
//   - 密码为 wrong：账号或密码错误；
//   - 用户名含 totp：先要求两步验证码（任意 6 位数字通过）；
//   - 用户名含 new：登录后必须改密码；
//   - 其余任意用户名密码都能登录。
// 两步验证：一开始就开着、有 2 个示例验证器；添加 / 删除 / 关闭只改内存里的列表，验证码 123456 算对、其他都算错。
// 扫码登录：二维码是真的（内容为演示地址），约 3 秒后「已扫码」，再约 3 秒后手机上确认、登录为 alice（按 LatencyScale 缩放；
// 每次 QrLoginPoll 最多前进一步，所以 LatencyScale 为 0 时也是 已扫码 → 已登录 两步）。

internal sealed class MockClient : ICoreClient
{
    public const string Version = "0.1.0-mock";
    private readonly SecureStore store;
    private readonly ClientListener listener;
    public readonly bool Zh;
    public readonly MockOptions Options;
    private readonly object lk = new();
    private ClientState state = ClientState.LoggedOut;
    private UserInfo? user;
    private ServerInfo? server;
    private List<DeviceInfo> devices;
    private List<VaultEntry> vault;
    private (string server, string username)? pending;
    /// <summary>本人的验证器（一台手机一个）；非空即开着两步验证</summary>
    private readonly List<TotpAuthenticator> totps;
    private long nextTotpId = 3;
    private int totpSetups;
    private TotpSetup? pendingTotp;
    /// <summary>selftest 用：读验证器列表时报网络错误</summary>
    public bool TotpListFails;
    private readonly Dictionary<string, MockConversation> saved = new();
    private readonly SerialQueue queue = new();
    private Timer? liveTimer;
    /// <summary>端口映射占用的本机端口（模拟端口冲突）</summary>
    private readonly HashSet<ushort> forwardPorts = new();

    public MockClient(SecureStore store, ClientListener listener, string locale, MockOptions options)
    {
        this.store = store;
        this.listener = listener;
        Zh = locale.StartsWith("zh", StringComparison.OrdinalIgnoreCase);
        Options = options;
        devices = MockData.Devices(Zh).ToList();
        vault = MockData.Vault(Zh);
        var now = Clock.NowMs;
        totps = new List<TotpAuthenticator>
        {
            new(1, "iPhone", now - 56L * 86_400_000 - 5_400_000, now - 3L * 3_600_000),
            new(2, Z("工作手机", "Work phone"), now - 12L * 86_400_000 - 1_800_000, 0),
        };
    }

    public bool IsMock => true;
    public string CoreVersion => Version;

    public Task Delay(int ms)
    {
        var scaled = ms * Options.LatencyScale;
        return scaled <= 0 ? Task.CompletedTask : Task.Delay((int)scaled);
    }

    private string Z(string zh, string en) => Zh ? zh : en;

    private void SetState(ClientState s)
    {
        lock (lk) state = s;
        queue.Post(() => listener.OnState(s));
    }

    public ClientState State() { lock (lk) return state; }
    public UserInfo? CurrentUser() { lock (lk) return user; }
    public ServerInfo? Server() { lock (lk) return server; }
    public string DeviceId() => "dev-self";

    public async Task<LoginResult> Login(string serverAddr, string username, string password, string? totp)
    {
        await Delay(450);
        if (ServerAddress.Parse(serverAddr) == null) throw new GalaxyException.Network(Z("无法连接服务器：地址格式不对", "Cannot reach the server: invalid address"));
        if (password == "wrong") throw new GalaxyException.Auth("invalid_credentials", Z("用户名或密码错误", "Incorrect username or password"));
        if (username.IndexOf("totp", StringComparison.OrdinalIgnoreCase) >= 0 && string.IsNullOrEmpty(totp)) return LoginResult.NeedTotp;
        if (!string.IsNullOrEmpty(totp) && (totp!.Length != 6 || !totp.All(char.IsDigit)))
            throw new GalaxyException.Auth("totp_invalid", Z("验证码不正确", "Incorrect verification code"));
        if (username.IndexOf("new", StringComparison.OrdinalIgnoreCase) >= 0)
        {
            lock (lk) pending = (serverAddr, username);
            return LoginResult.MustChangePassword;
        }
        FinishLogin(serverAddr, username);
        return LoginResult.Success;
    }

    private void FinishLogin(string serverAddr, string username)
    {
        var display = username.Length == 0 ? "?" : char.ToUpperInvariant(username[0]) + username.Substring(1);
        lock (lk)
        {
            user = new UserInfo(3, username, display, true, totps.Count > 0);
            server = new ServerInfo(serverAddr, Z("LemonIT 总部", "LemonIT HQ"), "0.1.0");
            pending = null;
        }
        store.Set("mock.session", Encoding.UTF8.GetBytes(serverAddr + "\n" + username));
        SetState(ClientState.Online);
        StartLiveSimulation();
    }

    public async Task CompleteFirstLogin(string newPassword)
    {
        await Delay(400);
        if (newPassword.Length < 8) throw new GalaxyException.Auth("weak_password", Z("新密码至少 8 位", "The new password must be at least 8 characters"));
        (string server, string username)? p;
        lock (lk) p = pending;
        if (p == null) throw new GalaxyException.Other(Z("请先登录", "Please sign in first"));
        FinishLogin(p.Value.server, p.Value.username);
    }

    // ---------- 扫码登录 ----------

    private sealed class MockQr
    {
        public string Server = "";
        public DateTime Started;
        /// <summary>界面已经知道的进度：0 等待、1 已扫码</summary>
        public int Known;
    }

    private MockQr? qr;

    public async Task<QrCodeImage> QrLoginStart(string serverAddr)
    {
        await Delay(350);
        if (ServerAddress.Parse(serverAddr) == null) throw new GalaxyException.Auth("bad_server", Z("服务器地址格式不对", "Invalid server address"));
        var rnd = new Random();
        string Hex(int bytes)
        {
            var b = new byte[bytes];
            rnd.NextBytes(b);
            return string.Concat(b.Select(x => x.ToString("x2")));
        }
        var text = "lemongalaxy://login?v=1&s=" + Uri.EscapeDataString(serverAddr) + "&t=" + Hex(16) + "&k=" + Hex(16);
        var m = LemonGalaxy.UI.QrCode.Encode(text);
        var n = m.GetLength(0);
        var modules = new byte[n * n];
        for (var y = 0; y < n; y++)
            for (var x = 0; x < n; x++)
                modules[y * n + x] = m[y, x] ? (byte)1 : (byte)0;
        lock (lk) qr = new MockQr { Server = serverAddr, Started = DateTime.UtcNow };
        return new QrCodeImage(text, (uint)n, modules, 180);
    }

    public async Task<QrLoginState> QrLoginPoll(uint waitMs)
    {
        MockQr? q;
        lock (lk) q = qr;
        if (q == null) throw new GalaxyException.Other(Z("没有进行中的扫码登录", "No QR sign-in in progress"));
        // 进度按时间算：3 秒后已扫码，6 秒后手机上确认；一次最多前进一步
        int Due()
        {
            var ms = (DateTime.UtcNow - q.Started).TotalMilliseconds;
            var scale = Options.LatencyScale;
            return ms >= 6000 * scale ? 2 : ms >= 3000 * scale ? 1 : 0;
        }
        var deadline = DateTime.UtcNow.AddMilliseconds(Math.Min(waitMs, 25000u));
        while (Due() <= q.Known && DateTime.UtcNow < deadline)
        {
            await Task.Delay(100);
            lock (lk) if (qr != q) throw new GalaxyException.Other(Z("扫码登录已取消", "QR sign-in was cancelled"));
        }
        lock (lk) if (qr != q) throw new GalaxyException.Other(Z("扫码登录已取消", "QR sign-in was cancelled"));
        var next = Math.Min(Due(), q.Known + 1);
        if (next <= q.Known) return q.Known == 1 ? new QrLoginState.Scanned("alice", "Alice") : new QrLoginState.Waiting();
        q.Known = next;
        if (next == 1) return new QrLoginState.Scanned("alice", "Alice");
        lock (lk) qr = null;
        FinishLogin(q.Server, "alice");
        return new QrLoginState.Done("alice", "Alice", Z("Alice 的 iPhone", "Alice's iPhone"));
    }

    public void QrLoginCancel()
    {
        lock (lk) qr = null;
    }

    public Task<QrScanInfo> QrScan(string text)
        => Task.FromResult(new QrScanInfo("LemonGalaxy Worker", "worker", "windows", "Windows 11", "0.1.0", "127.0.0.1", Clock.NowMs + 180_000, true));

    public Task QrApprove() => Task.CompletedTask;

    public async Task ChangePassword(string oldPassword, string newPassword, string? totp)
    {
        await Delay(400);
        if (oldPassword == "wrong") throw new GalaxyException.Auth("invalid_credentials", Z("原密码不正确", "The current password is incorrect"));
        if (newPassword.Length < 8) throw new GalaxyException.Auth("weak_password", Z("新密码至少 8 位", "The new password must be at least 8 characters"));
    }

    public async Task Logout()
    {
        await Delay(150);
        store.Remove("mock.session");
        lock (lk) { user = null; server = null; }
        mcp?.ResetClients();
        liveTimer?.Dispose();
        liveTimer = null;
        SetState(ClientState.LoggedOut);
    }

    public bool Restore()
    {
        var data = store.Get("mock.session");
        if (data == null) return false;
        var parts = Encoding.UTF8.GetString(data).Split(new[] { '\n' }, 2);
        if (parts.Length != 2) return false;
        FinishLogin(parts[0], parts[1]);
        return true;
    }

    public async Task<TotpSetup> TotpSetup()
    {
        await Delay(200);
        // 每次换一个密钥（固定种子，截图稳定）
        const string alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567";
        var rnd = new Random(20261203 + totpSetups++);
        var secret = new string(Enumerable.Range(0, 32).Select(_ => alphabet[rnd.Next(alphabet.Length)]).ToArray());
        var setup = new TotpSetup(secret, $"otpauth://totp/LemonGalaxy:{CurrentUser()?.Username ?? "user"}?secret={secret}&issuer=LemonGalaxy");
        lock (lk) pendingTotp = setup;
        return setup;
    }

    public Task TotpVerify(string code) => TotpAdd(code, null, null);

    private const string MockTotpCode = "123456";

    private GalaxyException TotpInvalid() => new GalaxyException.Auth("totp_invalid", Z("两步验证码不正确", "Invalid two-factor code"));

    /// <summary>验证器有变化后同步到当前用户的「已开启」</summary>
    private void SyncTotpUser()
    {
        if (user != null) user = user with { TotpEnabled = totps.Count > 0 };
    }

    public async Task<TotpAuthenticator[]> TotpList()
    {
        await Delay(250);
        if (TotpListFails) throw new GalaxyException.Network(Z("无法连接服务器：连接超时", "Cannot reach the server: connection timed out"));
        lock (lk) return totps.ToArray();
    }

    public async Task TotpAdd(string code, string? name, string? currentCode)
    {
        await Delay(300);
        lock (lk)
        {
            if (pendingTotp == null) throw new GalaxyException.Other(Z("请先生成二维码", "Generate a QR code first"));
            if (totps.Count > 0 && currentCode != MockTotpCode)
                throw new GalaxyException.Auth("totp_current_invalid", Z("已有验证器的验证码不正确", "The code from your existing authenticator is incorrect"));
            if (code != MockTotpCode) throw TotpInvalid();
            var n = (name ?? "").Trim();
            if (n.Length > 40) n = n.Substring(0, 40);
            totps.Add(new TotpAuthenticator(nextTotpId++, n, Clock.NowMs, 0));
            pendingTotp = null;
            SyncTotpUser();
        }
    }

    public async Task TotpRemove(long id, string code)
    {
        await Delay(300);
        lock (lk)
        {
            if (code != MockTotpCode) throw TotpInvalid();
            if (id == 0) totps.Clear();
            else if (totps.RemoveAll(a => a.Id == id) == 0) throw new GalaxyException.NotFound(Z("验证器不存在", "Authenticator not found"));
            SyncTotpUser();
        }
    }

    public async Task TotpDisable(string code)
    {
        await Delay(300);
        lock (lk)
        {
            if (code != MockTotpCode) throw TotpInvalid();
            totps.Clear();
            SyncTotpUser();
        }
    }

    // ---------- 设备与加密库 ----------

    public DeviceInfo[] Devices() { lock (lk) return devices.ToArray(); }
    public DeviceInfo? Device(string id) { lock (lk) return devices.FirstOrDefault(d => d.Id == id); }

    public async Task RefreshDevices()
    {
        await Delay(300);
        queue.Post(listener.OnDevicesChanged);
    }

    public async Task RemoveDevice(string deviceId)
    {
        await Delay(200);
        lock (lk) devices.RemoveAll(d => d.Id == deviceId);
        queue.Post(listener.OnDevicesChanged);
    }

    public void SetLanDiscovery(bool active) { }

    public VaultEntry[] Vault() { lock (lk) return vault.ToArray(); }

    public async Task<VaultEntry> VaultSave(VaultEntry entry)
    {
        await Delay(120);
        var e = entry with { UpdatedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() };
        lock (lk)
        {
            if (e.Id.Length == 0)
            {
                e = e with { Id = "v-" + Guid.NewGuid().ToString("N").Substring(0, 8) };
                vault.Add(e);
            }
            else
            {
                var i = vault.FindIndex(v => v.Id == e.Id);
                if (i >= 0) vault[i] = e;
                else vault.Add(e);
            }
        }
        queue.Post(listener.OnVaultChanged);
        return e;
    }

    public async Task VaultDelete(string id)
    {
        await Delay(120);
        lock (lk)
        {
            // 删除文件夹时把里面的条目移到上一级（界面会先确认）
            var f = vault.FirstOrDefault(v => v.Id == id);
            if (f?.Data is VaultData.Folder)
                for (var i = 0; i < vault.Count; i++)
                    if (vault[i].FolderId == id) vault[i] = vault[i] with { FolderId = f.FolderId };
            vault.RemoveAll(v => v.Id == id);
        }
        queue.Post(listener.OnVaultChanged);
    }

    // ---------- 远程开机 ----------

    public bool CanWake(string deviceId)
    {
        var d = Device(deviceId);
        return d != null && !d.Online && d.Kind != DeviceKind.Mobile && MockData.HasMac(d.Id);
    }

    public async Task<string[]> WakeDevice(string deviceId)
    {
        await Delay(500);
        var d = Device(deviceId) ?? throw new GalaxyException.Other(Z("找不到这台设备", "Device not found"));
        if (!MockData.HasMac(d.Id))
            throw new GalaxyException.Other(Z("这台设备还没有上报网卡地址（升级到新版本并上线一次后才能远程开机）", "This device has not reported its network adapter address yet (update it and bring it online once first)"));
        // 与前台电脑同一网络的在线设备代发
        var via = new[] { Device("dev-office")?.Hostname ?? "" };
        if (Options.LiveSimulation)
        {
            // 演示：8 秒后上线
            Timer? t = null;
            t = new Timer(_ =>
            {
                t?.Dispose();
                lock (lk)
                {
                    var i = devices.FindIndex(x => x.Id == deviceId);
                    if (i >= 0) devices[i] = devices[i] with { Online = true, LastSeenAt = MockData.Now };
                }
                listener.OnDevicesChanged();
            }, null, 8000, Timeout.Infinite);
        }
        return via;
    }

    // ---------- 远程升级被控端 ----------

    /// <summary>selftest：设为非空时对方拒绝升级（还没开始就结束，error 为这段文字）</summary>
    public volatile string? UpgradeFailure;
    /// <summary>selftest：设了就在「开始升级」与「对方已离线」之后各停一次，等 Release 一次再往下走（截进行中的图）</summary>
    public volatile SemaphoreSlim? UpgradeSteps;

    /// <summary>与内核一样立即返回、在别的线程回调：开始 → 离线（替换、重启）→ 以新版本上线</summary>
    public void UpgradeDevice(string deviceId, UpgradeListener progress)
    {
        _ = Task.Run(async () =>
        {
            try { await RunUpgrade(deviceId, progress); }
            catch (Exception e) { progress.OnFinished(null, e.Message); }
        });
    }

    private async Task RunUpgrade(string deviceId, UpgradeListener progress)
    {
        await Delay(800);
        var d = Device(deviceId);
        if (d == null) { progress.OnFinished(null, Z("找不到这台设备", "Device not found")); return; }
        if (!d.Online) { progress.OnFinished(null, Z("设备离线", "The device is offline")); return; }
        if (UpgradeFailure is { } failure) { progress.OnFinished(null, failure); return; }
        var target = d.UpdateVersion;
        // 对方查了一遍已是最新：不开始升级，直接结束
        if (target.Length == 0) { progress.OnFinished(d.AppVersion, null); return; }
        progress.OnStarted(target);
        // 对方下载、核对新版本（内核每 2 秒问一次对方进度，给一行文字）
        progress.OnProgress(Z("正在下载 3.4 / 8.0 MB（42%，520 KB/s）", "Downloading 3.4 / 8.0 MB (42%, 520 KB/s)"));
        await UpgradeStep(12000);
        var lan = d.LanSeen;
        UpdateDevice(deviceId, x => x with { Online = false, LanSeen = false, LastSeenAt = MockData.Now });
        progress.OnOffline();
        // 替换文件、重启、重新连上服务器
        await UpgradeStep(10000);
        UpdateDevice(deviceId, x => x with { Online = true, LanSeen = lan, AppVersion = target, UpdateVersion = "", LastSeenAt = MockData.Now });
        progress.OnFinished(target, null);
    }

    private Task UpgradeStep(int ms) => UpgradeSteps is { } s ? s.WaitAsync() : Delay(ms);

    /// <summary>
    /// selftest：设某台设备经服务器报来的升级状态（null 为没有），与真内核收到服务器推送一样回调设备列表变化。
    /// 上面的 UpgradeDevice 按老服务器走（只有本机跟踪的进度），服务器状态由这里单独给。
    /// </summary>
    public void SetUpdateState(string deviceId, DeviceUpdateInfo? state) => UpdateDevice(deviceId, x => x with { UpdateState = state });

    /// <summary>改一台设备（selftest 摆出各种版本组合也用它），随后回调设备列表变化</summary>
    public void UpdateDevice(string deviceId, Func<DeviceInfo, DeviceInfo> change)
    {
        lock (lk)
        {
            var i = devices.FindIndex(x => x.Id == deviceId);
            if (i >= 0) devices[i] = change(devices[i]);
        }
        queue.Post(listener.OnDevicesChanged);
    }

    // ---------- 连接 ----------

    /// <summary>selftest：设为非空时连哪台设备都失败（模拟一直连不上，重连放弃）</summary>
    public volatile string? ConnectFailure;

    public async Task<ICorePeer> Connect(string deviceId)
    {
        await Delay(600);
        if (ConnectFailure is { } failure) throw new GalaxyException.Network(failure);
        var d = Device(deviceId) ?? throw new GalaxyException.NotFound(Z("设备不存在", "Device not found"));
        if (!d.Online && !d.LanSeen) throw new GalaxyException.Network(Z("设备离线", "The device is offline"));
        if (d.Kind == DeviceKind.Mobile) throw new GalaxyException.Permission(Z("手机端不能被控制", "Mobile devices cannot be controlled"));
        return new MockPeer(this, d);
    }

    public async Task<ICorePeer> ConnectAssist(string deviceCode, string verificationCode)
    {
        await Delay(900);
        var digits = new string(deviceCode.Where(char.IsDigit).ToArray());
        if (digits.Length != 9) throw new GalaxyException.NotFound(Z("设备码不存在", "Unknown device code"));
        if (verificationCode.Length < 6) throw new GalaxyException.Auth("invalid_credentials", Z("验证码不正确", "Incorrect verification code"));
        var d = new DeviceInfo("assist-" + digits, DeviceKind.Worker, Platform.Windows, "DESKTOP-7Q2K9LM", "Windows 11 23H2", "x86_64", "0.1.0", true, false, MockData.Now, false);
        return new MockPeer(this, d);
    }

    public async Task<ICoreSsh> ConnectSsh(string hostId, SecretPrompt prompt)
    {
        await Delay(500);
        VaultEntry? e;
        lock (lk) e = vault.FirstOrDefault(v => v.Id == hostId);
        if (e?.Data is not VaultData.SshHost h) throw new GalaxyException.NotFound(Z("主机不存在", "Host not found"));
        // 内核在自己的线程上同步调用 SecretPrompt；模拟内核同样放到后台线程
        bool known;
        lock (lk) known = vault.Any(v => v.Data is VaultData.KnownHost k && k.Host == h.Host && k.Port == h.Port);
        if (!known)
        {
            const string fp = "SHA256:Lm9uR2FsYXh5TW9ja0hvc3RLZXlGaW5nZXJwcmludA";
            var ok = await Task.Run(() => prompt.ConfirmHostKey(h.Host, h.Port, "ssh-ed25519", fp, false));
            if (!ok) throw new GalaxyException.Cancelled();
            await VaultSave(new VaultEntry("", null, 0, new VaultData.KnownHost(h.Host, h.Port, "ssh-ed25519", fp), 0));
        }
        if (h.Auth is SshAuth.Password { PasswordValue: null or "" })
        {
            var answer = await Task.Run(() => prompt.Ask(Z($"{h.Username}@{h.Host} 的密码：", $"Password for {h.Username}@{h.Host}:"), false));
            if (string.IsNullOrEmpty(answer)) throw new GalaxyException.Cancelled();
        }
        if (h.Auth is SshAuth.Interactive)
        {
            var answer = await Task.Run(() => prompt.Ask(Z("验证码（键盘交互）：", "Verification code (keyboard-interactive):"), true));
            if (answer == null) throw new GalaxyException.Cancelled();
        }
        var via = h.JumpDeviceId is { } jd ? "device:" + (Device(jd)?.Hostname ?? jd) : "direct";
        return new MockSsh(this, new SshInfo(hostId, h.Label, h.Host, h.Port, h.Username, via));
    }

    public async Task<ICorePortForward> StartPortForward(string entryId, SecretPrompt prompt)
    {
        await Delay(300);
        VaultEntry? e;
        lock (lk) e = vault.FirstOrDefault(v => v.Id == entryId);
        if (e?.Data is not VaultData.PortForward f) throw new GalaxyException.NotFound(Z("端口映射规则不存在", "Port forwarding rule not found"));
        if (f.RemoteHost.Trim().Length == 0 || f.RemotePort == 0) throw new GalaxyException.Other(Z("目标地址或端口没填", "The target address or port is missing"));
        ushort port;
        if (f.ViaDeviceId is { Length: > 0 } did)
        {
            var d = Device(did) ?? throw new GalaxyException.NotFound(Z("设备不存在", "Device not found"));
            if (!d.Online && !d.LanSeen) throw new GalaxyException.Network(Z("设备离线", "The device is offline"));
            port = f.LocalPort != 0 ? f.LocalPort : (ushort)(50_000 + f.RemotePort % 1000);
        }
        else if (f.ViaSshHostId is { Length: > 0 } hid)
        {
            // 与真内核一样：经由 SSH 主机时先登录（可能经 prompt 确认主机密钥、问密码）
            await ConnectSsh(hid, prompt);
            port = f.LocalPort != 0 ? f.LocalPort : (ushort)(52_000 + f.RemotePort % 1000);
        }
        else throw new GalaxyException.Other(Z("没有指定经由哪台设备或 SSH 主机", "No device or SSH host to go through"));
        lock (lk)
        {
            if (f.LocalPort == 0) while (forwardPorts.Contains(port)) port++;
            else if (forwardPorts.Contains(port)) throw new GalaxyException.Other(Z($"本机端口 {port} 已被占用", $"Local port {port} is already in use"));
            forwardPorts.Add(port);
        }
        var p = port;
        return new MockPortForward(p, () => { lock (lk) forwardPorts.Remove(p); });
    }

    public async Task<RdpTarget> OpenRdp(string hostId)
    {
        await Delay(300);
        VaultEntry? e;
        lock (lk) e = vault.FirstOrDefault(v => v.Id == hostId);
        if (e?.Data is not VaultData.RdpHost r) throw new GalaxyException.NotFound(Z("主机不存在", "Host not found"));
        if (r.JumpDeviceId != null) return new RdpTarget(r.Label, "127.0.0.1", (ushort)(53_000 + r.Port % 1000), r.Username, r.Domain, r.Password, true, "fwd-" + hostId);
        return new RdpTarget(r.Label, r.Host, r.Port, r.Username, r.Domain, r.Password, false, "");
    }

    public void CloseRdp(string forwardId) { }

    public async Task<UpdateInfo?> CheckUpdate(string component, string platform, string arch, string current)
    {
        await Delay(600);
        return new UpdateInfo("0.2.0", "LemonGalaxy-0.2.0-windows-x64.zip", 24_117_248, "0f6c2b4e9d1a7c3b5e8f0a2d4c6e8b1a3d5f7c9e1b3a5c7e9f1d3b5a7c9e1f3b",
            "/api/updates/control/windows/LemonGalaxy-0.2.0-windows-x64.zip",
            Z("- 远程桌面支持隐私屏\n- SSH 直连与 SFTP\n- 修复若干问题", "- Privacy screen in remote desktop\n- SSH direct connections and SFTP\n- Bug fixes"));
    }

    public void DownloadUpdate(UpdateInfo info, string dest, TransferListener listener)
        => _ = new MockTransfer(info.Size, false, Zh, listener, Options.LatencyScale, ok =>
        {
            if (!ok) return;
            try { System.IO.File.WriteAllBytes(dest, new byte[16]); } catch { }
        });

    // ---------- AI ----------

    /// <summary>selftest 用：模拟 AI 不可用的各种情况</summary>
    public MockAiState AiState = MockAiState.Ready;

    public async Task<AiModels> AiModels()
    {
        await Delay(200);
        switch (AiState)
        {
            case MockAiState.Error: throw new GalaxyException.Network(Z("无法连接服务器：连接超时", "Cannot reach the server: connection timed out"));
            case MockAiState.Disabled: return new AiModels(false, AiMode.Off, Array.Empty<AiModel>());
            case MockAiState.NoModels: return new AiModels(true, AiMode.ConfirmDangerous, Array.Empty<AiModel>());
        }
        return new AiModels(true, AiMode.FullTrust, new[]
        {
            new AiModel(1, "OpenCode Go", "kimi-k2", "Kimi K2", false, true, 131_072),
            new AiModel(1, "OpenCode Go", "qwen3-vl-plus", "Qwen3 VL Plus", true, true, 262_144),
            new AiModel(1, "OpenCode Go", "glm-4.6", "GLM 4.6", false, true, 200_000),
            new AiModel(2, Z("公司网关", "Company gateway"), "deepseek-v3.2", "DeepSeek V3.2", false, true, 128_000),
        });
    }

    public async Task<ActivityItem[]> AccountActivity(uint limit)
    {
        await Delay(150);
        var t = MockData.Now;
        var items = new[]
        {
            new ActivityItem(t - 600_000, "connection.start", "alice", "device", "dev-build", "build-server-01", "203.0.113.24", Z("终端", "Terminal")),
            new ActivityItem(t - 3_600_000, "user.login", "alice", "user", "", "", "203.0.113.24", "Windows"),
            new ActivityItem(t - 7_200_000, "connection.end", "bob", "device", "dev-office", "OFFICE-PC-07", "198.51.100.7", Z("远程桌面", "Remote desktop")),
        };
        return items.Take((int)Math.Min(limit, (uint)items.Length)).ToArray();
    }

    public DeviceInfo[] DevicesSnapshot() { lock (lk) return devices.ToArray(); }

    public async Task<ICoreConversation> NewConversation(ConversationConfig config, AgentListener l)
    {
        await Delay(300);
        var c = new MockConversation(this, config, l);
        lock (lk) saved[c.Id()] = c;
        return c;
    }

    public ConversationSummary[] ListConversations()
    {
        List<MockConversation> all;
        lock (lk) all = saved.Values.ToList();
        return all.Select(c => c.Summary()).OrderByDescending(s => s.UpdatedAt).ToArray();
    }

    public async Task<ICoreConversation> OpenConversation(string id, ConversationConfig? config, AgentListener l)
    {
        await Delay(150);
        MockConversation? c;
        lock (lk) saved.TryGetValue(id, out c);
        if (c == null) throw new GalaxyException.NotFound(Z("对话不存在", "Conversation not found"));
        c.Listener = l;
        return c;
    }

    public void DeleteConversation(string id) { lock (lk) saved.Remove(id); }

    // ---------- 本机 MCP 服务（不监听端口，见 MockMcp）----------

    private MockMcp? mcp;
    public MockMcp Mcp => mcp ??= new MockMcp(this);

    public ushort McpDefaultPort() => MockMcp.DefaultPort;
    public Task<McpStatus> McpStart(McpConfig config, McpListener l) => Mcp.Start(config, l);
    public void McpStop() => Mcp.Stop();
    public McpStatus McpStatus() => Mcp.Status();
    public Task<McpStatus> McpRegenerateToken() => Mcp.Regenerate();
    public void McpSetMode(AiMode mode, uint? trustMinutes) => Mcp.SetMode(mode, trustMinutes);
    public void McpDecide(string clientKey, string callId, ApprovalDecision decision) => Mcp.Decide(clientKey, callId, decision);
    public void McpProvideSecret(string clientKey, string requestId, string secret) => Mcp.ProvideSecret(clientKey, requestId, secret);
    public void McpStopClient(string clientKey) => Mcp.StopClient(clientKey);
    public AgentMessage[] McpHistory(string clientKey) => Mcp.History(clientKey);

    public bool DisableBuiltInHost() => true;
    public ITermScreen CreateScreen(ushort rows, ushort cols, uint scrollback) => new SimpleVt(rows, cols, scrollback);
    public IFrameDecoder CreateDecoder() => new MockFrameDecoder();
    public void SetLocale(string coreLocale) { }

    private void StartLiveSimulation()
    {
        if (!Options.LiveSimulation || liveTimer != null) return;
        // 每 25 秒让一台设备上下线一次，演示状态点变化
        liveTimer = new Timer(_ =>
        {
            lock (lk)
            {
                var i = devices.FindIndex(d => d.Id == "dev-nas");
                if (i >= 0) devices[i] = devices[i] with { Online = !devices[i].Online, LastSeenAt = MockData.Now };
            }
            listener.OnDevicesChanged();
        }, null, 25_000, 25_000);
    }

    public string TargetName(AgentTarget t)
    {
        lock (lk)
        {
            if (t.Kind == AgentTargetKind.Device)
            {
                var meta = vault.Select(v => v.Data).OfType<VaultData.DeviceMeta>().FirstOrDefault(m => m.DeviceId == t.Id);
                if (!string.IsNullOrEmpty(meta?.Alias)) return meta!.Alias!;
                return devices.FirstOrDefault(d => d.Id == t.Id)?.Hostname ?? t.Id;
            }
            return vault.FirstOrDefault(v => v.Id == t.Id)?.Data is VaultData.SshHost h ? h.Label : t.Id;
        }
    }

    public Platform TargetPlatform(AgentTarget t) => t.Kind == AgentTargetKind.Device ? Device(t.Id)?.Platform ?? Platform.Linux : Platform.Linux;
}

/// <summary>模拟 AI 模型列表的结果（selftest 截各种不可用状态）</summary>
internal enum MockAiState { Ready, Error, Disabled, NoModels }

internal sealed class MockPeer : ICorePeer
{
    private readonly MockClient client;
    private readonly DeviceInfo device;
    private PeerListener? listener;
    private PathInfo current;
    private bool closed;
    private MockFileClient? files;
    private Timer? timer;
    private readonly object clipLock = new();
    private ClipboardData? remoteClipboard;
    /// <summary>本会话加的虚拟屏（断开时与内核一样全部删掉）</summary>
    private readonly List<DisplayInfo> virtualDisplays = new();
    private uint nextVirtualId = 101;

    public MockPeer(MockClient client, DeviceInfo device)
    {
        this.client = client;
        this.device = device;
        current = MockData.PathFor(device);
        remoteClipboard = new ClipboardData.Files(MockClipboardTransfer.RemoteSampleFiles(device, client.Zh));
    }

    public MockClient Client => client;
    public DeviceInfo Device => device;

    /// <summary>模拟的对方剪贴板：开始时是对方复制好的两项（演示「对方复制 → 本机粘贴」），推送文字或文件后跟着变</summary>
    public ClipboardData? RemoteClipboard
    {
        get { lock (clipLock) return remoteClipboard; }
        set { lock (clipLock) remoteClipboard = value; }
    }

    public PeerInfo Info() => new(device.Id, device.Hostname, device.Platform, device.OsVersion, device.Arch, MockData.Username(device),
        device.Platform == Platform.Windows ? "powershell" : "/bin/bash", MockData.PermissionsFor(device), MockData.Capabilities(device), current);

    public PathInfo Path() => current;

    public void SetListener(PeerListener l)
    {
        listener = l;
        // 中转起步的连接 4 秒后「升级」成直连，演示路径无缝切换
        if (!client.Options.LiveSimulation || current.Kind != PathKind.RelayUdp) return;
        timer = new Timer(_ =>
        {
            if (closed) return;
            current = new PathInfo(PathKind.Direct, 21, "203.0.113.24:51820");
            listener?.OnPathChanged(current);
        }, null, 4000, Timeout.Infinite);
    }

    public bool IsClosed() => closed;
    public void Disconnect()
    {
        closed = true;
        timer?.Dispose();
        lock (virtualDisplays) virtualDisplays.Clear();
    }

    /// <summary>selftest：模拟会话断开（对方掉线、网络断了），与内核一样通知监听者</summary>
    public void SimulateClosed(string reason)
    {
        Disconnect();
        listener?.OnClosed(reason);
    }

    public async Task<ICoreTerminal> OpenTerminal(TerminalOptions options, TerminalSink sink)
    {
        await client.Delay(250);
        if (!MockData.PermissionsFor(device).Terminal)
            throw new GalaxyException.Permission(client.Zh ? "对方没有给你终端权限" : "The remote owner has not granted terminal access");
        return new MockTerminalChannel(client, device, options, sink);
    }

    public async Task<TerminalSessionInfo[]> ListTerminals() { await client.Delay(150); return MockTerminalRegistry.Shared.Sessions(device.Id); }
    public async Task KillTerminal(string sessionId) { await client.Delay(100); MockTerminalRegistry.Shared.Remove(sessionId); }

    public ICoreFiles Files()
    {
        if (!MockData.PermissionsFor(device).Files)
            return new DeniedFiles(client.Zh ? "对方没有给你文件权限" : "The remote owner has not granted file access");
        return files ??= new MockFileClient(client, device.Platform, MockData.Username(device));
    }

    public async Task<ExecResult> Exec(ExecRequest request)
    {
        await client.Delay(300);
        var r = MockShell.Run(request.Command, device, request.Cwd ?? "~", client.Zh);
        return new ExecResult(r.code, r.text, "", false, false, 42);
    }

    /// <summary>对方的屏幕：固定的几块 + 本会话加的虚拟屏</summary>
    private DisplayInfo[] AllDisplays()
    {
        lock (virtualDisplays) return MockData.Displays(device).Concat(virtualDisplays).ToArray();
    }

    public async Task<DisplayInfo[]> ListDisplays() { await client.Delay(150); return AllDisplays(); }

    public async Task<ICoreDisplay> OpenDisplay(DisplayOptions options, VideoSink sink)
    {
        await client.Delay(350);
        if (!MockData.PermissionsFor(device).View)
            throw new GalaxyException.Permission(client.Zh ? "对方没有给你查看画面的权限" : "The remote owner has not granted screen access");
        var displays = AllDisplays();
        if (displays.Length == 0) throw new GalaxyException.NotFound(client.Zh ? "对方没有可用的屏幕" : "No display available");
        var d = displays.FirstOrDefault(x => x.Id == options.DisplayId) ?? displays[0];
        return new MockDisplayChannel(device, d, options, sink, client.Zh, client.Options.LiveSimulation);
    }

    public async Task<ImageData> Screenshot(uint displayId, uint maxWidth)
    {
        await client.Delay(200);
        var all = AllDisplays();
        var d = all.FirstOrDefault(x => x.Id == displayId) ?? all[0];
        return new MockDesktopRenderer(device, client.Zh, 1280, (int)(1280.0 * d.Height / d.Width)).Png((int)maxWidth);
    }

    public async Task<ClipboardData?> ClipboardGet()
    {
        await client.Delay(80);
        return RemoteClipboard;
    }

    public async Task ClipboardSet(ClipboardData data)
    {
        await client.Delay(80);
        RemoteClipboard = data;
    }

    /// <summary>selftest 核对：最近一次「复制时只发清单」放到对方剪贴板的清单</summary>
    public ClipOfferInfo? LastOffer { get; private set; }

    /// <summary>与内核一样把本机文件展开成清单（文件夹在内容前面、同名顶层项加「 2」）；之后对方剪贴板就是这份清单，ClipboardGet 不返回它</summary>
    public async Task<ClipOfferInfo> ClipboardOfferFiles(string[] localPaths)
    {
        await client.Delay(60);
        var zh = client.Zh;
        if (!MockData.PermissionsFor(device).Clipboard || !MockData.PermissionsFor(device).Files)
            throw new GalaxyException.Permission(zh ? "对方没有给你剪贴板或文件权限" : "The remote owner has not granted clipboard and file access");
        var info = MockClipOffer.FromLocal(localPaths, zh);
        LastOffer = info;
        RemoteClipboard = null;
        return info;
    }

    public async Task<ICoreRemoteClipOffer> ClipboardRemoteOffer(string[] remotePaths)
    {
        await client.Delay(120);
        if (!MockData.PermissionsFor(device).Files)
            throw new GalaxyException.Permission(client.Zh ? "对方没有给你文件权限" : "The remote owner has not granted file access");
        if (remotePaths.Length == 0) throw new GalaxyException.Other(client.Zh ? "远端剪贴板里没有文件" : "No files in the remote clipboard");
        return new MockRemoteClipOffer(remotePaths);
    }

    public ICoreClipboardTransfer ClipboardPushFiles(string[] localPaths, TransferListener listener) => MockClipboardTransfer.Push(this, localPaths, listener);

    public async Task<ICorePortForward> ForwardPort(ushort localPort, string remoteHost, ushort remotePort)
    {
        await client.Delay(200);
        return new MockPortForward(localPort == 0 ? (ushort)(50_000 + remotePort % 1000) : localPort);
    }

    public Task WakeOnLan(string mac) => client.Delay(100);
    public Task SetPrivacy(bool on) => client.Delay(150);

    public async Task<ICoreAudio> StartAudio(float volume)
    {
        await client.Delay(150);
        if (!MockData.Capabilities(device).Contains("audio"))
            throw new GalaxyException.Permission(client.Zh ? "这台设备不能听声音" : "Sound is not available on this device");
        return new MockAudio(volume);
    }

    public uint VirtualDisplayMax()
    {
        const string key = "virtual_display_max=";
        var caps = MockData.Capabilities(device);
        if (!caps.Contains("virtual_display")) return 0;
        var v = caps.FirstOrDefault(c => c.StartsWith(key, StringComparison.Ordinal));
        return v != null && uint.TryParse(v.Substring(key.Length), out var n) ? n : 0;
    }

    /// <summary>与内核一样校验：要控制权限与驱动、范围合法、不超过上限；成功后屏幕列表里多一块 IsVirtual 的屏，能开画面</summary>
    public async Task<DisplayInfo> AddVirtualDisplay(uint width, uint height, uint refresh)
    {
        await client.Delay(300);
        var zh = client.Zh;
        var max = VirtualDisplayMax();
        if (max == 0) throw new GalaxyException.Permission(zh ? "这台设备不能加虚拟屏，或对方没有给你控制权限" : "This device cannot add virtual displays, or you do not have control permission");
        if (refresh == 0) refresh = 60;
        if (width is < 640 or > 7680 || height is < 480 or > 4320 || refresh is < 24 or > 240)
            throw new GalaxyException.Protocol(zh ? "分辨率或刷新率超出范围" : "The resolution or refresh rate is out of range");
        lock (virtualDisplays)
        {
            if (virtualDisplays.Count >= max) throw new GalaxyException.Other(zh ? $"最多只能加 {max} 块虚拟屏" : $"You can add at most {max} virtual displays");
            var d = new DisplayInfo(nextVirtualId++, "LemonGalaxy Virtual Display " + (virtualDisplays.Count + 1), width, height, 1f, false, true);
            virtualDisplays.Add(d);
            return d;
        }
    }

    public async Task RemoveVirtualDisplay(uint displayId)
    {
        await client.Delay(200);
        var zh = client.Zh;
        lock (virtualDisplays)
        {
            var i = virtualDisplays.FindIndex(d => d.Id == displayId);
            if (i >= 0)
            {
                virtualDisplays.RemoveAt(i);
                return;
            }
        }
        if (MockData.Displays(device).Any(d => d.Id == displayId))
            throw new GalaxyException.Permission(zh ? "只能删本次连接加的虚拟屏" : "You can only remove virtual displays added in this session");
        throw new GalaxyException.NotFound(zh ? "没有这块屏幕" : "Display not found");
    }
}

/// <summary>
/// 模拟老被控端的复制粘贴文件（整批上传）：按大小推进进度，传完再改对方剪贴板。
/// 名字里带 fail 的在 60% 处失败；带 hold 的停在 45% 等取消（selftest 截进度条用）。超过 4 GB 或 1 万个文件时与内核一样报错。
/// </summary>
internal sealed class MockClipboardTransfer : ICoreClipboardTransfer
{
    private const ulong MaxBytes = 4UL << 30;
    private const int MaxFiles = 10_000;
    private static readonly Random Rand = new();

    private readonly object lk = new();
    private readonly ulong total;
    private readonly bool hold, fail, zh;
    private readonly Func<string[]> work;
    private TransferListener? listener;
    private Timer? timer;
    private ulong done, step;
    private bool finished;
    private string[] result = Array.Empty<string>();
    /// <summary>selftest 核对用</summary>
    public bool Cancelled { get; private set; }

    private MockClipboardTransfer(ulong total, string[] names, bool zh, double speedScale, TransferListener listener, string? immediateError, Func<string[]> work)
    {
        this.total = Math.Max(total, 1);
        hold = names.Any(n => n.IndexOf("hold", StringComparison.OrdinalIgnoreCase) >= 0);
        fail = names.Any(n => n.IndexOf("fail", StringComparison.OrdinalIgnoreCase) >= 0);
        this.zh = zh;
        this.listener = listener;
        this.work = work;
        if (immediateError != null)
        {
            ThreadPool.QueueUserWorkItem(_ => { lock (lk) Finish(immediateError); });
            return;
        }
        // 模拟约 1.2 秒传完；selftest（倍率 0）几毫秒走完
        step = speedScale == 0 ? this.total / 3 + 1 : Math.Max(this.total / 12, 1);
        var period = speedScale == 0 ? 2 : 100;
        lock (lk)
        {
            this.listener.OnProgress(0, this.total);
            timer = new Timer(_ => Tick(), null, period, period);
        }
    }

    private void Tick()
    {
        lock (lk)
        {
            if (finished) return;
            done = Math.Min(total, done + step);
            if (hold && done * 100 >= total * 45)
            {
                done = (total * 45 + 99) / 100;
                listener?.OnProgress(done, total);
                timer?.Dispose();
                timer = null;
                return;
            }
            listener?.OnProgress(done, total);
            if (fail && done * 10 >= total * 6) Finish(zh ? "连接中断（模拟失败）" : "Connection lost (simulated failure)");
            else if (done >= total)
            {
                try
                {
                    result = work();
                    Finish(null);
                }
                catch (Exception e) { Finish(e.Message); }
            }
        }
    }

    private void Finish(string? error)
    {
        if (finished) return;
        finished = true;
        timer?.Dispose();
        timer = null;
        listener?.OnFinished(error);
        listener = null;
    }

    public void Cancel()
    {
        lock (lk)
        {
            if (finished) return;
            Cancelled = true;
            Finish(zh ? "已取消" : "Cancelled");
        }
    }

    public string[] Paths() { lock (lk) return result; }

    private static string TooBig(bool zh) => zh ? "要复制的文件太多或太大（超过 4 GB 或 1 万个），请用文件管理传输" : "Too many or too large files to copy (over 4 GB or 10,000 files). Use file transfer instead.";

    /// <summary>对方主目录（协议格式：Windows 是 /C:/Users/x）</summary>
    private static string Home(DeviceInfo d) => d.Platform switch
    {
        Platform.Windows => "/C:/Users/" + MockData.Username(d),
        Platform.Macos => "/Users/" + MockData.Username(d),
        _ => "/home/" + MockData.Username(d),
    };

    /// <summary>远端路径的文件名（兼容反斜杠与结尾的斜杠）</summary>
    public static string BaseName(string path) => path.Split(new[] { '/', '\\' }, StringSplitOptions.RemoveEmptyEntries).LastOrDefault() ?? path;

    /// <summary>本机文件 → 对方暂存区 ~/.lemon-galaxy/clipboard/&lt;时间戳&gt;-&lt;随机数&gt;/，传完对方剪贴板就是它们</summary>
    public static MockClipboardTransfer Push(MockPeer peer, string[] localPaths, TransferListener listener)
    {
        var zh = peer.Client.Zh;
        ulong bytes = 0;
        var files = 0;
        string? error = localPaths.Length == 0 ? (zh ? "没有要复制的文件" : "Nothing to copy") : null;
        foreach (var p in localPaths)
        {
            if (error != null) break;
            if (Directory.Exists(p))
            {
                foreach (var f in Directory.EnumerateFiles(p, "*", SearchOption.AllDirectories))
                {
                    files++;
                    try { bytes += (ulong)new FileInfo(f).Length; } catch { }
                }
            }
            else if (File.Exists(p))
            {
                files++;
                bytes += (ulong)new FileInfo(p).Length;
            }
            else error = zh ? $"读不了 {p}：文件不存在" : $"Cannot read {p}: no such file";
            if (error == null && (bytes > MaxBytes || files > MaxFiles)) error = TooBig(zh);
        }
        int rnd;
        lock (Rand) rnd = Rand.Next();
        var stage = $"{Home(peer.Device)}/.lemon-galaxy/clipboard/{Clock.NowMs}-{rnd:x8}";
        var names = localPaths.Select(p => IOPath.GetFileName(p.TrimEnd('\\', '/'))).ToArray();
        return new MockClipboardTransfer(bytes, names, zh, peer.Client.Options.LatencyScale, listener, error, () =>
        {
            var staged = names.Select(n => stage + "/" + n).ToArray();
            peer.RemoteClipboard = new ClipboardData.Files(staged);
            return staged;
        });
    }

    /// <summary>模拟设备剪贴板里一开始的两项（协议格式路径）</summary>
    public static string[] RemoteSampleFiles(DeviceInfo d, bool zh)
    {
        var home = Home(d);
        return zh
            ? new[] { home + "/Documents/会议纪要 2026-11-20.txt", home + "/Desktop/部署脚本" }
            : new[] { home + "/Documents/Meeting notes 2026-11-20.txt", home + "/Desktop/Deploy scripts" };
    }
}

/// <summary>模拟「复制时只交换清单」（protocol.md 8.4.1）的清单展开</summary>
internal static class MockClipOffer
{
    private const int MaxEntries = 10_000;
    private static readonly Random Rand = new();

    public static ulong NewId()
    {
        var b = new byte[8];
        lock (Rand) Rand.NextBytes(b);
        return BitConverter.ToUInt64(b, 0);
    }

    /// <summary>本机文件 / 文件夹 → 清单：路径用 / 分隔，文件夹排在内容前面，同名顶层项从第二个起加「 2」「 3」</summary>
    public static ClipOfferInfo FromLocal(string[] localPaths, bool zh)
    {
        if (localPaths.Length == 0) throw new GalaxyException.Other(zh ? "没有要复制的文件" : "Nothing to copy");
        var entries = new List<ClipOfferEntry>();
        var used = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        static long Mtime(FileSystemInfo f) => new DateTimeOffset(f.LastWriteTimeUtc).ToUnixTimeSeconds();
        void Add(ClipOfferEntry e)
        {
            entries.Add(e);
            if (entries.Count > MaxEntries)
                throw new GalaxyException.Other(zh ? "要复制的文件太多（超过 1 万个），请用文件管理传输" : "Too many files to copy (over 10,000). Use file transfer instead.");
        }
        void Walk(DirectoryInfo dir, string rel)
        {
            foreach (var d in dir.GetDirectories().OrderBy(x => x.Name, StringComparer.Ordinal))
            {
                Add(new ClipOfferEntry(rel + "/" + d.Name, true, 0, Mtime(d)));
                Walk(d, rel + "/" + d.Name);
            }
            foreach (var f in dir.GetFiles().OrderBy(x => x.Name, StringComparer.Ordinal))
                Add(new ClipOfferEntry(rel + "/" + f.Name, false, (ulong)f.Length, Mtime(f)));
        }
        foreach (var p in localPaths)
        {
            var path = p.TrimEnd('\\', '/');
            var name = IOPath.GetFileName(path);
            var unique = name;
            for (var i = 2; !used.Add(unique); i++) unique = IOPath.GetFileNameWithoutExtension(name) + " " + i + IOPath.GetExtension(name);
            if (Directory.Exists(path))
            {
                var d = new DirectoryInfo(path);
                Add(new ClipOfferEntry(unique, true, 0, Mtime(d)));
                Walk(d, unique);
            }
            else if (File.Exists(path))
            {
                var f = new FileInfo(path);
                Add(new ClipOfferEntry(unique, false, (ulong)f.Length, Mtime(f)));
            }
            else throw new GalaxyException.NotFound(zh ? $"读不了 {p}：文件不存在" : $"Cannot read {p}: no such file");
        }
        ulong total = 0;
        foreach (var e in entries) total += e.Size;
        return new ClipOfferInfo(NewId(), entries.ToArray(), total);
    }
}

/// <summary>
/// 模拟远端剪贴板里文件的清单：名字有扩展名的是文件，没有的是文件夹（里面放 README.md 与 deploy.ps1）。
/// 文件内容是确定的文本（第一项约 300 KB，测分块读）；读取器每次最多给 64 KB。selftest 用 Opened 核对复制时没有读内容
/// </summary>
internal sealed class MockRemoteClipOffer : ICoreRemoteClipOffer
{
    private readonly ClipOfferInfo info;
    private readonly byte[][] contents;
    private int opened;
    private bool disposed;

    public MockRemoteClipOffer(string[] remotePaths)
    {
        var entries = new List<ClipOfferEntry>();
        var data = new List<byte[]>();
        const long mtime = 1_795_225_692;
        foreach (var path in remotePaths)
        {
            var name = MockClipboardTransfer.BaseName(path);
            if (IOPath.GetExtension(name).Length == 0)
            {
                entries.Add(new ClipOfferEntry(name, true, 0, mtime));
                data.Add(Array.Empty<byte>());
                foreach (var (child, text) in new[] { ("README.md", "# " + name + "\r\n\r\nLemonGalaxy mock\r\n" + path + "\r\n"), ("deploy.ps1", "Write-Host \"deploy\"\r\n# " + path + "\r\n") })
                {
                    var b = Encoding.UTF8.GetBytes(text);
                    entries.Add(new ClipOfferEntry(name + "/" + child, false, (ulong)b.Length, mtime));
                    data.Add(b);
                }
            }
            else
            {
                var sb = new StringBuilder("LemonGalaxy mock\r\n" + path + "\r\n");
                if (entries.Count == 0)
                    for (var i = 0; sb.Length < 300_000; i++) sb.Append("line ").Append(i).Append("\r\n");
                var b = Encoding.UTF8.GetBytes(sb.ToString());
                entries.Add(new ClipOfferEntry(name, false, (ulong)b.Length, mtime));
                data.Add(b);
            }
        }
        contents = data.ToArray();
        ulong total = 0;
        foreach (var e in entries) total += e.Size;
        info = new ClipOfferInfo(MockClipOffer.NewId(), entries.ToArray(), total);
    }

    /// <summary>打开过几次（复制时应为 0：粘贴时才读）</summary>
    public int Opened => Volatile.Read(ref opened);
    public bool Disposed => Volatile.Read(ref disposed);
    /// <summary>第 index 项的内容（selftest 核对读出来的数据）</summary>
    public byte[] Content(int index) => contents[index];

    public ClipOfferInfo Info() => info;

    public ICoreClipReader Open(uint index, ulong offset)
    {
        if (Disposed) throw new GalaxyException.Other("offer disposed");
        if (index >= contents.Length || info.Entries[index].IsDir) throw new GalaxyException.NotFound("no such file in the clipboard offer");
        Interlocked.Increment(ref opened);
        return new MockClipReader(contents[index], offset);
    }

    public void Dispose() => Volatile.Write(ref disposed, true);
}

internal sealed class MockClipReader : ICoreClipReader
{
    private readonly byte[] data;
    private long pos;
    private bool closed;

    public MockClipReader(byte[] data, ulong offset)
    {
        this.data = data;
        pos = (long)Math.Min(offset, (ulong)data.Length);
    }

    public ulong Size() => (ulong)data.Length;

    public byte[] Read(uint max)
    {
        lock (this)
        {
            if (closed) return Array.Empty<byte>();
            var n = (int)Math.Min(Math.Min(max, 65_536u), (ulong)(data.Length - pos));
            var b = new byte[n];
            Buffer.BlockCopy(data, (int)pos, b, 0, n);
            pos += n;
            return b;
        }
    }

    public void Close() { lock (this) closed = true; }
}

/// <summary>模拟远端声音：不出声，只记下音量、静音与是否在播</summary>
internal sealed class MockAudio : ICoreAudio
{
    /// <summary>还没停的模拟声音路数（自测核对界面有没有漏停）</summary>
    public static int Playing;
    private int active = 1;
    public float Volume { get; private set; }
    public bool Muted { get; private set; }

    public MockAudio(float volume)
    {
        Volume = Math.Max(0f, Math.Min(1f, volume));
        Interlocked.Increment(ref Playing);
    }

    public void SetVolume(float volume) => Volume = Math.Max(0f, Math.Min(1f, volume));
    public void SetMuted(bool muted) => Muted = muted;
    public bool IsActive() => Volatile.Read(ref active) == 1;

    public void Stop()
    {
        if (Interlocked.Exchange(ref active, 0) == 1) Interlocked.Decrement(ref Playing);
    }
}

internal sealed class MockSsh : ICoreSsh
{
    private readonly MockClient client;
    private readonly SshInfo info;
    private readonly DeviceInfo device;
    private MockFileClient? files;
    private bool closed;

    public MockSsh(MockClient client, SshInfo info)
    {
        this.client = client;
        this.info = info;
        device = new DeviceInfo("ssh-" + info.Host, DeviceKind.Worker, Platform.Linux, info.Label, "Debian GNU/Linux 12", "x86_64", "", true, false, MockData.Now, false);
    }

    public SshInfo Info() => info;
    public bool IsClosed() => closed;
    public void Disconnect() => closed = true;

    public async Task<ICoreTerminal> OpenTerminal(TerminalOptions options, TerminalSink sink)
    {
        await client.Delay(200);
        return new MockTerminalChannel(client, device, options with { AttachSession = null }, sink, info.Username, register: false);
    }

    public ICoreFiles Files() => files ??= new MockFileClient(client, Platform.Linux, info.Username);

    public async Task<ExecResult> Exec(ExecRequest request)
    {
        await client.Delay(200);
        var r = MockShell.Run(request.Command, device, request.Cwd ?? "~", client.Zh);
        return new ExecResult(r.code, r.text, "", false, false, 30);
    }

    public Task<ICorePortForward> ForwardPort(ushort localPort, string remoteHost, ushort remotePort)
        => Task.FromResult<ICorePortForward>(new MockPortForward(localPort == 0 ? (ushort)(52_000 + remotePort % 1000) : localPort));
}

internal sealed class MockPortForward : ICorePortForward
{
    private readonly ushort port;
    private Action? release;
    public MockPortForward(ushort port, Action? release = null) { this.port = port; this.release = release; }
    public ushort LocalPort() => port;
    public void Stop() => Interlocked.Exchange(ref release, null)?.Invoke();
}

/// <summary>没有文件权限时：每个操作都报权限错误</summary>
internal sealed class DeniedFiles : ICoreFiles
{
    private readonly string message;
    public DeniedFiles(string message) { this.message = message; }
    private Exception E => new GalaxyException.Permission(message);
    public Task<string> Home() => Task.FromException<string>(E);
    public Task<FileEntry[]> List(string path) => Task.FromException<FileEntry[]>(E);
    public Task<FileEntry> Stat(string path) => Task.FromException<FileEntry>(E);
    public Task<string> Realpath(string path) => Task.FromException<string>(E);
    public Task Mkdir(string path) => Task.FromException(E);
    public Task Rename(string from, string to) => Task.FromException(E);
    public Task Remove(string path, bool recursive) => Task.FromException(E);
    public Task Chmod(string path, uint mode) => Task.FromException(E);
    public Task<FileEntry[]> Search(string root, string pattern, bool content) => Task.FromException<FileEntry[]>(E);
    public Task<string> ReadText(string path, ulong maxBytes) => Task.FromException<string>(E);
    public Task WriteText(string path, string text) => Task.FromException(E);
    public ICoreTransfer Download(string remote, string local, TransferListener listener) { listener.OnFinished(message); return new NoTransfer(); }
    public ICoreTransfer Upload(string local, string remote, TransferListener listener) { listener.OnFinished(message); return new NoTransfer(); }

    private sealed class NoTransfer : ICoreTransfer
    {
        public void Cancel() { }
        public void Pause() { }
        public void Resume() { }
    }
}
