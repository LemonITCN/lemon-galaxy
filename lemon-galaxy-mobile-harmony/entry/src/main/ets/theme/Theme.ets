// 颜色与字号：与安卓端 ui/theme/GalaxyTheme.kt、iOS 端语义色同值（iOS 26 系统色）。界面只从这里取颜色。

export class Palette {
  key: string;
  label: string;
  light: string;
  dark: string;
  /** 深色模式下强调色上用深字（浅色强调色上白字看不清） */
  darkText: boolean;

  constructor(key: string, label: string, light: string, dark: string, darkText: boolean) {
    this.key = key;
    this.label = label;
    this.light = light;
    this.dark = dark;
    this.darkText = darkText;
  }
}

export const PALETTES: Palette[] = [
  new Palette('galaxy', 'palette_galaxy', '#0088FF', '#0091FF', false),
  new Palette('lemon', 'palette_lemon', '#5E7A00', '#C6E35A', true),
  new Palette('ocean', 'palette_ocean', '#0B8FA8', '#40C8E0', false),
  new Palette('graphite', 'palette_graphite', '#5A5A60', '#AEAEB2', true),
  new Palette('rose', 'palette_rose', '#FF2D55', '#FF375F', false),
];

export function paletteOf(key: string): Palette {
  for (const p of PALETTES) {
    if (p.key === key) {
      return p;
    }
  }
  return PALETTES[0];
}

export class Colors {
  dark: boolean = false;
  accent: string = '#0088FF';
  onAccent: string = '#FFFFFF';
  background: string = '#FFFFFF';
  groupedBackground: string = '#F2F2F7';
  cell: string = '#FFFFFF';
  cellPressed: string = '#D1D1D6';
  elevated: string = '#FFFFFF';
  label: string = '#000000';
  secondaryLabel: string = '#993C3C43';
  tertiaryLabel: string = '#4D3C3C43';
  quaternaryLabel: string = '#2E3C3C43';
  separator: string = '#4A3C3C43';
  opaqueSeparator: string = '#C6C6C8';
  fill: string = '#33787880';
  secondaryFill: string = '#29787880';
  tertiaryFill: string = '#1F767680';
  quaternaryFill: string = '#14747480';
  gray: string = '#8E8E93';
  gray2: string = '#AEAEB2';
  gray5: string = '#E5E5EA';
  red: string = '#FF383C';
  orange: string = '#FF8D28';
  yellow: string = '#FFCC00';
  green: string = '#34C759';
  teal: string = '#00C3D0';
  cyan: string = '#00C0E8';
  blue: string = '#0088FF';
  indigo: string = '#6155F5';
  purple: string = '#CB30E0';
  pink: string = '#FF2D55';
  graphite: string = '#48484A';
  glassTint: string = '#B8FFFFFF';
  glassRim: string = '#99FFFFFF';
  glassShadow: string = '#24000000';
  scrim: string = '#33000000';
  online: string = '#34C759';
  offline: string = '#AEAEB2';
  success: string = '#34C759';
  warning: string = '#E08600';
  danger: string = '#FF383C';
}

function light(p: Palette): Colors {
  const c = new Colors();
  c.accent = p.light;
  c.onAccent = '#FFFFFF';
  return c;
}

function dark(p: Palette): Colors {
  const c = new Colors();
  c.dark = true;
  c.accent = p.dark;
  c.onAccent = p.darkText ? '#000000' : '#FFFFFF';
  c.background = '#000000';
  c.groupedBackground = '#000000';
  c.cell = '#1C1C1E';
  c.cellPressed = '#3A3A3C';
  c.elevated = '#2C2C2E';
  c.label = '#FFFFFF';
  c.secondaryLabel = '#99EBEBF5';
  c.tertiaryLabel = '#4DEBEBF5';
  c.quaternaryLabel = '#29EBEBF5';
  c.separator = '#99545458';
  c.opaqueSeparator = '#38383A';
  c.fill = '#5C787880';
  c.secondaryFill = '#52787880';
  c.tertiaryFill = '#3D767680';
  c.quaternaryFill = '#2E767680';
  c.gray = '#8E8E93';
  c.gray2 = '#636366';
  c.gray5 = '#2C2C2E';
  c.red = '#FF4245';
  c.orange = '#FF9230';
  c.yellow = '#FFD600';
  c.green = '#30D158';
  c.teal = '#00D2E0';
  c.cyan = '#3CD3FE';
  c.blue = '#0091FF';
  c.indigo = '#6D7CFF';
  c.purple = '#DB34F2';
  c.pink = '#FF375F';
  c.graphite = '#636366';
  c.glassTint = '#A6262628';
  c.glassRim = '#33FFFFFF';
  c.glassShadow = '#66000000';
  c.scrim = '#66000000';
  c.online = '#30D158';
  c.offline = '#636366';
  c.success = '#30D158';
  c.warning = '#FF9230';
  c.danger = '#FF4245';
  return c;
}

/** 当前外观（深浅色 + 配色）。EntryAbility 在系统深浅色变化、设置里改主题时更新。 */
@ObservedV2
export class ThemeState {
  @Trace dark: boolean = false;
  @Trace paletteKey: string = 'galaxy';

  private cache: Colors = new Colors();
  private cacheKey: string = '';

  /** 当前颜色（读它的界面在深浅色、配色变化时自动重画）。 */
  get c(): Colors {
    const key = this.paletteKey + (this.dark ? ':d' : ':l');
    if (key !== this.cacheKey) {
      const p = paletteOf(this.paletteKey);
      this.cache = this.dark ? dark(p) : light(p);
      this.cacheKey = key;
    }
    return this.cache;
  }
}

export const theme: ThemeState = new ThemeState();

/** 字号（fp），对应 iOS 的文字档位。 */
export class Type {
  static readonly largeTitle: number = 34;
  static readonly title1: number = 28;
  static readonly title2: number = 22;
  static readonly title3: number = 20;
  static readonly headline: number = 17;
  static readonly body: number = 17;
  static readonly callout: number = 16;
  static readonly subheadline: number = 15;
  static readonly footnote: number = 13;
  static readonly caption1: number = 12;
  static readonly caption2: number = 11;
}

/** 屏幕密度（1vp 等于几 px），应用启动时从显示器取；矢量图标的路径坐标按 px 算要用到。 */
export class Density {
  static value: number = 1;
}

/** 版式尺寸（vp）。 */
export class Metrics {
  static readonly margin: number = 16;
  static readonly cardRadius: number = 26;
  static readonly rowHeight: number = 48;
  static readonly tile: number = 30;
  static readonly tabBarHeight: number = 64;
}
