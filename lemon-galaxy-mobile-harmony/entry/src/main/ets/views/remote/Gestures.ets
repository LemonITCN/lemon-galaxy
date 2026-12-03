// 远程桌面手势（与安卓 RemoteGestures.kt、iOS 同一套规则）：
// 单指点按 / 长按（0.5 秒）/ 拖动；双指轻点（右键）/ 双指双击（0.3 秒内、60vp 内：适应屏幕或放大）/
// 双指拖动（滚轮，放大时平移）/ 捏合缩放。双指手势越过阈值时判定一次：间距变化为主 → 缩放，否则 → 滚动。
// 被系统打断（Cancel）的触摸不发点击。

export interface GestureSink {
  tap(x: number, y: number): void;
  twoFingerTap(): void;
  twoFingerDoubleTap(x: number, y: number): void;
  longPress(x: number, y: number): void;
  dragStart(x: number, y: number, afterLongPress: boolean): void;
  dragMove(x: number, y: number, dx: number, dy: number): void;
  dragEnd(): void;
  scroll(dx: number, dy: number): void;
  pinch(factor: number, fromX: number, fromY: number, toX: number, toY: number): void;
  pinchEnd(): void;
  twoFingerPan(dx: number, dy: number): void;
  panWhenZoomed(): boolean;
}

const LONG_PRESS_MS = 500;
const DOUBLE_TAP_MS = 300;
const DOUBLE_TAP_DIST = 60;
const SLOP = 8;

class Pt {
  x: number;
  y: number;

  constructor(x: number, y: number) {
    this.x = x;
    this.y = y;
  }
}

export class RemoteGestures {
  private sink: GestureSink;
  private pts: Map<number, Pt> = new Map();
  private active: boolean = false;
  private downX: number = 0;
  private downY: number = 0;
  private maxPointers: number = 0;
  private moved: boolean = false;
  private longPressed: boolean = false;
  private dragging: boolean = false;
  private cancelled: boolean = false;
  private twoMode: number = 0;
  private twoStartX: number = 0;
  private twoStartY: number = 0;
  private twoStartSpan: number = 0;
  private prevX: number = 0;
  private prevY: number = 0;
  private prevSpan: number = 0;
  private downCX: number = -1;
  private downCY: number = -1;
  private lastX: number = 0;
  private lastY: number = 0;
  private longTimer: number = -1;
  private pendingTwoTap: boolean = false;
  private pendingX: number = 0;
  private pendingY: number = 0;
  private pendingTimer: number = -1;

  constructor(sink: GestureSink) {
    this.sink = sink;
  }

  private flushTwoTap(): void {
    if (this.pendingTwoTap) {
      this.pendingTwoTap = false;
      clearTimeout(this.pendingTimer);
      this.sink.twoFingerTap();
    }
  }

  private centroid(): Pt {
    let x = 0;
    let y = 0;
    this.pts.forEach((p: Pt) => {
      x += p.x;
      y += p.y;
    });
    const n = Math.max(1, this.pts.size);
    return new Pt(x / n, y / n);
  }

  private span(c: Pt): number {
    let s = 0;
    this.pts.forEach((p: Pt) => {
      s += Math.hypot(p.x - c.x, p.y - c.y);
    });
    return s / Math.max(1, this.pts.size);
  }

  onTouch(e: TouchEvent): void {
    const ch = e.changedTouches.length > 0 ? e.changedTouches[0] : e.touches[0];
    switch (e.type) {
      case TouchType.Down:
        this.down(ch.id, ch.x, ch.y);
        break;
      case TouchType.Move:
        for (const t of e.touches) {
          const p = this.pts.get(t.id);
          if (p !== undefined) {
            p.x = t.x;
            p.y = t.y;
          }
        }
        this.move();
        break;
      case TouchType.Up:
        this.pts.delete(ch.id);
        if (this.pts.size === 0) {
          this.finish();
        }
        break;
      case TouchType.Cancel:
        this.cancelled = true;
        this.pts.clear();
        this.finish();
        break;
      default:
        break;
    }
  }

  private down(id: number, x: number, y: number): void {
    this.pts.set(id, new Pt(x, y));
    if (!this.active) {
      this.active = true;
      this.downX = x;
      this.downY = y;
      this.lastX = x;
      this.lastY = y;
      this.maxPointers = 1;
      this.moved = false;
      this.longPressed = false;
      this.dragging = false;
      this.cancelled = false;
      this.twoMode = 0;
      this.twoStartSpan = 0;
      this.downCX = -1;
      this.downCY = -1;
      clearTimeout(this.longTimer);
      this.longTimer = setTimeout(() => {
        if (this.active && !this.moved && this.maxPointers === 1 && !this.longPressed) {
          this.flushTwoTap();
          this.longPressed = true;
          this.sink.longPress(this.downX, this.downY);
        }
      }, LONG_PRESS_MS);
      return;
    }
    this.maxPointers = Math.max(this.maxPointers, this.pts.size);
    clearTimeout(this.longTimer);
    if (this.dragging) {
      this.sink.dragEnd();
      this.dragging = false;
    }
    if (this.pts.size === 2 && this.downCX < 0) {
      const c = this.centroid();
      this.downCX = c.x;
      this.downCY = c.y;
    }
  }

  private move(): void {
    if (!this.active) {
      return;
    }
    if (this.pts.size >= 2) {
      const c = this.centroid();
      const s = this.span(c);
      if (this.twoStartSpan === 0) {
        this.twoStartX = c.x;
        this.twoStartY = c.y;
        this.twoStartSpan = s;
        this.prevX = c.x;
        this.prevY = c.y;
        this.prevSpan = s;
        return;
      }
      if (this.twoMode === 0) {
        const ds = Math.abs(s - this.twoStartSpan);
        const dc = Math.hypot(c.x - this.twoStartX, c.y - this.twoStartY);
        if (ds > SLOP * 1.5 && ds > dc * 0.8) {
          this.twoMode = 1;
        } else if (dc > SLOP) {
          this.twoMode = 2;
        }
      }
      if (this.twoMode !== 0) {
        this.flushTwoTap();
        this.moved = true;
      }
      if (this.twoMode === 1) {
        this.sink.pinch(this.prevSpan > 0 ? s / this.prevSpan : 1, this.prevX, this.prevY, c.x, c.y);
      } else if (this.twoMode === 2) {
        if (this.sink.panWhenZoomed()) {
          this.sink.twoFingerPan(c.x - this.prevX, c.y - this.prevY);
        } else {
          this.sink.scroll(c.x - this.prevX, c.y - this.prevY);
        }
      }
      this.prevX = c.x;
      this.prevY = c.y;
      this.prevSpan = s;
      return;
    }
    if (this.maxPointers >= 2 || this.pts.size === 0) {
      return;
    }
    let p: Pt = new Pt(0, 0);
    this.pts.forEach((v: Pt) => {
      p = v;
    });
    if (!this.moved && Math.hypot(p.x - this.downX, p.y - this.downY) > SLOP) {
      this.flushTwoTap();
      clearTimeout(this.longTimer);
      this.moved = true;
      this.dragging = true;
      this.sink.dragStart(this.downX, this.downY, this.longPressed);
      this.lastX = this.downX;
      this.lastY = this.downY;
    }
    if (this.dragging) {
      this.sink.dragMove(p.x, p.y, p.x - this.lastX, p.y - this.lastY);
      this.lastX = p.x;
      this.lastY = p.y;
    }
  }

  private finish(): void {
    if (!this.active) {
      return;
    }
    this.active = false;
    clearTimeout(this.longTimer);
    if (this.dragging) {
      this.sink.dragEnd();
      this.dragging = false;
      return;
    }
    if (this.cancelled) {
      this.flushTwoTap();
      return;
    }
    if (this.maxPointers >= 2 && this.twoMode === 0) {
      const x = this.downCX >= 0 ? this.downCX : this.downX;
      const y = this.downCY >= 0 ? this.downCY : this.downY;
      if (this.pendingTwoTap && Math.hypot(this.pendingX - x, this.pendingY - y) < DOUBLE_TAP_DIST) {
        this.pendingTwoTap = false;
        clearTimeout(this.pendingTimer);
        this.sink.twoFingerDoubleTap(x, y);
      } else {
        this.flushTwoTap();
        this.pendingTwoTap = true;
        this.pendingX = x;
        this.pendingY = y;
        this.pendingTimer = setTimeout(() => this.flushTwoTap(), DOUBLE_TAP_MS);
      }
      return;
    }
    if (this.maxPointers >= 2 && this.twoMode === 1) {
      this.sink.pinchEnd();
      return;
    }
    if (this.maxPointers === 1 && !this.moved && !this.longPressed) {
      this.flushTwoTap();
      this.sink.tap(this.downX, this.downY);
      return;
    }
    this.flushTwoTap();
  }
}
