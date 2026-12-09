package cn.lemonit.galaxy.ui.settings

import android.os.Build
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.AppPermission
import cn.lemonit.galaxy.app.BiometricStatus
import cn.lemonit.galaxy.app.PermissionState
import cn.lemonit.galaxy.app.PermissionStatus
import cn.lemonit.galaxy.app.SettingsPage
import cn.lemonit.galaxy.app.UpdateState
import cn.lemonit.galaxy.data.AppLanguage
import cn.lemonit.galaxy.data.AppSettings
import cn.lemonit.galaxy.data.VideoQuality
import cn.lemonit.galaxy.ui.components.ActivityIndicator
import cn.lemonit.galaxy.ui.components.BadgeDot
import cn.lemonit.galaxy.ui.components.ButtonSize
import cn.lemonit.galaxy.ui.components.ButtonStyle
import cn.lemonit.galaxy.ui.components.CheckCircle
import cn.lemonit.galaxy.ui.components.CircleGlyph
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.IosButton
import cn.lemonit.galaxy.ui.components.IosSlider
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.ToggleRow
import cn.lemonit.galaxy.ui.icons.AppMark
import cn.lemonit.galaxy.ui.icons.Glyphs
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.GalaxyColors
import cn.lemonit.galaxy.ui.theme.Palette
import cn.lemonit.galaxy.ui.theme.TerminalTheme
import cn.lemonit.galaxy.ui.theme.ThemeMode
import cn.lemonit.galaxy.ui.theme.galaxyColors

/*
 * 设置的二级页（与 iOS 端同一份规范）：账号与安全、外观、终端、语言、远程桌面、隐私与权限、关于。
 * 行内小标题 + 返回；平板右栏里没有返回。所有面板与确认框由宿主（ui/app/SettingsHost.kt）统一弹出。
 */

/** 设置的一个二级页。[onBack] 为空时不显示返回按钮（平板右栏）。 */
@Composable
fun SettingsPageScreen(page: SettingsPage, model: SettingsModel, actions: SettingsActions, onBack: (() -> Unit)?) {
    InlinePage(stringResource(page.titleRes()), onBack = onBack) { pad ->
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = pad.calculateTopPadding() + 8.dp, bottom = pad.calculateBottomPadding() + 24.dp),
        ) {
            when (page) {
                SettingsPage.ACCOUNT -> accountPage(model, actions)
                SettingsPage.APPEARANCE -> appearancePage(model, actions)
                SettingsPage.TERMINAL -> terminalPage(model, actions)
                SettingsPage.LANGUAGE -> languagePage(model, actions)
                SettingsPage.REMOTE -> remotePage(model, actions)
                SettingsPage.PRIVACY -> privacyPage(model, actions)
                SettingsPage.ABOUT -> aboutPage(model, actions)
            }
        }
    }
}

// ---------------- 账号与安全 ----------------

private fun LazyListScope.accountPage(model: SettingsModel, actions: SettingsActions) {
    item("account") {
        val user = model.user
        val server = model.server
        GroupedSection(header = stringResource(R.string.settings_account)) {
            ListRow(stringResource(R.string.login_username), value = user?.username)
            ListRow(stringResource(R.string.settings_display_name), value = user?.displayName?.ifBlank { null })
            ListRow(
                stringResource(R.string.settings_server),
                subtitle = server?.address,
                subtitleStyle = Galaxy.type.footnote.copy(fontFamily = FontFamily.Monospace),
                value = server?.let { "v" + it.version },
            )
        }
    }
    item("sign_in") {
        val c = Galaxy.colors
        GroupedSection(header = stringResource(R.string.settings_group_sign_in)) {
            ListRow(stringResource(R.string.settings_change_password), icon = Lucide.KeyRound, iconBackground = c.gray, chevron = true, onClick = actions::onChangePassword)
            ListRow(stringResource(R.string.settings_scan_login), icon = Lucide.ScanQrCode, iconBackground = c.blue, chevron = true, onClick = actions::onScanLogin)
        }
    }
    model.totpEnabled?.let { enabled ->
        item("two_factor") { TwoFactorSection(enabled, model.totpList, actions) }
    }
    item("logout") {
        GroupedSection {
            CenteredActionRow(stringResource(R.string.settings_logout), Galaxy.colors.red, actions::onLogout)
        }
    }
}

/** 居中的单个操作（退出登录这类）。 */
@Composable
private fun CenteredActionRow(text: String, color: Color, onClick: () -> Unit) {
    Box(
        Modifier.fillMaxWidth().clickable(onClick = onClick).heightIn(min = 48.dp).padding(horizontal = PageMargin, vertical = 12.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text, style = Galaxy.type.body, color = color, maxLines = 1)
    }
}

// ---------------- 外观 ----------------

private fun LazyListScope.appearancePage(model: SettingsModel, actions: SettingsActions) {
    val prefs = model.prefs
    item("theme") {
        GroupedSection(header = stringResource(R.string.settings_theme)) {
            val dynamic = if (prefs.dynamicColor) Galaxy.colors.accent else null
            Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 12.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                listOf(ThemeMode.LIGHT, ThemeMode.DARK, ThemeMode.SYSTEM).forEach { m ->
                    ThemeOption(m, prefs.themeMode == m, prefs.palette, dynamic, Modifier.weight(1f)) { actions.onPrefs { it.copy(themeMode = m) } }
                }
            }
        }
    }
    item("accent") {
        GroupedSection(header = stringResource(R.string.settings_group_accent)) {
            Row(
                Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 14.dp, vertical = 14.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Palette.entries.forEach { p ->
                    Swatch(p, selected = prefs.palette == p && !prefs.dynamicColor) { actions.onPrefs { it.copy(palette = p, dynamicColor = false) } }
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
}

/** 主题小样卡 + 标题 + 圆形勾选。 */
@Composable
private fun ThemeOption(mode: ThemeMode, selected: Boolean, palette: Palette, dynamicAccent: Color?, modifier: Modifier, onClick: () -> Unit) {
    val c = Galaxy.colors
    Column(
        modifier.clickable(interactionSource = remember { MutableInteractionSource() }, indication = null, role = Role.RadioButton, onClick = onClick),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        ThemeMiniature(mode, palette, dynamicAccent, selected)
        Spacer(Modifier.height(8.dp))
        Text(stringResource(mode.label), style = Galaxy.type.subheadline, color = c.label, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Spacer(Modifier.height(8.dp))
        CheckCircle(selected, size = 22.dp)
        Spacer(Modifier.height(4.dp))
    }
}

/** 迷你界面：分组背景 + 两条卡片色横条 + 一条强调色短条；跟随系统左半浅、右半深。 */
@Composable
private fun ThemeMiniature(mode: ThemeMode, palette: Palette, dynamicAccent: Color?, selected: Boolean) {
    val c = Galaxy.colors
    val shape = RoundedCornerShape(12.dp)
    val light = galaxyColors(palette, dark = false, dynamicAccent = dynamicAccent)
    val dark = galaxyColors(palette, dark = true, dynamicAccent = dynamicAccent)
    Box(
        Modifier
            .fillMaxWidth()
            .height(96.dp)
            .clip(shape)
            .border(if (selected) 2.dp else 0.5.dp, if (selected) c.accent else c.separator, shape),
    ) {
        when (mode) {
            ThemeMode.LIGHT -> MiniUi(light)
            ThemeMode.DARK -> MiniUi(dark)
            ThemeMode.SYSTEM -> {
                MiniUi(light)
                MiniUi(
                    dark,
                    Modifier.drawWithContent {
                        clipRect(left = size.width / 2) { this@drawWithContent.drawContent() }
                    },
                )
            }
        }
    }
}

@Composable
private fun MiniUi(colors: GalaxyColors, modifier: Modifier = Modifier) {
    Column(modifier.fillMaxSize().background(colors.groupedBackground).padding(10.dp)) {
        Box(Modifier.fillMaxWidth().height(22.dp).clip(RoundedCornerShape(6.dp)).background(colors.cell))
        Spacer(Modifier.height(7.dp))
        Box(Modifier.fillMaxWidth().height(22.dp).clip(RoundedCornerShape(6.dp)).background(colors.cell))
        Spacer(Modifier.height(10.dp))
        Box(Modifier.fillMaxWidth(0.45f).height(9.dp).clip(CircleShape).background(colors.accent))
    }
}

/** 配色色块：选中时外圈强调色描边并带勾。 */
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

// ---------------- 终端 ----------------

private fun LazyListScope.terminalPage(model: SettingsModel, actions: SettingsActions) {
    val prefs = model.prefs
    item("terminal_theme") {
        GroupedSection(header = stringResource(R.string.settings_group_terminal_colors)) {
            // 手机两列，平板（列宽够三张）三列；卡片填满列宽
            BoxWithConstraints(Modifier.fillMaxWidth().padding(16.dp)) {
                val cols = if (maxWidth >= 520.dp) 3 else 2
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    model.themes.chunked(cols).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            row.forEach { t ->
                                TerminalThemeCard(t, prefs.terminalTheme == t.id, prefs.terminalFontSize, Modifier.weight(1f)) {
                                    actions.onPrefs { it.copy(terminalTheme = t.id) }
                                }
                            }
                            repeat(cols - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
        }
    }
    item("font_size") {
        val c = Galaxy.colors
        GroupedSection(header = stringResource(R.string.settings_group_font_size)) {
            Column(Modifier.fillMaxWidth().padding(start = PageMargin, end = PageMargin, top = 10.dp, bottom = 14.dp)) {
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
                    Text(
                        "${prefs.terminalFontSize} sp",
                        style = Galaxy.type.body,
                        color = c.secondaryLabel,
                        textAlign = TextAlign.End,
                        maxLines = 1,
                        modifier = Modifier.widthIn(min = 58.dp),
                    )
                }
                model.terminalTheme?.let { t ->
                    Spacer(Modifier.height(10.dp))
                    TerminalSample(t, prefs.terminalFontSize)
                }
            }
        }
    }
    item("input") {
        GroupedSection(header = stringResource(R.string.settings_group_input)) {
            ToggleRow(stringResource(R.string.terminal_input_box), prefs.terminalInputBox, { on -> actions.onPrefs { it.copy(terminalInputBox = on) } })
            ToggleRow(stringResource(R.string.settings_ask_resume), prefs.askResumeTerminal, { on -> actions.onPrefs { it.copy(askResumeTerminal = on) } })
        }
    }
}

/** 按当前字号与配色显示的一行终端示例。 */
@Composable
private fun TerminalSample(t: TerminalTheme, fontSize: Int) {
    val text = buildAnnotatedString {
        withStyle(SpanStyle(color = t.ansi(2), fontWeight = FontWeight.Bold)) { append("demo@web") }
        withStyle(SpanStyle(color = t.ansi(4))) { append(":~$ ") }
        withStyle(SpanStyle(color = t.foregroundColor)) { append("ls -la") }
    }
    Text(
        text,
        style = Galaxy.type.body.copy(fontFamily = FontFamily.Monospace, fontSize = fontSize.sp, lineHeight = (fontSize * 1.3f).sp, letterSpacing = 0.sp),
        maxLines = 1,
        softWrap = false,
        overflow = TextOverflow.Clip,
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(t.backgroundColor)
            .border(0.5.dp, Galaxy.colors.separator, RoundedCornerShape(10.dp))
            .padding(horizontal = 12.dp, vertical = 10.dp),
    )
}

// ---------------- 语言 ----------------

private fun LazyListScope.languagePage(model: SettingsModel, actions: SettingsActions) {
    item("language") {
        GroupedSection {
            AppLanguage.entries.forEach { l ->
                CheckRow(stringResource(l.label), selected = model.language == l) { actions.onLanguage(l) }
            }
        }
    }
}

/** 勾选列表的一行：当前项右侧强调色对勾；[detail] 是勾左边的次要说明（码率、帧率）。 */
@Composable
private fun CheckRow(title: String, selected: Boolean, detail: String? = null, icon: ImageVector? = null, onClick: () -> Unit) {
    val c = Galaxy.colors
    ListRow(
        title,
        icon = icon,
        onClick = onClick,
        trailing = {
            if (detail != null) {
                Text(detail, style = Galaxy.type.subheadline, color = c.secondaryLabel, maxLines = 1)
                Spacer(Modifier.width(12.dp))
            }
            Box(Modifier.width(20.dp), contentAlignment = Alignment.Center) {
                if (selected) Icon(Glyphs.Checkmark, null, tint = c.accent, modifier = Modifier.size(17.dp))
            }
        },
    )
}

// ---------------- 远程桌面 ----------------

private fun LazyListScope.remotePage(model: SettingsModel, actions: SettingsActions) {
    val prefs = model.prefs
    item("quality") {
        GroupedSection(header = stringResource(R.string.settings_group_default_quality)) {
            VideoQuality.entries.forEach { q ->
                CheckRow(stringResource(q.label), selected = prefs.defaultQuality == q, detail = qualityDetail(q)) {
                    actions.onPrefs { it.copy(defaultQuality = q) }
                }
            }
        }
    }
    item("input_mode") {
        GroupedSection(
            header = stringResource(R.string.settings_group_default_input),
            headerTrailing = { InfoButton(stringResource(R.string.rd_mode_info), size = 15.dp) },
        ) {
            CheckRow(stringResource(R.string.rd_mode_mouse), selected = prefs.remoteMouseMode, icon = Lucide.MousePointer2) {
                actions.onPrefs { it.copy(remoteMouseMode = true) }
            }
            CheckRow(stringResource(R.string.rd_mode_touch), selected = !prefs.remoteMouseMode, icon = Lucide.Pointer) {
                actions.onPrefs { it.copy(remoteMouseMode = false) }
            }
        }
    }
}

/** 画质档位的码率与帧率上限（自动按网络调整码率，只写帧率上限）。 */
private fun qualityDetail(q: VideoQuality): String {
    val fps = "${q.maxFps} fps"
    if (q.bitrateKbps == 0u) return fps
    val kbps = q.bitrateKbps.toInt()
    val mbps = if (kbps % 1000 == 0) "${kbps / 1000}" else String.format(java.util.Locale.ROOT, "%.1f", kbps / 1000f)
    return "$mbps Mbps · $fps"
}

// ---------------- 隐私与权限 ----------------

private fun LazyListScope.privacyPage(model: SettingsModel, actions: SettingsActions) {
    item("app_lock") {
        val c = Galaxy.colors
        GroupedSection(header = stringResource(R.string.settings_app_lock)) {
            ToggleRow(
                stringResource(R.string.settings_app_lock),
                checked = model.prefs.appLock,
                onCheckedChange = actions::onAppLock,
                icon = Lucide.Fingerprint, iconBackground = c.green,
                enabled = model.biometricAvailable || model.prefs.appLock,
                titleAccessory = { InfoButton(stringResource(if (model.biometricAvailable) R.string.app_lock_info else R.string.app_lock_unavailable)) },
            )
        }
    }
    // 面容 / 指纹一行总在（设备不支持也列出，显示「不支持」，三端一致）
    item("permissions") {
        GroupedSection(header = stringResource(R.string.settings_permissions)) {
            model.permissions.forEach { p -> PermissionRow(p) { actions.onPermission(p) } }
            BiometricRow(model.biometricStatus, actions::onBiometricSettings)
        }
    }
}

/** 面容 / 指纹一行：不用申请，显示可用 / 未设置 / 不支持；未设置时点了去系统设置录入（与 iOS、鸿蒙一致）。 */
@Composable
private fun BiometricRow(status: BiometricStatus, onEnroll: () -> Unit) {
    val c = Galaxy.colors
    ListRow(
        stringResource(R.string.perm_biometric),
        icon = Lucide.Fingerprint,
        iconBackground = c.green,
        titleAccessory = { InfoButton(stringResource(R.string.perm_biometric_info)) },
        onClick = if (status == BiometricStatus.NOT_ENROLLED) onEnroll else null,
        trailing = {
            when (status) {
                BiometricStatus.AVAILABLE -> Row(verticalAlignment = Alignment.CenterVertically) {
                    CircleGlyph(Glyphs.Checkmark, c.green, size = 18.dp)
                    Spacer(Modifier.width(6.dp))
                    Text(stringResource(R.string.perm_available), style = Galaxy.type.body, color = c.secondaryLabel)
                }
                BiometricStatus.NOT_ENROLLED -> Text(stringResource(R.string.perm_not_enrolled), style = Galaxy.type.body, color = c.tertiaryLabel)
                BiometricStatus.UNSUPPORTED -> Text(stringResource(R.string.perm_unavailable), style = Galaxy.type.body, color = c.tertiaryLabel)
            }
        },
    )
}

/** 系统权限的一行：图标、名称、i（用途），右侧是状态或按钮（申请 / 去系统设置）。 */
@Composable
private fun PermissionRow(state: PermissionState, onAction: () -> Unit) {
    val c = Galaxy.colors
    val (icon, title, info) = when (state.permission) {
        AppPermission.CAMERA -> Triple(Lucide.Camera, R.string.perm_camera, R.string.perm_camera_info)
        AppPermission.MICROPHONE -> Triple(Lucide.Mic, R.string.perm_mic, R.string.perm_mic_info)
        AppPermission.INSTALL_PACKAGES -> Triple(Lucide.Package, R.string.perm_install, R.string.perm_install_info)
    }
    ListRow(
        stringResource(title),
        icon = icon,
        iconBackground = when (state.permission) {
            AppPermission.CAMERA -> c.gray
            AppPermission.MICROPHONE -> c.red
            AppPermission.INSTALL_PACKAGES -> c.orange
        },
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

// ---------------- 关于 ----------------

private fun LazyListScope.aboutPage(model: SettingsModel, actions: SettingsActions) {
    val about = model.about
    item("hero") {
        val c = Galaxy.colors
        Column(Modifier.fillMaxWidth().padding(top = 12.dp, bottom = 28.dp), horizontalAlignment = Alignment.CenterHorizontally) {
            Image(AppMark, null, Modifier.size(72.dp))
            Spacer(Modifier.height(12.dp))
            Text("LemonGalaxy", style = Galaxy.type.title2, color = c.label)
            Spacer(Modifier.height(4.dp))
            Text(stringResource(R.string.settings_version_fmt, about.appVersion), style = Galaxy.type.subheadline, color = c.secondaryLabel)
        }
    }
    item("info") {
        GroupedSection(header = stringResource(R.string.settings_group_info)) {
            ListRow(stringResource(R.string.about_version), value = about.appVersion)
            ListRow(
                stringResource(R.string.about_core),
                value = if (about.mockCore) stringResource(R.string.about_core_mock, about.coreVersion) else about.coreVersion,
            )
            UpdateRow(model.update, about.appVersion, actions::onCheckUpdate)
        }
    }
    item("more") {
        val c = Galaxy.colors
        GroupedSection(header = stringResource(R.string.settings_group_more)) {
            if (model.canExportLog) {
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

/** 「检查更新」行：状态写在副标题里，检查、下载时显示转圈，有新版本时红点。 */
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
