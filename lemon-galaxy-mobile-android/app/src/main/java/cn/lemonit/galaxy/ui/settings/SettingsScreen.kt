package cn.lemonit.galaxy.ui.settings

import android.os.Build
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppPermission
import cn.lemonit.galaxy.app.PermissionState
import cn.lemonit.galaxy.app.PermissionStatus
import cn.lemonit.galaxy.app.SELECTABLE_MODES
import cn.lemonit.galaxy.app.TotpListState
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.core.bridge.AiMode
import cn.lemonit.galaxy.core.bridge.ServerInfo
import cn.lemonit.galaxy.core.bridge.TotpAuthenticator
import cn.lemonit.galaxy.core.bridge.UserInfo
import cn.lemonit.galaxy.data.AppLanguage
import cn.lemonit.galaxy.data.AppSettings
import cn.lemonit.galaxy.data.Prefs
import cn.lemonit.galaxy.data.VideoQuality
import cn.lemonit.galaxy.ui.ai.modeLabel
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.BadgeDot
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.Chevron
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSlider
import cn.lemonit.galaxy.ui.components.LargeTitlePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.MenuPickerRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.SegmentedControl
import cn.lemonit.galaxy.ui.components.ToggleRow
import cn.lemonit.galaxy.ui.components.separatorInset
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.Palette
import cn.lemonit.galaxy.ui.theme.TerminalTheme
import cn.lemonit.galaxy.ui.theme.ThemeMode

interface SettingsActions {
    fun onPrefs(block: (Prefs) -> Prefs)
    fun onLanguage(lang: AppLanguage)
    fun onChangePassword()
    fun onLogout()
    fun onAppLock(enabled: Boolean)
    fun onLicenses()
    fun onSource()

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

@Composable
fun SettingsScreen(
    prefs: Prefs,
    language: AppLanguage,
    user: UserInfo?,
    server: ServerInfo?,
    totpEnabled: Boolean?,
    themes: List<TerminalTheme>,
    about: AboutInfo,
    biometricAvailable: Boolean,
    actions: SettingsActions,
    update: UpdateState = UpdateState.Idle,
    permissions: List<PermissionState> = emptyList(),
    canExportLog: Boolean = false,
    totpList: TotpListState = TotpListState.Loading,
) {
    val c = Galaxy.colors
    LargeTitlePage(stringResource(R.string.settings_title)) {
        item("account") {
            GroupedSection {
                ProfileRow(user)
            }
            GroupedSection(header = stringResource(R.string.settings_account)) {
                ListRow(
                    title = stringResource(R.string.settings_server),
                    subtitle = server?.address,
                    subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                    icon = Lucide.Server, iconBackground = c.gray,
                    value = server?.let { "v" + it.version },
                )
                ListRow(stringResource(R.string.settings_scan_login), icon = Lucide.ScanQrCode, iconBackground = c.blue, chevron = true, onClick = actions::onScanLogin)
                ListRow(stringResource(R.string.settings_change_password), icon = Lucide.KeyRound, iconBackground = c.gray, chevron = true, onClick = actions::onChangePassword)
                ListRow(stringResource(R.string.settings_logout), icon = Lucide.LogOut, iconBackground = c.red, titleColor = c.red, onClick = actions::onLogout)
            }
            if (totpEnabled != null) TwoFactorSection(totpEnabled, totpList, actions)
        }
        item("appearance") {
            GroupedSection(header = stringResource(R.string.settings_appearance)) {
                ControlRow(stringResource(R.string.settings_theme)) {
                    val modes = ThemeMode.entries
                    SegmentedControl(modes.map { stringResource(it.label) }, modes.indexOf(prefs.themeMode), { i -> actions.onPrefs { it.copy(themeMode = modes[i]) } })
                }
                ControlRow(stringResource(R.string.settings_palette)) {
                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        Palette.entries.forEach { p ->
                            Swatch(p, selected = prefs.palette == p && !prefs.dynamicColor) { actions.onPrefs { it.copy(palette = p, dynamicColor = false) } }
                        }
                    }
                }
                val dynamicSupported = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
                ToggleRow(
                    stringResource(R.string.settings_dynamic_color),
                    checked = prefs.dynamicColor && dynamicSupported,
                    onCheckedChange = { on -> actions.onPrefs { it.copy(dynamicColor = on) } },
                    enabled = dynamicSupported,
                    titleAccessory = { InfoButton(stringResource(R.string.settings_dynamic_color_info)) },
                )
            }
        }
        item("terminal") {
            GroupedSection(header = stringResource(R.string.settings_terminal)) {
                ControlRow(stringResource(R.string.settings_terminal_theme)) {
                    Row(
                        Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        themes.forEach { t ->
                            TerminalThemeCard(t, prefs.terminalTheme == t.id, prefs.terminalFontSize) { actions.onPrefs { it.copy(terminalTheme = t.id) } }
                        }
                    }
                }
                ControlRow(
                    stringResource(R.string.settings_font_size),
                    value = "${prefs.terminalFontSize} sp",
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("A", style = Galaxy.type.footnote, color = c.secondaryLabel)
                        IosSlider(
                            value = prefs.terminalFontSize.toFloat(),
                            onValueChange = { v -> actions.onPrefs { it.copy(terminalFontSize = kotlin.math.round(v).toInt()) } },
                            valueRange = AppSettings.TERMINAL_FONT_MIN.toFloat()..AppSettings.TERMINAL_FONT_MAX.toFloat(),
                            steps = AppSettings.TERMINAL_FONT_MAX - AppSettings.TERMINAL_FONT_MIN - 1,
                            modifier = Modifier.weight(1f).padding(horizontal = 10.dp),
                        )
                        Text("A", style = Galaxy.type.title3, color = c.secondaryLabel)
                    }
                }
                ToggleRow(stringResource(R.string.terminal_input_box), prefs.terminalInputBox, { on -> actions.onPrefs { it.copy(terminalInputBox = on) } })
                ToggleRow(stringResource(R.string.settings_ask_resume), prefs.askResumeTerminal, { on -> actions.onPrefs { it.copy(askResumeTerminal = on) } })
            }
        }
        item("language") {
            GroupedSection(header = stringResource(R.string.settings_language)) {
                Box(Modifier.padding(horizontal = PageMargin, vertical = 12.dp)) {
                    val langs = AppLanguage.entries
                    SegmentedControl(langs.map { stringResource(it.label) }, langs.indexOf(language), { actions.onLanguage(langs[it]) })
                }
            }
        }
        item("security") {
            GroupedSection(header = stringResource(R.string.settings_security)) {
                ToggleRow(
                    stringResource(R.string.settings_app_lock),
                    checked = prefs.appLock,
                    onCheckedChange = actions::onAppLock,
                    icon = Lucide.Fingerprint, iconBackground = c.green,
                    enabled = biometricAvailable || prefs.appLock,
                    titleAccessory = { InfoButton(stringResource(if (biometricAvailable) R.string.app_lock_info else R.string.app_lock_unavailable)) },
                )
            }
        }
        if (permissions.isNotEmpty()) {
            item("permissions") {
                GroupedSection(header = stringResource(R.string.settings_permissions)) {
                    permissions.forEach { p -> PermissionRow(p) { actions.onPermission(p) } }
                }
            }
        }
        item("defaults") {
            GroupedSection(header = stringResource(R.string.settings_defaults)) {
                MenuPickerRow(
                    stringResource(R.string.settings_default_quality),
                    VideoQuality.entries, prefs.defaultQuality, { stringResource(it.label) },
                    { q -> actions.onPrefs { it.copy(defaultQuality = q) } },
                    icon = Lucide.Monitor, iconBackground = c.indigo,
                )
                MenuPickerRow(
                    stringResource(R.string.settings_default_input),
                    listOf(false, true), prefs.remoteMouseMode,
                    { stringResource(if (it) R.string.rd_mode_mouse else R.string.rd_mode_touch) },
                    { m -> actions.onPrefs { it.copy(remoteMouseMode = m) } },
                    icon = Lucide.Mouse, iconBackground = c.orange,
                )
                MenuPickerRow(
                    stringResource(R.string.settings_default_ai_mode),
                    SELECTABLE_MODES, prefs.defaultAiMode, { stringResource(modeLabel(it)) },
                    { m: AiMode -> actions.onPrefs { it.copy(defaultAiMode = m) } },
                    icon = Lucide.Sparkles, iconBackground = c.purple,
                )
            }
        }
        item("about") {
            GroupedSection(header = stringResource(R.string.settings_about)) {
                ListRow(stringResource(R.string.about_version), value = about.appVersion)
                ListRow(
                    stringResource(R.string.about_core),
                    value = if (about.mockCore) stringResource(R.string.about_core_mock, about.coreVersion) else about.coreVersion,
                )
                UpdateRow(update, about.appVersion, actions::onCheckUpdate)
                if (canExportLog) {
                    ListRow(
                        stringResource(R.string.about_export_log),
                        onClick = actions::onExportLog,
                        trailing = { Icon(Lucide.Share, null, tint = c.tertiaryLabel, modifier = Modifier.size(18.dp)) },
                    )
                }
                ListRow(stringResource(R.string.about_licenses), chevron = true, onClick = actions::onLicenses)
                ListRow(
                    stringResource(R.string.about_source),
                    onClick = actions::onSource,
                    trailing = { Icon(Lucide.ExternalLink, null, tint = c.tertiaryLabel, modifier = Modifier.size(18.dp)) },
                )
            }
        }
    }
}

/** 账号卡片：渐变圆形头像 + 名字 + 用户名（iOS 设置顶部的 Apple 账户那种）。 */
@Composable
private fun ProfileRow(user: UserInfo?) {
    val c = Galaxy.colors
    Row(
        Modifier.fillMaxWidth().padding(horizontal = PageMargin, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(
            Modifier
                .size(58.dp)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(c.accent.copy(alpha = 0.75f), c.accent))),
            contentAlignment = Alignment.Center,
        ) {
            Text((user?.displayName ?: "?").take(1).uppercase(), style = Galaxy.type.title2, color = c.onAccent)
        }
        Spacer(Modifier.width(14.dp))
        Column(Modifier.weight(1f)) {
            Text(user?.displayName ?: "", style = Galaxy.type.title3, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(2.dp))
            Text(user?.username ?: "", style = Galaxy.type.subheadline, color = c.secondaryLabel, maxLines = 1)
        }
    }
}

/** 标题在上、控件在下的一行（分段控件、色块、滑块等）。 */
@Composable
private fun ControlRow(title: String, value: String? = null, content: @Composable () -> Unit) {
    val c = Galaxy.colors
    Column(Modifier.separatorInset(PageMargin).fillMaxWidth().padding(start = PageMargin, end = PageMargin, top = 12.dp, bottom = 14.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = Galaxy.type.body, color = c.label, modifier = Modifier.weight(1f))
            if (value != null) Text(value, style = Galaxy.type.body, color = c.secondaryLabel)
        }
        Spacer(Modifier.height(10.dp))
        content()
    }
}

/** 系统权限的一行：图标、名称、i（用途），右侧是状态或按钮（申请 / 去系统设置）。 */
@Composable
private fun PermissionRow(state: PermissionState, onAction: () -> Unit) {
    val c = Galaxy.colors
    val (icon, title, info) = when (state.permission) {
        AppPermission.CAMERA -> Triple(Lucide.Camera, R.string.perm_camera, R.string.perm_camera_info)
        AppPermission.INSTALL_PACKAGES -> Triple(Lucide.Package, R.string.perm_install, R.string.perm_install_info)
    }
    ListRow(
        stringResource(title),
        icon = icon,
        iconBackground = if (state.permission == AppPermission.CAMERA) c.gray else c.orange,
        titleAccessory = { InfoButton(stringResource(info)) },
        onClick = if (state.status != PermissionStatus.GRANTED) onAction else null,
        trailing = {
            when (state.status) {
                PermissionStatus.GRANTED -> Row(verticalAlignment = Alignment.CenterVertically) {
                    CircleGlyph(Glyphs.Checkmark, c.green, size = 18.dp)
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.perm_granted), style = Galaxy.type.body, color = c.secondaryLabel)
                }
                PermissionStatus.REQUEST -> IosButton(stringResource(R.string.perm_allow), onAction, style = ButtonStyle.Filled, size = ButtonSize.Small, fullWidth = false)
                PermissionStatus.SETTINGS -> IosButton(stringResource(R.string.perm_open_settings), onAction, style = ButtonStyle.Gray, size = ButtonSize.Small, fullWidth = false)
            }
        },
    )
}

/** 关于里的「检查更新」行：状态写在副标题里，检查、下载时显示转圈。 */
@Composable
private fun UpdateRow(state: UpdateState, current: String, onClick: () -> Unit) {
    val subtitle = when (state) {
        UpdateState.Idle -> stringResource(R.string.update_idle, current)
        UpdateState.Checking -> stringResource(R.string.update_checking)
        is UpdateState.UpToDate -> stringResource(R.string.update_up_to_date, state.current)
        is UpdateState.Available -> stringResource(R.string.update_available_short, state.info.version)
        is UpdateState.Downloading -> stringResource(
            R.string.update_downloading_short, state.info.version,
            if (state.total <= 0) 0 else (state.done * 100 / state.total).toInt(),
        )
        is UpdateState.Downloaded -> stringResource(R.string.update_downloaded_short, state.info.version)
        is UpdateState.Failed -> state.message
    }
    val busy = state is UpdateState.Checking || state is UpdateState.Downloading
    ListRow(
        stringResource(R.string.update_check),
        subtitle = subtitle,
        subtitleMaxLines = 2,
        onClick = if (state is UpdateState.Checking) null else onClick,
        trailing = {
            when {
                busy -> ActivityIndicator(size = 18.dp)
                state is UpdateState.Available || state is UpdateState.Downloaded -> BadgeDot()
                else -> Unit
            }
        },
        chevron = !busy,
    )
}

@Composable
private fun Swatch(p: Palette, selected: Boolean, onClick: () -> Unit) {
    val c = Galaxy.colors
    val color = if (c.isDark) p.darkAccent else p.lightAccent
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier.clip(RoundedCornerShape(10.dp)).clickable(onClick = onClick).padding(2.dp),
    ) {
        Box(
            Modifier
                .size(38.dp)
                .border(2.dp, if (selected) color else Color.Transparent, CircleShape)
                .padding(4.dp)
                .clip(CircleShape)
                .background(color),
            contentAlignment = Alignment.Center,
        ) {
            if (selected) Icon(Glyphs.Checkmark, null, tint = if (c.isDark && p.darkText) Color.Black else Color.White, modifier = Modifier.size(14.dp))
        }
        Spacer(Modifier.height(4.dp))
        Text(stringResource(p.label), style = Galaxy.type.caption1, color = if (selected) c.label else c.secondaryLabel)
    }
}

/** 终端配色预览卡：背景、提示符、文字与 6 个常用色。 */
@Composable
fun TerminalThemeCard(t: TerminalTheme, selected: Boolean, fontSize: Int, onClick: () -> Unit) {
    val c = Galaxy.colors
    val shape = RoundedCornerShape(16.dp)
    Column(Modifier.width(140.dp).clickable(onClick = onClick)) {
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
                Text("demo@web", style = mono, color = t.ansi(2), fontWeight = FontWeight.Bold)
                Text(":~$ ", style = mono, color = t.ansi(4))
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
        Row(Modifier.fillMaxWidth().padding(top = 6.dp, start = 2.dp), verticalAlignment = Alignment.CenterVertically) {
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
        androidx.compose.foundation.lazy.LazyColumn(contentPadding = androidx.compose.foundation.layout.PaddingValues(top = pad.calculateTopPadding() + 8.dp, bottom = pad.calculateBottomPadding() + 24.dp)) {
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

@Suppress("unused")
private val keepChevron: @Composable () -> Unit = { Chevron() }
