@file:Suppress("unused")

package cn.lemonit.galaxy.core.bridge

/*
 * docs/ffi.md 的 Kotlin 对照（值类型部分）。
 *
 * 命名按 uniffi 的 Kotlin 生成规则：
 *   - record → data class，字段蛇形转驼峰；
 *   - 无数据的 enum → enum class，成员全大写下划线；
 *   - 带数据的 enum → sealed class，每个成员是嵌套的 data class / object；
 *   - u64/u32/u16 → ULong/UInt/UShort，i64/i32 → Long/Int，Vec<u8> → ByteArray，Option<T> → T?；
 *   - GalaxyError → GalaxyException（uniffi 把 Error 后缀换成 Exception）。
 * 字段与 galaxy-ffi（uniffi 0.29）生成的 uniffi.galaxy_ffi.* 一一对应；真内核由 core/rust/UniffiCore 适配到这里，
 * 模拟内核（截图测试、无 Rust 工具链时）直接实现这里的接口。界面只认这个包。
 */

// ---------- 1. 初始化 ----------

data class CoreConfig(
    val dataDir: String,
    val cacheDir: String,
    val logLevel: String,
    val platform: Platform,
    val deviceKind: DeviceKind,
    val appVersion: String,
    val osVersion: String,
    val hostname: String,
    val locale: String,
)

enum class Platform { MACOS, WINDOWS, LINUX, ANDROID, IOS, HARMONYOS }

enum class DeviceKind { CONTROL, WORKER, MOBILE }

// ---------- 2. GalaxyClient ----------

enum class ClientState { LOGGED_OUT, CONNECTING, ONLINE, OFFLINE }

enum class LoginResult { SUCCESS, NEED_TOTP, MUST_CHANGE_PASSWORD }

data class UserInfo(
    val id: ULong,
    val username: String,
    val displayName: String,
    val aiEnabled: Boolean,
    val totpEnabled: Boolean,
)

data class TotpSetup(
    val secret: String,
    val otpauthUri: String,
)

/**
 * 两步验证的一个验证器（一台手机上的验证器 App）。一个账号可以有多个，登录时任一个的验证码都认。
 * [name] 为空 = 没起名（界面显示「验证器」）；[lastUsedAtMs] 为 0 = 还没用来登录过；
 * 服务器还不支持多个验证器时内核返回一个 [id] 为 0 的验证器。
 */
data class TotpAuthenticator(
    val id: Long,
    val name: String,
    val createdAtMs: Long,
    val lastUsedAtMs: Long,
)

/**
 * 扫码登录：手机扫到的登录请求（GalaxyClient.qr_scan 的结果，是哪台设备要登录）。
 * [deviceKind] 为 control / worker / mobile，[platform] 为 windows / macos / linux / android / ios（内核给的小写字符串）。
 */
data class QrScanInfo(
    val deviceName: String,
    val deviceKind: String,
    val platform: String,
    val osVersion: String,
    val appVersion: String,
    /** 服务器看到的对方公网 IP */
    val ip: String,
    val expiresAtMs: Long,
    /** 确认后这个账号能远程控制那台设备（被控端、带本机被控的主控端） */
    val grantsControl: Boolean,
)

data class ServerInfo(
    val address: String,
    val name: String,
    val version: String,
)

data class DeviceInfo(
    val id: String,
    val kind: DeviceKind,
    val platform: Platform,
    val hostname: String,
    val osVersion: String,
    val arch: String,
    val appVersion: String,
    val online: Boolean,
    val lanSeen: Boolean,
    val lastSeenAt: Long,
    val isSelf: Boolean,
    /** 服务器上有比 [appVersion] 新的版本时是那个版本号（列表标「可升级」、详情里「升级被控端」），否则为空。 */
    val updateVersion: String = "",
    /**
     * 正在进行或刚结束（10 分钟内）的升级：被控端经服务器报的，谁发起的都有（本机点的、别的主控端点的、被控端自己定时更新的），
     * 关掉页面、重开程序都还在。没有为空。
     */
    val updateState: DeviceUpdateInfo? = null,
)

/** 设备升级的阶段。 */
enum class DeviceUpdateStage {
    CHECKING,
    DOWNLOADING,
    INSTALLING,

    /** 已换上，正在重启（期间设备短暂离线） */
    RESTARTING,

    /** 以新版本重新上线 */
    DONE,

    /** 没装上（[DeviceUpdateInfo.error] 是原因），旧版本照常运行 */
    FAILED,
}

/** 被控端经服务器报的升级状态（[DeviceInfo.updateState]）。 */
data class DeviceUpdateInfo(
    val stage: DeviceUpdateStage,
    /** 要升级到的版本（还没查到时为空） */
    val version: String,
    /** 已下载 / 总字节数（[total] 为 0 表示不知道大小） */
    val done: ULong,
    val total: ULong,
    val error: String,
    val startedAtMs: Long,
    val updatedAtMs: Long,
    /** 下载速度（字节 / 秒，还算不出来时 0）与估计剩余秒数（不知道时 0） */
    val speedBps: ULong,
    val etaSecs: UInt,
    /** 给界面直接显示的一行（已按界面语言）：「正在下载 3.2 / 8.0 MB（40%，1.2 MB/s）」「已升级到 x」「没装上：原因」等 */
    val text: String,
)

// ---------- 2.1 加密库条目 ----------

data class VaultEntry(
    val id: String,
    val folderId: String?,
    val sort: Long,
    val data: VaultData,
    val updatedAt: Long,
)

sealed class VaultData {
    data class Folder(
        val name: String,
        val color: String?,
        val expanded: Boolean,
    ) : VaultData()

    data class DeviceMeta(
        val deviceId: String,
        val alias: String?,
        val tags: List<String>,
        val note: String,
        val favorite: Boolean,
    ) : VaultData()

    data class SshHost(
        val label: String,
        val host: String,
        val port: UShort,
        val username: String,
        val auth: SshAuth,
        val jumpDeviceId: String?,
        val jumpHostId: String?,
        val tags: List<String>,
        val note: String,
        val favorite: Boolean,
        val terminalTheme: String?,
    ) : VaultData()

    data class RdpHost(
        val label: String,
        val host: String,
        val port: UShort,
        val username: String,
        val password: String?,
        val domain: String?,
        val jumpDeviceId: String?,
        val tags: List<String>,
        val note: String,
        val favorite: Boolean,
    ) : VaultData()

    data class Credential(
        val label: String,
        val username: String,
        val password: String?,
        val privateKey: String?,
        val passphrase: String?,
    ) : VaultData()

    data class Snippet(
        val label: String,
        val command: String,
        val tags: List<String>,
    ) : VaultData()

    data class KnownHost(
        val host: String,
        val port: UShort,
        val keyType: String,
        val fingerprint: String,
    ) : VaultData()

    data class Preferences(
        val json: String,
    ) : VaultData()

    /** 端口映射规则（经由设备或 SSH 主机恰好一个有值；localPort 为 0 时自动选）。手机端不跑端口映射，列表里忽略。 */
    data class PortForward(
        val label: String,
        val viaDeviceId: String?,
        val viaSshHostId: String?,
        val localPort: UShort,
        val remoteHost: String,
        val remotePort: UShort,
        val autoStart: Boolean,
        val note: String,
    ) : VaultData()
}

sealed class SshAuth {
    data class Password(val password: String?) : SshAuth()
    data class PrivateKey(val credentialId: String) : SshAuth()
    object Agent : SshAuth()
    object Interactive : SshAuth()
}

// ---------- 3. PeerSession ----------

data class PeerInfo(
    val deviceId: String,
    val hostname: String,
    val platform: Platform,
    val osVersion: String,
    val arch: String,
    val systemUser: String,
    val shell: String,
    val permissions: Permissions,
    val capabilities: List<String>,
    val path: PathInfo,
)

data class Permissions(
    val view: Boolean,
    val control: Boolean,
    val files: Boolean,
    val terminal: Boolean,
    val clipboard: Boolean,
    val audio: Boolean,
    val aiCap: AiMode,
)

enum class PathKind { CONNECTING, LAN, DIRECT, RELAY_UDP, RELAY_TCP, CLOSED }

data class PathInfo(
    val kind: PathKind,
    val rttMs: UInt,
    val remoteAddr: String,
)

data class ExecRequest(
    val command: String,
    val shell: String?,
    val cwd: String?,
    val timeoutMs: ULong,
    val maxOutput: ULong,
)

data class ExecResult(
    val code: Int?,
    val stdout: String,
    val stderr: String,
    val timedOut: Boolean,
    val truncated: Boolean,
    val durationMs: ULong,
)

sealed class ClipboardData {
    data class Text(val text: String) : ClipboardData()
    data class Image(val image: ImageData) : ClipboardData()
    data class Files(val paths: List<String>) : ClipboardData()
}

// ---------- 3.1 终端 ----------

data class EnvVar(
    val name: String,
    val value: String,
)

data class TerminalOptions(
    val attachSession: String?,
    val shell: String?,
    val cols: UShort,
    val rows: UShort,
    val env: List<EnvVar>,
)

data class TerminalSessionInfo(
    val id: String,
    val title: String,
    val createdAt: Long,
    val attached: Boolean,
)

// ---------- 3.2 文件 ----------

enum class FileKind { FILE, DIR, SYMLINK, OTHER }

data class FileEntry(
    val name: String,
    val path: String,
    val kind: FileKind,
    val size: ULong,
    val mode: UInt,
    val modifiedAt: Long,
    val owner: String,
    val group: String,
    val linkTarget: String?,
)

// ---------- 3.1 SSH 直连 ----------

data class SshInfo(
    /** 加密库条目 id */
    val hostId: String,
    val label: String,
    val host: String,
    val port: UShort,
    val username: String,
    /** 怎么连过去的：direct / device:<设备名> / ssh:<跳转主机名> */
    val via: String,
)

// ---------- 3.1.1 RDP 主机 ----------

data class RdpTarget(
    val label: String,
    /** 远程桌面客户端要连的地址与端口（经设备转发时是 127.0.0.1 与本机端口） */
    val host: String,
    val port: UShort,
    val username: String,
    val domain: String?,
    /** 加密库里保存的密码（不放进 rdp:// 链接） */
    val password: String?,
    /** 经设备转发时为 true；用完调 closeRdp 关掉转发 */
    val forwarded: Boolean,
    val forwardId: String,
)

// ---------- 5.0 自动更新 ----------

data class UpdateInfo(
    val version: String,
    val fileName: String,
    val size: ULong,
    val sha256: String,
    /** 服务器上的下载路径（交给 downloadUpdate） */
    val url: String,
    val notes: String,
)

// ---------- 3.3 远程画面 ----------

data class DisplayInfo(
    val id: UInt,
    val name: String,
    val width: UInt,
    val height: UInt,
    val scale: Float,
    val primary: Boolean,
    val isVirtual: Boolean,
)

enum class VideoCodec { H264, H265 }

/**
 * 远端光标形状（docs/protocol.md 8.3.1）：[rgba] 每像素 4 字节、行优先、不预乘；尺寸是被控端这块屏的像素（最大 256×256），
 * 热点（[hotX], [hotY]）在图内。[id] 是图像内容的指纹，同一形状 id 相同，可按 id 缓存。
 */
class CursorShapeInfo(
    val id: ULong,
    val width: UInt,
    val height: UInt,
    val hotX: UInt,
    val hotY: UInt,
    val rgba: ByteArray,
)

/** 录完的录像。被控端分辨率中途变了会分成几个文件。 */
data class RecordingInfo(
    val paths: List<String>,
    val durationMs: ULong,
    val bytes: ULong,
)

data class DisplayOptions(
    val displayId: UInt,
    val maxFps: UInt,
    val bitrateKbps: UInt,
    val codecs: List<VideoCodec>,
    val viewOnly: Boolean,
)

enum class PointerButton { LEFT, RIGHT, MIDDLE, BACK, FORWARD }

enum class ComboKey { CTRL_ALT_DEL, LOCK_SCREEN, ALT_TAB, WIN_KEY, TASK_MANAGER, SHOW_DESKTOP }

enum class TouchPhase { BEGAN, MOVED, ENDED, CANCELLED }

sealed class InputEvent {
    /** 坐标为被控屏幕像素。 */
    data class MouseMove(val x: Int, val y: Int) : InputEvent()

    data class MouseButton(
        val button: PointerButton,
        val down: Boolean,
        val x: Int,
        val y: Int,
    ) : InputEvent()

    data class Wheel(val dx: Int, val dy: Int) : InputEvent()

    /** hidUsage 为 USB HID 用法码（Keyboard/Keypad Page 0x07）。 */
    data class Key(val hidUsage: UInt, val down: Boolean) : InputEvent()

    data class Text(val text: String) : InputEvent()

    data class Touch(val id: UInt, val phase: TouchPhase, val x: Int, val y: Int) : InputEvent()

    data class SpecialCombo(val combo: ComboKey) : InputEvent()
}

// ---------- 4. AI 智能体 ----------

enum class AiMode { OFF, READ_ONLY, CONFIRM_ALL, CONFIRM_DANGEROUS, FULL_TRUST }

data class AiModels(
    val enabled: Boolean,
    val maxMode: AiMode,
    val items: List<AiModel>,
)

data class AiModel(
    val providerId: ULong,
    val providerName: String,
    val id: String,
    val name: String,
    val vision: Boolean,
    val tools: Boolean,
    val contextLength: UInt,
)

enum class AgentTargetKind { DEVICE, SSH_HOST }

data class AgentTarget(
    val kind: AgentTargetKind,
    val id: String,
)

data class ConversationConfig(
    val providerId: ULong,
    val modelId: String,
    val targets: List<AgentTarget>,
    val mode: AiMode,
    val planFirst: Boolean,
    val trustMinutes: UInt?,
    val title: String?,
)

/** 本机保存的对话（内核用设备密钥加密存放）。 */
data class ConversationSummary(
    val id: String,
    val title: String,
    val modelId: String,
    val targetNames: List<String>,
    val updatedAt: Long,
    /** 创建时的配置（模型、目标、档位）；老记录没有。 */
    val config: ConversationConfig? = null,
)

/** 对话当前使用的模型。 */
data class ConversationModel(
    val providerId: ULong,
    val modelId: String,
)

/** 聊天时引用的资源种类（ai-chat-ui.md 第 2.2 节）。 */
enum class ContextRefKind { DEVICE, SSH_HOST, FILE, FOLDER, SNIPPET, PORT_FORWARD, ACTIVITY }

/**
 * 消息里引用的资源。
 * [targetId]：文件、文件夹所在的设备 ID 或 SSH 主机条目 ID，其他种类留空；
 * [id]：设备 ID / SSH 主机条目 ID / 片段条目 ID / 端口映射条目 ID；文件与文件夹是路径；连接记录留空；
 * [label]：界面上标签显示的名字。
 */
data class ContextRef(
    val kind: ContextRefKind,
    val targetId: String,
    val id: String,
    val label: String,
)

/** 账号最近的活动（登录、连接等），服务器 GET /account/activity。 */
data class ActivityItem(
    val at: Long,
    /** 如 user.login、connection.start、connection.end、device.register */
    val action: String,
    val actorName: String,
    val targetType: String,
    val targetId: String,
    val targetName: String,
    val ip: String,
    val detail: String,
)

sealed class ApprovalDecision {
    object AllowOnce : ApprovalDecision()
    object AllowSimilar : ApprovalDecision()
    data class Deny(val reason: String?) : ApprovalDecision()
    data class EditAndRun(val command: String) : ApprovalDecision()
}

enum class RiskLevel { READ, NORMAL, DANGEROUS, UNKNOWN, FORBIDDEN }

data class ImageData(
    val mime: String,
    val data: ByteArray,
    val width: UInt,
    val height: UInt,
)

data class ToolCallView(
    val callId: String,
    val tool: String,
    val targetId: String,
    val targetName: String,
    val summary: String,
    val detail: String,
    val risk: RiskLevel,
    val riskReasons: List<String>,
    val modelReason: String,
    val image: ImageData?,
)

data class ToolResultView(
    val ok: Boolean,
    val summary: String,
    val output: String,
    val image: ImageData?,
    val denied: Boolean,
)

sealed class AgentEvent {
    data class AssistantDelta(val messageId: String, val text: String) : AgentEvent()
    data class AssistantDone(val messageId: String) : AgentEvent()
    data class Thinking(val messageId: String, val text: String) : AgentEvent()
    data class ToolProposed(val call: ToolCallView, val needsApproval: Boolean) : AgentEvent()
    data class ToolStarted(val callId: String) : AgentEvent()
    data class ToolOutput(val callId: String, val text: String) : AgentEvent()
    data class ToolFinished(val callId: String, val result: ToolResultView) : AgentEvent()
    data class AskUser(val questionId: String, val question: String, val options: List<String>) : AgentEvent()
    data class SecretRequested(val requestId: String, val prompt: String, val targetId: String) : AgentEvent()
    data class Usage(val promptTokens: ULong, val completionTokens: ULong) : AgentEvent()
    data class Status(val running: Boolean, val step: UInt) : AgentEvent()

    /** 档位变化：effective 为与管理员、机主上限取最严后的实际档位；完全信任带到期时间。 */
    data class ModeChanged(val mode: AiMode, val effective: AiMode, val untilMs: Long?) : AgentEvent()
    data class Error(val message: String) : AgentEvent()
}

/** `AgentConversation.messages()` 返回的历史（恢复界面用）。 */
sealed class AgentMessage {
    data class User(val text: String, val refs: List<ContextRef> = emptyList()) : AgentMessage()
    data class Assistant(val id: String, val text: String, val thinking: String) : AgentMessage()
    data class Tool(val call: ToolCallView, val result: ToolResultView?) : AgentMessage()
}

// ---------- 7. 错误 ----------

/**
 * ffi.md 的 GalaxyError。message 已按 CoreConfig.locale 本地化，界面直接显示。
 * Auth.code：invalid_credentials | need_totp | locked | disabled | must_change_password；
 * 扫码登录另有 qr_invalid（不是登录二维码）| qr_other_server（别的服务器的码）| qr_expired（已过期）。
 */
sealed class GalaxyException : Exception() {
    class Network(override val message: String) : GalaxyException()
    class Auth(val code: String, override val message: String) : GalaxyException()
    class Permission(override val message: String) : GalaxyException()
    class NotFound(override val message: String) : GalaxyException()
    class Protocol(override val message: String) : GalaxyException()
    class Cancelled : GalaxyException() {
        override val message: String get() = "cancelled"
    }
    class Other(override val message: String) : GalaxyException()
}
