using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

namespace LemonGalaxy.Core.Mock;

/// <summary>模拟桌面上的三种光标：一般地方是箭头，记事本正文是 I 形，任务栏 / 程序坞与桌面图标上是手形</summary>
internal enum MockCursorKind { Arrow, IBeam, Hand }

/// <summary>
/// 模拟被控端报的光标形状（docs/protocol.md 8.3.1）：按 32×32 的设计网格画，尺寸是被控端这块屏的像素（Windows 缩放 150% 时 48×48），
/// RGBA 不预乘；id 与内核一样是图像指纹（FNV-1a 64：宽、高、热点各 2 字节小端，再接 RGBA）
/// </summary>
internal static class MockCursors
{
    private static readonly Dictionary<(MockCursorKind, float), (CursorShapeInfo Shape, Bitmap Image)> Cache = new();

    /// <summary>这块屏缩放下的光标边长（像素）</summary>
    public static int Side(float scale) => Math.Max(16, (int)Math.Round(32 * (scale > 0 ? scale : 1f), MidpointRounding.AwayFromZero));

    public static CursorShapeInfo Shape(MockCursorKind kind, float scale) => Get(kind, scale).Shape;

    /// <summary>同一张图（画进模拟画面用）</summary>
    public static Bitmap Image(MockCursorKind kind, float scale) => Get(kind, scale).Image;

    private static (CursorShapeInfo Shape, Bitmap Image) Get(MockCursorKind kind, float scale)
    {
        lock (Cache)
        {
            if (Cache.TryGetValue((kind, scale), out var v)) return v;
            v = Make(kind, scale);
            Cache[(kind, scale)] = v;
            return v;
        }
    }

    /// <summary>热点（设计网格）：箭头尖、I 形中心、手形食指尖</summary>
    private static PointF HotDesign(MockCursorKind kind) => kind switch
    {
        MockCursorKind.IBeam => new PointF(16, 16),
        MockCursorKind.Hand => new PointF(13, 2),
        _ => new PointF(1, 1),
    };

    private static (CursorShapeInfo, Bitmap) Make(MockCursorKind kind, float scale)
    {
        var n = Side(scale);
        var k = n / 32f;
        var bmp = new Bitmap(n, n, PixelFormat.Format32bppArgb);
        using (var g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.Transparent);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.ScaleTransform(k, k);
            using var black = new Pen(Color.Black, 1.2f) { LineJoin = LineJoin.Round };
            switch (kind)
            {
                case MockCursorKind.IBeam:
                {
                    // 黑色 I 形，外面一圈白边（深色背景上也看得见）
                    using var path = new GraphicsPath();
                    path.AddLine(12, 6, 20, 6);
                    path.StartFigure();
                    path.AddLine(16, 6, 16, 26);
                    path.StartFigure();
                    path.AddLine(12, 26, 20, 26);
                    using var halo = new Pen(Color.White, 3.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
                    g.DrawPath(halo, path);
                    using var stroke = new Pen(Color.Black, 1.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
                    g.DrawPath(stroke, path);
                    break;
                }
                case MockCursorKind.Hand:
                {
                    // 指着的手：食指竖起，下面是手掌
                    using var path = new GraphicsPath();
                    path.AddArc(11, 1.5f, 4, 4, 180, 180);
                    path.AddLine(15, 3.5f, 15, 12);
                    path.AddArc(15, 10, 4, 4, 180, 180);
                    path.AddArc(19, 11, 4, 4, 180, 180);
                    path.AddArc(23, 12.5f, 4, 4, 180, 180);
                    path.AddLine(27, 14.5f, 27, 22);
                    path.AddBezier(27, 22, 27, 27, 24, 29.5f, 20, 29.5f);
                    path.AddLine(20, 29.5f, 15, 29.5f);
                    path.AddBezier(15, 29.5f, 11, 29.5f, 9, 26, 7, 22);
                    path.AddLine(7, 22, 4.5f, 17);
                    path.AddBezier(4.5f, 17, 3.5f, 15, 6, 13.5f, 8, 15.5f);
                    path.AddLine(8, 15.5f, 11, 18.5f);
                    path.AddLine(11, 18.5f, 11, 3.5f);
                    path.CloseFigure();
                    g.FillPath(Brushes.White, path);
                    g.DrawPath(black, path);
                    break;
                }
                default:
                {
                    // Windows 式箭头：白色填充、黑色描边
                    using var path = new GraphicsPath();
                    path.AddPolygon(new[]
                    {
                        new PointF(1, 1), new PointF(1, 23), new PointF(6.5f, 18), new PointF(10.5f, 27),
                        new PointF(14, 25.5f), new PointF(10, 16.5f), new PointF(17.5f, 16.5f),
                    });
                    g.FillPath(Brushes.White, path);
                    g.DrawPath(black, path);
                    break;
                }
            }
        }
        var rgba = new byte[n * n * 4];
        var data = bmp.LockBits(new Rectangle(0, 0, n, n), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        try
        {
            var row = new byte[n * 4];
            for (var y = 0; y < n; y++)
            {
                Marshal.Copy(data.Scan0 + y * data.Stride, row, 0, row.Length);
                for (var x = 0; x < n; x++)
                {
                    // GDI+ 的 32bppArgb 在内存里是 BGRA、不预乘
                    var o = (y * n + x) * 4;
                    rgba[o] = row[x * 4 + 2];
                    rgba[o + 1] = row[x * 4 + 1];
                    rgba[o + 2] = row[x * 4];
                    rgba[o + 3] = row[x * 4 + 3];
                }
            }
        }
        finally { bmp.UnlockBits(data); }
        var hot = HotDesign(kind);
        var hx = (uint)Math.Min(n - 1, (int)Math.Floor(hot.X * k));
        var hy = (uint)Math.Min(n - 1, (int)Math.Floor(hot.Y * k));
        var shape = new CursorShapeInfo(Fingerprint((uint)n, (uint)n, hx, hy, rgba), (uint)n, (uint)n, hx, hy, rgba);
        return (shape, bmp);
    }

    /// <summary>与内核 CursorImage::id 相同的指纹</summary>
    public static ulong Fingerprint(uint w, uint h, uint hotX, uint hotY, byte[] rgba)
    {
        var x = 0xcbf2_9ce4_8422_2325UL;
        void Eat(byte b)
        {
            x ^= b;
            x = unchecked(x * 0x0000_0100_0000_01b3UL);
        }
        foreach (var v in new[] { w, h, hotX, hotY })
        {
            Eat((byte)(v & 0xFF));
            Eat((byte)((v >> 8) & 0xFF));
        }
        foreach (var b in rgba) Eat(b);
        return x;
    }
}
