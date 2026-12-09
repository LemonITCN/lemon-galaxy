import { util } from '@kit.ArkTS';
import { i18nState } from '../core/I18n';

/** 终端配色：rawfile/terminal-themes/*.json（与安卓 assets/terminal-themes 同一套文件）。 */
export interface TerminalTheme {
  id: string;
  name: string;
  dark: boolean;
  order: number;
  foreground: string;
  background: string;
  cursor: string;
  colors: string[];
}

let cache: TerminalTheme[] = [];

export function terminalThemes(): TerminalTheme[] {
  if (cache.length > 0) {
    return cache;
  }
  const ctx = i18nState.context;
  if (ctx === null) {
    return [];
  }
  const rm = ctx.resourceManager;
  const list: TerminalTheme[] = [];
  try {
    for (const f of rm.getRawFileListSync('terminal-themes')) {
      if (!f.endsWith('.json')) {
        continue;
      }
      const bytes = rm.getRawFileContentSync('terminal-themes/' + f);
      const text = new util.TextDecoder().decodeToString(bytes);
      const th = JSON.parse(text) as TerminalTheme;
      if (th.colors !== undefined && th.colors.length >= 16) {
        list.push(th);
      }
    }
  } catch (e) {
    // 没有配色文件：用内置默认
  }
  list.sort((a: TerminalTheme, b: TerminalTheme) => a.order !== b.order ? a.order - b.order : a.name.localeCompare(b.name));
  cache = list;
  return list;
}

/** 默认配色（与安卓 TerminalThemes.DEFAULT_DARK / DEFAULT_LIGHT 一致）。 */
export const TERMINAL_THEME_DEFAULT_DARK: string = 'lemon-dark';
export const TERMINAL_THEME_DEFAULT_LIGHT: string = 'lemon-light';

/** 按 id 找配色；找不到用默认深色，配色文件都读不到时用内置的（同安卓 FALLBACK）。 */
export function terminalThemeOf(id: string): TerminalTheme {
  const all = terminalThemes();
  let fallback: TerminalTheme | null = null;
  for (const th of all) {
    if (th.id === id) {
      return th;
    }
    if (th.id === TERMINAL_THEME_DEFAULT_DARK) {
      fallback = th;
    }
  }
  if (fallback !== null) {
    return fallback;
  }
  return {
    id: TERMINAL_THEME_DEFAULT_DARK, name: 'LemonGalaxy Dark', dark: true, order: 0, foreground: '#D7DAE5', background: '#141622', cursor: '#C6E35A',
    colors: ['#1E2130', '#F2777A', '#99CC99', '#FFCC66', '#6699CC', '#CC99CC', '#66CCCC', '#D3D0C8',
      '#747369', '#F99157', '#B5E08C', '#FFD98A', '#8AB4E8', '#E2B5E2', '#8AE0E0', '#F2F0EC']
  };
}

/** 颜色编码（内核 TerminalScreen）：0 默认；0x0100_00nn 调色板；0x0200_0000|RRGGBB 真彩色。 */
export function termColor(code: number, th: TerminalTheme, fallback: string): string {
  if (code === 0) {
    return fallback;
  }
  const kind = Math.floor(code / 0x1000000);
  if (kind === 2) {
    return '#' + (code & 0xFFFFFF).toString(16).padStart(6, '0');
  }
  const n = code & 0xFF;
  if (n < 16) {
    return th.colors[n] ?? fallback;
  }
  if (n < 232) {
    const i = n - 16;
    const lv = [0, 95, 135, 175, 215, 255];
    const r = lv[Math.floor(i / 36)];
    const g = lv[Math.floor(i / 6) % 6];
    const b = lv[i % 6];
    return '#' + ((r << 16) | (g << 8) | b).toString(16).padStart(6, '0');
  }
  const v = 8 + (n - 232) * 10;
  return '#' + ((v << 16) | (v << 8) | v).toString(16).padStart(6, '0');
}
