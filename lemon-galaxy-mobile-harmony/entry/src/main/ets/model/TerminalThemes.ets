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
      list.push(JSON.parse(text) as TerminalTheme);
    }
  } catch (e) {
    // 没有配色文件：用内置默认
  }
  list.sort((a: TerminalTheme, b: TerminalTheme) => a.order - b.order);
  cache = list;
  return list;
}

export function terminalThemeOf(id: string): TerminalTheme {
  const all = terminalThemes();
  for (const th of all) {
    if (th.id === id) {
      return th;
    }
  }
  if (all.length > 0) {
    return all[0];
  }
  return {
    id: 'default', name: 'Default', dark: true, order: 0, foreground: '#D4D4D4', background: '#1E1E1E', cursor: '#FFFFFF',
    colors: ['#000000', '#CD3131', '#0DBC79', '#E5E510', '#2472C8', '#BC3FBC', '#11A8CD', '#E5E5E5',
      '#666666', '#F14C4C', '#23D18B', '#F5F543', '#3B8EEA', '#D670D6', '#29B8DB', '#FFFFFF']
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
