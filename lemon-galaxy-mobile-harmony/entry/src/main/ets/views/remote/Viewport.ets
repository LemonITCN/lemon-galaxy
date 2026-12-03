// 画面在视图里的摆放：先等比适配（留黑边），再乘缩放、加平移（与安卓 RemoteViewport.kt 同一套算法）。
// zoom 相对「适应屏幕」的倍数；panX / panY 是画面中心相对视图中心的偏移（vp）。

export class Viewport {
  containerW: number;
  containerH: number;
  remoteW: number;
  remoteH: number;
  zoom: number;
  panX: number;
  panY: number;

  static readonly MAX_ZOOM: number = 5;

  constructor(cw: number, ch: number, rw: number, rh: number, zoom: number = 1, panX: number = 0, panY: number = 0) {
    this.containerW = cw;
    this.containerH = ch;
    this.remoteW = rw;
    this.remoteH = rh;
    this.zoom = zoom;
    this.panX = panX;
    this.panY = panY;
  }

  get base(): number {
    return this.remoteW <= 0 || this.remoteH <= 0 ? 1 : Math.min(this.containerW / this.remoteW, this.containerH / this.remoteH);
  }

  get scale(): number {
    return this.base * this.zoom;
  }

  get contentW(): number {
    return this.remoteW * this.scale;
  }

  get contentH(): number {
    return this.remoteH * this.scale;
  }

  get left(): number {
    return (this.containerW - this.contentW) / 2 + this.panX;
  }

  get top(): number {
    return (this.containerH - this.contentH) / 2 + this.panY;
  }

  get maxZoom(): number {
    return Math.max(Viewport.MAX_ZOOM, 1.5 / this.base);
  }

  get actualSizeZoom(): number {
    return Math.min(this.maxZoom, Math.max(1, 1 / this.base));
  }

  get isZoomed(): boolean {
    return this.zoom > 1.01;
  }

  copy(zoom: number, panX: number, panY: number): Viewport {
    return new Viewport(this.containerW, this.containerH, this.remoteW, this.remoteH, zoom, panX, panY);
  }

  /** 视图坐标 → 被控屏幕像素（夹在屏幕范围内）。 */
  toRemoteX(x: number): number {
    return Math.min(Math.max(0, this.remoteW - 1), Math.max(0, Math.floor((x - this.left) / this.scale)));
  }

  toRemoteY(y: number): number {
    return Math.min(Math.max(0, this.remoteH - 1), Math.max(0, Math.floor((y - this.top) / this.scale)));
  }

  toViewX(rx: number): number {
    return this.left + (rx + 0.5) * this.scale;
  }

  toViewY(ry: number): number {
    return this.top + (ry + 0.5) * this.scale;
  }

  remotePerView(): number {
    return this.scale <= 0 ? 1 : 1 / this.scale;
  }

  private placed(nl: number, nt: number, nz: number): Viewport {
    const cw = this.remoteW * this.base * nz;
    const ch = this.remoteH * this.base * nz;
    return this.copy(nz, nl - (this.containerW - cw) / 2, nt - (this.containerH - ch) / 2);
  }

  /** 捏合一步：缩放 factor 倍，原来在 from 下的画面点移到 to。 */
  pinched(factor: number, fromX: number, fromY: number, toX: number, toY: number): Viewport {
    const nz = Math.min(this.maxZoom, Math.max(1, this.zoom * factor));
    const f = nz / this.zoom;
    return this.placed(toX - (fromX - this.left) * f, toY - (fromY - this.top) * f, nz).clamped();
  }

  zoomedTo(z: number, fx: number, fy: number): Viewport {
    return this.pinched(z / this.zoom, fx, fy, fx, fy);
  }

  panned(dx: number, dy: number): Viewport {
    return this.copy(this.zoom, this.panX + dx, this.panY + dy).clamped();
  }

  fit(): Viewport {
    return this.copy(1, 0, 0);
  }

  /** 双指双击：已放大 → 适应屏幕；否则以点按处为中心放大。 */
  toggled(fx: number, fy: number): Viewport {
    return this.isZoomed ? this.fit() : this.zoomedTo(Math.min(this.maxZoom, Math.max(2, this.actualSizeZoom)), fx, fy);
  }

  clamped(): Viewport {
    const limit = (content: number, container: number, fitSize: number): number => {
      if (content >= container) {
        return (content - container) / 2;
      }
      return Math.max(0, Math.min((container - content) / 2, (this.zoom - 1) * fitSize / 2));
    };
    const maxX = limit(this.contentW, this.containerW, this.remoteW * this.base);
    const maxY = limit(this.contentH, this.containerH, this.remoteH * this.base);
    return this.copy(this.zoom, Math.min(maxX, Math.max(-maxX, this.panX)), Math.min(maxY, Math.max(-maxY, this.panY)));
  }

  /** 鼠标模式放大后画面跟随光标。 */
  follow(rx: number, ry: number, margin: number = 48): Viewport {
    if (!this.isZoomed) {
      return this;
    }
    const vx = this.toViewX(rx);
    const vy = this.toViewY(ry);
    let dx = 0;
    let dy = 0;
    if (vx < margin) {
      dx = margin - vx;
    } else if (vx > this.containerW - margin) {
      dx = this.containerW - margin - vx;
    }
    if (vy < margin) {
      dy = margin - vy;
    } else if (vy > this.containerH - margin) {
      dy = this.containerH - margin - vy;
    }
    return dx === 0 && dy === 0 ? this : this.panned(dx, dy);
  }

  /** 视图或被控屏幕尺寸变化：被控分辨率变了回到适应屏幕；只是视图变了保持倍数。 */
  resized(cw: number, ch: number, rw: number, rh: number): Viewport {
    const w = Math.max(cw, 1);
    const h = Math.max(ch, 1);
    const nrw = Math.max(rw, 1);
    const nrh = Math.max(rh, 1);
    if (nrw !== this.remoteW || nrh !== this.remoteH) {
      return new Viewport(w, h, nrw, nrh);
    }
    if (Math.abs(w - this.containerW) < 0.5 && Math.abs(h - this.containerH) < 0.5) {
      return this;
    }
    const cx = (this.containerW / 2 - this.left) / this.scale;
    const cy = (this.containerH / 2 - this.top) / this.scale;
    const next = new Viewport(w, h, nrw, nrh, this.zoom);
    return next.placed(w / 2 - cx * next.scale, h / 2 - cy * next.scale, this.zoom).clamped();
  }
}
