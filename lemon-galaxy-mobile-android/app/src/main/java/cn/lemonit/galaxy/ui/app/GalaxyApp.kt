package cn.lemonit.galaxy.ui.app

import android.content.Intent
import android.content.res.Configuration
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.ContentTransform
import androidx.compose.animation.core.CubicBezierEasing
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AccountController
import cn.lemonit.galaxy.app.AppContainer
import cn.lemonit.galaxy.app.Navigator
import cn.lemonit.galaxy.app.QrLink
import cn.lemonit.galaxy.app.RdpLinks
import cn.lemonit.galaxy.app.Route
import cn.lemonit.galaxy.app.SecretPromptBroker
import cn.lemonit.galaxy.app.SettingsPage
import cn.lemonit.galaxy.app.Tab
import cn.lemonit.galaxy.core.CoreProvider
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.FloatingTabBar
import cn.lemonit.galaxy.ui.components.FloatingTabBarInset
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.LocalBottomBarInset
import cn.lemonit.galaxy.ui.components.LocalGlassState
import cn.lemonit.galaxy.ui.components.SidebarItem
import cn.lemonit.galaxy.ui.components.TabBarItem
import cn.lemonit.galaxy.ui.components.ToastHost
import cn.lemonit.galaxy.ui.components.glassSource
import cn.lemonit.galaxy.ui.hosts.HostKeyDialog
import cn.lemonit.galaxy.ui.hosts.RdpMissingClientDialog
import cn.lemonit.galaxy.ui.hosts.SecretAskDialog
import cn.lemonit.galaxy.ui.icons.AppMark
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.login.LoginRoute
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.GalaxyTheme
import cn.lemonit.galaxy.ui.theme.isDarkTheme
import dev.chrisbanes.haze.rememberHazeState

/** 应用根：主题、应用锁、登录 / 主界面切换、SSH 交互提示框、一次性提示。 */
@Composable
fun GalaxyApp(container: AppContainer, locked: Boolean, onUnlock: () -> Unit) {
    val prefs by container.settings.prefs.collectAsState()
    GalaxyTheme(prefs.themeMode, prefs.palette, prefs.dynamicColor) {
        SystemBarAppearance(isDarkTheme(prefs.themeMode))
        val signedIn by container.account.signedIn.collectAsState()
        var restored by remember { mutableStateOf(false) }
        LaunchedEffect(Unit) {
            // 内核读本地会话并解密，放到后台线程
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { container.account.restore() }
            restored = true
        }
        LaunchedEffect(signedIn) { if (signedIn) container.onSignedIn() }
        val locale = LocalConfiguration.current.locales[0]
        LaunchedEffect(locale) { container.setCoreLocale(locale.language == "zh") }
        // 系统相机 / 浏览器打开的 lemongalaxy://login? 链接（已登录时由 MainRoute 接手进确认页）：
        // 未登录时，管理后台的服务器地址码填进登录页，扫码登录的码提示先登录
        val pendingLink by container.qr.pendingLink.collectAsState()
        val signInFirst = stringResource(R.string.qr_sign_in_first)
        LaunchedEffect(restored, signedIn, pendingLink) {
            // 以账号的最新状态为准（恢复登录刚完成时界面上的 signedIn 可能还没跟上）
            if (pendingLink == null || !restored || container.account.signedIn.value) return@LaunchedEffect
            val link = container.qr.takeLink() ?: return@LaunchedEffect
            val server = AccountController.parseScanned(link)
            if (server != null) container.account.edit { it.copy(server = server) } else container.toast(signInFirst)
        }
        Box(Modifier.fillMaxSize().background(Galaxy.colors.groupedBackground)) {
            when {
                !restored -> Unit
                !signedIn -> LoginRoute(container.account, CoreProvider.isMock, container::toast)
                else -> MainRoute(container, locked = locked)
            }
            ToastHost(container.messages, Modifier.align(Alignment.TopCenter))
            if (locked) LockScreen(onUnlock)
        }
        SecretPromptHost(container.prompts)
    }
}

/** 状态栏图标随应用主题深浅（应用里可以单独选深色 / 浅色，不一定跟系统一致）。 */
@Composable
private fun SystemBarAppearance(dark: Boolean) {
    val view = LocalView.current
    if (view.isInEditMode) return
    SideEffect {
        val window = (view.context as? android.app.Activity)?.window ?: return@SideEffect
        val c = WindowCompat.getInsetsController(window, view)
        c.isAppearanceLightStatusBars = !dark
        c.isAppearanceLightNavigationBars = !dark
    }
}

@Composable
fun LockScreen(onUnlock: () -> Unit) {
    // 返回键不能绕过锁屏：直接退到后台
    val activity = androidx.compose.ui.platform.LocalContext.current as? android.app.Activity
    androidx.activity.compose.BackHandler { activity?.moveTaskToBack(true) }
    val c = Galaxy.colors
    Box(
        Modifier
            .fillMaxSize()
            .background(c.groupedBackground)
            // 有了触摸处理，锁屏才成为命中目标，下面的界面收不到点击和长按；这里把事件全部吃掉
            .pointerInput(Unit) {
                awaitPointerEventScope {
                    while (true) {
                        awaitPointerEvent().changes.forEach { it.consume() }
                    }
                }
            },
        contentAlignment = Alignment.Center,
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.padding(32.dp)) {
            Image(AppMark, null, Modifier.size(72.dp))
            Spacer(Modifier.height(22.dp))
            Icon(Lucide.LockFill, null, tint = c.secondaryLabel, modifier = Modifier.size(22.dp))
            Spacer(Modifier.height(10.dp))
            Text(stringResource(R.string.lock_title), style = Galaxy.type.title3, color = c.label)
            Spacer(Modifier.height(28.dp))
            IosButton(stringResource(R.string.lock_unlock), onUnlock, Modifier.widthIn(max = 260.dp), style = ButtonStyle.Filled)
        }
    }
}

/** 内核 SecretPrompt 弹框：密码 / 私钥口令 / 键盘交互问题，以及主机密钥确认。 */
@Composable
fun SecretPromptHost(broker: SecretPromptBroker) {
    val req by broker.request.collectAsState()
    when (val r = req) {
        null -> Unit
        is SecretPromptBroker.Request.Ask -> SecretAskDialog(
            key = r.id, title = r.title, prompt = r.prompt, echo = r.echo,
            onSubmit = { broker.respond(it) }, onCancel = { broker.respond(null) },
        )
        is SecretPromptBroker.Request.HostKey -> HostKeyDialog(
            host = r.host, port = r.port, keyType = r.keyType, fingerprint = r.fingerprint, changed = r.changed,
            onTrust = { broker.respondHostKey(true) }, onReject = { broker.respondHostKey(false) },
        )
    }
}

private data class TabSpec(val tab: Tab, val label: Int, val icon: ImageVector, val selectedIcon: ImageVector)

// 与 iOS 端同一顺序：主机、设置
private val TABS = listOf(
    TabSpec(Tab.HOSTS, R.string.nav_hosts, Lucide.Server, Lucide.ServerFill),
    TabSpec(Tab.SETTINGS, R.string.nav_settings, Lucide.Settings, Lucide.Settings),
)

/** 宽屏判断：平板横屏或可折叠展开时用双栏。 */
@Composable
fun isWideLayout(): Boolean {
    val c = LocalConfiguration.current
    return c.screenWidthDp >= 840 || (c.screenWidthDp >= 600 && c.orientation == Configuration.ORIENTATION_LANDSCAPE)
}

/** 手机上一屏显示的内容：标签页首页（[route] 为空）或压栈打开的页面；[depth] 用来判断前进还是返回。 */
private data class PhoneScreen(val route: Route?, val depth: Int)

private val IosEasing = CubicBezierEasing(0.2f, 0.85f, 0.25f, 1f)

private fun pushTransition(from: PhoneScreen, to: PhoneScreen): ContentTransform {
    val ms = 380
    val fullscreen = (from.route?.fullscreen == true) || (to.route?.fullscreen == true)
    return when {
        // 远程桌面、扫一扫会转屏 / 开相机：淡入淡出
        fullscreen || to.depth == from.depth -> fadeIn(tween(220)) togetherWith fadeOut(tween(180))
        to.depth > from.depth ->
            (slideInHorizontally(tween(ms, easing = IosEasing)) { it } togetherWith slideOutHorizontally(tween(ms, easing = IosEasing)) { -it / 3 } + fadeOut(tween(ms), 0.6f))
        else ->
            (slideInHorizontally(tween(ms, easing = IosEasing)) { -it / 3 } + fadeIn(tween(ms), 0.6f) togetherWith slideOutHorizontally(tween(ms, easing = IosEasing)) { it })
                .apply { targetContentZIndex = -1f }
    }
}

@Composable
fun MainRoute(container: AppContainer, navigator: Navigator = remember { Navigator() }, locked: Boolean = false) {
    val nav = navigator
    BackHandler(enabled = nav.stack.isNotEmpty()) { nav.pop() }
    val context = LocalContext.current
    val openUrl: (String) -> Unit = { url -> runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } }
    val wide = isWideLayout()
    val top = nav.top
    // 更新下载的通知点进来：切到设置标签（更新框在设置里弹），回到首页
    val updateOpens by container.updates.openRequests.collectAsState()
    LaunchedEffect(updateOpens) {
        if (updateOpens == 0) return@LaunchedEffect
        while (nav.stack.isNotEmpty() && nav.top !is Route.Remote) nav.pop()
        nav.selectTab(Tab.SETTINGS)
    }
    // 系统相机 / 浏览器打开的扫码登录链接：进确认页（不是登录二维码时提示）
    val pendingLink by container.qr.pendingLink.collectAsState()
    val notLoginCode = stringResource(R.string.qr_scan_not_ours)
    // 应用锁没解开前先不取（链接留在队列里），解锁后再进确认页（与 iOS 端一致）
    LaunchedEffect(pendingLink, locked) {
        if (locked) return@LaunchedEffect
        val link = pendingLink?.let { container.qr.takeLink() } ?: return@LaunchedEffect
        val code = QrLink.normalized(link)
        if (code == null) {
            container.toastError(notLoginCode)
            return@LaunchedEffect
        }
        // 正开着确认页时先取消上一个请求
        if (nav.top == Route.QrConfirm) container.qr.leave()
        container.qr.inspect(code)
        if (nav.top == Route.QrScan || nav.top == Route.QrConfirm) nav.replace(Route.QrConfirm) else nav.push(Route.QrConfirm)
    }
    // 确认页离开时（返回、切换标签等）没确认的请求告诉服务器取消
    val qrOpen = nav.stack.any { it == Route.QrConfirm }
    var qrWasOpen by remember { mutableStateOf(false) }
    LaunchedEffect(qrOpen) {
        if (qrWasOpen && !qrOpen) container.qr.leave()
        qrWasOpen = qrOpen
    }
    val rdpMissing by container.rdp.missingClient.collectAsState()
    if (rdpMissing) RdpMissingClientDialog(onInstall = { openUrl(RdpLinks.PLAY_STORE) }, onDismiss = container.rdp::dismissMissingClient)
    val rdpLaunch by container.rdp.launchSheet.collectAsState()
    rdpLaunch?.let { t ->
        cn.lemonit.galaxy.ui.hosts.RdpLaunchSheet(
            t,
            onOpen = { container.rdp.launchTarget(t) },
            onStop = { container.rdp.close(t.forwardId) },
            onDismiss = container.rdp::dismissLaunchSheet,
        )
    }
    // 会话：记下最近看的是哪个（胶囊上显示它），打开设备终端时的接续询问
    val activeTerminal by container.terminals.active.collectAsState()
    LaunchedEffect(top, activeTerminal) {
        when (top) {
            is Route.Remote -> container.sessions.last = SessionKey.Remote(top.deviceId)
            is Route.Terminal -> activeTerminal?.let { container.sessions.last = SessionKey.Terminal(it) }
            else -> Unit
        }
    }
    ResumeSheetHost(container, nav)
    val c = Galaxy.colors
    // 设置标签下建好设置宿主：首页与各二级页共用数据与操作，面板与确认框在宿主里统一弹出
    SettingsHostProvider(container, nav, openUrl, active = nav.tab == Tab.SETTINGS) {
        when {
            top != null && top.fullscreen -> RouteContent(top, container, nav, showBack = true, openUrl = openUrl)
            // 平板 / 横屏：侧栏 + 中栏（380，标签页首页）+ 右栏（打开的页面）
            wide -> Row(Modifier.fillMaxSize().background(c.groupedBackground)) {
                Sidebar(container, nav, compact = LocalConfiguration.current.screenWidthDp < 1000)
                Box(Modifier.width(380.dp).fillMaxHeight()) {
                    TabContent(nav.tab, container, nav, openUrl)
                }
                Box(Modifier.width(0.5.dp).fillMaxHeight().background(c.opaqueSeparator))
                Box(Modifier.weight(1f).fillMaxHeight()) {
                    when {
                        top != null -> RouteContent(top, container, nav, showBack = nav.stack.size > 1 || top is Route.EditEntry || top is Route.FileEditor || top is Route.Licenses, openUrl = openUrl)
                        // 设置：还没选二级页时右栏默认是「账号与安全」
                        nav.tab == Tab.SETTINGS -> SettingsPageRoute(SettingsPage.ACCOUNT, nav, showBack = false)
                        else -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            Text(stringResource(R.string.select_item), style = Galaxy.type.body, color = c.tertiaryLabel)
                        }
                    }
                }
            }
            else -> AnimatedContent(
                targetState = PhoneScreen(top, nav.stack.size),
                transitionSpec = { pushTransition(initialState, targetState) },
                contentKey = { it.route ?: nav.tab },
                label = "nav",
            ) { screen ->
                val r = screen.route
                if (r != null) {
                    RouteContent(r, container, nav, showBack = true, openUrl = openUrl)
                } else {
                    TabsHome(container, nav, openUrl)
                }
            }
        }
    }
}

/** 手机：标签页内容 + 底部浮动玻璃标签栏（上方是会话胶囊）。 */
@Composable
private fun TabsHome(container: AppContainer, nav: Navigator, openUrl: (String) -> Unit) {
    val glass = rememberHazeState()
    Box(Modifier.fillMaxSize()) {
        CompositionLocalProvider(LocalBottomBarInset provides FloatingTabBarInset) {
            Box(Modifier.fillMaxSize().glassSource(glass)) { TabContent(nav.tab, container, nav, openUrl) }
        }
        CompositionLocalProvider(LocalGlassState provides glass) {
            Column(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // 打开中的终端 / 远程桌面：标签栏上方的「会话」胶囊（与 iOS 端一致）
                SessionsCapsule(container, nav, Modifier.padding(horizontal = 24.dp))
                FloatingTabBar(
                    items = TABS.map { TabBarItem(stringResource(it.label), it.icon, it.selectedIcon) },
                    selectedIndex = TABS.indexOfFirst { it.tab == nav.tab },
                    onSelect = { nav.selectTab(TABS[it].tab) },
                )
            }
        }
    }
}

/** 平板 / 横屏：左侧栏（宽屏是 iPad 式带文字的列表，较窄时只放图标）：标签项、「会话」分组、底部账号与连接状态。 */
@Composable
private fun Sidebar(container: AppContainer, nav: Navigator, compact: Boolean) {
    val c = Galaxy.colors
    val user by container.account.user.collectAsState()
    val clientState by container.account.clientState.collectAsState()
    // iPadOS 26：侧栏是浮在页面上的圆角面板
    Column(
        Modifier
            .width(if (compact) 92.dp else 248.dp)
            .fillMaxHeight()
            .statusBarsPadding()
            .navigationBarsPadding()
            .padding(start = 10.dp, top = 10.dp, bottom = 10.dp, end = 4.dp)
            .shadow(if (c.isDark) 0.dp else 8.dp, RoundedCornerShape(28.dp), ambientColor = c.glassShadow, spotColor = c.glassShadow)
            .clip(RoundedCornerShape(28.dp))
            .background(c.cell)
            .padding(horizontal = if (compact) 8.dp else 10.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(if (compact) 6.dp else 2.dp),
    ) {
        if (compact) {
            Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) { Image(AppMark, null, Modifier.size(32.dp)) }
        } else {
            Row(Modifier.padding(start = 8.dp, top = 6.dp, bottom = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                Image(AppMark, null, Modifier.size(30.dp))
                Spacer(Modifier.width(10.dp))
                Text("LemonGalaxy", style = Galaxy.type.title3, color = c.label)
            }
        }
        TABS.forEach { t ->
            SidebarItem(
                label = stringResource(t.label),
                icon = t.icon,
                selectedIcon = t.selectedIcon,
                selected = nav.tab == t.tab,
                onClick = { nav.selectTab(t.tab) },
                compact = compact,
            )
        }
        SidebarSessions(container, nav, compact)
        Spacer(Modifier.weight(1f))
        user?.let { u ->
            Row(
                Modifier.fillMaxWidth().padding(horizontal = if (compact) 0.dp else 8.dp, vertical = 6.dp),
                horizontalArrangement = if (compact) Arrangement.Center else Arrangement.Start,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                cn.lemonit.galaxy.ui.components.StatusDot(if (clientState == cn.lemonit.galaxy.core.bridge.ClientState.ONLINE) c.success else c.warning, size = 7.dp)
                if (!compact) {
                    Spacer(Modifier.width(8.dp))
                    Text(u.displayName.ifBlank { u.username }, style = Galaxy.type.footnote, color = c.secondaryLabel, maxLines = 1)
                }
            }
        }
    }
}
