using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LemonGalaxy.UI;

/// <summary>扫码登录的二维码框现在的样子</summary>
internal enum QrPhase
{
    /// <summary>还没要二维码</summary>
    Idle,
    Loading,
    Waiting,
    /// <summary>手机已扫到，等手机上确认</summary>
    Scanned,
    Expired,
    /// <summary>手机上取消了</summary>
    Rejected,
    /// <summary>出错（错误信息由调用方显示在下面）</summary>
    Failed,
}

/// <summary>
/// 扫码登录的二维码框：主控端登录页与被控端登录向导共用（被控端经 csproj 链接本文件，要能按 .NET 4.0 编）。
/// 白底黑块、四周留 4 格白边、按设备像素整数倍放大且不抗锯齿（不糊）；深色主题下也是白底。
/// 已扫码、过期、手机上取消、出错时二维码上盖一层半透明白 + 图标 / 文字 / 按钮（刷新、重新获取、重试），不自动刷新。
/// </summary>
internal static class QrLoginBox
{
    /// <summary>框的边长</summary>
    public const double Side = 224;

    // 框里的底色固定是白的，文字颜色也固定，不跟主题走
    private static readonly Brush Ink = Th.Hex("#1F2328");
    private static readonly Brush InkDim = Th.Hex("#6B7280");

    /// <summary>
    /// 二维码框 + 下方一行说明（右边 i）。<paramref name="modules"/> 为 size×size 个格子（按行，true 为深色），没有时画占位。
    /// <paramref name="onAction"/>：获取 / 刷新 / 重新获取 / 重试；<paramref name="actionEnabled"/> 为假时按钮灰掉（如服务器地址不对）。
    /// </summary>
    public static FrameworkElement Panel(QrPhase phase, bool[]? modules, int size, string? scannedName, Action onAction, bool actionEnabled, string info, bool shield = false)
    {
        var line = phase == QrPhase.Scanned
            ? K.Text(L.T("qr.scanned.line", scannedName ?? ""), 12.5, Th.Text, wrap: true)
            : K.Text(L.T("qr.line"), 12.5, Th.Secondary, wrap: true);
        line.TextAlignment = TextAlignment.Center;
        line.MaxWidth = 300;
        return K.Col(12, K.Center(Box(phase, modules, size, onAction, actionEnabled, shield)), K.Center(K.Row(6, line, K.Info(info))));
    }

    public static Border Box(QrPhase phase, bool[]? modules, int size, Action onAction, bool actionEnabled = true, bool shield = false)
    {
        var grid = new Grid();
        var hasMatrix = modules != null && size > 0 && modules.Length == size * size;
        if (hasMatrix) grid.Children.Add(new QrMatrix(modules!, size));
        UIElement? cover = phase switch
        {
            QrPhase.Waiting when hasMatrix => null,
            QrPhase.Loading => Stack(K.Center(K.Spinner(22)), Note(L.T("qr.loading"), false)),
            QrPhase.Scanned => Stack(K.Center(K.Icon("checkCircle", 40, Th.Success, 1.8)), Note(L.T("qr.scanned"), true)),
            QrPhase.Expired => Stack(Note(L.T("qr.expired"), true), ActionButton(L.T("qr.refresh"), "refresh", onAction, actionEnabled, shield)),
            QrPhase.Rejected => Stack(Note(L.T("qr.rejected"), true), ActionButton(L.T("qr.again"), null, onAction, actionEnabled, shield)),
            QrPhase.Failed => Stack(K.Center(K.Icon("alertCircle", 30, Th.Danger, 1.8)), Note(L.T("qr.failed"), true), ActionButton(L.T("qr.retry"), null, onAction, actionEnabled, shield)),
            _ => Stack(Note(L.T("qr.idle"), false), ActionButton(L.T("qr.get"), null, onAction, actionEnabled, shield)),
        };
        if (cover != null)
        {
            // 有二维码时盖一层半透明白（二维码变淡）
            grid.Children.Add(new Border
            {
                Background = hasMatrix ? new SolidColorBrush(Color.FromArgb(0xE6, 0xFF, 0xFF, 0xFF)) : Brushes.Transparent,
                Child = cover,
            });
        }
        return new Border
        {
            Width = Side, Height = Side, Background = Brushes.White, BorderBrush = Th.Border, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), UseLayoutRounding = true, SnapsToDevicePixels = true, Child = grid,
        };
    }

    private static FrameworkElement Stack(params UIElement?[] items)
    {
        var col = K.Col(12, items);
        col.HorizontalAlignment = HorizontalAlignment.Center;
        col.VerticalAlignment = VerticalAlignment.Center;
        col.Margin = new Thickness(18, 0, 18, 0);
        return col;
    }

    private static FrameworkElement Note(string text, bool strong)
    {
        var t = K.Text(text, strong ? 13.5 : 12.5, strong ? Ink : InkDim, strong ? FontWeights.SemiBold : FontWeights.Normal, wrap: true);
        t.TextAlignment = TextAlignment.Center;
        return K.Center(t);
    }

    private static FrameworkElement ActionButton(string title, string? icon, Action onAction, bool enabled, bool shield)
        => K.Center(K.PrimaryButton(title, onAction, icon: shield ? "shield" : icon, enabled: enabled));

    /// <summary>协议里的 '0' / '1' 字符串 → 格子（长度不对时返回 null）</summary>
    public static bool[]? Parse(string modules, int size)
    {
        if (size <= 0 || modules.Length != size * size) return null;
        var m = new bool[modules.Length];
        for (var i = 0; i < m.Length; i++) m[i] = modules[i] == '1';
        return m;
    }

    /// <summary>内核给的字节（1 为深色）→ 格子</summary>
    public static bool[]? FromBytes(byte[] modules, int size)
    {
        if (size <= 0 || modules.Length != size * size) return null;
        var m = new bool[modules.Length];
        for (var i = 0; i < m.Length; i++) m[i] = modules[i] != 0;
        return m;
    }
}

/// <summary>
/// 二维码点阵：按当前显示的设备像素算每格的整数像素数，格子边界落在整像素上，关掉抗锯齿，缩放后也不会糊。
/// 四周至少留 4 格白边，余下的空白平均分到两边。
/// </summary>
internal sealed class QrMatrix : FrameworkElement
{
    private readonly bool[] modules;
    private readonly int n;

    public QrMatrix(bool[] modules, int n)
    {
        this.modules = modules;
        this.n = n;
        SnapsToDevicePixels = true;
        RenderOptions.SetEdgeMode(this, EdgeMode.Aliased);
        Loaded += (_, _) => InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        double w = ActualWidth, h = ActualHeight;
        dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, w, h));
        if (n <= 0 || modules.Length != n * n || w <= 0 || h <= 0) return;
        double sx = 1, sy = 1;
        var src = PresentationSource.FromVisual(this);
        if (src?.CompositionTarget != null)
        {
            var t = src.CompositionTarget.TransformToDevice;
            sx = t.M11;
            sy = t.M22;
        }
        var total = n + 8;
        var devSide = Math.Floor(Math.Min(w * sx, h * sy));
        var m = Math.Max(1, Math.Floor(devSide / total));
        var draw = m * total;
        var ox = Math.Floor((w * sx - draw) / 2) + 4 * m;
        var oy = Math.Floor((h * sy - draw) / 2) + 4 * m;
        var geo = new StreamGeometry();
        using (var ctx = geo.Open())
        {
            for (var y = 0; y < n; y++)
            {
                var x = 0;
                while (x < n)
                {
                    if (!modules[y * n + x]) { x++; continue; }
                    var start = x;
                    while (x < n && modules[y * n + x]) x++;
                    // 设备像素 → 本元素坐标
                    double l = (ox + start * m) / sx, r = (ox + x * m) / sx, t = (oy + y * m) / sy, b = (oy + (y + 1) * m) / sy;
                    ctx.BeginFigure(new Point(l, t), true, true);
                    ctx.LineTo(new Point(r, t), false, false);
                    ctx.LineTo(new Point(r, b), false, false);
                    ctx.LineTo(new Point(l, b), false, false);
                }
            }
        }
        geo.Freeze();
        dc.DrawGeometry(Brushes.Black, null, geo);
    }
}
