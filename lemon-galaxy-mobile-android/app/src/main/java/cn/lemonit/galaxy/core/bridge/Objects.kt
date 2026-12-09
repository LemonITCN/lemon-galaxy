@file:Suppress("unused")

package cn.lemonit.galaxy.core.bridge

/*
 * docs/ffi.md 的 Kotlin 对照（对象与回调部分）。
 *
 * 与 uniffi.galaxy_ffi 生成的 `XxxInterface` 同名同签名；界面只依赖这里的接口。
 * async fn → suspend fun（内核在自己的线程池执行）；错误统一抛 GalaxyException。
 * 回调（callback）由界面层实现，内核可能在任意线程调用，界面自己切回主线程。
 *
 * HostService（本机被控）安卓是 mobile 类型用不到，GalaxyClient.host() 在这里省略。
 */

/** 顶层函数与 GalaxyClient 构造器（ffi.md 第 1、2 节）。由 CoreProvider 选择实现。 */
interface GalaxyCore {
    fun coreVersion(): String

    /** 内核日志文件（数据目录下 logs/core.log）；模拟内核没有。 */
    fun logPath(): String? = null
    fun coreInit(config: CoreConfig)

    /** 运行时切换界面语言（影响内核返回的错误文字）。 */
    fun coreSetLocale(locale: String)

    /** 对应 `GalaxyClient::new(store, listener)`。 */
    fun newGalaxyClient(store: SecureStore, listener: ClientListener): GalaxyClientInterface
}

// ---------- 1.1 平台安全存储（界面层实现） ----------

interface SecureStore {
    fun get(key: String): ByteArray?
    fun set(key: String, value: ByteArray)
    fun remove(key: String)
}

// ---------- 2. GalaxyClient ----------

interface GalaxyClientInterface {
    fun state(): ClientState
    fun currentUser(): UserInfo?
    fun server(): ServerInfo?

    /** server 为后台给出的完整地址 "host:port#sha256-指纹"。 */
    suspend fun login(server: String, username: String, password: String, totp: String?): LoginResult
    suspend fun completeFirstLogin(newPassword: String)
    suspend fun changePassword(oldPassword: String, newPassword: String, totp: String?)
    suspend fun logout()
    fun restore(): Boolean
    fun deviceId(): String

    /** 生成一个新验证器的二维码（第一次开启或再加一台手机都用它；再调一次换一个）。 */
    suspend fun totpSetup(): TotpSetup
    /** 第一次开启时确认（等同 totpAdd(code, null, null)）。 */
    suspend fun totpVerify(code: String)
    /** 关闭两步验证（删掉全部验证器），[code] 是任一个验证器的验证码。 */
    suspend fun totpDisable(code: String)
    /** 本人的验证器列表（一台手机一个）。 */
    suspend fun totpList(): List<TotpAuthenticator>
    /**
     * 确认添加 [totpSetup] 生成的验证器：[code] 是新验证器上的验证码，[name] 是名字（如「iPhone」），
     * 已经有验证器时 [currentCode] 是任一个已有验证器的验证码（第一次开启时为空）。
     * 错误：Auth(totp_invalid) 新验证码不对，Auth(totp_current_invalid) 已有验证码不对。
     */
    suspend fun totpAdd(code: String, name: String?, currentCode: String?)
    /** 删掉一个验证器，[code] 是任一个验证器的验证码；删掉最后一个就是关闭两步验证（管理员要求开启时报 totp_last）。 */
    suspend fun totpRemove(id: Long, code: String)

    /*
     * 扫码登录，手机一侧（已登录时用）：扫到别的设备显示的二维码 → [qrScan] 看是哪台设备要登录（那台设备随即显示「已扫码」）
     * → 用户点确认 [qrApprove] 或取消 [qrReject]。要登录的设备一侧（qr_login_start / poll / cancel）手机用不到，这里省略。
     */

    /** 扫到二维码后调。不是登录二维码抛 Auth(qr_invalid)，别的服务器的码 Auth(qr_other_server)，过期 Auth(qr_expired)。 */
    suspend fun qrScan(text: String): QrScanInfo

    /** 确认登录（对象是最近一次 [qrScan] 的那台设备）。 */
    suspend fun qrApprove()

    /** 取消（那台设备显示「已在手机上取消」）。 */
    suspend fun qrReject()

    /** 设备列表页打开（持有组播锁）时 true：内核每 10 秒做一次局域网查询。 */
    fun setLanDiscovery(active: Boolean)

    fun devices(): List<DeviceInfo>
    suspend fun refreshDevices()
    suspend fun removeDevice(deviceId: String)
    fun vault(): List<VaultEntry>
    suspend fun vaultSave(entry: VaultEntry): VaultEntry
    suspend fun vaultDelete(id: String)

    /** 能不能远程开机：设备离线、能被控、上报过网卡地址。 */
    fun canWake(deviceId: String): Boolean

    /** 远程开机：由本机或同一网络里在线的设备代发唤醒包，返回代发设备名（空字符串表示本机）。 */
    suspend fun wakeDevice(deviceId: String): List<String>

    suspend fun connect(deviceId: String): PeerSessionInterface
    suspend fun connectAssist(deviceCode: String, verificationCode: String): PeerSessionInterface

    /** 连接加密库里的 ssh_host 条目（ffi.md 第 3.1 节）。需要密码、口令或确认主机密钥时经 [prompt] 问用户。 */
    suspend fun connectSsh(hostId: String, prompt: SecretPrompt): SshSessionInterface

    /** 加密库里的 rdp_host（ffi.md 3.1.1）：设了经由设备时在本机开端口转发穿过那台设备。 */
    suspend fun openRdp(hostId: String): RdpTarget

    /** 关掉 openRdp 开的端口转发。 */
    fun closeRdp(forwardId: String)

    /** 向服务器查询新版本（ffi.md 5.0），返回前已验发布签名；没有新版本返回 null。 */
    suspend fun checkUpdate(component: String, platform: String, arch: String, current: String): UpdateInfo?

    /** 下载新版本到本地文件并核对 SHA-256，进度与结果经 [listener]。 */
    fun downloadUpdate(info: UpdateInfo, dest: String, listener: TransferListener)

    /** 语音输入用的本机识别模型 ID（文件放在 `<目录>/<模型 ID>/`，文件名见 VoiceModel）。 */
    fun voiceModelId(): String

    /** 整个语音模型的字节数（第一次下载前提示用）。 */
    fun voiceModelSize(): ULong

    /** [dir] 里的语音模型是否已下好（只看标记与文件大小，很快）。 */
    fun voiceModelReady(dir: String): Boolean

    /** 下载语音模型到 [dir]：先自己的服务器、取不到再官网，逐个文件核对 SHA-256，可断点续传。 */
    fun downloadVoiceModel(dir: String, listener: TransferListener)

    /**
     * 远程升级被控端（ffi.md 5.0）：立即返回，对方自己走完整个零交互升级，进度经 [listener]。
     * 内核先经服务器发起（一个 HTTPS 请求，点完立刻走开也行），之后看服务器推来的设备升级状态（[DeviceInfo.updateState]）；
     * 服务器或对方还是老版本时退回端到端：连上对方发请求，再看设备列表直到它以新版本重新上线。
     */
    fun upgradeDevice(deviceId: String, listener: UpgradeListener)

    suspend fun aiModels(): AiModels

    /** 新建对话；targets 可以为空（聊天式，设备用到时才连接）。 */
    suspend fun newConversation(config: ConversationConfig, listener: AgentListener): AgentConversationInterface

    /** 账号最近的登录与连接记录（新的在前）。 */
    suspend fun accountActivity(limit: UInt): List<ActivityItem>

    /** 本机保存的对话，按更新时间倒序。 */
    fun listConversations(): List<ConversationSummary>

    /** 重新打开历史对话。[config] 为空时用创建时保存的配置。 */
    suspend fun openConversation(id: String, config: ConversationConfig?, listener: AgentListener): AgentConversationInterface
    fun deleteConversation(id: String)
}

interface ClientListener {
    fun onState(state: ClientState)
    fun onDevicesChanged()
    fun onVaultChanged()
    fun onSessionRevoked()
}

/** [GalaxyClientInterface.upgradeDevice] 的进度。内核线程回调，界面自己切回主线程。 */
interface UpgradeListener {
    /** 对方开始升级到 [version]（之后会断开、以新版本重新上线）。 */
    fun onStarted(version: String)

    /**
     * 升级进行到哪了（对方能报进度时每 2 秒一次）：一行给人看的文字，如「正在下载 3.2 / 8.0 MB（40%，85 KB/s）」，
     * 显示在「正在升级到 x」下面；对方断开（[onOffline]）后不再来。
     */
    fun onProgress(text: String) {}

    /** 对方已离线（正在替换、重启）。 */
    fun onOffline()

    /** 结束：成功时 [version] 是对方现在的版本（本来就是最新也走这里，[error] 为空）；失败时 [error] 是原因。 */
    fun onFinished(version: String?, error: String?)
}

// ---------- 3. PeerSession ----------

interface PeerSessionInterface {
    fun info(): PeerInfo
    fun path(): PathInfo

    /** 路径是中转（RELAY_UDP / RELAY_TCP）时经哪台中转节点：节点名称；null = 经主服务器中转（非中转路径也是 null）。 */
    fun relayNode(): String?
    fun setListener(listener: PeerListener)
    fun disconnect()
    fun isClosed(): Boolean

    suspend fun openTerminal(options: TerminalOptions, sink: TerminalSink): TerminalChannelInterface
    suspend fun listTerminals(): List<TerminalSessionInfo>
    suspend fun killTerminal(sessionId: String)

    fun files(): FileClientInterface

    suspend fun exec(request: ExecRequest): ExecResult

    suspend fun listDisplays(): List<DisplayInfo>
    suspend fun openDisplay(options: DisplayOptions, sink: VideoSink): DisplayChannelInterface
    suspend fun screenshot(displayId: UInt, maxWidth: UInt): ImageData

    /**
     * 主控最多能在被控端加几块虚拟屏（docs/protocol.md 8.6，能力 "virtual_display" + "virtual_display_max=N"）；
     * 不支持或没有控制权限时为 0。
     */
    fun virtualDisplayMax(): UInt

    /**
     * 在被控端加一块虚拟屏（扩展桌面），返回新屏（isVirtual 为真），id 直接用于 [openDisplay]。
     * 宽 640–7680、高 480–4320、刷新率 24–240（0 表示 60）。虚拟屏属于本会话，断开时被控端自动删掉。
     */
    suspend fun addVirtualDisplay(width: UInt, height: UInt, refresh: UInt): DisplayInfo

    /** 删掉本会话加的虚拟屏（别的会话加的、无头兜底屏都删不了）。 */
    suspend fun removeVirtualDisplay(displayId: UInt)

    suspend fun clipboardGet(): ClipboardData?
    suspend fun clipboardSet(data: ClipboardData)

    suspend fun forwardPort(localPort: UShort, remoteHost: String, remotePort: UShort): PortForwardInterface
    suspend fun wakeOnLan(mac: String)

    /** 隐私屏：被控端本地屏幕黑掉、本地键鼠失效；本会话结束时自动关闭。能力列表里有 "privacy" 才支持。 */
    suspend fun setPrivacy(on: Boolean)

    /** 开始收听被控端的系统声音，内核用本机默认输出（AAudio）播放。能力列表里有 "audio" 才支持。[volume] 0..1。 */
    suspend fun startAudio(volume: Float): AudioPlaybackInterface
}

/** 正在播放的远端声音。 */
interface AudioPlaybackInterface {
    fun setVolume(volume: Float)
    fun setMuted(muted: Boolean)
    fun isActive(): Boolean

    /** 停止收听并关闭输出设备（可重复调用）。 */
    fun stop()
}

interface PeerListener {
    fun onPathChanged(path: PathInfo)
    fun onClosed(reason: String)
}

interface PortForwardInterface {
    fun localPort(): UShort
    fun stop()
}

// ---------- 3.1 终端 ----------

interface TerminalSink {
    fun onOutput(data: ByteArray)
    fun onExit(code: Int?)
}

interface TerminalChannelInterface {
    fun sessionId(): String
    fun title(): String
    fun write(data: ByteArray)
    fun resize(cols: UShort, rows: UShort)

    /** 断开但被控端保留会话。 */
    fun detach()
    fun kill()
}

// ---------- 3.1 SSH 直连 ----------

/** SSH 直连时向用户要东西。内核在自己的线程上同步调用，界面可以阻塞等用户回答（不能阻塞主线程）。 */
interface SecretPrompt {
    /** 密码、私钥口令、键盘交互的回答；返回 null 表示取消。[echo] 为 false 时输入框应遮挡。 */
    fun ask(prompt: String, echo: Boolean): String?

    /** 首次连接或主机密钥变化时确认。[changed] 为 true 表示与记录的不一致（可能被冒充），界面应醒目警告。 */
    fun confirmHostKey(host: String, port: UShort, keyType: String, fingerprint: String, changed: Boolean): Boolean
}

/** SSH 直连会话：终端、文件（SFTP）、命令、端口转发。终端与文件接口与设备会话相同。 */
interface SshSessionInterface {
    fun info(): SshInfo
    fun isClosed(): Boolean

    /** SSH 没有断线继承：detach 与 kill 都会结束这个终端。 */
    suspend fun openTerminal(options: TerminalOptions, sink: TerminalSink): TerminalChannelInterface
    fun files(): FileClientInterface
    suspend fun exec(request: ExecRequest): ExecResult

    /** 本地端口转发（本机 127.0.0.1 监听；localPort 为 0 时自动选）。 */
    suspend fun forwardPort(localPort: UShort, remoteHost: String, remotePort: UShort): PortForwardInterface
    fun disconnect()
}

// ---------- 3.2 文件 ----------

interface FileClientInterface {
    suspend fun home(): String
    suspend fun list(path: String): List<FileEntry>
    suspend fun stat(path: String): FileEntry
    suspend fun mkdir(path: String)
    suspend fun rename(from: String, to: String)
    suspend fun remove(path: String, recursive: Boolean)
    suspend fun chmod(path: String, mode: UInt)
    suspend fun readText(path: String, maxBytes: ULong): String
    suspend fun writeText(path: String, text: String)
    suspend fun realpath(path: String): String
    suspend fun search(root: String, pattern: String, content: Boolean): List<FileEntry>

    /** 支持断点续传。local 为本机文件路径。 */
    fun download(remote: String, local: String, listener: TransferListener): TransferInterface
    fun upload(local: String, remote: String, listener: TransferListener): TransferInterface
}

interface TransferListener {
    fun onProgress(done: ULong, total: ULong)
    fun onFinished(error: String?)
}

interface TransferInterface {
    fun cancel()
    fun pause()
    fun resume()
}

// ---------- 3.3 远程画面 ----------

interface VideoSink {
    fun onConfig(codec: VideoCodec, width: UInt, height: UInt)

    /** Annex B 码流。 */
    fun onFrame(data: ByteArray, ptsUs: ULong, keyframe: Boolean)
    fun onCursor(x: Int, y: Int, visible: Boolean)

    /** 远端光标形状变了（只在 [DisplayChannelInterface.setCursorShapes] 打开之后；打开时先来一次当前形状）。 */
    fun onCursorShape(shape: CursorShapeInfo)
    fun onClosed(reason: String)
}

interface DisplayChannelInterface {
    fun sendInput(event: InputEvent)
    fun requestKeyframe()
    fun setBitrate(kbps: UInt)

    /**
     * 主控端本地画光标：开着时被控端画面里不画光标，只经 [VideoSink.onCursor] 报位置（每路画面各自记，默认关）。
     * 只在对端能力里有 "client_cursor" 时调用（老版本被控端收到不认识的消息会关流）。
     */
    fun setClientCursor(on: Boolean)

    /**
     * 要远端光标形状：开着时形状经 [VideoSink.onCursorShape] 送来（打开时先来一次当前形状），本机按形状画指针。
     * 只在对端能力里有 "cursor_shape"（同时有 "client_cursor"）时调用，与 [setClientCursor] 一起开关（docs/protocol.md 8.3.1）。
     */
    fun setCursorShapes(on: Boolean)

    /** 关画面；正在录像时内核会顺带结束录像（但不返回信息，要信息先调 [stopRecording]）。 */
    fun stop()

    /** 开始录像到 [path]（分片 MP4，H.264 原样写入）；[withAudio] 为真时正在收听的声音一起录。 */
    suspend fun startRecording(path: String, withAudio: Boolean)

    /** 停止录像，返回写出的文件；没在录时抛错。 */
    fun stopRecording(): RecordingInfo
    fun isRecording(): Boolean
}

// ---------- 4. AI 智能体 ----------

interface AgentConversationInterface {
    fun id(): String
    fun title(): String

    /** 发送一条消息；任务在内核后台运行，进度经监听器回调。 */
    fun send(text: String)

    /** 带引用发送：设备与主机本对话内可直接使用；文件、目录、片段、端口映射、连接记录展开后随消息交给模型。 */
    fun sendWithRefs(text: String, refs: List<ContextRef>)

    /** 中途换模型（上下文保留）；模型未开通时抛 GalaxyException。 */
    fun setModel(providerId: ULong, modelId: String)

    /** 当前使用的模型。 */
    fun model(): ConversationModel

    /** 回应确认卡片。 */
    fun decide(callId: String, decision: ApprovalDecision)

    /** 回应 ask_user。 */
    fun answer(questionId: String, answer: String)

    /** 回应 request_secret，内容不进模型上下文。 */
    fun provideSecret(requestId: String, secret: String)
    fun setMode(mode: AiMode, trustMinutes: UInt?)
    fun stop()

    /** 切到后台时 false：内核停止正在进行的任务（ai-agent.md 第 1 节）。 */
    fun setForeground(foreground: Boolean)

    /** 历史（恢复界面用）。 */
    fun messages(): List<AgentMessage>
}

interface AgentListener {
    fun onEvent(event: AgentEvent)
}
