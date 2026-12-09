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
  /** 永远深色的界面（远程桌面浮层等）上用的强调色与其上的文字色 */
  accentOnDark: string = '#0091FF';
  onAccentOnDark: string = '#FFFFFF';
  background: string = '#FFFFFF';
  secondaryBackground: string = '#F2F2F7';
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
  gray3: string = '#C7C7CC';
  gray4: string = '#D1D1D6';
  gray5: string = '#E5E5EA';
  gray6: string = '#F2F2F7';
  red: string = '#FF383C';
  orange: string = '#FF8D28';
  yellow: string = '#FFCC00';
  green: string = '#34C759';
  mint: string = '#00C8B3';
  teal: string = '#00C3D0';
  cyan: string = '#00C0E8';
  blue: string = '#0088FF';
  indigo: string = '#6155F5';
  purple: string = '#CB30E0';
  pink: string = '#FF2D55';
  brown: string = '#AC7F5E';
  graphite: string = '#48484A';
  glassTint: string = '#B8FFFFFF';
  glassRim: string = '#99FFFFFF';
  glassShadow: string = '#24000000';
  scrim: string = '#33000000';
  online: string = '#34C759';
  /** 局域网可见（不在线但同一局域网发现） */
  lan: string = '#0088FF';
  offline: string = '#AEAEB2';
  riskRead: string = '#34C759';
  riskNormal: string = '#0088FF';
  riskDangerous: string = '#FF8D28';
  riskUnknown: string = '#D9A400';
  riskForbidden: string = '#FF383C';
  success: string = '#34C759';
  warning: string = '#E08600';
  danger: string = '#FF383C';
  codeBackground: string = '#F2F2F7';
  // 浮层（提示框、面板、菜单）里抬高一层的配色（安卓 elevatedVariant）
  /** 面板底色 */
  sheetBackground: string = '#F2F2F7';
  /** 面板里的分组卡片底色 */
  sheetCell: string = '#FFFFFF';
  /** 提示框底色 */
  alertBackground: string = '#FFFFFF';
  /** 弹出菜单底色与描边 */
  menuBackground: string = '#FAFAFA';
  menuBorder: string = '#0F000000';
  /** 「厚」玻璃底色（菜单、面板、提示条） */
  glassThick: string = '#E6F9F9F9';
  /** 「深色」玻璃底色（叠在远程画面等深色内容上） */
  glassDark: string = '#99202022';

  /** 颜色加透明度：'#RRGGBB' 或 '#AARRGGBB' → '#AARRGGBB'（alpha 0~1，乘在原有透明度上）。 */
  alpha(color: string, a: number): string {
    return withAlpha(color, a);
  }
}

/** 颜色加透明度：'#RRGGBB' 或 '#AARRGGBB' → '#AARRGGBB'（alpha 0~1，乘在原有透明度上）。 */
export function withAlpha(color: string, a: number): string {
  let hex = color.startsWith('#') ? color.substring(1) : color;
  let base = 1;
  if (hex.length === 8) {
    base = parseInt(hex.substring(0, 2), 16) / 255;
    hex = hex.substring(2);
  }
  const v = Math.round(Math.max(0, Math.min(1, a * base)) * 255);
  const aa = (v < 16 ? '0' : '') + v.toString(16).toUpperCase();
  return '#' + aa + hex.toUpperCase();
}

function light(p: Palette): Colors {
  const c = new Colors();
  c.accent = p.light;
  c.onAccent = '#FFFFFF';
  c.accentOnDark = p.dark;
  c.onAccentOnDark = p.darkText ? '#111114' : '#FFFFFF';
  return c;
}

function dark(p: Palette): Colors {
  const c = new Colors();
  c.dark = true;
  c.accent = p.dark;
  c.onAccent = p.darkText ? '#111114' : '#FFFFFF';
  c.accentOnDark = p.dark;
  c.onAccentOnDark = p.darkText ? '#111114' : '#FFFFFF';
  c.background = '#000000';
  c.secondaryBackground = '#1C1C1E';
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
  c.gray3 = '#48484A';
  c.gray4 = '#3A3A3C';
  c.gray5 = '#2C2C2E';
  c.gray6 = '#1C1C1E';
  c.red = '#FF4245';
  c.orange = '#FF9230';
  c.yellow = '#FFD600';
  c.green = '#30D158';
  c.mint = '#00DAC3';
  c.teal = '#00D2E0';
  c.cyan = '#3CD3FE';
  c.blue = '#0091FF';
  c.indigo = '#6D7CFF';
  c.purple = '#DB34F2';
  c.pink = '#FF375F';
  c.brown = '#B78A66';
  c.graphite = '#636366';
  c.glassTint = '#A6262628';
  c.glassRim = '#33FFFFFF';
  c.glassShadow = '#66000000';
  c.scrim = '#66000000';
  c.online = '#30D158';
  c.lan = '#0091FF';
  c.offline = '#636366';
  c.riskRead = '#30D158';
  c.riskNormal = '#0091FF';
  c.riskDangerous = '#FF9230';
  c.riskUnknown = '#FFD600';
  c.riskForbidden = '#FF4245';
  c.success = '#30D158';
  c.warning = '#FFB340';
  c.danger = '#FF4245';
  c.codeBackground = '#1C1C1E';
  c.sheetBackground = '#1C1C1E';
  c.sheetCell = '#2C2C2E';
  c.alertBackground = '#2C2C2E';
  c.menuBackground = '#2C2C2E';
  c.menuBorder = '#1AFFFFFF';
  c.glassThick = '#D92C2C2E';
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
  /** 列表页左右边距（安卓 PageMargin） */
  static readonly margin: number = 16;
  /** 分组卡片圆角（安卓 SectionShape） */
  static readonly cardRadius: number = 26;
  static readonly rowHeight: number = 48;
  /** 行左侧图标块（安卓 IconTileSize） */
  static readonly tile: number = 30;
  /** 有图标块的行：分隔线从文字起点开始（安卓 IconRowInset = 16 + 30 + 14） */
  static readonly iconRowInset: number = 60;
  /** 树形列表每层缩进（安卓 HostsScreen DepthIndent） */
  static readonly depthIndent: number = 18;
  static readonly tabBarHeight: number = 64;
  /** 导航栏内容区高度（不含状态栏，安卓 NavBarHeight） */
  static readonly navBarHeight: number = 56;
  /** 导航栏玻璃按钮 / 按钮组高度 */
  static readonly barButton: number = 44;
  /** 左滑操作按钮宽度（安卓 SwipeButtonWidth） */
  static readonly swipeButtonWidth: number = 74;
  /** 面板圆角（安卓 IosSheet）、提示框圆角（IosAlert）、菜单圆角（IosMenu） */
  static readonly sheetRadius: number = 34;
  static readonly alertRadius: number = 32;
  static readonly menuRadius: number = 22;
  /** 大标题页内容最大宽度（平板居中） */
  static readonly maxContentWidth: number = 760;
}
