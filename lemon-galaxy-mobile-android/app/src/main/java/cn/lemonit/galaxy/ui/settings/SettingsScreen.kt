package cn.lemonit.galaxy.ui.settings

import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.PermissionState
import cn.lemonit.galaxy.app.PermissionStatus
import cn.lemonit.galaxy.app.SettingsPage
import cn.lemonit.galaxy.app.TotpListState
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.core.bridge.ClientState
import cn.lemonit.galaxy.core.bridge.ServerInfo
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.core.bridge.UserInfo
import cn.lemonit.galaxy.data.AppLanguage
import cn.lemonit.galaxy.data.Prefs
import cn.lemonit.galaxy.ui.ai.modeLabel
import cn.lemonit.galaxy.ui.components.BadgeDot
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.Chevron
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.IconRowInset
import cn.lemonit.galaxy.ui.components.IconTile
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.LargeTitlePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.components.StatusDot
import cn.lemonit.galaxy.ui.icons.AppMark
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.Palette
import cn.lemonit.galaxy.ui.theme.TerminalTheme

interface SettingsActions {
    fun onPrefs(block: (Prefs) -> Prefs)
    fun onLanguage(lang: AppLanguage)
    fun onChangePassword()
    fun onLogout()
    fun onAppLock(enabled: Boolean)
    fun onLicenses()
    fun onSource()

    /** 打开设置的二级页（手机上压栈，平板换右栏）。 */
    fun onOpen(page: SettingsPage) = Unit

    /** 打开传输页（全部上传下载） */
    fun onOpenTransfers() = Unit

    /** 关于 - 检查更新；有新版本时点它重新打开更新弹框。 */
    fun onCheckUpdate() = Unit

    /** 账号 - 扫码登录其他设备（打开扫一扫）。 */
    fun onScanLogin() = Unit

    /** 系统权限：没授权时申请或跳系统设置。 */
    fun onPermission(permission: PermissionState) = Unit

    /** 关于 - 导出内核日志（交给系统分享）。 */
    fun onExportLog() = Unit

    /** 两步验证：开启或再添加一个验证器（打开添加面板）。 */
    fun onTotpAdd() = Unit

    /** 两步验证：删除一个验证器（确认框里输验证码）。 */
    fun onTotpRemove(auth: TotpAuthenticator) = Unit

    /** 两步验证：关闭（删掉全部验证器）。 */
    fun onTotpDisable() = Unit

    /** 两步验证：验证器列表读失败后重试。 */
    fun onTotpRetry() = Unit
}

data class AboutInfo(val appVersion: String, val coreVersion: String, val mockCore: Boolean)

/** 设置首页与各二级页显示用的数据：宿主从各控制器收集，截图测试直接构造。 */
data class SettingsModel(
    val prefs: Prefs,
    val language: AppLanguage,
    val user: UserInfo?,
    val server: ServerInfo?,
    val totpEnabled: Boolean?,
    val themes: List<TerminalTheme>,
    val about: AboutInfo,
    val biometricAvailable: Boolean,
    val clientState: ClientState = ClientState.ONLINE,
    val update: UpdateState = UpdateState.Idle,
    val permissions: List<PermissionState> = emptyList(),
    val canExportLog: Boolean = false,
    val totpList: TotpListState = TotpListState.Loading,
    /** 进行中的传输个数（首页「传输记录」一行显示） */
    val activeTransfers: Int = 0,
) {
    /** 当前终端配色（找不到时用列表第一个）。 */
    val terminalTheme: TerminalTheme? get() = themes.firstOrNull { it.id == prefs.terminalTheme } ?: themes.firstOrNull()

    /** 两步验证是否开着：列表读到后以列表为准（与「两步验证」一节一致）；账号信息还没有时为空。 */
    val twoFactorOn: Boolean?
        get() {
            val enabled = totpEnabled ?: return null
            return (totpList as? TotpListState.Loaded)?.authenticators?.isNotEmpty() ?: enabled
        }

    /** 验证器个数；列表还没读到时为空（不写个数）。 */
    val authenticatorCount: Int? get() = (totpList as? TotpListState.Loaded)?.authenticators?.size

    /** 还没允许的系统权限个数。 */
    val missingPermissions: Int get() = permissions.count { it.status != PermissionStatus.GRANTED }

    /** 有新版本（可下载或已下载待安装）：首页「关于」一行加红点。 */
    val updateBadge: Boolean get() = update is UpdateState.Available || update is UpdateState.Downloaded
}

/** 二级页的标题（也是首页那一行的文字）。 */
fun SettingsPage.titleRes(): Int = when (this) {
    SettingsPage.ACCOUNT -> R.string.settings_account_security
    SettingsPage.APPEARANCE -> R.string.settings_appearance
    SettingsPage.TERMINAL -> R.string.settings_terminal
    SettingsPage.LANGUAGE -> R.string.settings_language
    SettingsPage.REMOTE -> R.string.settings_remote_desktop
    SettingsPage.AI -> R.string.settings_ai_assistant
    SettingsPage.PRIVACY -> R.string.settings_privacy_permissions
    SettingsPage.ABOUT -> R.string.settings_about_app
}

/** 终端一行的图标块颜色（石墨深灰）。 */
@Composable
private fun graphiteTile(): Color = if (Galaxy.colors.isDark) Galaxy.colors.gray2 else Palette.GRAPHITE.lightAccent

/**
 * 设置首页：账号卡、两步验证状态卡，下面是分组行（彩色图标块 + 标题 + 当前值摘要 + 箭头），点进二级页。
 * [selected] 是平板右栏正在显示的二级页（那一行高亮）；手机上为空。
 */
@Composable
fun SettingsHomeScreen(model: SettingsModel, actions: SettingsActions, selected: SettingsPage? = null) {
    val c = Galaxy.colors
    val prefs = model.prefs
    val twoFactorOn = model.twoFactorOn
    LargeTitlePage(stringResource(R.string.settings_title)) {
        item("account_card") {
            GroupedSection { AccountCard(model) { actions.onOpen(SettingsPage.ACCOUNT) } }
        }
        if (model.user != null && twoFactorOn != null) {
            item("two_factor_card") {
                GroupedSection {
                    TwoFactorCard(twoFactorOn, model.authenticatorCount, onOpen = { actions.onOpen(SettingsPage.ACCOUNT) }, onTurnOn = actions::onTotpAdd)
                }
            }
        }
        item("group_account") {
            GroupedSection(header = stringResource(R.string.settings_account)) {
                PageRow(
                    SettingsPage.ACCOUNT, Lucide.KeyRound, c.blue, selected, actions,
                    value = twoFactorOn?.let { stringResource(if (it) R.string.settings_tf_value_on else R.string.settings_tf_value_off) },
                )
            }
        }
        item("group_general") {
            GroupedSection(header = stringResource(R.string.settings_general)) {
                PageRow(SettingsPage.APPEARANCE, Lucide.Paintbrush, c.indigo, selected, actions) {
                    ValueText(stringResource(prefs.themeMode.label))
                    Spacer(Modifier.width(8.dp))
                    Box(Modifier.size(10.dp).clip(CircleShape).background(c.accent))
                }
                PageRow(SettingsPage.TERMINAL, Lucide.SquareTerminal, graphiteTile(), selected, actions) {
                    model.terminalTheme?.let { t ->
                        TerminalSwatch(t)
                        Spacer(Modifier.width(8.dp))
                        ValueText("${t.name} · ${prefs.terminalFontSize}")
                    }
                }
                PageRow(SettingsPage.LANGUAGE, Lucide.Globe, c.teal, selected, actions, value = stringResource(model.language.label))
            }
        }
        item("group_remote_ai") {
            GroupedSection(header = stringResource(R.string.settings_remote_ai)) {
                PageRow(
                    SettingsPage.REMOTE, Lucide.Monitor, c.orange, selected, actions,
                    value = stringResource(prefs.defaultQuality.label) + " · " + stringResource(if (prefs.remoteMouseMode) R.string.rd_mode_mouse else R.string.rd_mode_touch),
                )
                PageRow(SettingsPage.AI, Lucide.Sparkles, c.purple, selected, actions, value = stringResource(modeLabel(prefs.defaultAiMode)))
            }
        }
        item("group_privacy") {
            val missing = model.missingPermissions
            GroupedSection(header = stringResource(R.string.settings_privacy)) {
                PageRow(
                    SettingsPage.PRIVACY, Lucide.Lock, c.green, selected, actions,
                    value = when {
                        missing > 0 -> pluralStringResource(R.plurals.settings_perm_missing, missing, missing)
                        prefs.appLock -> stringResource(R.string.settings_app_lock_on)
                        else -> null
                    },
                )
            }
        }
        item("group_files") {
            GroupedSection(header = stringResource(R.string.settings_group_files)) {
                LinkRow(
                    stringResource(R.string.settings_transfers),
                    icon = Lucide.ArrowDownUp,
                    tile = c.blue,
                    onClick = actions::onOpenTransfers,
                    valueText = if (model.activeTransfers > 0) pluralStringResource(R.plurals.settings_transfers_active, model.activeTransfers, model.activeTransfers) else null,
                )
            }
        }
        item("group_about") {
            GroupedSection(header = stringResource(R.string.settings_about)) {
                PageRow(SettingsPage.ABOUT, Lucide.Info, c.gray, selected, actions) {
                    ValueText(model.about.appVersion)
                    if (model.updateBadge) {
                        Spacer(Modifier.width(8.dp))
                        BadgeDot()
                    }
                }
            }
        }
        item("footer") {
            Column(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 8.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Image(AppMark, null, Modifier.size(28.dp))
                Spacer(Modifier.height(6.dp))
                Text("LemonGalaxy", style = Galaxy.type.footnote, color = c.tertiaryLabel)
            }
        }
    }
}

/** 首页通向二级页的一行：右侧是当前值摘要（文字 [value] 或自定义 [valueContent]）和箭头。 */
@Composable
private fun PageRow(
    page: SettingsPage,
    icon: ImageVector,
    tile: Color,
    selected: SettingsPage?,
    actions: SettingsActions,
    value: String? = null,
    valueContent: (@Composable RowScope.() -> Unit)? = null,
) {
    LinkRow(
        stringResource(page.titleRes()),
        icon = icon,
        tile = tile,
        selected = selected == page,
        onClick = { actions.onOpen(page) },
        valueText = value,
        valueContent = valueContent,
    )
}

/**
 * 首页的一行（彩色图标块 + 标题 + 当前值 + 箭头），外观与 [ListRow] 相同。
 * 标题优先：放不下时标题最多折两行、值省略，不会像 ListRow 那样把标题挤成「T…」；
 * [stackWhenTight] 为真时放不下就把值挪到标题下面一行（两步验证卡的英文标题很长）。
 */
@Composable
private fun LinkRow(
    title: String,
    icon: ImageVector,
    tile: Color,
    onClick: () -> Unit,
    valueText: String? = null,
    valueContent: (@Composable RowScope.() -> Unit)? = null,
    selected: Boolean = false,
    stackWhenTight: Boolean = false,
) {
    val c = Galaxy.colors
    Row(
        Modifier
            .separatorInset(IconRowInset)
            .fillMaxWidth()
            .then(if (selected) Modifier.background(c.accent.copy(alpha = if (c.isDark) 0.22f else 0.12f)) else Modifier)
            .clickable(onClick = onClick)
            .heightIn(min = 48.dp)
            .padding(start = PageMargin, end = PageMargin - 2.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        IconTile(icon, tile)
        Spacer(Modifier.width(14.dp))
        TitleValue(title, stackWhenTight, Modifier.weight(1f)) {
            when {
                valueContent != null -> valueContent()
                valueText != null -> ValueText(valueText)
            }
        }
        Spacer(Modifier.width(8.dp))
        Chevron()
    }
}

/** 标题与值：放得下时同一行（值靠右）；放不下时标题至少留 45% 宽、最多两行，值省略；或值挪到下一行。 */
@Composable
private fun TitleValue(title: String, stackWhenTight: Boolean, modifier: Modifier, value: @Composable RowScope.() -> Unit) {
    Layout(
        modifier = modifier,
        content = {
            Text(title, style = Galaxy.type.body, color = Galaxy.colors.label, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Row(verticalAlignment = Alignment.CenterVertically, content = value)
        },
    ) { ms, constraints ->
        val max = constraints.maxWidth
        val gap = 8.dp.roundToPx()
        val titleNat = ms[0].maxIntrinsicWidth(Constraints.Infinity)
        val valueNat = ms[1].maxIntrinsicWidth(Constraints.Infinity)
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        if (titleNat + gap + valueNat > max && stackWhenTight && valueNat > 0) {
            val t = ms[0].measure(loose)
            val v = ms[1].measure(loose)
            val spacing = 2.dp.roundToPx()
            val h = maxOf(t.height + spacing + v.height, constraints.minHeight)
            layout(max, h) {
                val top = (h - t.height - spacing - v.height) / 2
                t.place(0, top)
                v.place(0, top + t.height + spacing)
            }
        } else {
            val titleW = if (titleNat + gap + valueNat <= max) titleNat else minOf(titleNat, maxOf(max - gap - valueNat, (max * 0.45f).toInt()))
            val t = ms[0].measure(loose.copy(maxWidth = titleW.coerceIn(0, max)))
            val v = ms[1].measure(loose.copy(maxWidth = (max - t.width - gap).coerceAtLeast(0)))
            val h = maxOf(t.height, v.height, constraints.minHeight)
            layout(max, h) {
                t.place(0, (h - t.height) / 2)
                v.place(max - v.width, (h - v.height) / 2)
            }
        }
    }
}

/** 行尾的当前值文字（次要色，单行）。 */
@Composable
private fun ValueText(text: String) {
    Text(
        text,
        style = Galaxy.type.body,
        color = Galaxy.colors.secondaryLabel,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = Modifier.widthIn(max = 180.dp),
    )
}

/** 终端配色小样：终端背景色上三个 ANSI 色点。 */
@Composable
private fun TerminalSwatch(t: TerminalTheme) {
    val shape = RoundedCornerShape(4.dp)
    Box(
        Modifier.size(24.dp, 16.dp).clip(shape).background(t.backgroundColor).border(0.5.dp, Galaxy.colors.separator, shape),
        contentAlignment = Alignment.Center,
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            listOf(1, 2, 4).forEach { Box(Modifier.size(4.dp).clip(CircleShape).background(t.ansi(it))) }
        }
    }
}

/** 账号卡：渐变圆形头像 + 显示名、用户名与连接状态、服务器与版本（点按进「账号与安全」）。 */
@Composable
private fun AccountCard(model: SettingsModel, onClick: () -> Unit) {
    val c = Galaxy.colors
    val user = model.user
    val name = user?.displayName?.ifBlank { user.username } ?: ""
    val (statusColor, statusText) = when (model.clientState) {
        ClientState.ONLINE -> c.green to R.string.state_online
        ClientState.CONNECTING -> c.orange to R.string.state_connecting
        ClientState.OFFLINE, ClientState.LOGGED_OUT -> c.gray to R.string.state_offline
    }
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 96.dp).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(64.dp)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(c.accent.copy(alpha = 0.75f), c.accent))),
            contentAlignment = Alignment.Center,
        ) {
            Text(name.take(1).uppercase().ifEmpty { "?" }, style = Galaxy.type.title2, color = c.onAccent)
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(name, style = Galaxy.type.title3, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(3.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    user?.username.orEmpty(),
                    style = Galaxy.type.subheadline,
                    color = c.secondaryLabel,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                Spacer(Modifier.width(10.dp))
                StatusDot(statusColor, size = 7.dp)
                Spacer(Modifier.width(5.dp))
                Text(stringResource(statusText), style = Galaxy.type.subheadline, color = c.secondaryLabel, maxLines = 1)
            }
            model.server?.let { s ->
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        s.name.ifBlank { s.address },
                        style = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                        color = c.secondaryLabel,
                        maxLines = 1,
                        overflow = TextOverflow.MiddleEllipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Spacer(Modifier.width(6.dp))
                    Text("v" + s.version, style = Galaxy.type.footnote, color = c.tertiaryLabel, maxLines = 1)
                }
            }
        }
        Spacer(Modifier.width(8.dp))
        Chevron()
    }
}

/** 两步验证状态卡：已开启（绿，验证器个数，点按进「账号与安全」）/ 未开启（橙，「开启」直接打开添加面板）。 */
@Composable
private fun TwoFactorCard(on: Boolean, count: Int?, onOpen: () -> Unit, onTurnOn: () -> Unit) {
    val c = Galaxy.colors
    if (on) {
        val countText = count?.let { pluralStringResource(R.plurals.settings_tf_authenticators, it, it) }
        LinkRow(
            stringResource(R.string.settings_tf_card_on),
            icon = Lucide.ShieldCheck,
            tile = c.green,
            onClick = onOpen,
            valueText = countText,
            stackWhenTight = true,
        )
    } else {
        ListRow(
            stringResource(R.string.settings_tf_card_off),
            icon = Lucide.Shield,
            iconBackground = c.orange,
            titleMaxLines = 2,
            trailing = { IosButton(stringResource(R.string.settings_tf_turn_on), onTurnOn, style = ButtonStyle.Tinted, size = ButtonSize.Small, fullWidth = false) },
            onClick = onTurnOn,
        )
    }
}

/** 终端配色预览卡：背景、提示符、文字与 6 个常用色；宽度由 [modifier] 决定（设置里两列 / 三列网格填满列宽）。 */
@Composable
fun TerminalThemeCard(t: TerminalTheme, selected: Boolean, fontSize: Int, modifier: Modifier = Modifier.width(140.dp), onClick: () -> Unit) {
    val c = Galaxy.colors
    val shape = RoundedCornerShape(16.dp)
    Column(modifier.clickable(onClick = onClick)) {
        Column(
            Modifier
                .fillMaxWidth()
                .clip(shape)
                .border(if (selected) 2.5.dp else 0.5.dp, if (selected) c.accent else c.separator, shape)
                .background(t.backgroundColor)
                .padding(11.dp),
        ) {
            val mono = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace, fontSize = (fontSize.coerceIn(10, 13) - 1).sp, letterSpacing = 0.sp)
            Row {
                Text("demo@web", style = mono, color = t.ansi(2), fontWeight = FontWeight.Bold, maxLines = 1)
                Text(":~$ ", style = mono, color = t.ansi(4), maxLines = 1)
            }
            Text("ls -la", style = mono, color = t.foregroundColor)
            Row {
                Text("docs ", style = mono, color = t.ansi(12))
                Text("run.sh", style = mono, color = t.ansi(10))
            }
            Spacer(Modifier.height(7.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                (1..6).forEach { Box(Modifier.size(10.dp).clip(CircleShape).background(t.ansi(it))) }
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 6.dp, start = 2.dp, bottom = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(
                t.name,
                style = if (selected) Galaxy.type.caption1Emphasized else Galaxy.type.caption1,
                color = if (selected) c.accent else c.secondaryLabel,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
        }
    }
}

/** 开源许可页。 */
data class LicenseEntry(val name: String, val license: String, val url: String)

val LICENSES = listOf(
    LicenseEntry("Termux terminal-emulator / terminal-view (modified)", "Apache License 2.0", "https://github.com/termux/termux-app"),
    LicenseEntry("AndroidX, Jetpack Compose, Material 3", "Apache License 2.0", "https://developer.android.com/jetpack/androidx"),
    LicenseEntry("Haze", "Apache License 2.0", "https://github.com/chrisbanes/haze"),
    LicenseEntry("Lucide Icons", "ISC License", "https://lucide.dev"),
    LicenseEntry("Inter", "SIL Open Font License 1.1", "https://github.com/rsms/inter"),
    LicenseEntry("Kotlin, kotlinx.coroutines, kotlinx.serialization", "Apache License 2.0", "https://kotlinlang.org"),
    LicenseEntry("Java Native Access (JNA)", "Apache License 2.0 / LGPL 2.1", "https://github.com/java-native-access/jna"),
    LicenseEntry("ZXing, CameraX", "Apache License 2.0", "https://github.com/zxing/zxing"),
    LicenseEntry("LemonGalaxy", "MIT License", "https://github.com/LemonITCN/lemon-galaxy"),
)

@Composable
fun LicensesScreen(onBack: () -> Unit, onOpen: (String) -> Unit) {
    val c = Galaxy.colors
    InlinePage(stringResource(R.string.licenses_title), onBack = onBack) { pad ->
        LazyColumn(contentPadding = PaddingValues(top = pad.calculateTopPadding() + 8.dp, bottom = pad.calculateBottomPadding() + 24.dp)) {
            item {
                GroupedSection {
                    LICENSES.forEach { l ->
                        ListRow(
                            l.name,
                            subtitle = l.license,
                            titleMaxLines = 2,
                            onClick = { onOpen(l.url) },
                            trailing = { Icon(Lucide.ExternalLink, null, tint = c.tertiaryLabel, modifier = Modifier.size(18.dp)) },
                        )
                    }
                }
            }
        }
    }
}
