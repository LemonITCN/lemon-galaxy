import { theme, Density } from '../theme/Theme';
import { Glyphs } from '../theme/Lucide';

/**
 * Lucide 线描图标（theme/Lucide.ets 的 24×24 路径）。Shape 的视口按 px 换算：路径坐标是 px，
 * 视口取 24/密度 才能铺满整个图标；线宽同样按视口缩放，所以也要除以密度。
 */
@ComponentV2
export struct Icon {
  @Param @Require d: string;
  @Param iconSize: number = 22;
  @Param color: ResourceColor = '#000000';
  /** 实心部分（*Fill 路径），与线描一起画 */
  @Param fillD: string = '';
  @Param weight: number = 1.8;

  /** 路径坐标是 px：按屏幕密度换成 vp。 */
  private unit(px: number): number {
    return px / Density.value;
  }

  build() {
    // Shape 里不能放 if（会让视口换算失效、图标整体缩小）：实心部分单独一个 Shape 叠在下面
    Stack() {
      if (this.fillD.length > 0) {
        Shape() {
          Path().commands(this.fillD).width(this.iconSize).height(this.iconSize)
        }
        .viewPort({ x: 0, y: 0, width: this.unit(24), height: this.unit(24) })
        .width(this.iconSize)
        .height(this.iconSize)
        .fill(this.color)
        .stroke(Color.Transparent)
      }
      Shape() {
        Path().commands(this.d).width(this.iconSize).height(this.iconSize)
      }
      .viewPort({ x: 0, y: 0, width: this.unit(24), height: this.unit(24) })
      .width(this.iconSize)
      .height(this.iconSize)
      .fill(Color.Transparent)
      .stroke(this.color)
      .strokeWidth(this.unit(this.weight))
      .strokeLineCap(LineCapStyle.Round)
      .strokeLineJoin(LineJoinStyle.Round)
    }
    .width(this.iconSize)
    .height(this.iconSize)
  }
}

/** 设置类行左侧 30 的彩色圆角方块 + 白色图标。 */
@ComponentV2
export struct IconTile {
  @Param @Require d: string;
  @Param color: ResourceColor = '#8E8E93';
  @Param iconSize: number = 30;
  @Param tint: ResourceColor = Color.White;

  build() {
    Stack() {
      Icon({ d: this.d, iconSize: this.iconSize * 0.6, color: this.tint, weight: 2 })
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.iconSize * 0.26)
    .backgroundColor(this.color)
  }
}

@ComponentV2
export struct Chevron {
  @Param color: ResourceColor | undefined = undefined;

  build() {
    Icon({ d: Glyphs.chevronRight, iconSize: 14, weight: Glyphs.chevronRightWeight, color: this.color ?? theme.c.tertiaryLabel })
  }
}
