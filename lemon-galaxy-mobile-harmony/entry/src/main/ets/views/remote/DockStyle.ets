import { theme } from '../../theme/Theme';
import { t } from '../../core/I18n';

/**
 * 远程桌面浮层的配色（安卓 DockColors）：永远是深色玻璃（画面是硬解表面，底色要够实），
 * 选中 / 开启态用强调色的深色值（theme.c.accentOnDark / onAccentOnDark）。
 */
export class DockColors {
  static readonly BG: string = '#D1202022';
  static readonly HANDLE: string = '#D9202022';
  static readonly NOTICE: string = '#D9202022';
  static readonly LINE: string = '#24FFFFFF';
  static readonly CHIP: string = '#1AFFFFFF';
  static readonly DANGER: string = '#FF4245';
  static readonly RECORD: string = '#FF4245';
  static readonly DIM: string = '#9EFFFFFF';
  static readonly DISABLED: string = '#59FFFFFF';
  /** 描边高光（安卓是上亮下暗的渐变，这里取中间值） */
  static readonly RIM: string = '#33FFFFFF';
}

/** 连接路径的简称（局域网 / 直连 / 中转）；连接中、已断开为 —。 */
export function pathLabel(kind: string): string {
  switch (kind) {
    case 'lan': return t('path_lan');
    case 'direct': return t('path_direct');
    case 'relayUdp': return t('path_relay_udp');
    case 'relayTcp': return t('path_relay_tcp');
    default: return '—';
  }
}

/** 路径颜色：局域网 / 直连为绿，中转为黄，其他灰。 */
export function pathColor(kind: string): string {
  switch (kind) {
    case 'lan':
    case 'direct':
      return theme.c.online;
    case 'relayUdp':
    case 'relayTcp':
      return theme.c.warning;
    default:
      return theme.c.offline;
  }
}

export function pathHasRtt(kind: string): boolean {
  return kind === 'lan' || kind === 'direct' || kind === 'relayUdp' || kind === 'relayTcp';
}

/** 长按路径标记时的说明：具体怎么走的（经主服务器还是哪台中转节点、TCP 中转注明）。连接中 / 已断开为 ''。 */
export function pathDetail(kind: string, relayNode: string): string {
  switch (kind) {
    case 'lan': return t('path_detail_lan');
    case 'direct': return t('path_detail_direct');
    case 'relayUdp':
      return relayNode.length === 0 ? t('path_detail_relay_server') : t('path_detail_relay_node', relayNode);
    case 'relayTcp':
      return relayNode.length === 0 ? t('path_detail_relay_tcp_server') : t('path_detail_relay_tcp_node', relayNode);
    default:
      return '';
  }
}
