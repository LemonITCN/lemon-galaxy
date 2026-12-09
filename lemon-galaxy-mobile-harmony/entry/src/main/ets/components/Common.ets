import { theme, withAlpha } from '../theme/Theme';
import { Lucide } from '../theme/Lucide';
import { t } from '../core/I18n';
import { Icon } from './Icon';

// 对应安卓 ui/components/Common.kt（与 HostsScreen.kt 里的 PlatformBadge）：设备图标与状态色、相对时间、大小格式。

/** 设备三态状态色（安卓 deviceStatusColor）：在线绿、局域网可见蓝、离线灰。 */
export function deviceStatusColor(online: boolean, lanSeen: boolean): string {
  if (online) {
    return theme.c.online;
  }
  return lanSeen ? theme.c.lan : theme.c.offline;
}

/** 平台图标（安卓 platformIcon）：Mac 笔记本、Windows 显示器、Linux 服务器、手机。platform 为内核的小写名。 */
export function platformIcon(platform: string): string {
  switch (platform) {
    case 'macos': return Lucide.laptop;
    case 'windows': return Lucide.monitor;
    case 'linux': return Lucide.server;
    default: return Lucide.smartphone;
  }
}

/** 平台图标的颜色（安卓 platformTint）。 */
export function platformTint(platform: string): string {
  switch (platform) {
    case 'windows': return theme.c.blue;
    case 'linux': return theme.c.orange;
    case 'android': return theme.c.green;
    case 'harmonyos': return theme.c.red;
    default: return theme.c.gray;
  }
}

/** 设备图标（安卓 deviceKindIcon）：手机类设备一律手机，其余按平台。 */
export function deviceKindIcon(kind: string, platform: string): string {
  return kind === 'mobile' ? Lucide.smartphone : platformIcon(platform);
}

/** SSH / RDP / 电脑的图标（安卓 SshIcon / RdpIcon / ComputerIcon）。 */
export const SSH_ICON: string = Lucide.squareTerminal;
export const RDP_ICON: string = Lucide.monitor;
export const COMPUTER_ICON: string = Lucide.monitor;

/**
 * 相对时间（安卓 relativeTime）：刚刚 / N 分钟前 / N 小时前 / N 天前。at、now 都是毫秒时间戳。
 */
export function relativeTime(at: number, now: number = Date.now()): string {
  const d = Math.floor(Math.max(0, now - at) / 60000);
  if (d < 1) {
    return t('time_just_now');
  }
  if (d < 60) {
    return t('time_minutes_ago', d);
  }
  if (d < 24 * 60) {
    return t('time_hours_ago', Math.floor(d / 60));
  }
  return t('time_days_ago', Math.floor(d / 60 / 24));
}

/** 字节数（安卓 formatBytes）：1023 B、1.5 KB、120 MB。 */
export function formatBytes(n: number): string {
  if (n < 1024) {
    return `${n} B`;
  }
  const units = ['KB', 'MB', 'GB', 'TB'];
  let v = n / 1024;
  let i = 0;
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return v >= 100 ? `${v.toFixed(0)} ${units[i]}` : `${v.toFixed(1)} ${units[i]}`;
}

/** 计数缩写（安卓 formatCount）：1.2K、3.4M。 */
export function formatCount(n: number): string {
  if (n >= 1000000) {
    return `${(n / 1000000).toFixed(1)}M`;
  }
  if (n >= 1000) {
    return `${(n / 1000).toFixed(1)}K`;
  }
  return `${n}`;
}

/**
 * 主机列表左侧的图标块（安卓 HostsScreen.kt PlatformBadge）：圆角方块浅色底 + 同色图标。
 * tint 用 '#RRGGBB' 字符串（底色按它加透明度）。
 */
@ComponentV2
export struct PlatformBadge {
  @Param @Require icon: string;
  @Param @Require tint: string;
  @Param badgeSize: number = 34;

  build() {
    Stack() {
      Icon({ d: this.icon, iconSize: this.badgeSize * 0.54, color: this.tint })
    }
    .width(this.badgeSize)
    .height(this.badgeSize)
    .borderRadius(this.badgeSize * 0.26)
    .backgroundColor(withAlpha(this.tint, theme.c.dark ? 0.22 : 0.13))
  }
}

/** 列表左侧的图标块（安卓 EntryAvatar）：圆角方块浅色底 + 同色图标 + 右下角状态点（status 为空不画）。 */
@ComponentV2
export struct EntryAvatar {
  @Param @Require icon: string;
  @Param tint: string = '';
  @Param status: string = '';
  @Param avatarSize: number = 40;

  private color(): string {
    return this.tint.length > 0 ? this.tint : theme.c.accent;
  }

  build() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Stack() {
        Icon({ d: this.icon, iconSize: this.avatarSize * 0.52, color: this.color() })
      }
      .width(this.avatarSize)
      .height(this.avatarSize)
      .borderRadius(this.avatarSize * 0.27)
      .backgroundColor(withAlpha(this.color(), theme.c.dark ? 0.22 : 0.13))
      if (this.status.length > 0) {
        Stack() {
          Circle().width(9).height(9).fill(this.status)
        }
        .width(13)
        .height(13)
        .borderRadius(6.5)
        .backgroundColor(theme.c.cell)
      }
    }
    .width(this.avatarSize)
    .height(this.avatarSize)
  }
}
