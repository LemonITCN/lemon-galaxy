import { picker, fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { DeviceJs, SshAuthJs, VaultDataJs, VaultEntryJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { EntryKind, Route } from '../../model/Navigator';
import { VaultType } from '../../model/Hosts';
import { terminalThemes, TerminalTheme } from '../../model/TerminalThemes';
import { theme, Metrics } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { InlinePage, BarTextButton } from '../../components/Bars';
import { Segmented } from '../../components/Controls';
import { Card, Row1, FieldRow, ToggleRow, MenuPickerRow, FormError } from '../../components/Lists';
import { ConfirmDialog, iosAlertOptions } from '../../components/Dialogs';
import { deviceStatusText } from '../hosts/HostCommon';
import { WakeRow } from '../hosts/WakeRow';
import { UpgradeCard } from '../hosts/UpgradeCard';
import { shownUpgrade } from '../../model/Upgrade';

/*
 * SSH / RDP / 凭据 / 片段 / 设备的编辑页（照安卓 ui/hosts/EntryEditor.kt + Routes.kt EditorRoute，路由 Route.editEntry）：
 * 分组表单，导航栏右上「保存」（不合法时置灰），删除在表单最下面（编辑已有的非设备条目才有，再确认）。
 * 名称可以留空（SSH / RDP 保存时用地址）；SSH / RDP / 设备可直接收藏、选文件夹；凭据可从文件导入私钥；设备页带只读信息。
 */

function str(v: string | null | undefined): string {
  return v ?? '';
}

/** 标签：逗号（中英文）分隔，去空去重。 */
function tagsOf(s: string): string[] {
  const out: string[] = [];
  for (const p of s.split(new RegExp('[,，]'))) {
    const v = p.trim();
    if (v.length > 0 && out.indexOf(v) < 0) {
      out.push(v);
    }
  }
  return out;
}

function nullIfEmpty(s: string): string | null {
  return s.length > 0 ? s : null;
}

/** 设备类型（只读信息里的「类型」行，iOS DeviceEditor） */
function kindText(kind: string): string {
  switch (kind) {
    case 'control': return t('qr_kind_control');
    case 'mobile': return t('qr_kind_mobile');
    default: return t('qr_kind_worker');
  }
}

/** 私钥文件最大读多少（再大不会是私钥） */
const MAX_KEY_BYTES: number = 256 * 1024;

@ComponentV2
export struct EditEntryRoute {
  @Param @Require route: Route;
  @Param showBack: boolean = true;
  @Local folder: string = '';
  @Local label: string = '';
  @Local host: string = '';
  @Local port: string = '';
  @Local username: string = '';
  @Local password: string = '';
  /** 0 密码 / 1 私钥 / 2 Agent / 3 键盘交互 */
  @Local authKind: number = 0;
  @Local credentialId: string = '';
  @Local jumpDevice: string = '';
  @Local jumpHost: string = '';
  @Local tags: string = '';
  @Local note: string = '';
  @Local termTheme: string = '';
  @Local domain: string = '';
  @Local privateKey: string = '';
  @Local passphrase: string = '';
  @Local command: string = '';
  @Local alias: string = '';
  @Local favorite: boolean = false;
  @Local confirmDelete: boolean = false;
  /** 保存 / 删除进行中（导航栏「保存」转圈），出错就地显示在表单里，成功才关（iOS EditorForm） */
  @Local saving: boolean = false;
  @Local saveError: string = '';
  /** 打开时的条目 id（DEVICE 时是 DeviceMeta 条目 id，可能没有） */
  private entryId: string = '';

  private kind(): EntryKind {
    return this.route.entryKind;
  }

  private isNew(): boolean {
    return this.route.id.length === 0;
  }

  /** 编辑的条目（设备：它的 DeviceMeta）。 */
  private entry(): VaultEntryJs | null {
    if (this.kind() === EntryKind.DEVICE) {
      return this.route.id.length > 0 ? app.hosts.data.metaFor(this.route.id) : null;
    }
    return this.route.id.length > 0 ? app.hosts.data.entry(this.route.id) : null;
  }

  aboutToAppear(): void {
    const e = this.entry();
    this.entryId = e?.id ?? '';
    this.folder = e !== null ? str(e.folderId) : this.route.folderId;
    if (e === null) {
      this.port = this.kind() === EntryKind.SSH ? '22' : (this.kind() === EntryKind.RDP ? '3389' : '');
      return;
    }
    const d = e.data;
    switch (d.type) {
      case VaultType.SSH_HOST: {
        this.label = str(d.label);
        this.host = str(d.host);
        this.port = String(d.port ?? 22);
        this.username = str(d.username);
        const a = d.auth;
        const at = a?.type ?? 'password';
        if (at === 'privateKey') {
          this.authKind = 1;
          this.credentialId = str(a?.credentialId);
        } else if (at === 'agent') {
          this.authKind = 2;
        } else if (at === 'interactive') {
          this.authKind = 3;
        } else {
          this.authKind = 0;
          this.password = str(a?.password);
        }
        this.jumpDevice = str(d.jumpDeviceId);
        this.jumpHost = str(d.jumpHostId);
        this.tags = (d.tags ?? []).join(', ');
        this.note = str(d.note);
        this.termTheme = str(d.terminalTheme);
        this.favorite = d.favorite ?? false;
        break;
      }
      case VaultType.RDP_HOST:
        this.label = str(d.label);
        this.host = str(d.host);
        this.port = String(d.port ?? 3389);
        this.username = str(d.username);
        this.password = str(d.password);
        this.domain = str(d.domain);
        this.jumpDevice = str(d.jumpDeviceId);
        this.tags = (d.tags ?? []).join(', ');
        this.note = str(d.note);
        this.favorite = d.favorite ?? false;
        break;
      case VaultType.CREDENTIAL:
        this.label = str(d.label);
        this.username = str(d.username);
        this.password = str(d.password);
        this.privateKey = str(d.privateKey);
        this.passphrase = str(d.passphrase);
        break;
      case VaultType.SNIPPET:
        this.label = str(d.label);
        this.command = str(d.command);
        this.tags = (d.tags ?? []).join(', ');
        break;
      case VaultType.DEVICE_META:
        this.alias = str(d.alias);
        this.tags = (d.tags ?? []).join(', ');
        this.note = str(d.note);
        this.favorite = d.favorite ?? false;
        break;
      default:
        break;
    }
  }

  private title(): string {
    const n = this.isNew();
    switch (this.kind()) {
      case EntryKind.SSH: return t(n ? 'editor_new_ssh' : 'editor_edit_ssh');
      case EntryKind.RDP: return t(n ? 'editor_new_rdp' : 'editor_edit_rdp');
      case EntryKind.CREDENTIAL: return t(n ? 'editor_new_credential' : 'editor_edit_credential');
      case EntryKind.SNIPPET: return t(n ? 'editor_new_snippet' : 'editor_edit_snippet');
      default: return t('editor_edit_device');
    }
  }

  private portValid(): boolean {
    const p = Number(this.port);
    return this.port.length > 0 && Number.isInteger(p) && p >= 1 && p <= 65535;
  }

  private valid(): boolean {
    switch (this.kind()) {
      case EntryKind.SSH:
        return this.host.trim().length > 0 && this.portValid() && this.username.trim().length > 0
          && (this.authKind !== 1 || this.credentialId.length > 0);
      case EntryKind.RDP:
        return this.host.trim().length > 0 && this.portValid();
      case EntryKind.CREDENTIAL:
        return this.label.trim().length > 0;
      case EntryKind.SNIPPET:
        return this.label.trim().length > 0 && this.command.trim().length > 0;
      default:
        return true;
    }
  }

  private auth(): SshAuthJs {
    switch (this.authKind) {
      case 1: {
        const a: SshAuthJs = { type: 'privateKey', credentialId: this.credentialId };
        return a;
      }
      case 2: {
        const a: SshAuthJs = { type: 'agent' };
        return a;
      }
      case 3: {
        const a: SshAuthJs = { type: 'interactive' };
        return a;
      }
      default: {
        const a: SshAuthJs = { type: 'password', password: nullIfEmpty(this.password) };
        return a;
      }
    }
  }

  private build_(): VaultDataJs {
    switch (this.kind()) {
      case EntryKind.SSH: {
        const d: VaultDataJs = {
          type: VaultType.SSH_HOST,
          label: this.label.trim().length > 0 ? this.label.trim() : this.host.trim(),
          host: this.host.trim(),
          port: Number(this.port),
          username: this.username.trim(),
          auth: this.auth(),
          jumpDeviceId: nullIfEmpty(this.jumpDevice),
          jumpHostId: nullIfEmpty(this.jumpHost),
          tags: tagsOf(this.tags),
          note: this.note,
          favorite: this.favorite,
          terminalTheme: nullIfEmpty(this.termTheme)
        };
        return d;
      }
      case EntryKind.RDP: {
        const d: VaultDataJs = {
          type: VaultType.RDP_HOST,
          label: this.label.trim().length > 0 ? this.label.trim() : this.host.trim(),
          host: this.host.trim(),
          port: Number(this.port),
          username: this.username.trim(),
          password: nullIfEmpty(this.password),
          domain: nullIfEmpty(this.domain.trim()),
          jumpDeviceId: nullIfEmpty(this.jumpDevice),
          tags: tagsOf(this.tags),
          note: this.note,
          favorite: this.favorite
        };
        return d;
      }
      case EntryKind.CREDENTIAL: {
        const d: VaultDataJs = {
          type: VaultType.CREDENTIAL,
          label: this.label.trim(),
          username: this.username.trim(),
          password: nullIfEmpty(this.password),
          privateKey: this.privateKey.trim().length > 0 ? this.privateKey : null,
          passphrase: nullIfEmpty(this.passphrase)
        };
        return d;
      }
      case EntryKind.SNIPPET: {
        const d: VaultDataJs = { type: VaultType.SNIPPET, label: this.label.trim(), command: this.command, tags: tagsOf(this.tags) };
        return d;
      }
      default: {
        const d: VaultDataJs = {
          type: VaultType.DEVICE_META,
          deviceId: this.route.id,
          alias: nullIfEmpty(this.alias.trim()),
          tags: tagsOf(this.tags),
          note: this.note,
          favorite: this.favorite
        };
        return d;
      }
    }
  }

  private async save(): Promise<void> {
    if (this.saving) {
      return;
    }
    const data = this.build_();
    const folder: string | null = this.folder.length > 0 ? this.folder : null;
    this.saving = true;
    this.saveError = '';
    try {
      if (this.kind() === EntryKind.DEVICE) {
        // 编辑页里能直接改收藏，表单给出的就是完整的新值
        await app.hosts.updateDeviceMetaAwait(this.route.id, folder, true, (m: VaultDataJs) => data);
      } else {
        await app.hosts.saveDataAwait(this.entryId.length > 0 ? this.entryId : null, folder, data);
      }
      this.saving = false;
      app.nav.pop();
    } catch (e) {
      this.saving = false;
      this.saveError = errorText(e);
    }
  }

  private async deleteEntry(): Promise<void> {
    if (this.entryId.length === 0) {
      app.nav.pop();
      return;
    }
    this.saving = true;
    this.saveError = '';
    try {
      await app.hosts.deleteAwait(this.entryId);
      this.saving = false;
      app.nav.pop();
    } catch (e) {
      this.saving = false;
      this.saveError = errorText(e);
    }
  }

  /** 从文件导入私钥：读成文字填进私钥框。 */
  private async importKey(): Promise<void> {
    const ctx = app.context;
    if (ctx === null) {
      return;
    }
    try {
      const p = new picker.DocumentViewPicker(ctx);
      const uris = await p.select({ maxSelectNumber: 1 });
      if (uris.length === 0) {
        return;
      }
      const f = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      try {
        const size = Math.min(fileIo.statSync(f.fd).size, MAX_KEY_BYTES);
        const buf = new ArrayBuffer(size);
        const n = fileIo.readSync(f.fd, buf);
        const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buf, 0, n));
        if (text.trim().length > 0) {
          this.privateKey = text.trim() + '\n';
        }
      } finally {
        fileIo.closeSync(f);
      }
    } catch (e) {
      app.showToast(errorText(e), true);
    }
  }

  // ---------------- 公共表单块 ----------------

  private folderOptions(): string[] {
    const data = app.hosts.data;
    const ids = data.folders.map((f: VaultEntryJs) => f.id);
    ids.sort((a: string, b: string) => {
      const pa = data.folderPath(a);
      const pb = data.folderPath(b);
      return pa < pb ? -1 : (pa > pb ? 1 : 0);
    });
    return [''].concat(ids);
  }

  private folderLabels(): string[] {
    const data = app.hosts.data;
    return this.folderOptions().map((id: string) => id.length === 0 ? t('move_root') : data.folderPath(id));
  }

  private jumpOptions(allowSsh: boolean): string[] {
    const data = app.hosts.data;
    const out: string[] = [''];
    for (const d of data.devices) {
      if (d.kind !== 'mobile') {
        out.push('d:' + d.id);
      }
    }
    if (allowSsh) {
      for (const e of data.sshHosts) {
        // 跳板不能是自己（iOS Editors.swift）
        if (e.id !== this.entryId) {
          out.push('s:' + e.id);
        }
      }
    }
    return out;
  }

  private jumpLabels(allowSsh: boolean): string[] {
    const data = app.hosts.data;
    return this.jumpOptions(allowSsh).map((v: string) => {
      if (v.startsWith('d:')) {
        return data.deviceName(v.substring(2));
      }
      if (v.startsWith('s:')) {
        return data.sshLabel(v.substring(2));
      }
      return t('jump_none');
    });
  }

  private jumpSelected(): string {
    if (this.jumpDevice.length > 0) {
      return 'd:' + this.jumpDevice;
    }
    return this.jumpHost.length > 0 ? 's:' + this.jumpHost : '';
  }

  private pickJump(v: string): void {
    this.jumpDevice = v.startsWith('d:') ? v.substring(2) : '';
    this.jumpHost = v.startsWith('s:') ? v.substring(2) : '';
  }

  @Builder
  jumpPicker(allowSsh: boolean, first: boolean) {
    MenuPickerRow({
      title: t('field_jump'),
      options: this.jumpOptions(allowSsh),
      labels: this.jumpLabels(allowSsh),
      selected: this.jumpSelected(),
      icon: Lucide.route,
      iconColor: theme.c.indigo,
      info: t('jump_info'),
      first: first,
      onSelect: (v: string) => this.pickJump(v)
    })
  }

  @Builder
  hostRows() {
    FieldRow({
      value: this.host,
      placeholder: 'host.example.com',
      label: t('field_host'),
      mono: true,
      inputType: InputType.URL,
      onChange: (v: string) => { this.host = v.trim(); }
    })
    FieldRow({
      value: this.port,
      label: t('field_port'),
      mono: true,
      inputType: InputType.Number,
      maxLength: 5,
      onChange: (v: string) => { this.port = v.replace(new RegExp('[^0-9]', 'g'), '').substring(0, 5); }
    })
  }

  @Builder
  portError() {
    if (this.port.length > 0 && !this.portValid()) {
      FormError({ text: t('port_invalid') })
    }
  }

  // ---------------- 各类表单 ----------------

  @Builder
  sshMain() {
    FieldRow({ value: this.label, placeholder: t('editor_label_auto'), label: t('field_label'), first: true,
      onChange: (v: string) => { this.label = v; } })
    this.hostRows()
    FieldRow({ value: this.username, placeholder: 'root', label: t('field_username'), mono: true,
      onChange: (v: string) => { this.username = v.trim(); } })
  }

  private credentialOptions(): string[] {
    return [''].concat(app.hosts.data.credentials.map((e: VaultEntryJs) => e.id));
  }

  private credentialLabels(): string[] {
    return this.credentialOptions().map((id: string) => {
      if (id.length === 0) {
        return '—';
      }
      return str(app.hosts.data.entry(id)?.data.label);
    });
  }

  @Builder
  sshAuth() {
    Row() {
      Segmented({
        items: [t('auth_password'), t('auth_key'), t('auth_agent'), t('auth_interactive')],
        selected: this.authKind,
        onSelect: (i: number) => { this.authKind = i; }
      })
    }
    .width('100%')
    .padding({ left: Metrics.margin, right: Metrics.margin, top: 12, bottom: 12 })
    if (this.authKind === 0) {
      FieldRow({ value: this.password, placeholder: t('field_password_optional'), secure: true,
        onChange: (v: string) => { this.password = v; } })
    } else if (this.authKind === 1) {
      MenuPickerRow({
        title: t('field_credential'),
        options: this.credentialOptions(),
        labels: this.credentialLabels(),
        selected: this.credentialId,
        onSelect: (v: string) => { this.credentialId = v; }
      })
    }
  }

  private themeOptions(): string[] {
    return [''].concat(terminalThemes().map((th: TerminalTheme) => th.id));
  }

  private themeLabels(): string[] {
    return [t('use_default')].concat(terminalThemes().map((th: TerminalTheme) => th.name));
  }

  @Builder
  sshExtra() {
    this.jumpPicker(true, true)
    MenuPickerRow({
      title: t('field_terminal_theme'),
      options: this.themeOptions(),
      labels: this.themeLabels(),
      selected: this.termTheme,
      icon: Lucide.squareTerminal,
      iconColor: theme.c.gray,
      onSelect: (v: string) => { this.termTheme = v; }
    })
  }

  @Builder
  sshForm() {
    Card({ content: () => { this.sshMain(); } })
    this.portError()
    Card({ header: t('field_auth'), content: () => { this.sshAuth(); } })
    Card({ content: () => { this.sshExtra(); } })
  }

  @Builder
  rdpMain() {
    FieldRow({ value: this.label, placeholder: t('editor_label_auto'), label: t('field_label'), first: true,
      onChange: (v: string) => { this.label = v; } })
    this.hostRows()
  }

  @Builder
  rdpLogin() {
    FieldRow({ value: this.username, label: t('field_username'), mono: true, first: true,
      onChange: (v: string) => { this.username = v.trim(); } })
    FieldRow({ value: this.password, label: t('field_password'), secure: true, onChange: (v: string) => { this.password = v; } })
    FieldRow({ value: this.domain, label: t('field_domain'), mono: true, onChange: (v: string) => { this.domain = v; } })
  }

  @Builder
  rdpJump() {
    this.jumpPicker(false, true)
  }

  @Builder
  rdpForm() {
    Card({ header: 'RDP', headerInfo: t('rdp_info'), content: () => { this.rdpMain(); } })
    this.portError()
    Card({ content: () => { this.rdpLogin(); } })
    Card({ content: () => { this.rdpJump(); } })
  }

  @Builder
  credentialMain() {
    FieldRow({ value: this.label, label: t('field_label'), first: true, onChange: (v: string) => { this.label = v; } })
    FieldRow({ value: this.username, label: t('field_username'), mono: true, onChange: (v: string) => { this.username = v.trim(); } })
    FieldRow({ value: this.password, label: t('field_password'), secure: true, onChange: (v: string) => { this.password = v; } })
  }

  @Builder
  credentialKey() {
    FieldRow({
      value: this.privateKey,
      placeholder: '-----BEGIN OPENSSH PRIVATE KEY-----',
      multiline: true,
      minLines: 5,
      mono: true,
      maxLength: MAX_KEY_BYTES,
      first: true,
      onChange: (v: string) => { this.privateKey = v; }
    })
    Row1({
      title: t('editor_import_key'),
      icon: Lucide.fileText,
      plainIcon: true,
      iconTint: theme.c.accent,
      titleColor: theme.c.accent,
      onTap: () => { this.importKey(); }
    })
    FieldRow({ value: this.passphrase, label: t('field_passphrase'), secure: true, onChange: (v: string) => { this.passphrase = v; } })
  }

  @Builder
  credentialForm() {
    Card({ content: () => { this.credentialMain(); } })
    Card({ header: t('field_private_key'), headerInfo: t('credentials_info'), content: () => { this.credentialKey(); } })
  }

  @Builder
  snippetLabel() {
    FieldRow({ value: this.label, label: t('field_label'), first: true, onChange: (v: string) => { this.label = v; } })
  }

  @Builder
  snippetCommand() {
    FieldRow({
      value: this.command,
      placeholder: 'ls -la',
      multiline: true,
      minLines: 4,
      mono: true,
      first: true,
      onChange: (v: string) => { this.command = v; }
    })
  }

  @Builder
  snippetForm() {
    Card({ content: () => { this.snippetLabel(); } })
    Card({ header: t('field_command'), content: () => { this.snippetCommand(); } })
  }

  private device(): DeviceJs | null {
    return this.route.id.length > 0 ? app.hosts.data.device(this.route.id) : null;
  }

  @Builder
  deviceInfo(d: DeviceJs) {
    Row1({ title: t('field_hostname'), value: d.hostname, first: true })
    Row1({ title: t('qr_field_system'), value: d.osVersion })
    Row1({ title: t('field_arch'), value: d.arch })
    Row1({ title: t('about_version'), value: d.appVersion })
    Row1({ title: t('field_device_kind'), value: kindText(d.kind) })
    Row1({ title: t('field_status'), value: deviceStatusText(d) })
  }

  /** 离线、能远程开机、且不在升级途中（同详情面板）。 */
  private showWake(d: DeviceJs): boolean {
    if (d.online || d.lanSeen || !app.hosts.data.canWake(d.id)) {
      return false;
    }
    const s = shownUpgrade(d, app.upgrades.get(d.id));
    return s === undefined || !s.running;
  }

  @Builder
  deviceAlias() {
    FieldRow({
      value: this.alias,
      placeholder: this.device()?.hostname ?? '',
      label: t('field_alias'),
      first: true,
      onChange: (v: string) => { this.alias = v; }
    })
  }

  @Builder
  deviceForm() {
    // 顶部：远程开机与升级卡片（iOS DeviceEditor，与详情面板同一套）
    if (this.device() !== null && this.showWake(this.device()!)) {
      Blank().height(20)
      WakeRow({ deviceId: this.device()!.id })
    }
    if (this.device() !== null) {
      UpgradeCard({ deviceId: this.device()!.id })
      Card({ content: () => { this.deviceInfo(this.device()!); } })
    }
    Card({ content: () => { this.deviceAlias(); } })
  }

  @Builder
  favoriteAndFolder() {
    ToggleRow({
      title: t('action_favorite'),
      isOn: this.favorite,
      icon: Lucide.starFill,
      iconColor: theme.c.orange,
      first: true,
      onChange: (on: boolean) => { this.favorite = on; }
    })
    MenuPickerRow({
      title: t('field_folder'),
      options: this.folderOptions(),
      labels: this.folderLabels(),
      selected: this.folder,
      icon: Lucide.folderFill,
      iconColor: theme.c.blue,
      onSelect: (v: string) => { this.folder = v; }
    })
  }

  @Builder
  tagsAndNote() {
    FieldRow({ value: this.tags, placeholder: 'prod, web', label: t('field_tags_short'), first: true,
      onChange: (v: string) => { this.tags = v; } })
    if (this.kind() !== EntryKind.SNIPPET) {
      FieldRow({ value: this.note, placeholder: t('field_note'), multiline: true, minLines: 2,
        onChange: (v: string) => { this.note = v; } })
    }
  }

  @Builder
  deleteRow() {
    Row1({
      title: t('delete'),
      titleColor: theme.c.red,
      icon: Lucide.trash2,
      plainIcon: true,
      iconTint: theme.c.red,
      first: true,
      onTap: () => { this.confirmDelete = true; }
    })
  }

  @Builder
  form() {
    Column() {
      if (this.kind() === EntryKind.SSH) {
        this.sshForm()
      } else if (this.kind() === EntryKind.RDP) {
        this.rdpForm()
      } else if (this.kind() === EntryKind.CREDENTIAL) {
        this.credentialForm()
      } else if (this.kind() === EntryKind.SNIPPET) {
        this.snippetForm()
      } else {
        this.deviceForm()
      }
      if (this.kind() === EntryKind.SSH || this.kind() === EntryKind.RDP || this.kind() === EntryKind.DEVICE) {
        Card({ content: () => { this.favoriteAndFolder(); } })
      }
      if (this.kind() !== EntryKind.CREDENTIAL) {
        Card({ content: () => { this.tagsAndNote(); } })
      }
      if (this.saveError.length > 0) {
        FormError({ text: this.saveError })
      }
      if (this.kind() !== EntryKind.DEVICE && !this.isNew() && this.entryId.length > 0) {
        Card({ content: () => { this.deleteRow(); } })
      }
    }
    .width('100%')
    .padding({ bottom: 32 })
  }

  @Builder
  saveButton() {
    BarTextButton({ text: t('save'), prominent: true, loading: this.saving, active: this.valid() && !this.saving,
      onTap: () => { this.save(); } })
  }

  @Builder
  confirmDialog() {
    ConfirmDialog({
      alertTitle: t('delete'),
      confirmText: t('delete'),
      destructive: true,
      onConfirm: () => {
        this.deleteEntry();
      },
      onDismiss: () => { this.confirmDelete = false; }
    })
  }

  build() {
    Column() {
      InlinePage({
        title: this.title(),
        showBack: this.showBack,
        onBack: () => { app.nav.back(); },
        actions: () => { this.saveButton(); },
        content: () => { this.form(); }
      })
    }
    .width('100%')
    .height('100%')
    .bindContentCover(this.confirmDelete, this.confirmDialog(), iosAlertOptions(() => { this.confirmDelete = false; }))
  }
}
