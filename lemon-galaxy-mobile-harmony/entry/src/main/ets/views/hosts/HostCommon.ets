import { pasteboard } from '@kit.BasicServicesKit';
import { DeviceJs, VaultDataJs } from 'libgalaxy.so';
import { app } from '../../model/AppModel';
import { EntryKind, Route, TargetRef } from '../../model/Navigator';
import { HostItem, HostsData, VaultType } from '../../model/Hosts';
import { theme } from '../../theme/Theme';
import { Lucide } from '../../theme/Lucide';
import { t } from '../../core/I18n';
import { errorText } from '../../core/Core';
import { deviceKindIcon, relativeTime } from '../../components/Common';

/*
 * 设备与主机页、详情面板、编辑页共用的小函数（照安卓 ui/hosts/HostActions.kt、HostsScreen.kt、ui/app/Tabs.kt）。
 */

/** 条目的操作（安卓 HostAction）。 */
export enum HostAction {
  REMOTE = 'remote',
  TERMINAL = 'terminal',
  FILES = 'files',
  EDIT = 'edit',
  FAVORITE = 'favorite',
  MOVE = 'move',
  DELETE = 'delete',
  WAKE = 'wake',
  UPGRADE = 'upgrade'
}

/** 文件夹长按菜单（安卓 FolderAction）。 */
export enum FolderAction {
  RENAME = 'rename',
  NEW_SUBFOLDER = 'newSubfolder',
  NEW_SSH = 'newSsh',
  MOVE = 'move',
  DELETE = 'delete'
}


/** 按 key（device:<id> / ssh:<id> / rdp:<id>）取最新的条目。 */
export function itemByKey(data: HostsData, key: string): HostItem | null {
  const i = key.indexOf(':');
  if (i < 0) {
    return null;
  }
  const kind = key.substring(0, i);
  const id = key.substring(i + 1);
  if (kind === 'device') {
    const d = data.device(id);
    return d === null ? null : HostItem.ofDevice(d, data.metaFor(id));
  }
  const e = data.entry(id);
  if (e === null) {
    return null;
  }
  if (kind === 'ssh' && e.data.type === VaultType.SSH_HOST) {
    return HostItem.ofSsh(e);
  }
  if (kind === 'rdp' && e.data.type === VaultType.RDP_HOST) {
    return HostItem.ofRdp(e);
  }
  return null;
}

/** 条目在列表里的图标与颜色：设备可达用强调色、不可达灰；SSH 绿；RDP 蓝（安卓 badgeFor）。 */
export function badgeIcon(item: HostItem): string {
  if (item.isDevice) {
    return deviceKindIcon(item.device!.kind, item.device!.platform);
  }
  return item.isSsh ? Lucide.squareTerminal : Lucide.monitor;
}

export function badgeTint(item: HostItem): string {
  if (item.isDevice) {
    return item.reachable ? theme.c.accent : theme.c.offline;
  }
  return item.isSsh ? theme.c.green : theme.c.blue;
}

/** 设备的状态文字：在线 / 局域网可见 / X 前在线。 */
export function deviceStatusText(d: DeviceJs): string {
  if (d.online) {
    return t('status_online');
  }
  if (d.lanSeen) {
    return t('status_lan');
  }
  return t('status_last_seen', relativeTime(d.lastSeenAt));
}

/** 第二行：设备是「状态 · 系统版本」，SSH 是地址，RDP 是「RDP · 地址」（安卓 subtitleFor）。 */
export function subtitleFor(item: HostItem): string {
  if (item.isDevice) {
    return deviceStatusText(item.device!) + ' · ' + item.device!.osVersion;
  }
  return item.isSsh ? item.address : 'RDP · ' + item.address;
}

/** SSH 主机的连接路径：直连 / 经设备 X / 经 SSH 主机 Y（按条目里配置的跳板，安卓 sshViaText 无直连会话时的推断）。 */
export function sshViaText(data: HostsData, h: VaultDataJs): string {
  const jd = h.jumpDeviceId ?? '';
  const jh = h.jumpHostId ?? '';
  if (jd.length > 0) {
    return t('ssh_via_device', data.deviceName(jd));
  }
  if (jh.length > 0) {
    return t('ssh_via_host', data.sshLabel(jh));
  }
  return t('ssh_via_direct');
}

/** 远程开机成功的提示：代发名单里空字符串是本机（安卓 wakeSentMessage）。 */
export function wakeSentMessage(relays: string[]): string {
  if (relays.length === 0 || relays.every((r: string) => r.length === 0)) {
    return t('wake_sent_local');
  }
  const names: string[] = [];
  for (const r of relays) {
    const n = r.length === 0 ? t('wake_this_device') : r;
    if (names.indexOf(n) < 0) {
      names.push(n);
    }
  }
  return t('wake_sent_via', names.join(t('list_separator')));
}

/** 远程开机，结果用提示条告知（安卓 wakeDevice）。 */
export async function wakeDevice(deviceId: string): Promise<void> {
  try {
    app.showToast(wakeSentMessage(await app.hosts.wake(deviceId)));
  } catch (e) {
    const msg = errorText(e);
    if (msg.length > 0) {
      app.showToast(t('wake_failed', msg), true);
    }
  }
}

/** 鸿蒙上没有能接 rdp:// 的系统 RDP 客户端：RDP 主机能建能编辑，点连接时提示。 */
export function rdpUnsupported(): void {
  app.showToast(t('rdp_unsupported_harmony'), true);
}

/** 条目的连接目标（RDP 没有）。 */
export function targetOf(item: HostItem): TargetRef | null {
  if (item.isDevice) {
    return TargetRef.device(item.device!.id);
  }
  return item.isSsh ? TargetRef.ssh(item.entry!.id) : null;
}

/** 打开某个条目的某项功能（安卓 Tabs.kt openHostAction）。MOVE / DELETE 由页面自己弹框。 */
export function openHostAction(item: HostItem, action: HostAction): void {
  const target = targetOf(item);
  switch (action) {
    case HostAction.REMOTE:
      if (item.isDevice) {
        app.nav.openRemote(item.device!.id);
      } else if (item.isRdp) {
        rdpUnsupported();
      }
      break;
    case HostAction.TERMINAL:
      // 设备终端：按设置先问是否接续那台设备上保留的会话
      if (target !== null) {
        app.nav.openTerminal(target, item.title);
      }
      break;
    case HostAction.FILES:
      if (target !== null) {
        app.nav.push(Route.files(target));
      }
      break;
    case HostAction.EDIT:
      if (item.isDevice) {
        app.nav.push(Route.editEntry(EntryKind.DEVICE, item.device!.id, item.folderId));
      } else {
        app.nav.push(Route.editEntry(item.isSsh ? EntryKind.SSH : EntryKind.RDP, item.entry!.id, item.folderId));
      }
      break;
    case HostAction.FAVORITE:
      app.hosts.toggleFavorite(item);
      break;
    case HostAction.WAKE:
      if (item.isDevice) {
        wakeDevice(item.device!.id);
      }
      break;
    case HostAction.UPGRADE:
      // 远程升级被控端：不再确认，直接开始；进度在设备详情与列表里
      if (item.isDevice) {
        app.startUpgrade(item.device!.id);
      }
      break;
    default:
      break;
  }
}

/** 复制文字（片段命令）并提示。 */
export function copyText(text: string): void {
  try {
    pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, text));
    app.showToast(t('copied'));
  } catch (e) {
    app.showToast(errorText(e), true);
  }
}

/** 文件夹颜色（'#RRGGBB'，空为强调色）。 */
export function folderTint(color: string | null | undefined): string {
  const c = color ?? '';
  return new RegExp('^#[0-9A-Fa-f]{6}$').test(c) ? c : theme.c.accent;
}
