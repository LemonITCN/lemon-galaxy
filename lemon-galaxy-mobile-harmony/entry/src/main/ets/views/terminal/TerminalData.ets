import { hilog } from '@kit.PerformanceAnalysisKit';
import { VaultEntryJs, VaultJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { errorText } from '../../core/Core';
import { t } from '../../core/I18n';

/** 终端页要用的加密库内容：片段、SSH 主机的终端配色与跳板（直接读 client.vaultEntries()，加密库变化时重读）。 */
export class SnippetItem {
  id: string;
  label: string;
  command: string;
  tags: string[];

  constructor(id: string, label: string, command: string, tags: string[]) {
    this.id = id;
    this.label = label;
    this.command = command;
    this.tags = tags;
  }

  matches(query: string): boolean {
    const q = query.trim().toLowerCase();
    if (q.length === 0) {
      return true;
    }
    return this.label.toLowerCase().indexOf(q) >= 0 || this.command.toLowerCase().indexOf(q) >= 0
      || this.tags.some((x: string) => x.toLowerCase().indexOf(q) >= 0);
  }
}

let cacheVault: VaultJs | null = null;
let cacheEntries: VaultEntryJs[] = [];

/** 全部条目（app.vault 变了才重读；读 app.vault 让界面在加密库变化时重画）。 */
function entries(): VaultEntryJs[] {
  const v = app.vault;
  const c = app.client;
  if (c === null) {
    return [];
  }
  if (v !== cacheVault || cacheEntries.length === 0) {
    try {
      cacheEntries = JSON.parse(c.vaultEntries()) as VaultEntryJs[];
    } catch (e) {
      hilog.warn(0x4c47, 'LemonGalaxy', 'vault entries: %{public}s', errorText(e));
      cacheEntries = [];
    }
    cacheVault = v;
  }
  return cacheEntries;
}

function entry(id: string): VaultEntryJs | null {
  for (const e of entries()) {
    if (e.id === id) {
      return e;
    }
  }
  return null;
}

/** 片段（加密库排序）。 */
export function loadSnippets(): SnippetItem[] {
  const out: SnippetItem[] = [];
  for (const e of entries()) {
    if (e.data.type === 'snippet') {
      out.push(new SnippetItem(e.id, e.data.label ?? '', e.data.command ?? '', e.data.tags ?? []));
    }
  }
  return out;
}

/** SSH 主机单独指定的终端配色（没有为空）。 */
export function sshHostTheme(hostId: string): string {
  const e = entry(hostId);
  if (e === null || e.data.type !== 'sshHost') {
    return '';
  }
  return e.data.terminalTheme ?? '';
}

/**
 * SSH 连接路径文字（安卓 sshViaText）：连上后用内核报的路径（direct / device:<名> / ssh:<名>），
 * 没连上时按条目里的跳板推断。
 */
export function sshViaText(hostId: string, liveVia: string): string {
  let kind = 'direct';
  let name = '';
  if (liveVia.length > 0) {
    if (liveVia.startsWith('device:')) {
      kind = 'device';
      name = liveVia.substring('device:'.length);
    } else if (liveVia.startsWith('ssh:')) {
      kind = 'ssh';
      name = liveVia.substring('ssh:'.length);
    }
  } else {
    const e = entry(hostId);
    const jumpDevice = e?.data.jumpDeviceId ?? '';
    const jumpHost = e?.data.jumpHostId ?? '';
    if (jumpDevice !== null && jumpDevice.length > 0) {
      kind = 'device';
      name = app.deviceName(jumpDevice);
    } else if (jumpHost !== null && jumpHost.length > 0) {
      kind = 'ssh';
      const j = entry(jumpHost);
      name = j !== null && (j.data.label ?? '').length > 0 ? (j.data.label ?? '') : jumpHost;
    }
  }
  if (kind === 'device') {
    return t('ssh_via_device', name);
  }
  if (kind === 'ssh') {
    return t('ssh_via_host', name);
  }
  return t('ssh_via_direct');
}
