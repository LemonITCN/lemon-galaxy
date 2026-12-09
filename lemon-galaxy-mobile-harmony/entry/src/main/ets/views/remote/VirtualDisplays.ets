// 加虚拟屏的档位、合法范围与表单逻辑（安卓 ui/remote/VirtualDisplays.kt，与内核 virtual_display_mode_ok 一致）。

export class VdSize {
  readonly width: number;
  readonly height: number;

  constructor(width: number, height: number) {
    this.width = width;
    this.height = height;
  }

  get label(): string {
    return `${this.width}×${this.height}`;
  }

  equals(o: VdSize | null): boolean {
    return o !== null && o.width === this.width && o.height === this.height;
  }
}

export class VirtualDisplays {
  static readonly MIN_WIDTH: number = 640;
  static readonly MAX_WIDTH: number = 7680;
  static readonly MIN_HEIGHT: number = 480;
  static readonly MAX_HEIGHT: number = 4320;
  static readonly MIN_REFRESH: number = 24;
  static readonly MAX_REFRESH: number = 240;
  static readonly DEFAULT_SIZE: VdSize = new VdSize(1920, 1080);
  static readonly DEFAULT_REFRESH: number = 60;

  /** 常用分辨率档位（四端相同）。 */
  static readonly PRESETS: VdSize[] = [
    new VdSize(1280, 720),
    new VdSize(1920, 1080),
    new VdSize(2560, 1440),
    new VdSize(3840, 2160),
    new VdSize(1920, 1200),
    new VdSize(2560, 1600),
  ];

  /** 刷新率档位（Hz）。 */
  static readonly REFRESH_RATES: number[] = [30, 60, 120, 144];

  static sizeOk(w: number, h: number): boolean {
    return w >= VirtualDisplays.MIN_WIDTH && w <= VirtualDisplays.MAX_WIDTH && h >= VirtualDisplays.MIN_HEIGHT && h <= VirtualDisplays.MAX_HEIGHT;
  }

  static refreshOk(hz: number): boolean {
    return hz >= VirtualDisplays.MIN_REFRESH && hz <= VirtualDisplays.MAX_REFRESH;
  }

  /** 「本机屏幕」档位：本机主屏物理像素取横屏方向；超出合法范围返回 null（不显示这一项）。 */
  static localScreen(pxW: number, pxH: number): VdSize | null {
    const w = Math.max(pxW, pxH);
    const h = Math.min(pxW, pxH);
    return VirtualDisplays.sizeOk(w, h) ? new VdSize(w, h) : null;
  }

  /** 数字输入框只留数字，最多 maxLength 位。 */
  static digits(input: string, maxLength: number): string {
    return input.replace(/[^0-9]/g, '').substring(0, maxLength);
  }
}

export enum VdResKind {
  PRESET = 0,
  LOCAL = 1,
  CUSTOM = 2
}

function toInt(s: string): number {
  return s.length > 0 ? parseInt(s, 10) : NaN;
}

/** 加虚拟屏表单（默认 1920×1080 @ 60 Hz）。自定义的宽、高、刷新率存输入框原文，提交时再校验。 */
export class VirtualDisplayForm {
  kind: VdResKind = VdResKind.PRESET;
  preset: VdSize = VirtualDisplays.DEFAULT_SIZE;
  width: string = '';
  height: string = '';
  /** 选中的刷新率档位；0 = 自定义（看 customRefresh） */
  refresh: number = VirtualDisplays.DEFAULT_REFRESH;
  customRefresh: string = '';

  copy(): VirtualDisplayForm {
    const f = new VirtualDisplayForm();
    f.kind = this.kind;
    f.preset = this.preset;
    f.width = this.width;
    f.height = this.height;
    f.refresh = this.refresh;
    f.customRefresh = this.customRefresh;
    return f;
  }

  selectPreset(size: VdSize): VirtualDisplayForm {
    const f = this.copy();
    f.kind = VdResKind.PRESET;
    f.preset = size;
    return f;
  }

  selectLocal(): VirtualDisplayForm {
    const f = this.copy();
    f.kind = VdResKind.LOCAL;
    return f;
  }

  /** 选自定义：输入框还空着时先填上当前选中的分辨率。 */
  selectCustom(local: VdSize | null): VirtualDisplayForm {
    if (this.kind === VdResKind.CUSTOM) {
      return this;
    }
    const current = this.size(local);
    const f = this.copy();
    f.kind = VdResKind.CUSTOM;
    if (this.width.length === 0 && this.height.length === 0 && current !== null) {
      f.width = String(current.width);
      f.height = String(current.height);
    }
    return f;
  }

  withWidth(v: string): VirtualDisplayForm {
    const f = this.copy();
    f.width = VirtualDisplays.digits(v, 4);
    return f;
  }

  withHeight(v: string): VirtualDisplayForm {
    const f = this.copy();
    f.height = VirtualDisplays.digits(v, 4);
    return f;
  }

  selectRefresh(hz: number): VirtualDisplayForm {
    const f = this.copy();
    f.refresh = hz;
    return f;
  }

  /** 选自定义刷新率：输入框还空着时先填上当前档位。 */
  selectCustomRefresh(): VirtualDisplayForm {
    if (this.refresh === 0) {
      return this;
    }
    const f = this.copy();
    if (f.customRefresh.length === 0) {
      f.customRefresh = String(this.refresh);
    }
    f.refresh = 0;
    return f;
  }

  withCustomRefresh(v: string): VirtualDisplayForm {
    const f = this.copy();
    f.customRefresh = VirtualDisplays.digits(v, 3);
    return f;
  }

  /** 要加的分辨率；自定义值不合法、或本机屏幕不可用时为 null。 */
  size(local: VdSize | null): VdSize | null {
    switch (this.kind) {
      case VdResKind.PRESET:
        return this.preset;
      case VdResKind.LOCAL:
        return local;
      default: {
        const w = toInt(this.width);
        const h = toInt(this.height);
        return !isNaN(w) && !isNaN(h) && VirtualDisplays.sizeOk(w, h) ? new VdSize(w, h) : null;
      }
    }
  }

  /** 要加的刷新率；自定义值不合法时为 0。 */
  refreshHz(): number {
    if (this.refresh > 0) {
      return this.refresh;
    }
    const n = toInt(this.customRefresh);
    return !isNaN(n) && VirtualDisplays.refreshOk(n) ? n : 0;
  }

  get sizeInvalid(): boolean {
    return this.kind === VdResKind.CUSTOM && this.size(null) === null;
  }

  get refreshInvalid(): boolean {
    return this.refresh === 0 && this.refreshHz() === 0;
  }

  canSubmit(local: VdSize | null, added: number, max: number, busy: boolean): boolean {
    return !busy && max > 0 && added < max && this.size(local) !== null && this.refreshHz() > 0;
  }
}
