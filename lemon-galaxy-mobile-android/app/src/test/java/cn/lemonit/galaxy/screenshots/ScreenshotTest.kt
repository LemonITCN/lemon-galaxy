package cn.lemonit.galaxy.screenshots

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.test.onNodeWithContentDescription
import cn.lemonit.galaxy.app.AppPermission
import cn.lemonit.galaxy.app.PermissionState
import cn.lemonit.galaxy.app.PermissionStatus
import cn.lemonit.galaxy.app.QrConfirmState
import cn.lemonit.galaxy.app.QrProblem
import cn.lemonit.galaxy.core.bridge.QrScanInfo
import cn.lemonit.galaxy.ui.qr.CameraAccess
import cn.lemonit.galaxy.ui.qr.QrConfirmScreen
import cn.lemonit.galaxy.ui.qr.QrScanScreen
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import cn.lemonit.galaxy.ui.settings.UpdateDialog
import cn.lemonit.galaxy.ui.settings.UpdateActions
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.app.RdpForward
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Looper
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onRoot
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.DeviceUpgrade
import cn.lemonit.galaxy.core.bridge.DeviceInfo
import cn.lemonit.galaxy.core.bridge.DeviceUpdateStage
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.onNodeWithText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import cn.lemonit.galaxy.app.ChatItem
import cn.lemonit.galaxy.app.EntryKind
import cn.lemonit.galaxy.app.HostItem
import cn.lemonit.galaxy.app.HostTree
import cn.lemonit.galaxy.app.LoginStep
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.app.Tab
import cn.lemonit.galaxy.app.TargetRef
import cn.lemonit.galaxy.core.CoreProvider
import cn.lemonit.galaxy.core.bridge.AgentTarget
import cn.lemonit.galaxy.core.bridge.AgentTargetKind
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.ApprovalDecision
import cn.lemonit.galaxy.core.bridge.ConversationConfig
import cn.lemonit.galaxy.core.bridge.FileEntry
import cn.lemonit.galaxy.core.bridge.InputEvent
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.core.mock.MockCore
import cn.lemonit.galaxy.core.mock.MockCursors
import cn.lemonit.galaxy.core.mock.MockData
import cn.lemonit.galaxy.core.platform.MemorySecureStore
import cn.lemonit.galaxy.data.AppLanguage
import cn.lemonit.galaxy.data.AppSettings
import cn.lemonit.galaxy.data.Prefs
import cn.lemonit.galaxy.data.VideoQuality
import cn.lemonit.galaxy.ui.ai.ConversationListScreen
import cn.lemonit.galaxy.ui.ai.ChatActions
import cn.lemonit.galaxy.ui.ai.ChatScreen
import cn.lemonit.galaxy.ui.ai.ChatSettings
import cn.lemonit.galaxy.ui.ai.ComposerSheet
import cn.lemonit.galaxy.ui.ai.ComposerState
import cn.lemonit.galaxy.ui.ai.RefSources
import cn.lemonit.galaxy.app.AiAvailability
import cn.lemonit.galaxy.app.MentionCandidate
import cn.lemonit.galaxy.app.Refs
import cn.lemonit.galaxy.app.mentionCandidates
import cn.lemonit.galaxy.ui.app.MainRoute
import cn.lemonit.galaxy.ui.components.Clock
import cn.lemonit.galaxy.ui.files.FileBrowserActions
import cn.lemonit.galaxy.ui.files.FileBrowserScreen
import cn.lemonit.galaxy.ui.files.FileMenuContent
import cn.lemonit.galaxy.ui.files.TransfersScreen
import cn.lemonit.galaxy.ui.files.SortKey
import cn.lemonit.galaxy.ui.files.TransferActions
import cn.lemonit.galaxy.ui.hosts.AddKind
import cn.lemonit.galaxy.ui.hosts.EntryEditorScreen
import cn.lemonit.galaxy.ui.hosts.FolderAction
import cn.lemonit.galaxy.ui.hosts.HostActionsContent
import cn.lemonit.galaxy.ui.hosts.HostKeyDialog
import cn.lemonit.galaxy.ui.hosts.HostsActions
import cn.lemonit.galaxy.ui.hosts.HostsFilter
import cn.lemonit.galaxy.ui.hosts.HostsScreen
import cn.lemonit.galaxy.ui.hosts.VaultKind
import cn.lemonit.galaxy.ui.hosts.VaultScreen
import cn.lemonit.galaxy.ui.hosts.sshViaText
import cn.lemonit.galaxy.ui.login.LoginScreen
import cn.lemonit.galaxy.ui.remote.CursorShapes
import cn.lemonit.galaxy.ui.remote.RemoteActions
import cn.lemonit.galaxy.ui.remote.RemoteDesktopScreen
import cn.lemonit.galaxy.ui.remote.RemotePanel
import cn.lemonit.galaxy.ui.remote.RemoteStatus
import cn.lemonit.galaxy.ui.remote.RemoteUi
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextReplacement
import cn.lemonit.galaxy.ui.remote.RemoteViewState
import cn.lemonit.galaxy.core.bridge.DisplayInfo
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.pinch
import cn.lemonit.galaxy.ui.remote.RecordingSavedDialog
import cn.lemonit.galaxy.core.bridge.RecordingInfo
import cn.lemonit.galaxy.ui.settings.AboutInfo
import cn.lemonit.galaxy.ui.settings.SettingsActions
import cn.lemonit.galaxy.ui.settings.SettingsHomeScreen
import cn.lemonit.galaxy.ui.settings.SettingsModel
import cn.lemonit.galaxy.ui.settings.SettingsPageScreen
import cn.lemonit.galaxy.app.SettingsPage
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.ui.settings.TotpAddSheet
import cn.lemonit.galaxy.ui.settings.TotpRemoveAlert
import cn.lemonit.galaxy.ui.settings.TwoFactorSection
import cn.lemonit.galaxy.app.TotpListState
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.core.bridge.TotpSetup
import cn.lemonit.galaxy.ui.terminal.TerminalActions
import cn.lemonit.galaxy.ui.terminal.TerminalScreen
import cn.lemonit.galaxy.ui.terminal.TerminalTabUi
import cn.lemonit.galaxy.ui.theme.GalaxyTheme
import cn.lemonit.galaxy.ui.components.elevatedVariant
import cn.lemonit.galaxy.ui.theme.TerminalThemes
import cn.lemonit.galaxy.ui.theme.ThemeMode
import com.github.takahirom.roborazzi.ExperimentalRoborazziApi
import com.github.takahirom.roborazzi.captureRoboImage
import com.github.takahirom.roborazzi.captureScreenRoboImage
import com.termux.view.TerminalView
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

private const val PHONE_ZH = "zh-rCN-w400dp-h860dp-port-xhdpi"
private const val PHONE_EN = "en-rUS-w400dp-h860dp-port-xhdpi"
private const val PHONE_TALL_ZH = "zh-rCN-w400dp-h1100dp-port-xhdpi"
private const val PHONE_TALL_EN = "en-rUS-w400dp-h1100dp-port-xhdpi"
private const val PHONE_LONG_ZH = "zh-rCN-w400dp-h1900dp-port-xhdpi"
private const val PHONE_LONG_EN = "en-rUS-w400dp-h1900dp-port-xhdpi"
private const val PHONE_LAND_ZH = "zh-rCN-w860dp-h400dp-land-xhdpi"
private const val PHONE_LAND_EN = "en-rUS-w860dp-h400dp-land-xhdpi"
private const val TABLET_ZH = "zh-rCN-w1280dp-h800dp-land-mdpi"
private const val TABLET_EN = "en-rUS-w1280dp-h800dp-land-mdpi"

/**
 * 主要页面截图（JVM 上用 Robolectric 渲染 Compose，Roborazzi 存 PNG，只生成不比对）。
 * 运行：./gradlew :app:testDebugUnitTest --tests '*ScreenshotTest*'
 * 产物：app/build/outputs/roborazzi/<页面>_<phone|land|tablet>_<zh|en>_<light|dark>.png
 */
@RunWith(AndroidJUnit4::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = PHONE_ZH)
class ScreenshotTest {
    @get:Rule
    val compose = createComposeRule()

    private val context: Context get() = ApplicationProvider.getApplicationContext()
    private val zh: Boolean get() = context.resources.configuration.locales[0].language == "zh"
    private var container: AppContainer? = null

    @Before
    fun setUp() {
        Clock.fixedNow = MockData.NOW
    }

    @After
    fun tearDown() {
        container?.connections?.disconnectAll()
        Clock.fixedNow = null
    }

    private fun size(): String {
        val c = context.resources.configuration
        return when {
            c.screenWidthDp >= 1000 -> "tablet"
            c.screenWidthDp > c.screenHeightDp -> "land"
            else -> "phone"
        }
    }

    private fun shot(name: String, dark: Boolean, content: @Composable () -> Unit) {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) { content() }
            }
        }
        compose.mainClock.advanceTimeBy(800)
        capture(name, dark)
    }

    private fun fileFor(name: String, dark: Boolean) = "build/outputs/roborazzi/${name}_${size()}_${if (zh) "zh" else "en"}_${if (dark) "dark" else "light"}.png"

    private fun capture(name: String, dark: Boolean) {
        compose.onRoot().captureRoboImage(fileFor(name, dark))
    }

    /** 弹框在单独的窗口里：截整个屏幕（含所有窗口）。 */
    @OptIn(ExperimentalRoborazziApi::class)
    private fun shotScreen(name: String, dark: Boolean, content: @Composable () -> Unit) {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) { content() }
            }
        }
        compose.mainClock.advanceTimeBy(800)
        captureScreenRoboImage(fileFor(name, dark))
    }

    /** 处理主线程消息并等真实时间（模拟内核在后台线程按真实时间推进）。 */
    private fun pump(ms: Long, until: () -> Boolean = { false }) {
        val end = System.currentTimeMillis() + ms
        while (System.currentTimeMillis() < end) {
            // 主线程上的 delay() 走 Robolectric 的时钟：跟着真实时间推进
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (until()) break
            Thread.sleep(30)
        }
        shadowOf(Looper.getMainLooper()).idle()
    }

    // ---------------- 登录 ----------------

    private fun login(step: LoginStep, dark: Boolean, error: String? = null) = shot("login_${step.name.lowercase()}", dark) {
        LoginScreen(Fixtures.login(step, error), isMock = true, onEdit = {}, onSubmitCredentials = {}, onSubmitTotp = {}, onSubmitNewPassword = {}, onBack = {}, onScan = {})
    }

    @Test fun loginZhLight() = login(LoginStep.CREDENTIALS, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun loginEnDark() = login(LoginStep.CREDENTIALS, true)

    @Test fun loginTotpZhDark() = login(LoginStep.TOTP, true)

    @Test @Config(qualifiers = PHONE_EN)
    fun loginChangePasswordEnLight() = login(LoginStep.CHANGE_PASSWORD, false, "Incorrect username or password")

    @Test @Config(qualifiers = TABLET_EN)
    fun loginTabletEnLight() = login(LoginStep.CREDENTIALS, false)

    // ---------------- 设备与主机 ----------------

    private val noHostsActions = object : HostsActions {
        override fun onFilter(f: HostsFilter) = Unit
        override fun onRefresh() = Unit
        override fun onItem(item: HostItem) = Unit
        override fun onFolderToggle(folder: cn.lemonit.galaxy.core.bridge.VaultEntry, expanded: Boolean) = Unit
        override fun onFolderMenu(folder: cn.lemonit.galaxy.core.bridge.VaultEntry, action: FolderAction) = Unit
        override fun onAdd(kind: AddKind) = Unit
        override fun onCredential(entry: cn.lemonit.galaxy.core.bridge.VaultEntry) = Unit
        override fun onSnippet(entry: cn.lemonit.galaxy.core.bridge.VaultEntry) = Unit
    }

    private fun hosts(dark: Boolean, filter: HostsFilter = HostsFilter(), name: String = "hosts") = shot(name, dark) {
        HostsScreen(Fixtures.hosts, filter, refreshing = false, actions = noHostsActions)
    }

    @Test fun hostsZhDark() = hosts(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsEnLight() = hosts(false)

    @Test fun hostsSearchZhLight() = hosts(false, HostsFilter(query = "prod"), "hosts_search")

    /** 设备与主机页右上角「更多」里的片段页（凭据、已知主机同一个页面结构） */
    @Test @Config(qualifiers = PHONE_EN)
    fun hostsSnippetsEnDark() = shot("hosts_snippets", true) { VaultScreen(VaultKind.SNIPPETS, Fixtures.hosts, noHostsActions, onBack = {}) }

    @Test fun hostsCredentialsZhLight() = shot("hosts_credentials", false) { VaultScreen(VaultKind.CREDENTIALS, Fixtures.hosts, noHostsActions, onBack = {}) }

    private fun hostSheet(dark: Boolean, deviceId: String, name: String) = shot(name, dark) {
        val item = HostTree.items(Fixtures.hosts).first { it is HostItem.Device && it.device.id == deviceId }
        SheetPreview {
            HostActionsContent(item, onAction = {}, canWake = Fixtures.hosts.canWake(deviceId))
        }
    }

    /** 离线、能远程开机的设备：面板里有「远程开机」与 i 说明 */
    @Test fun hostSheetWakeZhLight() = hostSheet(false, MockData.DEV_RENDER, "host_sheet_wake")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetWakeEnDark() = hostSheet(true, MockData.DEV_RENDER, "host_sheet_wake")

    @Test fun hostSheetZhLight() = hostSheet(false, MockData.DEV_OFFICE_PC, "host_sheet")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetEnDark() = hostSheet(true, MockData.DEV_WEB_01, "host_sheet")

    private fun sshSheet(dark: Boolean) = shot("host_sheet_ssh", dark) {
        val item = HostTree.items(Fixtures.hosts).first { it is HostItem.Ssh && it.entry.id == MockData.SSH_GITLAB } as HostItem.Ssh
        SheetPreview {
            HostActionsContent(item, onAction = {}, sshVia = sshViaText(Fixtures.hosts, item.host, null))
        }
    }

    @Test fun hostSheetSshZhLight() = sshSheet(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetSshEnDark() = sshSheet(true)

    // ---------------- 远程升级被控端 ----------------

    private fun upgradeSheet(dark: Boolean, deviceId: String, name: String, state: DeviceUpgrade?, edit: (DeviceInfo) -> DeviceInfo = { it }) = shot(name, dark) {
        val base = HostTree.items(Fixtures.hosts).first { it is HostItem.Device && it.device.id == deviceId } as HostItem.Device
        val item = base.copy(device = edit(base.device))
        SheetPreview {
            HostActionsContent(item, onAction = {}, canWake = Fixtures.hosts.canWake(deviceId), upgrade = state)
        }
    }

    private val upgradeOffline: (DeviceInfo) -> DeviceInfo = { it.copy(online = false, lanSeen = false, lastSeenAt = MockData.NOW - 60_000) }
    private val upgraded: (DeviceInfo) -> DeviceInfo = { it.copy(appVersion = MockData.UPGRADE_TO, updateVersion = "") }

    /** 有新版本：当前版本、新版本与「升级被控端」 */
    @Test fun hostSheetUpgradeZhLight() = upgradeSheet(false, MockData.DEV_WEB_01, "host_sheet_upgrade", null)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeEnDark() = upgradeSheet(true, MockData.DEV_BUILD_MAC, "host_sheet_upgrade", null)

    /** 点了之后：对方正在下载安装 */
    @Test fun hostSheetUpgradeInstallingZhDark() = upgradeSheet(true, MockData.DEV_WEB_01, "host_sheet_upgrade_installing", DeviceUpgrade.Installing(MockData.UPGRADE_TO))

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeInstallingEnLight() = upgradeSheet(false, MockData.DEV_WEB_01, "host_sheet_upgrade_installing", DeviceUpgrade.Installing(MockData.UPGRADE_TO))

    /** 对方已断开、正在替换重启（设备此时显示离线） */
    @Test fun hostSheetUpgradeRestartingZhLight() =
        upgradeSheet(false, MockData.DEV_WEB_01, "host_sheet_upgrade_restarting", DeviceUpgrade.Restarting(MockData.UPGRADE_TO), upgradeOffline)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeRestartingEnDark() =
        upgradeSheet(true, MockData.DEV_WEB_01, "host_sheet_upgrade_restarting", DeviceUpgrade.Restarting(MockData.UPGRADE_TO), upgradeOffline)

    /** 以新版本重新上线 */
    @Test fun hostSheetUpgradeDoneZhLight() =
        upgradeSheet(false, MockData.DEV_WEB_01, "host_sheet_upgrade_done", DeviceUpgrade.Done(MockData.UPGRADE_TO, alreadyLatest = false), upgraded)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeDoneEnDark() =
        upgradeSheet(true, MockData.DEV_WEB_01, "host_sheet_upgrade_done", DeviceUpgrade.Done(MockData.UPGRADE_TO, alreadyLatest = false), upgraded)

    /** 失败：显示原因，按钮变「重试」 */
    private fun upgradeFailed(dark: Boolean) = upgradeSheet(
        dark, MockData.DEV_BUILD_MAC, "host_sheet_upgrade_failed",
        DeviceUpgrade.Failed(
            if (zh) "10 分钟内没有以新版本 ${MockData.UPGRADE_TO} 重新上线（现在 0.1.0，离线）"
            else "Did not come back online with ${MockData.UPGRADE_TO} within 10 minutes (now 0.1.0, offline)",
        ),
    )

    @Test fun hostSheetUpgradeFailedZhDark() = upgradeFailed(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeFailedEnLight() = upgradeFailed(false)

    /** 有新版本但设备离线：按钮不可用（离线设备照常有远程开机） */
    @Test fun hostSheetUpgradeOfflineZhLight() = upgradeSheet(false, MockData.DEV_RENDER, "host_sheet_upgrade_offline", null)

    /** 列表：web-01 正在升级（离线中）标「升级中」，其余有新版本的标「可升级」 */
    private fun hostsUpgrading(dark: Boolean) = shot("hosts_upgrading", dark) {
        val data = Fixtures.hosts.copy(devices = Fixtures.hosts.devices.map { if (it.id == MockData.DEV_WEB_01) upgradeOffline(it) else it })
        HostsScreen(data, HostsFilter(), refreshing = false, actions = noHostsActions, upgrades = mapOf(MockData.DEV_WEB_01 to DeviceUpgrade.Restarting(MockData.UPGRADE_TO)))
    }

    @Test fun hostsUpgradingZhLight() = hostsUpgrading(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsUpgradingEnDark() = hostsUpgrading(true)

    // 被控端经服务器报的升级状态（别处发起的也有，本机没跟踪）：web-01 下载中 40%、正在重启、已完成、失败，列表与详情各一张

    /** web-01 带上服务器报的 [stage] 状态（文字按当前语言）；重启时离线，完成后已是新版本 */
    private fun serverUpgrade(stage: DeviceUpdateStage): (DeviceInfo) -> DeviceInfo = { d ->
        val base = when (stage) {
            DeviceUpdateStage.RESTARTING -> upgradeOffline(d)
            DeviceUpdateStage.DONE -> upgraded(d)
            else -> d
        }
        base.copy(updateState = MockData.updateState(stage, zh))
    }

    private fun serverUpgradeList(dark: Boolean, stage: DeviceUpdateStage, name: String) = shot(name, dark) {
        val edit = serverUpgrade(stage)
        val data = Fixtures.hosts.copy(devices = Fixtures.hosts.devices.map { if (it.id == MockData.DEV_WEB_01) edit(it) else it })
        HostsScreen(data, HostsFilter(), refreshing = false, actions = noHostsActions)
    }

    private fun serverUpgradeSheet(dark: Boolean, stage: DeviceUpdateStage, name: String) =
        upgradeSheet(dark, MockData.DEV_WEB_01, name, null, serverUpgrade(stage))

    /** 下载中：列表「升级中 40%」；详情四步停在「下载」、进度文字带剩余时间、进度条，按钮不可用 */
    @Test fun hostsUpgradeServerDownloadingZhLight() = serverUpgradeList(false, DeviceUpdateStage.DOWNLOADING, "hosts_upgrade_server_downloading")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsUpgradeServerDownloadingEnDark() = serverUpgradeList(true, DeviceUpdateStage.DOWNLOADING, "hosts_upgrade_server_downloading")

    @Test fun hostSheetUpgradeServerDownloadingZhLight() = serverUpgradeSheet(false, DeviceUpdateStage.DOWNLOADING, "host_sheet_upgrade_server_downloading")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeServerDownloadingEnDark() = serverUpgradeSheet(true, DeviceUpdateStage.DOWNLOADING, "host_sheet_upgrade_server_downloading")

    /** 正在重启（设备离线）：列表「正在重启」；详情四步到「重启」，不提供远程开机 */
    @Test fun hostsUpgradeServerRestartingZhDark() = serverUpgradeList(true, DeviceUpdateStage.RESTARTING, "hosts_upgrade_server_restarting")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsUpgradeServerRestartingEnLight() = serverUpgradeList(false, DeviceUpdateStage.RESTARTING, "hosts_upgrade_server_restarting")

    @Test fun hostSheetUpgradeServerRestartingZhDark() = serverUpgradeSheet(true, DeviceUpdateStage.RESTARTING, "host_sheet_upgrade_server_restarting")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeServerRestartingEnLight() = serverUpgradeSheet(false, DeviceUpdateStage.RESTARTING, "host_sheet_upgrade_server_restarting")

    /** 已完成：列表「已升级」（成功色）；详情对勾 +「已升级到 x」 */
    @Test fun hostsUpgradeServerDoneZhLight() = serverUpgradeList(false, DeviceUpdateStage.DONE, "hosts_upgrade_server_done")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsUpgradeServerDoneEnDark() = serverUpgradeList(true, DeviceUpdateStage.DONE, "hosts_upgrade_server_done")

    @Test fun hostSheetUpgradeServerDoneZhLight() = serverUpgradeSheet(false, DeviceUpdateStage.DONE, "host_sheet_upgrade_server_done")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeServerDoneEnDark() = serverUpgradeSheet(true, DeviceUpdateStage.DONE, "host_sheet_upgrade_server_done")

    /** 失败：列表「升级失败」（危险色）；详情警告图标 +「升级失败：原因」，按钮变「重试」 */
    @Test fun hostsUpgradeServerFailedZhDark() = serverUpgradeList(true, DeviceUpdateStage.FAILED, "hosts_upgrade_server_failed")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostsUpgradeServerFailedEnLight() = serverUpgradeList(false, DeviceUpdateStage.FAILED, "hosts_upgrade_server_failed")

    @Test fun hostSheetUpgradeServerFailedZhDark() = serverUpgradeSheet(true, DeviceUpdateStage.FAILED, "host_sheet_upgrade_server_failed")

    @Test @Config(qualifiers = PHONE_EN)
    fun hostSheetUpgradeServerFailedEnLight() = serverUpgradeSheet(false, DeviceUpdateStage.FAILED, "host_sheet_upgrade_server_failed")

    private fun hostKey(dark: Boolean, changed: Boolean) = shotScreen(if (changed) "ssh_host_key_changed" else "ssh_host_key", dark) {
        HostKeyDialog("10.0.2.15", 22, "ssh-ed25519", "SHA256:3EDwKv5fv67WpFIHRKfVmkbbTSnNckJjoNmrY5SyKAM", changed, onTrust = {}, onReject = {})
    }

    /** 经设备转发中的 RDP：主界面底部提示条 */
    // RDP 转发：主机列表顶部的「RDP 转发」分组（与 iOS 端一致）
    private fun rdpBanner(dark: Boolean) = shot("rdp_forward", dark) {
        HostsScreen(
            Fixtures.hosts, HostsFilter(), refreshing = false, actions = noHostsActions,
            rdpForwards = listOf(RdpForward("f1", MockData.RDP_FINANCE, "Finance PC", 53389), RdpForward("f2", "r-x", "WIN-SRV-2022", 53390)),
        )
    }

    @Test fun rdpForwardZhLight() = rdpBanner(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun rdpForwardEnDark() = rdpBanner(true)

    private val noUpdateActions = object : UpdateActions {
        override fun onDownload() = Unit
        override fun onInstall() = Unit
        override fun onDismiss() = Unit
    }

    private fun update(dark: Boolean, state: (cn.lemonit.galaxy.core.bridge.UpdateInfo) -> UpdateState, name: String) = shotScreen(name, dark) {
        UpdateDialog(state(MockData.update(zh)), "0.1.0", noUpdateActions)
    }

    @Test fun updateZhLight() = update(false, { UpdateState.Available(it) }, "update")

    @Test @Config(qualifiers = PHONE_EN)
    fun updateDownloadingEnDark() = update(true, { UpdateState.Downloading(it, it.size.toLong() * 37 / 100, it.size.toLong()) }, "update_downloading")

    @Test fun hostKeyZhLight() = hostKey(false, false)

    @Test fun hostKeyChangedZhDark() = hostKey(true, true)

    @Test @Config(qualifiers = PHONE_EN)
    fun hostKeyChangedEnLight() = hostKey(false, true)

    private fun editor(dark: Boolean) = shot("editor_ssh", dark) {
        val e = Fixtures.hosts.entry(MockData.SSH_GITLAB)
        EntryEditorScreen(EntryKind.SSH, e, null, e?.folderId, Fixtures.hosts, TerminalThemes.all(context), onSave = { _, _ -> }, onDelete = {}, onBack = {})
    }

    @Test fun editorZhDark() = editor(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun editorEnLight() = editor(false)

    // ---------------- 终端 ----------------

    private val noTerminalActions = object : TerminalActions {
        override fun onBack() = Unit
        override fun onSelect(id: Long) = Unit
        override fun onCloseTab(id: Long, kill: Boolean) = Unit
        override fun onNewSession() = Unit
        override fun onShowSessions() = Unit
        override fun onReconnect(id: Long) = Unit
        override fun onToggleInputBox() = Unit
        override fun onSendLine(text: String) = Unit
        override fun onSnippet(snippet: VaultData.Snippet) = Unit
        override fun onFontScale(bigger: Boolean) = Unit
        override fun onVoice() = Unit
        override fun onViewBound(id: Long, view: TerminalView?) = Unit
    }

    private fun terminal(dark: Boolean, inputBox: Boolean, themeId: String) {
        val session = Fixtures.terminalSession(Fixtures.terminalSample(zh))
        val second = Fixtures.terminalSession("")
        val tabs = listOf(
            TerminalTabUi(1, "demo@web-01: ~", "web-01 (nginx)", Fixtures.tabStatus(), session, false),
            TerminalTabUi(2, "gitlab", "gitlab", cn.lemonit.galaxy.app.TabStatus.Detached, second, true),
        )
        shot(if (inputBox) "terminal_inputbox" else "terminal", dark) {
            TerminalScreen(
                tabs = tabs, activeId = 1, path = Fixtures.path, theme = TerminalThemes.find(context, themeId), fontSizeSp = 12,
                inputBox = inputBox, snippets = Fixtures.hosts.snippets.map { it.data as VaultData.Snippet }, voiceAvailable = true,
                actions = noTerminalActions,
            )
        }
    }

    @Test fun terminalZhDark() = terminal(true, false, "lemon-dark")

    @Test @Config(qualifiers = PHONE_EN)
    fun terminalEnLight() = terminal(false, true, "github-light")

    @Test @Config(qualifiers = PHONE_EN)
    fun terminalDraculaEnDark() = terminal(true, false, "dracula")

    // ---------------- 文件 ----------------

    private val noFileActions = object : FileBrowserActions {
        override fun onBack() = Unit
        override fun onOpen(entry: FileEntry) = Unit
        override fun onMenu(entry: FileEntry) = Unit
        override fun onUp() = Unit
        override fun onHome() = Unit
        override fun onRefresh() = Unit
        override fun onUpload() = Unit
        override fun onNewFolder() = Unit
        override fun onSort(key: SortKey) = Unit
        override fun onToggleHidden() = Unit
    }

    private val noTransferActions = object : TransferActions {
        override fun onPause(id: Long) = Unit
        override fun onResume(id: Long) = Unit
        override fun onCancel(id: Long) = Unit
        override fun onRetry(id: Long) = Unit
        override fun onClearFinished() = Unit
    }

    /** 右上角「传输」带进行中的个数角标 */
    private fun files(dark: Boolean) = shot("files", dark) { FileBrowserScreen("web-01 (nginx)", Fixtures.files(zh), noFileActions, activeTransfers = 2) }

    @Test fun filesZhLight() = files(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun filesEnDark() = files(true)

    private fun fileMenu(dark: Boolean) = shot("file_menu", dark) {
        val e = Fixtures.files(zh).entries.first { it.name == "deploy.sh" }
        SheetPreview { FileMenuContent(e) {} }
    }

    @Test fun fileMenuZhDark() = fileMenu(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun fileMenuEnLight() = fileMenu(false)

    /** 传输页（文件页右上角「传输」、设置里「传输记录」进） */
    private fun transfers(dark: Boolean, name: String = "transfers", items: Boolean = true) = shot(name, dark) {
        TransfersScreen(if (items) Fixtures.transfers(zh) else emptyList(), noTransferActions, onBack = {})
    }

    @Test fun transfersZhDark() = transfers(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun transfersEnLight() = transfers(false)

    @Test fun transfersEmptyZhLight() = transfers(false, "transfers_empty", items = false)

    /** 在当前目录下搜索的结果（显示完整路径）。 */
    @Test fun fileSearchZhDark() = shot("file_search", true) {
        val base = Fixtures.files(zh)
        val hits = base.entries.filter { it.name.contains("o") }
        FileBrowserScreen("web-01 (nginx)", base.copy(searchResults = hits), noFileActions)
    }

    /** 改权限表单（底部面板里的内容）。 */
    private fun fileChmod(dark: Boolean) = shot("file_chmod", dark) {
        val e = Fixtures.files(zh).entries.first { it.name == "deploy.sh" }
        val mode = remember { mutableStateOf(e.mode and 0x1FFu) }
        val octal = remember { mutableStateOf(mode.value.toString(8)) }
        SheetPreview {
            cn.lemonit.galaxy.ui.files.ChmodForm(e.name, e.kind, mode.value, octal.value, onMode = { m, o -> mode.value = m; octal.value = o })
        }
    }

    @Test fun fileChmodZhLight() = fileChmod(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun fileChmodEnDark() = fileChmod(true)

    /** 文本编辑器（有未保存的修改，「保存」可点）。 */
    private fun fileEditor(dark: Boolean) = shot("file_editor", dark) {
        cn.lemonit.galaxy.ui.files.FileEditorScreen(
            name = "deploy.sh", path = "/home/demo/projects/lemon-galaxy/deploy.sh",
            text = "#!/usr/bin/env bash\nset -euo pipefail\n\ncd \"\$(dirname \"\$0\")\"\ngit pull --ff-only\n./gradlew assembleRelease\nsystemctl restart galaxy\n",
            error = null, saving = false, onChange = {}, dirty = true, onSave = {}, onBack = {},
        )
    }

    @Test fun fileEditorZhLight() = fileEditor(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun fileEditorEnDark() = fileEditor(true)

    // ---------------- 终端面板 ----------------

    /** 片段面板（可搜索，插入 / 执行）。 */
    private fun terminalSnippets(dark: Boolean) = shot("terminal_snippets", dark) {
        SheetPreview {
            cn.lemonit.galaxy.ui.terminal.SnippetsContent(Fixtures.hosts.snippets.map { it.data as VaultData.Snippet }, {}, {})
        }
    }

    @Test fun terminalSnippetsZhLight() = terminalSnippets(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun terminalSnippetsEnDark() = terminalSnippets(true)

    /** 会话面板：本机打开的会话 + 被控端上的会话。 */
    private fun terminalSessions(dark: Boolean) = shot("terminal_sessions", dark) {
        val tabs = listOf(
            TerminalTabUi(1, "demo@web-01: ~", "web-01 (nginx)", Fixtures.tabStatus(), Fixtures.terminalSession(""), false),
            TerminalTabUi(2, "gitlab", "gitlab", cn.lemonit.galaxy.app.TabStatus.Detached, Fixtures.terminalSession(""), true),
        )
        val remote = listOf(
            cn.lemonit.galaxy.core.bridge.TerminalSessionInfo("t-7f3a", "htop", MockData.NOW - 3_600_000, attached = false),
            cn.lemonit.galaxy.core.bridge.TerminalSessionInfo("t-91c2", "tail -f /var/log/nginx/access.log", MockData.NOW - 600_000, attached = true),
        )
        SheetPreview {
            cn.lemonit.galaxy.ui.terminal.SessionsPanel(
                tabs, 1, if (zh) "web-01 (nginx) 上的会话" else "Sessions on web-01 (nginx)", remote, emptySet(), {}, {}, {}, {},
            )
        }
    }

    @Test fun terminalSessionsZhDark() = terminalSessions(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun terminalSessionsEnLight() = terminalSessions(false)

    // ---------------- 远程桌面 ----------------

    private val noRemoteActions = object : RemoteActions {
        override fun onInput(events: List<InputEvent>) = Unit
        override fun onDisplay(id: UInt) = Unit
        override fun onQuality(q: VideoQuality) = Unit
        override fun onMouseMode(on: Boolean) = Unit
        override fun onClipboardSend() = Unit
        override fun onClipboardGet() = Unit
        override fun onDisconnect() = Unit
    }

    private fun remote(
        dark: Boolean,
        name: String,
        menu: Boolean = false,
        panel: RemotePanel? = null,
        keyboard: Boolean = false,
        privacy: Boolean = false,
        soundOn: Boolean = true,
        recording: Boolean = false,
        displays: List<DisplayInfo>? = null,
        addDisplay: Boolean = false,
        edit: (RemoteUi) -> RemoteUi = { it },
        /** 显示悬浮话筒（模拟识别器）；非空时确认卡片里已有这段文字 */
        voiceDraft: String? = null,
        /** 画面上有转圈（无限动画）时为假：不打开自动推进等空闲，免得等不到 */
        settle: Boolean = true,
        then: (RemoteViewState) -> Unit = {},
    ) {
        val bytes = context.assets.open("mock/desktop_preview.jpg").use { it.readBytes() }
        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size).asImageBitmap()
        val view = RemoteViewState()
        val base = Fixtures.remote(zh)
            .let { if (privacy) it.copy(privacySupported = true, privacyAllowed = true, privacyOn = true) else it }
            .let { if (displays != null) it.copy(displays = displays) else it }
            .copy(audioOn = soundOn, recordingSince = if (recording) MockData.NOW - 83_000 else null)
            .let(edit)
        val ui = mutableStateOf(base)
        val actions = object : RemoteActions by noRemoteActions {
            override fun onDisplay(id: UInt) {
                ui.value = ui.value.copy(displayId = id)
            }
        }
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) {
                    RemoteDesktopScreen(
                        ui = ui.value,
                        actions = actions,
                        video = { m -> Image(bmp, null, contentScale = ContentScale.FillBounds, modifier = m) },
                        initialMenuOpen = menu,
                        initialPanel = panel,
                        initialKeyboard = keyboard,
                        initialAddDisplay = addDisplay,
                        state = view,
                        voice = if (voiceDraft != null) mockVoice() else null,
                        initialVoiceDraft = voiceDraft?.takeIf { it.isNotEmpty() },
                    )
                }
            }
        }
        compose.mainClock.advanceTimeBy(800)
        if (settle) {
            // 手势要跟着时钟走：做手势时打开自动推进，做完再停住截图
            compose.mainClock.autoAdvance = true
            then(view)
            compose.waitForIdle()
            compose.mainClock.autoAdvance = false
        }
        compose.mainClock.advanceTimeBy(400)
        capture(name, dark)
    }

    private fun mockVoice(): cn.lemonit.galaxy.app.voice.VoiceInputController {
        val core = cn.lemonit.galaxy.core.mock.MockCore { name -> java.io.File("src/mock/assets/$name").readBytes() }
        val client = core.newGalaxyClient(cn.lemonit.galaxy.core.platform.MemorySecureStore(), object : cn.lemonit.galaxy.core.bridge.ClientListener {
            override fun onState(state: cn.lemonit.galaxy.core.bridge.ClientState) = Unit
            override fun onDevicesChanged() = Unit
            override fun onVaultChanged() = Unit
            override fun onSessionRevoked() = Unit
        })
        return cn.lemonit.galaxy.app.voice.VoiceInputController(client, context, mock = true)
    }

    /** 悬浮话筒（右下，与左侧鼠标按键同样式）+ 屏幕上方的确认卡片 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteVoiceDraftZhDark() = remote(true, "remote_voice_draft", voiceDraft = "帮我把这个文件发给张经理，下午三点前要。")

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteVoiceDraftEnLight() = remote(false, "remote_voice_draft", voiceDraft = "Please send this file to Alex before 3 pm.")

    /** 只有话筒（没有确认卡片） */
    @Test @Config(qualifiers = PHONE_ZH)
    fun remoteVoicePadPortraitZhLight() = remote(false, "remote_voice_pad", voiceDraft = "")

    private val threeDisplays = listOf(
        DisplayInfo(1u, "Built-in Retina Display", 2560u, 1440u, 2.0f, true, false),
        DisplayInfo(2u, "DELL U2723QE", 2560u, 1440u, 1.0f, false, false),
        DisplayInfo(3u, "LG HDR 4K", 3840u, 2160u, 1.5f, false, false),
    )

    /** 收起：右边缘只有一个贴边把手（绿点 = 直连，黄点 = 中转；圆点 = 几块屏） */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteHandleZhDark() = remote(true, "remote_handle", displays = threeDisplays)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remoteHandlePortraitZhLight() = remote(false, "remote_handle", displays = threeDisplays)

    /** 展开：右侧竖排菜单（不滚动） */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteMenuZhDark() = remote(true, "remote_menu", menu = true, displays = threeDisplays)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteMenuEnLight() = remote(false, "remote_menu", menu = true)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remoteMenuPortraitZhDark() = remote(true, "remote_menu", menu = true, displays = threeDisplays)

    /** 二级面板：显示器 / 画质 / 视图 / 连接 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelDisplayZhDark() = remote(true, "remote_panel_display", panel = RemotePanel.DISPLAY, displays = threeDisplays)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePanelDisplayEnLight() = remote(false, "remote_panel_display", panel = RemotePanel.DISPLAY, displays = threeDisplays)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remotePanelDisplayPortraitZhDark() = remote(true, "remote_panel_display", panel = RemotePanel.DISPLAY, displays = threeDisplays)

    /** 二级面板：快捷键 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelShortcutsZhDark() = remote(true, "remote_panel_shortcuts", panel = RemotePanel.SHORTCUTS)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePanelShortcutsEnDark() = remote(true, "remote_panel_shortcuts", panel = RemotePanel.SHORTCUTS)

    /** 被控端是 Mac：Cmd、Cmd+Tab、聚焦、调度中心、关窗、退出、强退、锁屏 + 编辑一组（两端同一份清单） */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelShortcutsMacZhLight() = remote(false, "remote_panel_shortcuts_mac", panel = RemotePanel.SHORTCUTS, edit = { it.copy(platform = cn.lemonit.galaxy.core.bridge.Platform.MACOS) })

    /** 被控端是 Mac：侧边菜单为显示器、键盘、所有窗口、更多 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteMenuMacZhDark() = remote(true, "remote_menu_mac", menu = true, displays = threeDisplays, edit = { it.copy(platform = cn.lemonit.galaxy.core.bridge.Platform.MACOS) })

    /** 被控端是 Mac：「更多」里是操作方式、快捷键、工具、断开 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelMoreMacZhDark() = remote(true, "remote_panel_more_mac", panel = RemotePanel.MORE, edit = { it.copy(platform = cn.lemonit.galaxy.core.bridge.Platform.MACOS) })

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePanelMoreMacEnLight() = remote(false, "remote_panel_more_mac", panel = RemotePanel.MORE, edit = { it.copy(platform = cn.lemonit.galaxy.core.bridge.Platform.MACOS) })

    /** 被控端是 Mac：从「更多」进的工具，标题左边带返回 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelToolsMacZhDark() = remote(true, "remote_panel_tools_mac", panel = RemotePanel.TOOLS, edit = { it.copy(platform = cn.lemonit.galaxy.core.bridge.Platform.MACOS) })

    /** 二级面板：工具（声音开、隐私屏关） */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelToolsZhDark() = remote(true, "remote_panel_tools", panel = RemotePanel.TOOLS)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePanelToolsEnLight() = remote(false, "remote_panel_tools", panel = RemotePanel.TOOLS)

    /** 隐私屏已开：方块高亮 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePrivacyZhDark() = remote(true, "remote_privacy", panel = RemotePanel.TOOLS, privacy = true)

    /** 声音已关：方块不高亮、图标为静音 */
    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteSoundOffEnLight() = remote(false, "remote_sound_off", panel = RemotePanel.TOOLS, soundOn = false)

    /** 录像中：工具里红色停止方块 + 计时，菜单“工具”项带红点 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteRecordingZhDark() = remote(true, "remote_recording", panel = RemotePanel.TOOLS, recording = true)

    /** 录像中、菜单收起：左上角红点 + 计时，把手上的点变红 */
    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteRecordingBadgeEnLight() = remote(false, "remote_recording_badge", recording = true)

    /** 在把手上上滑：切到下一块显示器，上方提示“显示器 2 / 3” */
    private fun displaySwitch(dark: Boolean) = remote(dark, "remote_display_switch", displays = threeDisplays) {
        compose.onNodeWithTag("remote-dock-handle").performTouchInput {
            down(center)
            repeat(8) { moveBy(Offset(0f, -12f)) }
            up()
        }
    }

    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteDisplaySwitchZhDark() = displaySwitch(true)

    // ---------------- 虚拟屏 ----------------

    private val myVirtual = DisplayInfo(101u, "LemonGalaxy Display 1", 2560u, 1440u, 1.0f, false, true)

    /** 自己加了一块虚拟屏并正在看它 */
    private fun withMyVirtual(u: RemoteUi) = u.copy(displays = u.displays + myVirtual, displayId = myVirtual.id, myVirtualIds = setOf(myVirtual.id))

    /** 加满 3 块 */
    private fun withFullVirtual(u: RemoteUi): RemoteUi {
        val mine = (1..3).map { n -> DisplayInfo((100 + n).toUInt(), "LemonGalaxy Display $n", 1920u, 1080u, 1.0f, false, true) }
        // 正在看最后一块：卡片横排自动滚到最右，看得见置灰的「加虚拟屏」
        return u.copy(displays = u.displays + mine, displayId = mine.last().id, myVirtualIds = mine.map { it.id }.toSet())
    }

    /** 显示器面板：虚拟屏卡片带「虚拟屏」，自己加的再带「我加的」和右上角删除；最后是虚线框「加虚拟屏 1 / 3」 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelVirtualZhDark() = remote(true, "remote_panel_virtual", panel = RemotePanel.DISPLAY, edit = ::withMyVirtual)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePanelVirtualEnLight() = remote(false, "remote_panel_virtual", panel = RemotePanel.DISPLAY, edit = ::withMyVirtual)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remotePanelVirtualPortraitZhDark() = remote(true, "remote_panel_virtual", panel = RemotePanel.DISPLAY, edit = ::withMyVirtual)

    /** 加满：虚线框卡片置灰 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePanelVirtualFullZhDark() = remote(true, "remote_panel_virtual_full", panel = RemotePanel.DISPLAY, edit = ::withFullVirtual)

    /** 加虚拟屏表单（在显示器面板内展开）：默认 1920×1080 @ 60 Hz，标题旁「已加 1 / 3」 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteAddDisplayZhDark() = remote(true, "remote_add_display", panel = RemotePanel.DISPLAY, addDisplay = true, edit = ::withMyVirtual)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteAddDisplayEnLight() = remote(false, "remote_add_display", panel = RemotePanel.DISPLAY, addDisplay = true, edit = ::withMyVirtual)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remoteAddDisplayPortraitZhDark() = remote(true, "remote_add_display", panel = RemotePanel.DISPLAY, addDisplay = true, edit = ::withMyVirtual)

    @Test @Config(qualifiers = PHONE_EN)
    fun remoteAddDisplayPortraitEnDark() = remote(true, "remote_add_display", panel = RemotePanel.DISPLAY, addDisplay = true, edit = ::withMyVirtual)

    /** 自定义分辨率填了超出范围的值、刷新率选自定义：按钮置灰，输入框下方写出合法范围 */
    private fun addDisplayCustom(dark: Boolean) = remote(dark, "remote_add_display_custom", panel = RemotePanel.DISPLAY, addDisplay = true) {
        compose.onNodeWithTag("vd-custom-res").performScrollTo().performClick()
        compose.onNodeWithTag("vd-width").performScrollTo().performTextReplacement("9000")
        compose.onNodeWithTag("vd-custom-hz").performScrollTo().performClick()
    }

    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteAddDisplayCustomZhDark() = addDisplayCustom(true)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteAddDisplayCustomEnLight() = addDisplayCustom(false)

    /** 已加满 3 块：主按钮置灰并写「已加满 3 块」 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteAddDisplayFullZhDark() = remote(true, "remote_add_display_full", panel = RemotePanel.DISPLAY, addDisplay = true, edit = ::withFullVirtual)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteDisplaySwitchEnLight() = displaySwitch(false)

    /** 双指捏合放大：画面保持比例，超出部分裁掉，上方显示缩放倍数 */
    private fun zoomed(dark: Boolean) = remote(dark, "remote_zoomed") {
        compose.onNodeWithTag("remote-surface").performTouchInput {
            val c = Offset(width * 0.3f, height * 0.4f)
            pinch(c - Offset(40f, 0f), c - Offset(200f, 0f), c + Offset(40f, 0f), c + Offset(200f, 0f), 400)
        }
    }

    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteZoomedZhDark() = zoomed(true)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remoteZoomedPortraitZhLight() = zoomed(false)

    private fun recordingSaved(dark: Boolean) = shotScreen("remote_recording_saved", dark) {
        val path = "Android/data/cn.lemonit.galaxy/files/Movies/LemonGalaxy/LemonGalaxy-Office PC-20261121-213000.mp4"
        RecordingSavedDialog(
            RecordingInfo(listOf("/storage/emulated/0/$path"), 83_400u, 12_874_342u),
            location = path,
            canSaveToGallery = true,
            onShare = {}, onSaveToGallery = {}, onDismiss = {},
        )
    }

    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteRecordingSavedZhLight() = recordingSaved(false)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteRecordingSavedEnDark() = recordingSaved(true)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteKeyboardEnLight() = remote(false, "remote_keyboard", keyboard = true)

    @Test @Config(qualifiers = TABLET_ZH)
    fun remoteTabletZhDark() = remote(true, "remote_panel_display", panel = RemotePanel.DISPLAY, displays = threeDisplays)

    /** 断线自动重连：最后一帧变暗 + 转圈 + 一行字 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteReconnectingZhDark() = remote(true, "remote_reconnecting", settle = false, edit = { it.copy(status = RemoteStatus.RECONNECTING) })

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remoteReconnectingEnLight() = remote(false, "remote_reconnecting", settle = false, edit = { it.copy(status = RemoteStatus.RECONNECTING) })

    /** 重连都不成：原因 + 重试 / 关闭 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remoteFailedZhDark() = remote(true, "remote_failed", edit = { it.copy(status = RemoteStatus.FAILED, error = "设备离线") })

    // ---------------- 本地指针按远端光标形状画 ----------------

    /**
     * 鼠标模式、被控端报光标形状（模拟 Windows 主屏 1920×1080、缩放 1.25，形状 40×40）：指针画远端的形状，
     * 热点对准光标位置，和画面里一样大（画面缩得很小时有下限）。[visible] 为假时远端隐藏了光标：画半透明内置箭头。
     */
    private fun pointer(
        dark: Boolean,
        name: String,
        kind: MockCursors.Kind,
        x: Int,
        y: Int,
        visible: Boolean = true,
        zoom: Float = 1f,
    ) = remote(
        dark, name,
        edit = { u ->
            val shape = CursorShapes.convert(MockCursors.shape(kind, u.display?.scale ?: 1f))
            u.copy(clientCursor = true, cursorShapes = true, cursorShape = shape, cursorX = x, cursorY = y)
        },
    ) { view ->
        if (!visible) view.pointer.hostReport(x, y, false, MockData.NOW)
        if (zoom > 1f) {
            val (vx, vy) = view.viewport.toView(x, y)
            view.viewport = view.viewport.zoomedTo(zoom, vx, vy)
        }
    }

    /** 终端文字上：I 形 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePointerIbeamZhDark() = pointer(true, "remote_pointer_ibeam", MockCursors.Kind.IBEAM, 520, 330)

    @Test @Config(qualifiers = PHONE_ZH)
    fun remotePointerIbeamPortraitZhLight() = pointer(false, "remote_pointer_ibeam", MockCursors.Kind.IBEAM, 520, 330)

    /** 文件列表上：手形 */
    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePointerHandEnLight() = pointer(false, "remote_pointer_hand", MockCursors.Kind.HAND, 1490, 324)

    /** 桌面空白处：箭头 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePointerArrowZhLight() = pointer(false, "remote_pointer_arrow", MockCursors.Kind.ARROW, 1400, 840)

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePointerArrowEnDark() = pointer(true, "remote_pointer_arrow", MockCursors.Kind.ARROW, 1400, 840)

    /** 放大 3 倍：形状跟着画面变大 */
    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun remotePointerZoomedZhDark() = pointer(true, "remote_pointer_zoomed", MockCursors.Kind.IBEAM, 520, 330, zoom = 3f)

    /** 远端隐藏了光标（如全屏播视频）：半透明内置箭头，位置仍看得见 */
    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun remotePointerHiddenEnDark() = pointer(true, "remote_pointer_hidden", MockCursors.Kind.IBEAM, 520, 330, visible = false)

    // ---------------- AI ----------------

    private val noChatActions = object : ChatActions {
        override fun onBack() = Unit
        override fun onNewChat() = Unit
        override fun onDelete() = Unit
        override fun onRetry() = Unit
        override fun onSend() = Unit
        override fun onQuickReply(text: String) = Unit
        override fun onStop() = Unit
        override fun onModel(model: cn.lemonit.galaxy.core.bridge.AiModel) = Unit
        override fun onMode(mode: AiMode, trustMinutes: UInt?) = Unit
        override fun onPlanFirst(on: Boolean) = Unit
        override fun onDecide(callId: String, decision: ApprovalDecision) = Unit
        override fun onAnswer(questionId: String, answer: String) = Unit
        override fun onSecret(requestId: String, secret: CharArray) = Unit
    }

    private val chatSettings get() = ChatSettings(Fixtures.models.items, Fixtures.models.items[0], AiMode.CONFIRM_DANGEROUS, AiMode.FULL_TRUST, false)

    private fun chatSources() = RefSources(
        targets = mentionCandidates(Fixtures.hosts),
        snippets = Fixtures.hosts.snippets.map { e -> (e.data as VaultData.Snippet).let { MentionCandidate(Refs.snippet(e.id, it.label), null, true, it.command) } },
        placeName = { Refs.placeName(Fixtures.hosts, it) },
    )

    private fun conversation(dark: Boolean, later: Boolean) {
        val ui = if (later) Fixtures.conversationLater(zh) else Fixtures.conversation(zh, Fixtures.preview(context))
        shot(if (later) "ai_conversation_later" else "ai_conversation", dark) {
            ChatScreen(
                ui.id, ui.title, AiAvailability.READY, null, chatSettings, ui.items, ui.running,
                remember { ComposerState() }, chatSources(), noChatActions,
            )
        }
    }

    @Test fun aiConversationZhDark() = conversation(true, false)

    @Test @Config(qualifiers = PHONE_LONG_EN)
    fun aiConversationEnLight() = conversation(false, false)

    @Test @Config(qualifiers = PHONE_LONG_ZH)
    fun aiConversationLaterZhLight() = conversation(false, true)

    @Test @Config(qualifiers = PHONE_EN)
    fun aiConversationLaterEnDark() = conversation(true, true)

    private fun aiList(dark: Boolean) = shot("ai_list", dark) {
        ConversationListScreen(Fixtures.summaries(zh), onOpen = {}, onNew = {}, onDelete = {})
    }

    @Test fun aiListZhDark() = aiList(true)

    @Test @Config(qualifiers = PHONE_EN)
    fun aiListEnLight() = aiList(false)

    /** 新对话：问候语居中、输入框在下方；带引用标签与 @ 候选。 */
    private fun aiNew(dark: Boolean, name: String, availability: AiAvailability = AiAvailability.READY, mention: Boolean = false) = shot(name, dark) {
        val composer = remember {
            ComposerState(
                text = if (mention) (if (zh) "看看 @we" else "Check @we") else "",
                refs = if (mention) listOf(Refs.device(MockData.DEV_BUILD_MAC, "Build Mac"), Refs.activity(context.getString(cn.lemonit.galaxy.R.string.ai_ref_activity))) else emptyList(),
            )
        }
        ChatScreen(null, "", availability, null, chatSettings, emptyList(), false, composer, chatSources(), noChatActions)
    }

    @Test fun aiNewZhLight() = aiNew(false, "ai_new")

    @Test @Config(qualifiers = PHONE_EN)
    fun aiNewEnDark() = aiNew(true, "ai_new")

    @Test fun aiNewMentionZhLight() = aiNew(false, "ai_new_mention", mention = true)

    @Test fun aiNoModelsZhLight() = aiNew(false, "ai_no_models", AiAvailability.NO_MODELS)

    @Test @Config(qualifiers = PHONE_EN)
    fun aiDisabledEnLight() = aiNew(false, "ai_disabled", AiAvailability.DISABLED)

    /** 输入框的底部弹层（截整个屏幕，弹层在单独窗口里）。 */
    private fun aiSheet(dark: Boolean, name: String, sheet: ComposerSheet) = shotScreen(name, dark) {
        ChatScreen(null, "", AiAvailability.READY, null, chatSettings, emptyList(), false, remember { ComposerState() }, chatSources(), noChatActions, initialSheet = sheet)
    }

    @Test fun aiSheetPlusZhLight() = aiSheet(false, "ai_sheet_plus", ComposerSheet.PLUS)

    @Test fun aiSheetModelZhDark() = aiSheet(true, "ai_sheet_model", ComposerSheet.MODEL)

    @Test @Config(qualifiers = PHONE_EN)
    fun aiSheetModeEnLight() = aiSheet(false, "ai_sheet_mode", ComposerSheet.MODE)

    @Test fun aiSheetTargetsZhLight() = aiSheet(false, "ai_sheet_targets", ComposerSheet.TARGETS)

    /** 档位面板里选了「完全信任」：时限在同一面板里展开。 */
    @Test fun aiSheetTrustZhDark() = aiSheet(true, "ai_sheet_trust", ComposerSheet.TRUST)

    @Test fun aiSheetPlusEnDark() = aiSheet(true, "ai_sheet_plus", ComposerSheet.PLUS)

    /** 对话列表：模型加载失败时列表上方说明并可重试。 */
    private fun aiListUnavailable(dark: Boolean) = shot("ai_list_failed", dark) {
        ConversationListScreen(
            Fixtures.summaries(zh), onOpen = {}, onNew = {}, onDelete = {},
            availability = AiAvailability.FAILED, loadError = if (zh) "连不上服务器" else "Cannot reach the server",
        )
    }

    @Test fun aiListFailedZhLight() = aiListUnavailable(false)

    @Test @Config(qualifiers = PHONE_EN)
    fun aiListFailedEnDark() = aiListUnavailable(true)

    // ---------------- 设置 ----------------

    private val noSettingsActions = object : SettingsActions {
        override fun onPrefs(block: (Prefs) -> Prefs) = Unit
        override fun onLanguage(lang: AppLanguage) = Unit
        override fun onChangePassword() = Unit
        override fun onLogout() = Unit
        override fun onAppLock(enabled: Boolean) = Unit
        override fun onLicenses() = Unit
        override fun onSource() = Unit
    }

    /** 设置各页的示例数据：已开启两步验证（2 个验证器）、有新版本、相机没授权。 */
    private fun settingsModel(dark: Boolean, totpOn: Boolean = true) = SettingsModel(
        prefs = Prefs(
            themeMode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT,
            terminalTheme = "nord",
            terminalFontSize = 14,
            appLock = true,
            defaultQuality = VideoQuality.HD,
        ),
        language = if (zh) AppLanguage.ZH else AppLanguage.EN,
        user = Fixtures.user.copy(totpEnabled = totpOn),
        server = Fixtures.server,
        totpEnabled = totpOn,
        themes = TerminalThemes.all(context),
        about = AboutInfo("0.1.0", "0.1.0-mock", true),
        biometricAvailable = true,
        clientState = ClientState.ONLINE,
        update = UpdateState.Available(MockData.update(zh)),
        permissions = listOf(
            PermissionState(AppPermission.CAMERA, if (dark) PermissionStatus.REQUEST else PermissionStatus.SETTINGS),
            PermissionState(AppPermission.MICROPHONE, PermissionStatus.GRANTED),
            PermissionState(AppPermission.INSTALL_PACKAGES, PermissionStatus.GRANTED),
        ),
        canExportLog = true,
        totpList = TotpListState.Loaded(if (totpOn) totpAuths() else emptyList()),
        activeTransfers = 2,
    )

    /** 设置首页：账号卡 + 两步验证状态卡 + 分组行（「传输记录」一行显示进行中的个数）。 */
    private fun settingsHome(dark: Boolean, name: String = "settings_home", totpOn: Boolean = true) = shot(name, dark) {
        SettingsHomeScreen(settingsModel(dark, totpOn), noSettingsActions)
    }

    /** 设置的二级页（手机上压栈打开，带返回）。 */
    private fun settingsPage(page: SettingsPage, dark: Boolean) = shot("settings_${page.name.lowercase()}", dark) {
        SettingsPageScreen(page, settingsModel(dark), noSettingsActions, onBack = {})
    }

    // ---------------- 两步验证（一个账号多个验证器） ----------------

    private fun totpAuths() = listOf(
        TotpAuthenticator(1, "iPhone", MockData.NOW - 42 * 86_400_000L, MockData.NOW - 2 * 3_600_000L),
        TotpAuthenticator(2, if (zh) "工作手机" else "Work phone", MockData.NOW - 6 * 86_400_000L, 0),
    )

    private val totpSetup = TotpSetup("JBSWY3DPEHPK3PXPLGALAXY2", "otpauth://totp/LemonGalaxy:alice?secret=JBSWY3DPEHPK3PXPLGALAXY2&issuer=LemonGalaxy")

    /** 设置页的「两步验证」一节单独截：已开启 2 个验证器 / 未开启 / 列表读失败。 */
    private fun totpSection(dark: Boolean, name: String, enabled: Boolean, list: TotpListState) = shot(name, dark) {
        Column(Modifier.fillMaxSize().background(cn.lemonit.galaxy.ui.theme.Galaxy.colors.groupedBackground).padding(top = 24.dp)) {
            TwoFactorSection(enabled, list, noSettingsActions)
        }
    }

    @Test fun settingsTotpOnZhLight() = totpSection(false, "settings_totp_on", true, TotpListState.Loaded(totpAuths()))

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsTotpOnEnDark() = totpSection(true, "settings_totp_on", true, TotpListState.Loaded(totpAuths()))

    @Test fun settingsTotpOffZhDark() = totpSection(true, "settings_totp_off", false, TotpListState.Loaded(emptyList()))

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsTotpOffEnLight() = totpSection(false, "settings_totp_off", false, TotpListState.Loaded(emptyList()))

    @Test fun settingsTotpFailedZhLight() = totpSection(false, "settings_totp_failed", true, TotpListState.Failed("连不上服务器"))

    /** 添加面板（已开启，再加一台手机：多一栏「已有验证器的验证码」）。 */
    private fun totpAddSheet(dark: Boolean, enabled: Boolean, name: String) = shotScreen(name, dark) {
        Column(Modifier.fillMaxSize().background(cn.lemonit.galaxy.ui.theme.Galaxy.colors.groupedBackground)) {
            TwoFactorSection(enabled, TotpListState.Loaded(if (enabled) totpAuths() else emptyList()), noSettingsActions)
        }
        TotpAddSheet(enabled = enabled, setup = { totpSetup }, add = { _, _, _ -> }, onDone = {}, onDismiss = {})
    }

    @Test fun settingsTotpAddZhLight() = totpAddSheet(false, true, "settings_totp_add")

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsTotpAddEnDark() = totpAddSheet(true, true, "settings_totp_add")

    @Test fun settingsTotpEnableZhDark() = totpAddSheet(true, false, "settings_totp_enable")

    /** 删除确认：输入任一个验证器的验证码；最后一个时说明会关闭两步验证。 */
    private fun totpRemove(dark: Boolean, last: Boolean, name: String) = shotScreen(name, dark) {
        val auths = totpAuths()
        Column(Modifier.fillMaxSize().background(cn.lemonit.galaxy.ui.theme.Galaxy.colors.groupedBackground).padding(top = 24.dp)) {
            TwoFactorSection(true, TotpListState.Loaded(if (last) auths.take(1) else auths), noSettingsActions)
        }
        TotpRemoveAlert(auths[if (last) 0 else 1], isLast = last, remove = { _, _ -> }, onDone = {}, onDismiss = {})
    }

    @Test fun settingsTotpRemoveZhLight() = totpRemove(false, false, "settings_totp_remove")

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsTotpRemoveEnDark() = totpRemove(true, false, "settings_totp_remove")

    @Test fun settingsTotpRemoveLastZhDark() = totpRemove(true, true, "settings_totp_remove_last")

    @Test @Config(qualifiers = PHONE_TALL_ZH)
    fun settingsHomeZhLight() = settingsHome(false)

    @Test @Config(qualifiers = PHONE_TALL_EN)
    fun settingsHomeEnDark() = settingsHome(true)

    /** 两步验证未开启：橙色状态卡 + 「开启」按钮。 */
    @Test @Config(qualifiers = PHONE_TALL_ZH)
    fun settingsHomeTotpOffZhLight() = settingsHome(false, "settings_home_tf_off", totpOn = false)

    @Test @Config(qualifiers = PHONE_TALL_EN)
    fun settingsHomeTotpOffEnDark() = settingsHome(true, "settings_home_tf_off", totpOn = false)

    @Test @Config(qualifiers = PHONE_TALL_ZH)
    fun settingsAccountZhLight() = settingsPage(SettingsPage.ACCOUNT, false)

    @Test @Config(qualifiers = PHONE_TALL_EN)
    fun settingsAccountEnDark() = settingsPage(SettingsPage.ACCOUNT, true)

    @Test fun settingsAppearanceZhLight() = settingsPage(SettingsPage.APPEARANCE, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsAppearanceEnDark() = settingsPage(SettingsPage.APPEARANCE, true)

    @Test @Config(qualifiers = PHONE_LONG_ZH)
    fun settingsTerminalZhLight() = settingsPage(SettingsPage.TERMINAL, false)

    @Test @Config(qualifiers = PHONE_LONG_EN)
    fun settingsTerminalEnDark() = settingsPage(SettingsPage.TERMINAL, true)

    @Test fun settingsLanguageZhLight() = settingsPage(SettingsPage.LANGUAGE, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsLanguageEnDark() = settingsPage(SettingsPage.LANGUAGE, true)

    @Test fun settingsRemoteZhLight() = settingsPage(SettingsPage.REMOTE, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsRemoteEnDark() = settingsPage(SettingsPage.REMOTE, true)

    @Test fun settingsAiZhLight() = settingsPage(SettingsPage.AI, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsAiEnDark() = settingsPage(SettingsPage.AI, true)

    @Test fun settingsPrivacyZhLight() = settingsPage(SettingsPage.PRIVACY, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsPrivacyEnDark() = settingsPage(SettingsPage.PRIVACY, true)

    @Test fun settingsAboutZhLight() = settingsPage(SettingsPage.ABOUT, false)

    @Test @Config(qualifiers = PHONE_EN)
    fun settingsAboutEnDark() = settingsPage(SettingsPage.ABOUT, true)

    // ---------------- 平板双栏（真实 AppContainer + 模拟内核） ----------------

    private fun appContainer(dark: Boolean): AppContainer {
        val core = MockCore { name -> context.assets.open(name).use { it.readBytes() } }
        core.coreInit(CoreProvider.configFor(context))
        CoreProvider.install(core)
        val c = AppContainer(context, core, MemorySecureStore(), AppSettings.inMemory(Prefs(themeMode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT)))
        runBlocking { c.client.login(Fixtures.server.address, "alice", "password", null) }
        c.account.restore()
        c.hosts.reload()
        c.agents.loadModels()
        pump(500) { c.agents.models.value != null }
        container = c
        return c
    }

    private fun app(name: String, dark: Boolean, c: AppContainer, nav: Navigator, settle: Long = 600, until: () -> Boolean = { false }) {
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = if (dark) ThemeMode.DARK else ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) {
                    MainRoute(c, remember { nav })
                }
            }
        }
        compose.mainClock.advanceTimeBy(300)
        val end = System.currentTimeMillis() + settle
        while (System.currentTimeMillis() < end) {
            pump(60)
            compose.mainClock.advanceTimeBy(100)
            if (until()) break
        }
        compose.mainClock.advanceTimeBy(800)
        capture(name, dark)
    }

    @Test @Config(qualifiers = TABLET_ZH)
    fun tabletHostsTerminalZhDark() {
        val c = appContainer(true)
        val target = TargetRef.Device(MockData.DEV_WEB_01)
        val tab = c.terminals.open(target)
        val nav = Navigator(Tab.HOSTS).apply { push(Route.Terminal(target)) }
        app("app_hosts_terminal", true, c, nav, settle = 2500) { tab.status.value == cn.lemonit.galaxy.app.TabStatus.Connected }
        tab.sendText("ls -la\r")
        pump(800)
        tab.sendText("df -h\r")
        pump(800)
        compose.mainClock.advanceTimeBy(500)
        capture("app_hosts_terminal", true)
    }

    @Test @Config(qualifiers = TABLET_EN)
    fun tabletAiEnLight() {
        val c = appContainer(false)
        val m = MockData.models().first()
        val conv = runBlocking {
            c.agents.create(ConversationConfig(m.providerId, m.id, emptyList(), AiMode.CONFIRM_DANGEROUS, false, null, null))
        }
        conv.send("It is almost out of disk, please clean up", listOf(Refs.device(MockData.DEV_WEB_01, "web-01 (nginx)")))
        pump(15_000) { conv.ui.value.items.any { it is ChatItem.Tool && it.phase == cn.lemonit.galaxy.app.ToolPhase.AWAITING } }
        c.agents.refreshList()
        val nav = Navigator(Tab.AI).apply { push(Route.Conversation(conv.ui.value.id)) }
        app("app_ai", false, c, nav)
    }

    @Test @Config(qualifiers = TABLET_ZH)
    fun tabletFilesZhLight() {
        val c = appContainer(false)
        c.transfers.seed(Fixtures.transfers(true))
        val nav = Navigator(Tab.HOSTS).apply { push(Route.Files(TargetRef.Device(MockData.DEV_BUILD_MAC))) }
        app("app_files", false, c, nav, settle = 1500)
    }

    /** 手机：开着终端会话回到主机页，标签栏上方出现「会话」胶囊（与 iOS 端一致）。 */
    @Test
    fun appSessionsCapsuleZhLight() {
        val c = appContainer(false)
        val target = TargetRef.Device(MockData.DEV_WEB_01)
        val tab = c.terminals.open(target)
        val nav = Navigator(Tab.HOSTS)
        app("app_sessions_capsule", false, c, nav, settle = 2500) { tab.status.value == cn.lemonit.galaxy.app.TabStatus.Connected }
    }

    @Test @Config(qualifiers = PHONE_EN)
    fun appSessionsCapsuleEnDark() {
        val c = appContainer(true)
        c.terminals.open(TargetRef.Device(MockData.DEV_WEB_01))
        c.terminals.open(TargetRef.Device(MockData.DEV_BUILD_MAC))
        val nav = Navigator(Tab.HOSTS)
        app("app_sessions_capsule", true, c, nav, settle = 2500)
    }

    /** 平板设置三栏：侧栏 + 设置首页（中栏）+ 默认的「账号与安全」（右栏，首页那一行高亮）。 */
    @Test @Config(qualifiers = TABLET_EN)
    fun tabletSettingsEnDark() {
        val c = appContainer(true)
        val nav = Navigator(Tab.SETTINGS)
        app("app_settings", true, c, nav, settle = 1200) { c.account.totpList.value is TotpListState.Loaded }
    }

    /**
     * 手机：真实 AppContainer + 模拟内核走一遍设置宿主：点首页「账号与安全」压栈进二级页，
     * 在二级页里点「修改密码」，面板由宿主弹出；返回后回到设置首页。
     */
    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun appSettingsSubpageDialogZhLight() {
        val c = appContainer(false)
        val nav = Navigator(Tab.SETTINGS)
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) { MainRoute(c, remember { nav }) }
            }
        }
        compose.mainClock.advanceTimeBy(500)
        compose.mainClock.autoAdvance = true
        compose.onNodeWithText("账号与安全").performClick()
        compose.waitForIdle()
        assertEquals(Route.Settings(SettingsPage.ACCOUNT), nav.top)
        compose.onNodeWithText("修改密码").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("当前密码").assertExists()
        captureScreenRoboImage(fileFor("app_settings_subpage_dialog", false))
        nav.pop()
        compose.waitForIdle()
        compose.onNodeWithText("隐私与权限").assertExists()
    }

    /** 平板上选了「外观」：中栏那一行高亮，右栏换成外观页。 */
    @Test @Config(qualifiers = TABLET_ZH)
    fun tabletSettingsAppearanceZhLight() {
        val c = appContainer(false)
        val nav = Navigator(Tab.SETTINGS).apply { push(Route.Settings(SettingsPage.APPEARANCE)) }
        app("app_settings_appearance", false, c, nav, settle = 1200) { c.account.totpList.value is TotpListState.Loaded }
    }

    /**
     * 真实 AppContainer + 模拟内核走一遍远程升级：点设备打开详情 → 点「升级被控端」（不再确认），
     * 面板不关、就地显示进度；对方以新版本重新上线后列表刷新（版本号变了、不再标「可升级」）。
     */
    @OptIn(ExperimentalRoborazziApi::class)
    @Test
    fun appHostUpgradeZhLight() {
        val c = appContainer(false)
        val nav = Navigator(Tab.HOSTS)
        val id = MockData.DEV_WEB_01
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = ThemeMode.LIGHT) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) { MainRoute(c, remember { nav }) }
            }
        }
        compose.mainClock.advanceTimeBy(500)
        // 点按要跟着时钟走：点的时候打开自动推进，等面板弹出；点完升级立刻停住（之后有转圈，等不到空闲）
        compose.mainClock.autoAdvance = true
        compose.onNodeWithText("web-01 (nginx)").performClick()
        compose.waitForIdle()
        compose.onNodeWithTag("upgrade_button").assertIsEnabled().performClick()
        compose.mainClock.autoAdvance = false

        fun settle(ms: Long, until: () -> Boolean) {
            val end = System.currentTimeMillis() + ms
            while (System.currentTimeMillis() < end && !until()) {
                pump(60)
                compose.mainClock.advanceTimeBy(100)
            }
            pump(60)
            compose.mainClock.advanceTimeBy(400)
        }

        settle(5_000) { c.upgrades.state(id) is DeviceUpgrade.Installing }
        assertTrue("应在升级中，实际 ${c.upgrades.state(id)}", c.upgrades.state(id) is DeviceUpgrade.Installing)
        // 面板没关，进度就地显示
        compose.onNodeWithTag("upgrade_card").assertExists()
        captureScreenRoboImage(fileFor("app_host_upgrade_installing", false))

        settle(15_000) { c.upgrades.state(id) is DeviceUpgrade.Done && c.hosts.data.value.device(id)?.appVersion == MockData.UPGRADE_TO }
        assertEquals(DeviceUpgrade.Done(MockData.UPGRADE_TO, alreadyLatest = false), c.upgrades.state(id))
        assertEquals(MockData.UPGRADE_TO, c.hosts.data.value.device(id)?.appVersion)
        assertEquals("", c.hosts.data.value.device(id)?.updateVersion)
        compose.onNodeWithTag("upgrade_card").assertExists()
        captureScreenRoboImage(fileFor("app_host_upgrade_done", false))
    }

    @Test @Config(qualifiers = TABLET_EN)
    fun tabletHostsEmptyDetailEnLight() {
        val c = appContainer(false)
        val nav = Navigator(Tab.HOSTS)
        app("app_hosts", false, c, nav, settle = 600)
    }

    // ---------------- 扫码登录（手机确认别的设备登录） ----------------

    private val qrCode = "lemongalaxy://login?v=1&s=galaxy.example.com%3A7443%23sha256-q3Vb1oX9mH2c7uY0kN4t&t=abc-DEF_123&k=BwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwcHBwc"

    /** 截图里代替相机画面：深色背景上一块显示器，屏上一张白底二维码。 */
    @Composable
    private fun FakeCameraView() {
        val matrix = remember { com.google.zxing.qrcode.QRCodeWriter().encode(qrCode, com.google.zxing.BarcodeFormat.QR_CODE, 0, 0, mapOf(com.google.zxing.EncodeHintType.MARGIN to 0)) }
        Box(Modifier.fillMaxSize().background(Color(0xFF8A8F98)), contentAlignment = Alignment.Center) {
            Box(Modifier.size(320.dp, 380.dp).background(Color(0xFF2A2D33)), contentAlignment = Alignment.Center) {
                androidx.compose.foundation.Canvas(Modifier.size(200.dp).background(Color.White).padding(16.dp)) {
                    val cell = size.width / matrix.width
                    for (y in 0 until matrix.height) for (x in 0 until matrix.width) {
                        if (matrix.get(x, y)) drawRect(Color.Black, Offset(x * cell, y * cell), androidx.compose.ui.geometry.Size(cell + 0.5f, cell + 0.5f))
                    }
                }
            }
        }
    }

    private fun qrScan(dark: Boolean, name: String, access: CameraAccess, message: String? = null, lookingUp: Boolean = false) = shot(name, dark) {
        QrScanScreen(access, message, onBack = {}, onOpenSettings = {}, lookingUp = lookingUp, preview = { FakeCameraView() })
    }

    @Test @Config(qualifiers = PHONE_LAND_EN)
    fun qrScanLandEnDark() = qrScan(true, "qr_scan", CameraAccess.GRANTED, "Not a LemonGalaxy sign-in QR code")

    /** 扫到登录二维码，正在读取 */
    @Test fun qrScanLookingUpZhDark() = qrScan(true, "qr_scan_looking_up", CameraAccess.GRANTED, lookingUp = true)

    /** 读取失败（过期）在扫码页提示，接着扫 */
    @Test fun qrScanExpiredZhLight() = qrScan(false, "qr_scan_expired", CameraAccess.GRANTED, "二维码已过期，请在那台设备上刷新后重新扫码")

    @Test fun qrScanZhLight() = qrScan(false, "qr_scan", CameraAccess.GRANTED)

    @Test @Config(qualifiers = PHONE_EN)
    fun qrScanNotOursEnDark() = qrScan(true, "qr_scan_not_ours", CameraAccess.GRANTED, "Not a LemonGalaxy sign-in QR code")

    @Test fun qrScanDeniedZhLight() = qrScan(false, "qr_scan_denied", CameraAccess.DENIED)

    @Test @Config(qualifiers = PHONE_EN)
    fun qrScanDeniedEnDark() = qrScan(true, "qr_scan_denied", CameraAccess.DENIED)

    private val qrWorker = QrScanInfo("DESKTOP-7Q2K1", "worker", "windows", "Windows 11 24H2", "0.1.42", "203.0.113.24", MockData.NOW + 150_000, true)
    private val qrMac = QrScanInfo("Alice-MacBook-Pro", "control", "macos", "macOS 27.2", "0.1.42", "203.0.113.24", MockData.NOW + 150_000, true)
    private val qrIpad = QrScanInfo("Alice-iPad", "mobile", "ios", "iPadOS 27.1", "0.1.42", "198.51.100.7", MockData.NOW + 150_000, false)

    private fun qrConfirm(dark: Boolean, name: String, state: QrConfirmState) = shot(name, dark) {
        QrConfirmScreen(state, Fixtures.user, onApprove = {}, onCancel = {}, onRescan = {})
    }

    @Test fun qrConfirmZhLight() = qrConfirm(false, "qr_confirm", QrConfirmState.Ready(qrWorker))

    @Test @Config(qualifiers = PHONE_EN)
    fun qrConfirmEnDark() = qrConfirm(true, "qr_confirm", QrConfirmState.Ready(qrWorker))

    @Test fun qrConfirmMacZhDark() = qrConfirm(true, "qr_confirm_mac", QrConfirmState.Ready(qrMac))

    /** 只登录、不涉及远程控制（iPad） */
    @Test @Config(qualifiers = PHONE_EN)
    fun qrConfirmIpadEnLight() = qrConfirm(false, "qr_confirm_ipad", QrConfirmState.Ready(qrIpad))

    @Test fun qrConfirmIpadZhLight() = qrConfirm(false, "qr_confirm_ipad", QrConfirmState.Ready(qrIpad))

    @Test fun qrConfirmApprovingZhLight() = qrConfirm(false, "qr_confirm_approving", QrConfirmState.Approving(qrWorker))

    @Test fun qrConfirmCheckingZhDark() = qrConfirm(true, "qr_confirm_checking", QrConfirmState.Checking)

    @Test fun qrConfirmOtherServerZhLight() =
        qrConfirm(false, "qr_confirm_failed", QrConfirmState.Failed(QrProblem.OtherServer("other.example.net:7443", "galaxy.example.com:7443")))

    @Test @Config(qualifiers = PHONE_EN)
    fun qrConfirmExpiredEnDark() = qrConfirm(true, "qr_confirm_failed", QrConfirmState.Failed(QrProblem.Expired))

    @Test @Config(qualifiers = PHONE_LAND_ZH)
    fun qrConfirmLandZhLight() = qrConfirm(false, "qr_confirm", QrConfirmState.Ready(qrWorker))

    /** 真实 AppContainer + 模拟内核：系统相机打开登录链接 → 进确认页 → 确认后提示并返回。 */
    @Test @Config(qualifiers = TABLET_ZH)
    fun tabletQrLinkZhLight() {
        val c = appContainer(false)
        val nav = Navigator(Tab.HOSTS)
        c.qr.offerLink(qrCode)
        app("app_qr_confirm", false, c, nav, settle = 3000) { c.qr.state.value is QrConfirmState.Ready }
        assertEquals(Route.QrConfirm, nav.top)
        assertTrue(c.qr.state.value is QrConfirmState.Ready)
        compose.mainClock.autoAdvance = true
        compose.onNodeWithTag("qr_approve").performClick()
        compose.mainClock.autoAdvance = false
        val end = System.currentTimeMillis() + 3000
        while (System.currentTimeMillis() < end && nav.top == Route.QrConfirm) {
            pump(60)
            compose.mainClock.advanceTimeBy(100)
        }
        assertEquals(null, nav.top)
        assertEquals(QrConfirmState.Idle, c.qr.state.value)
    }

    /** 主界面顶栏「+」菜单里的「扫码登录」进扫码页（模拟环境没有相机权限：显示说明和去设置开启） */
    @Test
    fun appScanEntryZhDark() {
        val c = appContainer(true)
        val nav = Navigator(Tab.HOSTS)
        compose.mainClock.autoAdvance = false
        compose.setContent {
            GalaxyTheme(mode = ThemeMode.DARK) {
                Surface(color = MaterialTheme.colorScheme.background, modifier = Modifier.fillMaxSize()) { MainRoute(c, remember { nav }) }
            }
        }
        compose.mainClock.advanceTimeBy(500)
        compose.mainClock.autoAdvance = true
        compose.onNodeWithContentDescription("新建").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("扫码登录").performClick()
        compose.waitForIdle()
        assertEquals(Route.QrScan, nav.top)
    }

    /** 面板内容按真实底部面板的样子渲染：浮层配色（灰底白卡片 / 深色 #1C1C1E 底 #2C2C2E 卡片）。 */
    @Composable
    private fun SheetPreview(content: @Composable () -> Unit) {
        androidx.compose.runtime.CompositionLocalProvider(
            cn.lemonit.galaxy.ui.theme.LocalGalaxyColors provides cn.lemonit.galaxy.ui.theme.Galaxy.colors.elevatedVariant(),
        ) {
            Box(Modifier.fillMaxSize().background(cn.lemonit.galaxy.ui.theme.Galaxy.colors.groupedBackground).padding(top = 12.dp)) { content() }
        }
    }
}
