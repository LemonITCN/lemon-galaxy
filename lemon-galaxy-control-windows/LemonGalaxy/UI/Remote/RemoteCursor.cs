using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32.SafeHandles;

namespace LemonGalaxy.UI;

/// <summary>本机光标在远程画面上怎么显示（docs/protocol.md 8.3.1）</summary>
internal enum LocalCursorMode
{
    /// <summary>只看（或还没有画面）：本机光标照常，画面里有远端光标</summary>
    Normal,
    /// <summary>被控端报光标形状：画面里不画光标，本机光标按远端形状换图（跟手，没有延迟）</summary>
    Shape,
    /// <summary>画面里画着远端光标（老被控端不报光标形状、或正在录像）：本机光标在画面上隐藏，只留画面里那一个</summary>
    Hidden,
}

/// <summary>按远端形状做好的本机光标（尺寸、热点是本机物理像素）</summary>
internal sealed class RemoteCursor : IDisposable
{
    public readonly Cursor Cursor;
    /// <summary>远端形状的 id（图像指纹）</summary>
    public readonly ulong Id;
    public readonly int Width, Height, HotX, HotY;

    public RemoteCursor(Cursor cursor, ulong id, int width, int height, int hotX, int hotY)
    {
        Cursor = cursor;
        Id = id;
        Width = width;
        Height = height;
        HotX = hotX;
        HotY = hotY;
    }

    /// <summary>释放光标句柄（DestroyCursor）</summary>
    public void Dispose() => Cursor.Dispose();
}

/// <summary>
/// 远端光标形状 → 本机光标。形状是被控端这块屏的像素（RGBA 不预乘），按「像素 ÷ DisplayInfo.Scale × 本机 DPI 缩放」换成本机物理像素，
/// 热点同比；缩放按预乘后的值插值（半透明边缘不发黑），再做成 32 位带 alpha 的 DIB + 单色掩码，CreateIconIndirect 出光标句柄。
/// </summary>
internal static class RemoteCursors
{
    /// <summary>本机光标最大边长（像素）：远端 256 的大光标放大后再大也按比例缩到这里</summary>
    public const int MaxSize = 256;

    /// <summary>selftest 固定本机缩放（离屏渲染不挂窗口，取不到所在显示器的 DPI）</summary>
    public static double? DpiOverride;

    /// <summary>
    /// 本机光标的用法：只看时照常；能控制时，被控端能报光标形状（"client_cursor" + "cursor_shape"）且不在录像就用本机光标换远端形状，
    /// 否则画面里有远端光标（老被控端去不掉、录像要把光标录进去），本机光标在画面上隐藏
    /// </summary>
    public static LocalCursorMode Decide(bool control, IReadOnlyCollection<string> capabilities, bool recording)
    {
        if (!control) return LocalCursorMode.Normal;
        var shapes = capabilities.Contains("client_cursor") && capabilities.Contains("cursor_shape");
        return shapes && !recording ? LocalCursorMode.Shape : LocalCursorMode.Hidden;
    }

    /// <summary>
    /// 本机尺寸与热点（物理像素）：像素 ÷ 远端缩放 × 本机缩放，最小 1、最大 MaxSize（超过按比例缩）。
    /// 热点取原图热点像素左上角换算过去的那个像素（箭头尖不往里偏），落在图内
    /// </summary>
    public static (int W, int H, int HotX, int HotY) TargetSize(uint width, uint height, uint hotX, uint hotY, double displayScale, double dpiScale)
    {
        if (!(displayScale > 0) || double.IsInfinity(displayScale)) displayScale = 1;
        if (!(dpiScale > 0) || double.IsInfinity(dpiScale)) dpiScale = 1;
        width = Math.Max(1u, width);
        height = Math.Max(1u, height);
        int Size(double v) => Math.Max(1, (int)Math.Round(v, MidpointRounding.AwayFromZero));
        var w = Size(width * dpiScale / displayScale);
        var h = Size(height * dpiScale / displayScale);
        var big = Math.Max(w, h);
        if (big > MaxSize)
        {
            w = Math.Min(MaxSize, Size((double)w * MaxSize / big));
            h = Math.Min(MaxSize, Size((double)h * MaxSize / big));
        }
        int Hot(uint v, uint src, int dst) => Math.Min(dst - 1, Math.Max(0, (int)Math.Floor((double)v * dst / src + 1e-6)));
        return (w, h, Hot(hotX, width, w), Hot(hotY, height, h));
    }

    /// <summary>形状数据对得上（尺寸、热点、长度）；内核已校验过，这里防模拟内核与将来的改动</summary>
    public static bool Valid(CursorShapeInfo s)
        => s.Width > 0 && s.Height > 0 && s.Width <= MaxSize && s.Height <= MaxSize && s.HotX < s.Width && s.HotY < s.Height
           && s.Rgba != null && s.Rgba.LongLength >= (long)s.Width * s.Height * 4;

    /// <summary>做成本机光标；形状不对时返回 null。失败（系统资源不够等）时抛出</summary>
    public static RemoteCursor? Create(CursorShapeInfo shape, double displayScale, double dpiScale)
    {
        if (!Valid(shape)) return null;
        var (w, h, hx, hy) = TargetSize(shape.Width, shape.Height, shape.HotX, shape.HotY, displayScale, dpiScale);
        var bgra = ScaleToBgra(shape.Rgba, (int)shape.Width, (int)shape.Height, w, h);
        return new RemoteCursor(CursorFromBgra(bgra, w, h, hx, hy), shape.Id, w, h, hx, hy);
    }

    /// <summary>selftest：缩放后的光标图（与做光标的同一份像素）</summary>
    public static BitmapSource? Preview(CursorShapeInfo shape, double displayScale, double dpiScale)
    {
        if (!Valid(shape)) return null;
        var (w, h, _, _) = TargetSize(shape.Width, shape.Height, shape.HotX, shape.HotY, displayScale, dpiScale);
        var bmp = BitmapSource.Create(w, h, 96, 96, PixelFormats.Bgra32, null, ScaleToBgra(shape.Rgba, (int)shape.Width, (int)shape.Height, w, h), w * 4);
        bmp.Freeze();
        return bmp;
    }

    /// <summary>
    /// RGBA（不预乘）缩放到 dw×dh，输出 BGRA（不预乘，带 alpha 的图标位图要这种）。按预乘后的值插值：透明像素的颜色不掺进来，边缘不发黑。
    /// 完全透明的像素颜色清零（不支持 alpha 时按掩码画，透明处不留色块）
    /// </summary>
    public static byte[] ScaleToBgra(byte[] rgba, int sw, int sh, int dw, int dh)
    {
        var outp = new byte[dw * dh * 4];
        if (sw == dw && sh == dh)
        {
            for (var i = 0; i < dw * dh; i++)
            {
                var o = i * 4;
                if (rgba[o + 3] == 0) continue;
                outp[o] = rgba[o + 2];
                outp[o + 1] = rgba[o + 1];
                outp[o + 2] = rgba[o];
                outp[o + 3] = rgba[o + 3];
            }
            return outp;
        }
        // 预乘（颜色 × alpha/255，0..255），按 BGRA 排
        var src = new float[sw * sh * 4];
        for (var i = 0; i < sw * sh; i++)
        {
            var o = i * 4;
            var a = rgba[o + 3];
            var k = a / 255f;
            src[o] = rgba[o + 2] * k;
            src[o + 1] = rgba[o + 1] * k;
            src[o + 2] = rgba[o] * k;
            src[o + 3] = a;
        }
        var dst = Resample(src, sw, sh, dw, dh);
        for (var i = 0; i < dw * dh; i++)
        {
            var o = i * 4;
            var a = dst[o + 3];
            if (a < 0.5f) continue;
            var k = 255f / a;
            outp[o] = ToByte(dst[o] * k);
            outp[o + 1] = ToByte(dst[o + 1] * k);
            outp[o + 2] = ToByte(dst[o + 2] * k);
            outp[o + 3] = ToByte(a);
        }
        return outp;
    }

    private static byte ToByte(float v) => v <= 0 ? (byte)0 : v >= 255 ? (byte)255 : (byte)(v + 0.5f);

    /// <summary>可分离的两遍缩放（先横后竖），每像素 4 个分量</summary>
    private static float[] Resample(float[] src, int sw, int sh, int dw, int dh)
    {
        var tx = Taps(sw, dw);
        var ty = Taps(sh, dh);
        var mid = new float[dw * sh * 4];
        for (var y = 0; y < sh; y++)
            for (var x = 0; x < dw; x++)
            {
                float b = 0, g = 0, r = 0, a = 0;
                foreach (var (i, w) in tx[x])
                {
                    var o = (y * sw + i) * 4;
                    b += src[o] * w; g += src[o + 1] * w; r += src[o + 2] * w; a += src[o + 3] * w;
                }
                var d = (y * dw + x) * 4;
                mid[d] = b; mid[d + 1] = g; mid[d + 2] = r; mid[d + 3] = a;
            }
        var dst = new float[dw * dh * 4];
        for (var y = 0; y < dh; y++)
            for (var x = 0; x < dw; x++)
            {
                float b = 0, g = 0, r = 0, a = 0;
                foreach (var (j, w) in ty[y])
                {
                    var o = (j * dw + x) * 4;
                    b += mid[o] * w; g += mid[o + 1] * w; r += mid[o + 2] * w; a += mid[o + 3] * w;
                }
                var d = (y * dw + x) * 4;
                dst[d] = b; dst[d + 1] = g; dst[d + 2] = r; dst[d + 3] = a;
            }
        return dst;
    }

    /// <summary>一维取样点与权重：缩小按覆盖面积平均（一像素宽的细线不会断），放大（含等大）双线性</summary>
    private static (int Index, float Weight)[][] Taps(int src, int dst)
    {
        var taps = new (int, float)[dst][];
        var scale = (double)src / dst;
        int Clamp(int v) => v < 0 ? 0 : v >= src ? src - 1 : v;
        for (var i = 0; i < dst; i++)
        {
            if (scale > 1)
            {
                double a = i * scale, b = (i + 1) * scale;
                var list = new List<(int, float)>();
                for (var j = (int)Math.Floor(a); j < Math.Min(src, (int)Math.Ceiling(b)); j++)
                {
                    var cover = Math.Min(b, j + 1) - Math.Max(a, j);
                    if (cover > 1e-9) list.Add((j, (float)(cover / scale)));
                }
                taps[i] = list.ToArray();
            }
            else
            {
                var c = (i + 0.5) * scale - 0.5;
                var j0 = (int)Math.Floor(c);
                var t = (float)(c - j0);
                taps[i] = t <= 1e-6f ? new[] { (Clamp(j0), 1f) } : new[] { (Clamp(j0), 1 - t), (Clamp(j0 + 1), t) };
            }
        }
        return taps;
    }

    /// <summary>BGRA（不预乘，行优先自上而下）→ 光标：32 位 DIB（带 alpha）+ 单色掩码 → CreateIconIndirect（fIcon = false，热点）</summary>
    private static Cursor CursorFromBgra(byte[] bgra, int w, int h, int hotX, int hotY)
    {
        var bi = new BITMAPINFOHEADER { biSize = Marshal.SizeOf<BITMAPINFOHEADER>(), biWidth = w, biHeight = h, biPlanes = 1, biBitCount = 32, biCompression = 0 };
        var color = CreateDIBSection(IntPtr.Zero, ref bi, 0, out var bits, IntPtr.Zero, 0);
        if (color == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateDIBSection");
        var mask = IntPtr.Zero;
        try
        {
            // biHeight 为正是自下而上的位图：内存里第一行是图的最下面一行
            for (var y = 0; y < h; y++) Marshal.Copy(bgra, y * w * 4, bits + (h - 1 - y) * w * 4, w * 4);
            // 单色掩码（自上而下，每行按 2 字节对齐，1 = 透明）：有 alpha 时系统按 alpha 画，不支持 alpha 的场合才用掩码
            var stride = (w + 15) / 16 * 2;
            var m = new byte[stride * h];
            for (var y = 0; y < h; y++)
                for (var x = 0; x < w; x++)
                    if (bgra[(y * w + x) * 4 + 3] < 128) m[y * stride + x / 8] |= (byte)(0x80 >> (x % 8));
            mask = CreateBitmap(w, h, 1, 1, m);
            if (mask == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateBitmap");
            var info = new ICONINFO { fIcon = 0, xHotspot = hotX, yHotspot = hotY, hbmMask = mask, hbmColor = color };
            var handle = CreateIconIndirect(ref info);
            if (handle == IntPtr.Zero) throw new Win32Exception(Marshal.GetLastWin32Error(), "CreateIconIndirect");
            return CursorInteropHelper.Create(new CursorHandle(handle));
        }
        finally
        {
            // CreateIconIndirect 复制了两张位图，原件用完就删
            DeleteObject(color);
            if (mask != IntPtr.Zero) DeleteObject(mask);
        }
    }

    /// <summary>光标句柄：Cursor.Dispose（或终结）时 DestroyCursor</summary>
    private sealed class CursorHandle : SafeHandleZeroOrMinusOneIsInvalid
    {
        public CursorHandle(IntPtr handle) : base(true) => SetHandle(handle);
        protected override bool ReleaseHandle() => DestroyCursor(handle);
    }

    /// <summary>本进程的 GDI 对象数与 USER 对象数（selftest 核对光标做了又释放后不泄漏）</summary>
    public static (int Gdi, int User) GuiResources()
    {
        var p = GetCurrentProcess();
        return ((int)GetGuiResources(p, 0), (int)GetGuiResources(p, 1));
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BITMAPINFOHEADER
    {
        public int biSize;
        public int biWidth;
        public int biHeight;
        public short biPlanes;
        public short biBitCount;
        public int biCompression;
        public int biSizeImage;
        public int biXPelsPerMeter;
        public int biYPelsPerMeter;
        public int biClrUsed;
        public int biClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ICONINFO
    {
        public int fIcon;
        public int xHotspot;
        public int yHotspot;
        public IntPtr hbmMask;
        public IntPtr hbmColor;
    }

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr CreateDIBSection(IntPtr hdc, ref BITMAPINFOHEADER bmi, uint usage, out IntPtr bits, IntPtr section, uint offset);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr CreateBitmap(int width, int height, uint planes, uint bitCount, byte[] bits);

    [DllImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeleteObject(IntPtr obj);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr CreateIconIndirect(ref ICONINFO info);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DestroyCursor(IntPtr cursor);

    [DllImport("user32.dll")]
    private static extern uint GetGuiResources(IntPtr process, uint flags);

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentProcess();
}

/// <summary>
/// 做好的本机光标按（形状 id，本机尺寸）缓存：远端在箭头、I 形、手形之间来回换时不用每次重做；本机 DPI 变了尺寸不同，另做一份。
/// 最多留 32 个，多了把没在用的全部释放；关标签时全部释放
/// </summary>
internal sealed class RemoteCursorCache : IDisposable
{
    private const int Max = 32;
    private readonly Dictionary<(ulong Id, int W, int H), RemoteCursor> map = new();

    /// <summary>缓存里的个数（selftest 核对）</summary>
    public int Count => map.Count;

    /// <summary>取（没有就做）这个形状在当前缩放下的本机光标；inUse 是画面上正在用的光标，腾地方时不释放它</summary>
    public RemoteCursor? Get(CursorShapeInfo shape, double displayScale, double dpiScale, Cursor? inUse)
    {
        if (!RemoteCursors.Valid(shape)) return null;
        var (w, h, _, _) = RemoteCursors.TargetSize(shape.Width, shape.Height, shape.HotX, shape.HotY, displayScale, dpiScale);
        var key = (shape.Id, w, h);
        if (map.TryGetValue(key, out var c)) return c;
        if (map.Count >= Max)
        {
            foreach (var k in map.Where(kv => !ReferenceEquals(kv.Value.Cursor, inUse)).Select(kv => kv.Key).ToList())
            {
                map[k].Dispose();
                map.Remove(k);
            }
        }
        c = RemoteCursors.Create(shape, displayScale, dpiScale);
        if (c != null) map[key] = c;
        return c;
    }

    public void Dispose()
    {
        foreach (var c in map.Values) c.Dispose();
        map.Clear();
    }
}
