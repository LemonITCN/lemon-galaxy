package cn.lemonit.galaxy.ui.hosts

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import cn.lemonit.galaxy.R
import cn.lemonit.galaxy.app.EntryKind
import cn.lemonit.galaxy.app.HostsData
import cn.lemonit.galaxy.app.userMessage
import cn.lemonit.galaxy.core.bridge.DeviceKind
import cn.lemonit.galaxy.core.bridge.SshAuth
import cn.lemonit.galaxy.core.bridge.VaultData
import cn.lemonit.galaxy.core.bridge.VaultEntry
import cn.lemonit.galaxy.ui.components.BarTextButton
import cn.lemonit.galaxy.ui.components.FieldRow
import cn.lemonit.galaxy.ui.components.FormError
import cn.lemonit.galaxy.ui.components.GroupedSection
import cn.lemonit.galaxy.ui.components.InfoButton
import cn.lemonit.galaxy.ui.components.InlinePage
import cn.lemonit.galaxy.ui.components.ListRow
import cn.lemonit.galaxy.ui.components.MenuPickerRow
import cn.lemonit.galaxy.ui.components.PageMargin
import cn.lemonit.galaxy.ui.components.SegmentedControl
import cn.lemonit.galaxy.ui.components.ToggleRow
import cn.lemonit.galaxy.ui.components.relativeTime
import cn.lemonit.galaxy.ui.icons.Lucide
import cn.lemonit.galaxy.ui.theme.Galaxy
import cn.lemonit.galaxy.ui.theme.TerminalTheme
import kotlinx.coroutines.launch

private fun tagsOf(s: String) = s.split(',', '，').map { it.trim() }.filter { it.isNotEmpty() }.distinct()

/**
 * SSH / RDP / 凭据 / 片段 / 设备的编辑页（两端同一表单）：分组表单行，导航栏右上「保存」，删除在表单最下面。
 * 名称可以留空（保存时用地址）；SSH / RDP / 设备可直接在这里收藏；凭据可从文件导入私钥；设备页带只读信息。
 */
@Composable
fun EntryEditorScreen(
    kind: EntryKind,
    entry: VaultEntry?,
    deviceId: String?,
    initialFolder: String?,
    data: HostsData,
    themes: List<TerminalTheme>,
    /** 等保存完成；出错时抛出，错误就地显示、页面不关（与 iOS 端一致） */
    onSave: suspend (VaultData, String?) -> Unit,
    onDelete: (() -> Unit)?,
    onBack: () -> Unit,
    /** 设备编辑页顶部（远程开机、升级卡片，与 iOS 端一致） */
    deviceHeader: (@Composable () -> Unit)? = null,
) {
    val isNew = entry == null || entry.id.isEmpty()
    val title = stringResource(
        when (kind) {
            EntryKind.SSH -> if (isNew) R.string.editor_new_ssh else R.string.editor_edit_ssh
            EntryKind.RDP -> if (isNew) R.string.editor_new_rdp else R.string.editor_edit_rdp
            EntryKind.CREDENTIAL -> if (isNew) R.string.editor_new_credential else R.string.editor_edit_credential
            EntryKind.SNIPPET -> if (isNew) R.string.editor_new_snippet else R.string.editor_edit_snippet
            EntryKind.DEVICE -> R.string.editor_edit_device
        },
    )
    var folder by remember { mutableStateOf(entry?.folderId ?: initialFolder) }
    // 各类表单的字段集中放在一个可变状态里
    val f = remember { FormState.from(kind, entry?.data, deviceId) }
    val valid = f.valid(kind)
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    InlinePage(
        title,
        onBack = onBack,
        actions = {
            // 保存时转圈，存成功才返回；出错就地显示在表单下方
            BarTextButton(stringResource(R.string.save), {
                if (saving) return@BarTextButton
                saving = true
                error = null
                scope.launch {
                    try {
                        onSave(f.build(kind), folder)
                        onBack()
                    } catch (e: Exception) {
                        error = e.userMessage().ifEmpty { e.toString() }
                    }
                    saving = false
                }
            }, enabled = valid && !saving, prominent = true, loading = saving)
        },
    ) { pad ->
        LazyColumn(
            Modifier.fillMaxSize().imePadding(),
            contentPadding = PaddingValues(top = pad.calculateTopPadding() + 8.dp, bottom = pad.calculateBottomPadding() + 32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            item {
                Box(Modifier.fillMaxWidth().padding(horizontal = 0.dp)) {
                    androidx.compose.foundation.layout.Column(Modifier.fillMaxWidth()) {
                        if (kind == EntryKind.DEVICE) deviceHeader?.invoke()
                        when (kind) {
                            EntryKind.SSH -> SshForm(f, data, themes, entry?.id)
                            EntryKind.RDP -> RdpForm(f, data)
                            EntryKind.CREDENTIAL -> CredentialForm(f)
                            EntryKind.SNIPPET -> SnippetForm(f)
                            EntryKind.DEVICE -> DeviceForm(f, data, deviceId)
                        }
                        if (kind == EntryKind.SSH || kind == EntryKind.RDP || kind == EntryKind.DEVICE) {
                            GroupedSection {
                                ToggleRow(stringResource(R.string.action_favorite), f.favorite, { f.favorite = it }, icon = Lucide.StarFill, iconBackground = Galaxy.colors.orange)
                                FolderPicker(data, folder) { folder = it }
                            }
                        }
                        TagsAndNote(f, kind)
                        error?.let { FormError(it, Modifier.padding(bottom = 16.dp)) }
                        if (onDelete != null && !isNew) {
                            GroupedSection {
                                ListRow(stringResource(R.string.delete), titleColor = Galaxy.colors.red, icon = Lucide.Trash2, iconTint = Galaxy.colors.red, onClick = onDelete)
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 表单字段（各类条目共用）。 */
class FormState {
    var label by mutableStateOf("")
    var host by mutableStateOf("")
    var port by mutableStateOf("")
    var username by mutableStateOf("")
    var password by mutableStateOf("")
    var authKind by mutableStateOf(0)
    var credentialId by mutableStateOf<String?>(null)
    var jumpDevice by mutableStateOf<String?>(null)
    var jumpHost by mutableStateOf<String?>(null)
    var tags by mutableStateOf("")
    var note by mutableStateOf("")
    var theme by mutableStateOf<String?>(null)
    var domain by mutableStateOf("")
    var privateKey by mutableStateOf("")
    var passphrase by mutableStateOf("")
    var command by mutableStateOf("")
    var alias by mutableStateOf("")
    var favorite by mutableStateOf(false)
    var deviceId: String? = null

    val portValid get() = port.toIntOrNull()?.let { it in 1..65535 } == true

    /** 名称可以留空（与 iOS 端一致）：SSH / RDP 保存时用地址，凭据 / 片段仍要名称。 */
    fun valid(kind: EntryKind) = when (kind) {
        EntryKind.SSH -> host.isNotBlank() && portValid && username.isNotBlank() && (authKind != 1 || credentialId != null)
        EntryKind.RDP -> host.isNotBlank() && portValid
        EntryKind.CREDENTIAL -> label.isNotBlank()
        EntryKind.SNIPPET -> label.isNotBlank() && command.isNotBlank()
        EntryKind.DEVICE -> true
    }

    fun build(kind: EntryKind): VaultData = when (kind) {
        EntryKind.SSH -> VaultData.SshHost(
            label.trim().ifEmpty { host.trim() }, host.trim(), port.toInt().toUShort(), username.trim(),
            when (authKind) {
                1 -> SshAuth.PrivateKey(credentialId!!)
                2 -> SshAuth.Agent
                3 -> SshAuth.Interactive
                else -> SshAuth.Password(password.ifEmpty { null })
            },
            jumpDevice, jumpHost, tagsOf(tags), note, favorite, theme,
        )
        EntryKind.RDP -> VaultData.RdpHost(
            label.trim().ifEmpty { host.trim() }, host.trim(), port.toInt().toUShort(), username.trim(), password.ifEmpty { null }, domain.trim().ifEmpty { null },
            jumpDevice, tagsOf(tags), note, favorite,
        )
        EntryKind.CREDENTIAL -> VaultData.Credential(label.trim(), username.trim(), password.ifEmpty { null }, privateKey.ifBlank { null }, passphrase.ifEmpty { null })
        EntryKind.SNIPPET -> VaultData.Snippet(label.trim(), command, tagsOf(tags))
        EntryKind.DEVICE -> VaultData.DeviceMeta(deviceId!!, alias.trim().ifEmpty { null }, tagsOf(tags), note, favorite)
    }

    companion object {
        fun from(kind: EntryKind, d: VaultData?, deviceId: String?) = FormState().apply {
            this.deviceId = deviceId
            when (d) {
                is VaultData.SshHost -> {
                    label = d.label; host = d.host; port = d.port.toString(); username = d.username
                    when (val a = d.auth) {
                        is SshAuth.Password -> { authKind = 0; password = a.password.orEmpty() }
                        is SshAuth.PrivateKey -> { authKind = 1; credentialId = a.credentialId }
                        SshAuth.Agent -> authKind = 2
                        SshAuth.Interactive -> authKind = 3
                    }
                    jumpDevice = d.jumpDeviceId; jumpHost = d.jumpHostId; tags = d.tags.joinToString(", "); note = d.note; theme = d.terminalTheme
                    favorite = d.favorite
                }
                is VaultData.RdpHost -> {
                    label = d.label; host = d.host; port = d.port.toString(); username = d.username; password = d.password.orEmpty()
                    domain = d.domain.orEmpty(); jumpDevice = d.jumpDeviceId; tags = d.tags.joinToString(", "); note = d.note
                    favorite = d.favorite
                }
                is VaultData.Credential -> {
                    label = d.label; username = d.username; password = d.password.orEmpty(); privateKey = d.privateKey.orEmpty(); passphrase = d.passphrase.orEmpty()
                }
                is VaultData.Snippet -> { label = d.label; command = d.command; tags = d.tags.joinToString(", ") }
                is VaultData.DeviceMeta -> { alias = d.alias.orEmpty(); tags = d.tags.joinToString(", "); note = d.note; favorite = d.favorite }
                else -> {
                    port = when (kind) {
                        EntryKind.SSH -> "22"
                        EntryKind.RDP -> "3389"
                        else -> ""
                    }
                }
            }
        }
    }
}

private val Mono = androidx.compose.ui.text.TextStyle(fontFamily = FontFamily.Monospace)

@Composable
private fun monoStyle() = Galaxy.type.body.merge(Mono)

@Composable
private fun FolderPicker(data: HostsData, folder: String?, onSelect: (String?) -> Unit) {
    val options = listOf<String?>(null) + data.folders.map { it.id }.sortedBy { data.folderPath(it) }
    val root = stringResource(R.string.move_root)
    MenuPickerRow(
        stringResource(R.string.field_folder), options, folder,
        { id -> if (id == null) root else data.folderPath(id) },
        onSelect,
        icon = Lucide.FolderFill, iconBackground = Galaxy.colors.blue,
    )
}

@Composable
private fun TagsAndNote(f: FormState, kind: EntryKind) {
    if (kind == EntryKind.CREDENTIAL) return
    GroupedSection {
        FieldRow(f.tags, { f.tags = it }, "prod, web", label = stringResource(R.string.field_tags_short))
        if (kind != EntryKind.SNIPPET) FieldRow(f.note, { f.note = it }, stringResource(R.string.field_note), singleLine = false, minLines = 2)
    }
}

@Composable
private fun HostRows(f: FormState) {
    FieldRow(
        f.host, { f.host = it.trim() }, "host.example.com",
        label = stringResource(R.string.field_host), textStyle = monoStyle(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
    )
    FieldRow(
        f.port, { v -> f.port = v.filter(Char::isDigit).take(5) }, "",
        label = stringResource(R.string.field_port), textStyle = monoStyle(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
    )
}

@Composable
private fun JumpPicker(f: FormState, data: HostsData, allowSsh: Boolean, selfId: String? = null) {
    val devices = data.devices.filter { it.kind != DeviceKind.MOBILE && !it.isSelf }
    val options = buildList {
        add("")
        devices.forEach { add("d:${it.id}") }
        // SSH 跳板不能选正在编辑的这台自己（与 iOS 端一致）
        if (allowSsh) data.sshHosts.filter { selfId.isNullOrEmpty() || it.id != selfId }.forEach { add("s:${it.id}") }
    }
    val sel = f.jumpDevice?.let { "d:$it" } ?: f.jumpHost?.let { "s:$it" } ?: ""
    val none = stringResource(R.string.jump_none)
    MenuPickerRow(
        stringResource(R.string.field_jump), options, sel,
        { v ->
            when {
                v.startsWith("d:") -> data.deviceName(v.removePrefix("d:"))
                v.startsWith("s:") -> (data.entry(v.removePrefix("s:"))?.data as? VaultData.SshHost)?.label ?: v
                else -> none
            }
        },
        { v ->
            f.jumpDevice = v.removePrefix("d:").takeIf { v.startsWith("d:") }
            f.jumpHost = v.removePrefix("s:").takeIf { v.startsWith("s:") }
        },
        icon = Lucide.Route, iconBackground = Galaxy.colors.indigo,
        titleAccessory = { InfoButton(stringResource(R.string.jump_info)) },
    )
}

@Composable
private fun SshForm(f: FormState, data: HostsData, themes: List<TerminalTheme>, selfId: String?) {
    val portError = f.port.isNotEmpty() && !f.portValid
    GroupedSection(footer = if (portError) stringResource(R.string.port_invalid) else null) {
        FieldRow(f.label, { f.label = it }, stringResource(R.string.editor_label_auto), label = stringResource(R.string.field_label))
        HostRows(f)
        FieldRow(
            f.username, { f.username = it.trim() }, "root",
            label = stringResource(R.string.field_username), textStyle = monoStyle(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false),
        )
    }
    val authLabels = listOf(R.string.auth_password, R.string.auth_key, R.string.auth_agent, R.string.auth_interactive).map { stringResource(it) }
    GroupedSection(header = stringResource(R.string.field_auth)) {
        Box(Modifier.padding(horizontal = PageMargin, vertical = 12.dp)) {
            SegmentedControl(authLabels, f.authKind, { f.authKind = it })
        }
        when (f.authKind) {
            0 -> FieldRow(f.password, { f.password = it }, stringResource(R.string.field_password_optional), secure = true)
            1 -> MenuPickerRow(
                stringResource(R.string.field_credential),
                listOf<String?>(null) + data.credentials.map { it.id },
                f.credentialId,
                { id -> id?.let { (data.entry(it)?.data as? VaultData.Credential)?.label } ?: "—" },
                { f.credentialId = it },
            )
        }
    }
    GroupedSection {
        JumpPicker(f, data, allowSsh = true, selfId = selfId)
        MenuPickerRow(
            stringResource(R.string.field_terminal_theme),
            listOf<String?>(null) + themes.map { it.id },
            f.theme,
            { id -> themes.firstOrNull { it.id == id }?.name ?: stringResource(R.string.use_default) },
            { f.theme = it },
            icon = Lucide.SquareTerminal, iconBackground = Galaxy.colors.gray,
        )
    }
}

@Composable
private fun RdpForm(f: FormState, data: HostsData) {
    val portError = f.port.isNotEmpty() && !f.portValid
    GroupedSection(
        footer = if (portError) stringResource(R.string.port_invalid) else null,
        headerTrailing = { InfoButton(stringResource(R.string.rdp_info), size = 15.dp) },
        header = "RDP",
    ) {
        FieldRow(f.label, { f.label = it }, stringResource(R.string.editor_label_auto), label = stringResource(R.string.field_label))
        HostRows(f)
    }
    GroupedSection {
        FieldRow(
            f.username, { f.username = it.trim() }, "",
            label = stringResource(R.string.field_username), textStyle = monoStyle(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false),
        )
        FieldRow(f.password, { f.password = it }, "", label = stringResource(R.string.field_password), secure = true)
        FieldRow(f.domain, { f.domain = it }, "", label = stringResource(R.string.field_domain), textStyle = monoStyle())
    }
    GroupedSection { JumpPicker(f, data, allowSsh = false) }
}

@Composable
private fun CredentialForm(f: FormState) {
    val context = LocalContext.current
    // 从文件导入私钥（与 iOS 端一致）：读成文字填进私钥框
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.openInputStream(uri)?.use { it.readBytes().toString(Charsets.UTF_8) }
        }.getOrNull()?.takeIf { it.isNotBlank() }?.let { f.privateKey = it.trim() + "\n" }
    }
    GroupedSection {
        FieldRow(f.label, { f.label = it }, "", label = stringResource(R.string.field_label))
        FieldRow(
            f.username, { f.username = it.trim() }, "",
            label = stringResource(R.string.field_username), textStyle = monoStyle(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Ascii, autoCorrectEnabled = false),
        )
        FieldRow(f.password, { f.password = it }, "", label = stringResource(R.string.field_password), secure = true)
    }
    GroupedSection(
        header = stringResource(R.string.field_private_key),
        headerTrailing = { InfoButton(stringResource(R.string.credentials_info), size = 15.dp) },
    ) {
        FieldRow(
            f.privateKey, { f.privateKey = it }, "-----BEGIN OPENSSH PRIVATE KEY-----",
            singleLine = false, minLines = 5, textStyle = Galaxy.type.footnote.merge(Mono),
        )
        ListRow(
            stringResource(R.string.editor_import_key),
            icon = Lucide.FileText, iconTint = Galaxy.colors.accent, titleColor = Galaxy.colors.accent,
            onClick = { pick.launch(arrayOf("*/*")) },
        )
        FieldRow(f.passphrase, { f.passphrase = it }, "", label = stringResource(R.string.field_passphrase), secure = true)
    }
}

@Composable
private fun SnippetForm(f: FormState) {
    GroupedSection {
        FieldRow(f.label, { f.label = it }, "", label = stringResource(R.string.field_label))
    }
    GroupedSection(header = stringResource(R.string.field_command)) {
        FieldRow(f.command, { f.command = it }, "ls -la", singleLine = false, minLines = 4, textStyle = monoStyle())
    }
}

/** 设备：只读信息（主机名、系统、架构、版本、类型、状态）+ 别名。 */
@Composable
private fun DeviceForm(f: FormState, data: HostsData, deviceId: String?) {
    val d = deviceId?.let { data.device(it) }
    if (d != null) {
        val status = when {
            d.online -> stringResource(R.string.status_online)
            d.lanSeen -> stringResource(R.string.status_lan)
            else -> stringResource(R.string.status_last_seen, relativeTime(d.lastSeenAt))
        }
        GroupedSection {
            ListRow(stringResource(R.string.field_hostname), value = d.hostname)
            ListRow(stringResource(R.string.qr_field_system), value = d.osVersion)
            ListRow(stringResource(R.string.field_arch), value = d.arch)
            ListRow(stringResource(R.string.about_version), value = d.appVersion)
            ListRow(
                stringResource(R.string.field_device_kind),
                value = stringResource(
                    when (d.kind) {
                        DeviceKind.CONTROL -> R.string.qr_kind_control
                        DeviceKind.WORKER -> R.string.qr_kind_worker
                        DeviceKind.MOBILE -> R.string.qr_kind_mobile
                    },
                ),
            )
            ListRow(stringResource(R.string.field_status), value = status)
        }
    }
    GroupedSection {
        FieldRow(f.alias, { f.alias = it }, d?.hostname.orEmpty(), label = stringResource(R.string.field_alias))
    }
}
