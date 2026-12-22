using System.IO;
using System.Windows;
using System.Windows.Controls;
using LemonGalaxy.Core;

namespace LemonGalaxy.UI;

// 把本机文件 / 文件夹拖进终端，直接传到终端现在所在的目录（protocol.md 8.2.1）。设备终端与 SSH 终端一样用；
// 目录由内核去问（TerminalChannel.current_dir），不会往终端里输入任何东西。

/// <summary>Hovering 拖着还没松手；Checking 松手了，正在问目录、查同名；Asking 有同名的，等用户选</summary>
internal enum TerminalDropState { Hovering, Checking, Asking, Running, Done, Failed }

internal sealed class TerminalDrop : Observable
{
    private readonly Func<Task<string>> currentDir;
    private readonly Func<ICoreFiles?> files;
    private readonly Func<bool> canDrop;
    private readonly bool autoDismiss;
    private Task<string>? dirTask;
    private string[] paths = Array.Empty<string>();
    private ICoreClipboardTransfer? transfer;
    private ClipTransferListener? listener;
    /// <summary>每次新的拖入、取消加一：之前那次迟到的结果丢弃</summary>
    private int gen;

    /// <summary>null 时不显示</summary>
    public TerminalDropState? State { get; private set; }
    /// <summary>顶层文件 / 文件夹名</summary>
    public string[] Names { get; private set; } = Array.Empty<string>();
    /// <summary>远端目录（协议格式）；还没问到时为 null</summary>
    public string? Dir { get; private set; }
    /// <summary>目录里已有的同名项</summary>
    public string[] Same { get; private set; } = Array.Empty<string>();
    public string Error { get; private set; } = "";
    public double Fraction { get; private set; }
    public int Percent => (int)(Fraction * 100);

    /// <param name="canDrop">终端正在运行</param>
    /// <param name="autoDismiss">提示几秒后自动收起（selftest 不收，便于截图）</param>
    public TerminalDrop(Func<Task<string>> currentDir, Func<ICoreFiles?> files, Func<bool> canDrop, bool autoDismiss)
    {
        this.currentDir = currentDir;
        this.files = files;
        this.canDrop = canDrop;
        this.autoDismiss = autoDismiss;
    }

    /// <summary>给用户看的目录：Windows 的 /C:/Users/x 显示成 C:\Users\x</summary>
    public string DisplayDir
    {
        get
        {
            var d = Dir ?? "";
            if (d.Length < 3 || d[0] != '/' || d[2] != ':' || !(d[1] is >= 'A' and <= 'Z' or >= 'a' and <= 'z')) return d;
            var p = d.Substring(1).Replace('/', '\\');
            return p.Length == 2 ? p + "\\" : p;
        }
    }

    /// <summary>文件拖到终端上：能接就显示会传到哪。上一批还没处理完时不接新的</summary>
    public bool Hover(string[] list)
    {
        if (list.Length == 0 || State is TerminalDropState.Checking or TerminalDropState.Asking or TerminalDropState.Running || !canDrop() || files() == null) return false;
        if (State == TerminalDropState.Hovering && paths.SequenceEqual(list)) return true;
        var g = ++gen;
        paths = list;
        Names = list.Select(p => Path.GetFileName(p.TrimEnd('\\', '/')) is { Length: > 0 } n ? n : p).ToArray();
        Dir = null;
        Fraction = 0;
        State = TerminalDropState.Hovering;
        var task = dirTask = currentDir();
        Notify();
        Ui.Run(async () =>
        {
            string dir;
            // 问不到时松手后再说原因
            try { dir = await task; }
            catch { return; }
            if (g != gen || State != TerminalDropState.Hovering) return;
            Dir = dir;
            Notify();
        });
        return true;
    }

    public void HoverEnded()
    {
        if (State != TerminalDropState.Hovering) return;
        gen++;
        State = null;
        Notify();
    }

    /// <summary>松手：问到目录、没有同名的就直接传</summary>
    public bool Perform(string[] list)
    {
        if (!Hover(list) || dirTask is not { } task || files() is not { } client) return false;
        var g = gen;
        State = TerminalDropState.Checking;
        Notify();
        Ui.Run(async () =>
        {
            try
            {
                var dir = await task;
                if (g != gen) return;
                Dir = dir;
                var same = await client.Existing(dir, Names);
                if (g != gen) return;
                if (same.Length == 0) { Upload(false); return; }
                Same = same;
                State = TerminalDropState.Asking;
                Notify();
            }
            catch (Exception e)
            {
                if (g == gen) Finish(Fmt.Error(e));
            }
        });
        return true;
    }

    /// <summary>开始传。同名的：overwrite 时覆盖（文件夹合并），否则另起名字，两份都留</summary>
    public void Upload(bool overwrite)
    {
        if (Dir is not { } dir || files() is not { } client) return;
        var g = gen;
        State = TerminalDropState.Running;
        Notify();
        listener = new ClipTransferListener((done, total) =>
        {
            if (g != gen || State != TerminalDropState.Running) return;
            Fraction = total > 0 ? Math.Min(1, (double)done / total) : 0;
            Notify();
        }, error => { if (g == gen) Finish(error); });
        try { transfer = client.UploadInto(paths, dir, overwrite, listener); }
        catch (Exception e) { Finish(Fmt.Error(e)); }
    }

    /// <summary>取消或收起</summary>
    public void Cancel()
    {
        gen++;
        var t = transfer;
        transfer = null;
        listener = null;
        try { t?.Cancel(); } catch { }
        if (State == null) return;
        State = null;
        Notify();
    }

    private void Finish(string? error)
    {
        transfer = null;
        listener = null;
        Error = error ?? "";
        State = error == null ? TerminalDropState.Done : TerminalDropState.Failed;
        Notify();
        if (!autoDismiss) return;
        var g = gen;
        Ui.After(error == null ? 4000 : 8000, () => { if (g == gen) Cancel(); });
    }
}

internal static class TerminalDropView
{
    /// <summary>让终端区域接收从资源管理器拖进来的文件，并在上面显示提示</summary>
    public static void Attach(Grid area, TerminalDrop drop)
    {
        area.AllowDrop = true;
        area.Children.Add(new Region(() => drop.State == TerminalDropState.Hovering
            ? new Border { BorderBrush = Th.Accent, BorderThickness = new Thickness(2), CornerRadius = new CornerRadius(4), Margin = new Thickness(2), IsHitTestVisible = false }
            : null).On(drop));
        area.Children.Add(new Region(() => Pill(drop)).On(drop));
        void Over(DragEventArgs e)
        {
            var ok = (e.AllowedEffects & DragDropEffects.Copy) != 0 && e.Data.GetData(DataFormats.FileDrop) is string[] files && drop.Hover(files);
            e.Effects = ok ? DragDropEffects.Copy : DragDropEffects.None;
            e.Handled = true;
        }
        area.DragEnter += (_, e) => Over(e);
        area.DragOver += (_, e) => Over(e);
        area.DragLeave += (_, e) =>
        {
            // 在里面的几层控件之间移动时也会来 DragLeave：还在终端区域里就不算离开
            var p = e.GetPosition(area);
            if (p.X > 0 && p.Y > 0 && p.X < area.ActualWidth && p.Y < area.ActualHeight) return;
            drop.HoverEnded();
        };
        area.Drop += (_, e) =>
        {
            if (e.Data.GetData(DataFormats.FileDrop) is string[] files) drop.Perform(files);
            drop.HoverEnded();
            e.Handled = true;
        };
    }

    /// <summary>会传到哪 → 同名怎么办 → 进度（可取消）→ 完成 / 失败原因</summary>
    private static FrameworkElement? Pill(TerminalDrop d)
    {
        if (d.State is not { } state) return null;
        var running = state == TerminalDropState.Running;
        var n = d.Names.Length;
        var title = state switch
        {
            TerminalDropState.Hovering => d.Dir == null ? L.T("terminal.drop.hoverAny") : L.T("terminal.drop.hover", d.DisplayDir),
            TerminalDropState.Checking => L.T("terminal.drop.checking"),
            TerminalDropState.Asking => d.Same.Length == 1 ? L.T("terminal.drop.existsOne", d.DisplayDir, d.Same[0]) : L.T("terminal.drop.existsMany", d.DisplayDir, d.Same.Length),
            TerminalDropState.Running => n == 1 ? L.T("terminal.drop.runningOne", d.Names[0], d.DisplayDir) : L.T("terminal.drop.runningMany", n, d.DisplayDir),
            TerminalDropState.Done => n == 1 ? L.T("terminal.drop.doneOne", d.Names[0], d.DisplayDir) : L.T("terminal.drop.doneMany", n, d.DisplayDir),
            _ => L.T("terminal.drop.failed", d.Error),
        };
        FrameworkElement icon = state switch
        {
            TerminalDropState.Checking => K.Spinner(16),
            TerminalDropState.Asking => K.Icon("copy", 16, Th.Warning),
            TerminalDropState.Done => K.Icon("checkCircle", 16, Th.Success),
            TerminalDropState.Failed => K.Icon("warning", 16, Th.Danger),
            _ => K.Icon("upload", 16, Th.Accent),
        };
        var text = K.Text(title, 13, Th.Text, running ? null : FontWeights.Medium, wrap: !running);
        UIElement body;
        if (running)
        {
            text.TextTrimming = TextTrimming.CharacterEllipsis;
            const double barWidth = 290;
            var bar = new Grid { Width = barWidth, Height = 4, HorizontalAlignment = HorizontalAlignment.Left };
            bar.Children.Add(new Border { CornerRadius = new CornerRadius(2), Background = Th.Hover2 });
            bar.Children.Add(new Border { CornerRadius = new CornerRadius(2), Background = Th.Accent, HorizontalAlignment = HorizontalAlignment.Left, Width = Math.Max(4, barWidth * d.Fraction) });
            body = K.Col(6, K.Row(8, K.Grow(text), K.Text(d.Percent + "%", 12.5, Th.Secondary, FontWeights.Medium, mono: true)), bar);
        }
        else
        {
            text.MaxWidth = state == TerminalDropState.Asking ? 300 : 470;
            body = text;
        }
        var items = new List<UIElement?> { icon, running ? K.Grow(body) : body };
        if (state == TerminalDropState.Asking)
        {
            items.Add(K.SecondaryButton(L.T("terminal.drop.keepBoth"), () => d.Upload(false)));
            items.Add(K.SecondaryButton(L.T("terminal.drop.overwrite"), () => d.Upload(true)));
        }
        if (state != TerminalDropState.Hovering)
        {
            var close = K.IconButton("close", L.T(state is TerminalDropState.Done or TerminalDropState.Failed ? "common.close" : "common.cancel"), d.Cancel, size: 10, w: 22, h: 22);
            close.CornerRadius = new CornerRadius(11);
            close.Normal = Th.Hover2;
            close.UpdateLook();
            items.Add(close);
        }
        return new Border
        {
            Background = Th.Elevated, BorderBrush = Th.Border, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10),
            Padding = new Thickness(12, 9, state == TerminalDropState.Hovering ? 14 : 9, 9), Margin = new Thickness(16, 12, 16, 0),
            HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Top,
            Width = running ? 390 : double.NaN, MaxWidth = 560, IsHitTestVisible = state != TerminalDropState.Hovering,
            Effect = new System.Windows.Media.Effects.DropShadowEffect { BlurRadius = 16, ShadowDepth = 3, Direction = 270, Opacity = 0.28 },
            Child = K.Row(10, items),
        };
    }
}
