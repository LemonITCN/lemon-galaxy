using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using LemonGalaxy.Core;

namespace LemonGalaxy.UI;

/// <summary>MCP 页用到的工具小组件：工具图标与名称、命令框、风险标签、档位选择</summary>
internal static class ToolUi
{
    internal static string ToolIcon(string tool) => tool switch
    {
        "run_command" => "terminal",
        "screenshot" => "camera",
        "mouse" => "cursor",
        "keyboard" => "keyboard",
        "read_file" or "list_dir" or "search_files" => "fileText",
        "write_file" or "edit_file" => "squarePen",
        "ui_tree" => "list",
        "terminal_open" or "terminal_send" or "terminal_read" or "terminal_close" => "terminal",
        "upload_file" => "upload",
        "download_file" => "download",
        "wait" => "clock",
        "use_target" => "link",
        "use_app" or "app_list" or "app_state" or "app_click" or "app_set_value" or "app_type" or "app_key" or "app_scroll" or "app_action" or "app_open" => "appWindow",
        "system_info" => "chip",
        "list_displays" => "display",
        "wake_device" => "power",
        "list_devices" => "server",
        "list_snippets" => "code",
        "list_port_forwards" => "forward",
        "recent_activity" => "clock",
        "request_secret" => "key",
        _ => "wrench",
    };

    /// <summary>工具的显示名；内核以后加了界面还不认识的工具时直接显示工具名</summary>
    internal static string ToolLabel(string tool)
    {
        var key = "ai.tool." + tool;
        return L.Pack.Strings.ContainsKey(key) ? L.T(key) : tool;
    }

    /// <summary>命令、参数、文件改动：等宽字体；edit_file 的原文 / 改为按删除 / 新增着色</summary>
    internal static FrameworkElement CommandBox(string tool, string text)
    {
        if (tool == "edit_file" && text.StartsWith("--- ", StringComparison.Ordinal))
        {
            var lines = text.Split('\n');
            var col = new List<UIElement?>();
            var added = false;
            foreach (var l in lines)
            {
                if (l.StartsWith("+++ ", StringComparison.Ordinal)) { added = true; col.Add(K.Text(l.Substring(4), 11.5, Th.Tertiary, FontWeights.SemiBold)); continue; }
                if (l.StartsWith("--- ", StringComparison.Ordinal)) { col.Add(K.Text(l.Substring(4), 11.5, Th.Tertiary, FontWeights.SemiBold)); continue; }
                var color = added ? Th.P.Success : Th.P.Danger;
                col.Add(new Border
                {
                    Background = Th.B(color, 0.1), Padding = new Thickness(6, 0, 6, 0),
                    Child = K.Text((added ? "+ " : "- ") + l, 12, Th.Text, mono: true),
                });
            }
            return K.Box(K.Col(1, col), Th.CodeBg, 7, null, 0, new Thickness(8));
        }
        var box = K.SelectableText(text, 12.5, Th.Text, mono: true).Also(Wheel.PassToParent);
        return K.Box(box, Th.CodeBg, 7, null, 0, new Thickness(10, 8, 10, 8));
    }

    internal static FrameworkElement RiskRow(ToolCallView call)
    {
        var rc = Img.RiskColor(call.Risk);
        var reasons = call.RiskReasons.Select(r => (UIElement?)K.Text(r, 12.5, Th.Text, wrap: true)).ToList();
        return K.Row(8, K.Top(K.Badge(L.T("ai.risk." + Img.RiskKey(call.Risk)), rc, Img.RiskIcon(call.Risk), 11)), K.Grow(K.Col(3, reasons)));
    }

    public static string ModeIcon(AiMode m) => m switch
    {
        AiMode.ReadOnly => "eye",
        AiMode.ConfirmAll => "hand",
        AiMode.ConfirmDangerous => "shieldAlert",
        AiMode.FullTrust => "bolt",
        _ => "ban",
    };

    /// <summary>档位分段选择，超过上限的置灰</summary>
    public static FrameworkElement ModePicker(AiMode mode, AiMode max, Action<AiMode> pick)
    {
        // 外框左对齐、按内容取宽，星号列在这里不起作用会按各自文字宽度挤在一起；改成等宽格并给每格最小宽度和左右留白
        var grid = new UniformGrid { Rows = 1 };
        foreach (var m in AiModes.Selectable)
        {
            var sel = mode == m;
            var allowed = m.Rank() <= max.Rank();
            var color = m == AiMode.FullTrust ? Th.P.Danger : Th.P.Accent;
            var fg = sel ? (m == AiMode.FullTrust ? Brushes.White : Th.AccentText) : allowed ? Th.Text : Th.Tertiary;
            var b = new Btn
            {
                Height = 58, MinWidth = 108, Margin = new Thickness(1.5, 0, 1.5, 0), Padding = new Thickness(14, 0, 14, 0),
                CornerRadius = new CornerRadius(6), Normal = sel ? Th.B(color) : Brushes.Transparent, HoverBrush = sel ? Th.B(color) : Th.Hover2,
                Child = K.Center(K.Col(6, K.Center(K.Icon(ModeIcon(m), 16, fg, 1.8)), K.Center(K.Text(L.T(m.LabelKey()), 12.5, fg, sel ? FontWeights.SemiBold : FontWeights.Normal)))),
            };
            b.UpdateLook();
            b.IsEnabled = allowed;
            var mm = m;
            b.Click += () => pick(mm);
            grid.Children.Add(b);
        }
        // 底色与 K.Segmented 一致（浅色轨道、无描边），放在设置卡片里不会出现卡片套卡片
        return new Border
        {
            Padding = new Thickness(3), CornerRadius = new CornerRadius(9), HorizontalAlignment = HorizontalAlignment.Left, Child = grid,
            Background = Th.B(Th.P.IsDark ? Palettes.A(Colors.White, 0.06) : Palettes.A(Colors.Black, 0.05)),
        };
    }
}

internal static class Img
{
    /// <summary>内核给的图片（PNG / JPEG 字节）→ WPF 图片</summary>
    public static BitmapSource? From(ImageData d)
    {
        if (d.Data.Length == 0) return null;
        try
        {
            var bi = new BitmapImage();
            bi.BeginInit();
            bi.CacheOption = BitmapCacheOption.OnLoad;
            bi.StreamSource = new MemoryStream(d.Data);
            bi.EndInit();
            bi.Freeze();
            return bi;
        }
        catch { return null; }
    }

    public static Color RiskColor(RiskLevel r) => r switch
    {
        RiskLevel.Read => Th.P.Success,
        RiskLevel.Normal => Th.P.Info,
        RiskLevel.Unknown => Th.P.Warning,
        _ => Th.P.Danger,
    };

    public static string RiskKey(RiskLevel r) => r switch
    {
        RiskLevel.Read => "read",
        RiskLevel.Normal => "normal",
        RiskLevel.Dangerous => "dangerous",
        RiskLevel.Unknown => "unknown",
        _ => "forbidden",
    };

    public static string RiskIcon(RiskLevel r) => r switch
    {
        RiskLevel.Read => "eye",
        RiskLevel.Normal => "pencil",
        RiskLevel.Dangerous => "warning",
        RiskLevel.Unknown => "ask",
        _ => "ban",
    };
}

/// <summary>内层可滚动控件（文本框、代码块）不吃掉滚轮：交给外层的滚动区域</summary>
internal static class Wheel
{
    public static void PassToParent(UIElement e)
    {
        e.PreviewMouseWheel += (s, args) =>
        {
            if (args.Handled) return;
            args.Handled = true;
            var parent = VisualTreeHelper.GetParent((DependencyObject)s) as UIElement;
            parent?.RaiseEvent(new MouseWheelEventArgs(args.MouseDevice, args.Timestamp, args.Delta) { RoutedEvent = UIElement.MouseWheelEvent, Source = s });
        };
    }
}
