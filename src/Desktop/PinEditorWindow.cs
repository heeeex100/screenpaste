using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Dodo.Core;
using static Dodo.Desktop.EditorTools;

namespace Dodo.Desktop;

internal sealed class PinEditorWindow : Window
{
    private readonly EditorDocument document;
    private readonly EditorTools tools;
    private readonly EditorViewport view = new();
    private readonly Image picture = new() { Stretch = Stretch.Fill };
    private readonly DrawingLayer annotations, overlay;
    private readonly List<Point> points = new();
    private readonly TextBlock status = DesktopStyle.Label("", 12, DesktopStyle.Muted);
    private readonly Button undo, redo;
    private readonly Button save, copyButton;
    private EditorMark? exported;
    private PixelImage? displayed;
    private EditorMark? preview;
    private Point? textAnchor;
    private EditorTool Selected => tools.Selected;

    internal PinEditorWindow(PixelImage source, Action<PixelImage> copy, Action<PixelImage>? pin)
    {
        Title = "Capin · 编辑图片";
        DesktopStyle.Dialog(this);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        var work = SystemParameters.WorkArea;
        Width = Math.Min(980, work.Width);
        Height = Math.Min(680, work.Height);
        MinWidth = Math.Min(560, Width);
        MinHeight = Math.Min(420, Height);
        document = new EditorDocument(source);
        annotations = new DrawingLayer(document.DrawAnnotations);
        overlay = new DrawingLayer(DrawPreview);
        tools = new EditorTools(Select);
        var shell = new DockPanel { Background = DesktopStyle.Glass };
        Content = shell;
        var header = new DockPanel { Margin = new Thickness(15, 10, 15, 5) };
        DockPanel.SetDock(header, Dock.Top);
        shell.Children.Add(header);
        var history = new StackPanel { Orientation = Orientation.Horizontal };
        DockPanel.SetDock(history, Dock.Right);
        header.Children.Add(history);
        header.Children.Add(tools.Bar);
        undo = MakeButton("撤销", "Undo", () => History(false), "M10 3L3 10L10 17 M4 10H14Q21 10 21 17V20");
        redo = MakeButton("重做", "Redo", () => History(true), "M14 3L21 10L14 17 M20 10H10Q3 10 3 17V20");
        undo.ToolTip = "撤销   Ctrl+Z";
        redo.ToolTip = "重做   Ctrl+Y";
        history.Children.Add(undo);
        history.Children.Add(redo);
        DockPanel.SetDock(tools.Properties, Dock.Top);
        shell.Children.Add(tools.Properties);
        tools.StyleChanged += UpdateText;
        tools.Caption.TextChanged += (_, _) => UpdateText();

        var footer = new DockPanel { Margin = new Thickness(12, 10, 14, 12) };
        DockPanel.SetDock(footer, Dock.Bottom);
        shell.Children.Add(footer);
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        DockPanel.SetDock(actions, Dock.Right);
        footer.Children.Add(actions);
        save = MakeButton("另存为", "Save", () => Export(image => DesktopSelection.SaveImage(this, image), "已保存 PNG"));
        save.ToolTip = "另存为 PNG   Ctrl+S";
        actions.Children.Add(save);
        if (pin != null)
        {
            var duplicate = MakeButton("钉住副本", "Pin", () => Export(image => { pin(image); return true; }, "已钉住副本"));
            DesktopStyle.SetActionMode(duplicate, false);
            duplicate.Margin = new Thickness(6,0,8,0);
            actions.Children.Add(duplicate);
        }
        copyButton = MakeButton("复制", "Copy", () => Export(image => { copy(image); return true; }, "已复制编辑结果"),
            "M9 8H21V21H9Z M5 15H3V3H15V5", true);
        copyButton.ToolTip = "复制编辑结果   Ctrl+C";
        actions.Children.Add(copyButton);

        var zoom = new StackPanel { Orientation = Orientation.Horizontal };
        footer.Children.Add(zoom);
        var minus = MakeButton("−", "ZoomOut", () => view.ZoomBy(.8));
        var plus = MakeButton("+", "ZoomIn", () => view.ZoomBy(1.25));
        minus.FontSize = plus.FontSize = 18;
        minus.ToolTip = "缩小   Ctrl+滚轮";
        plus.ToolTip = "放大   Ctrl+滚轮";
        var actual = MakeButton("100%", "Actual", () => view.SetView(1));
        actual.Width = 70;
        actual.ToolTip = "点击按原尺寸查看   Ctrl+1";
        var fit = MakeButton("适应", "Fit", () => view.SetView(null));
        fit.ToolTip = "适应窗口   Ctrl+0";
        zoom.Children.Add(minus);
        zoom.Children.Add(actual);
        zoom.Children.Add(plus);
        zoom.Children.Add(fit);
        view.ViewChanged += () =>
        {
            actual.Content = view.Ratio < .1 ? $"{view.Ratio * 100:0.0}%" : $"{view.Ratio * 100:0}%";
            AutomationProperties.SetName(actual, $"缩放 {actual.Content}，点击查看原尺寸");
            DesktopStyle.SetNavigationSelection(fit, view.Fitting);
            RenderOptions.SetBitmapScalingMode(picture, view.Ratio >= 2 || Math.Abs(view.Ratio - 1) < .001
                ? BitmapScalingMode.NearestNeighbor : BitmapScalingMode.HighQuality);
            overlay.InvalidateVisual();
        };
        status.VerticalAlignment = VerticalAlignment.Center;
        status.HorizontalAlignment = HorizontalAlignment.Center;
        status.TextWrapping = TextWrapping.NoWrap;
        status.TextTrimming = TextTrimming.CharacterEllipsis;
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(status, "EditStatus");
        footer.Children.Add(status);
        var surface = view.Canvas;
        surface.Children.Add(picture);
        surface.Children.Add(annotations);
        surface.Children.Add(overlay);
        shell.Children.Add(new Border { Background = DesktopStyle.Pale, BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(1), CornerRadius = DesktopStyle.ControlRadius,
            Padding = new Thickness(8), Margin = new Thickness(16,0,16,0), Child = view });

        SizeChanged += (_, _) => Adapt();
        surface.MouseLeftButtonDown += Start;
        surface.MouseMove += MoveStroke;
        surface.MouseLeftButtonUp += Finish;
        surface.LostMouseCapture += (_, _) => { if (points.Count > 0) CancelStroke(); };
        PreviewKeyDown += EditorKey;
        Closing += (_, e) =>
        {
            if ((document.CanUndo && !ReferenceEquals(exported, document.LastMark) || tools.Caption.Text.Trim().Length != 0)
                && MessageBox.Show(this, "放弃尚未导出的编辑？原贴图会保留。", "Capin",
                    MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel) != MessageBoxResult.OK)
                e.Cancel = true;
        };
        Refresh();
        Select(EditorTool.Rectangle);
    }

    private void Adapt()
    {
        bool compact = ActualWidth < 810;
        tools.SetCompact(compact);
        foreach (var button in new[] { undo, redo })
            ((StackPanel)button.Content).Children[1].Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Export(Func<PixelImage, bool> output, string message)
    {
        if (points.Count > 0 || !CommitText()) return;
        try
        {
            if (!output(document.Flatten())) return;
            exported = document.LastMark;
            status.Text = message;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ExternalException or InvalidOperationException)
        { status.Text = "操作失败，请重试"; }
    }

    private void Refresh()
    {
        var image = document.PreviewBase();
        if (!ReferenceEquals(displayed, image))
        {
            picture.Source = DesktopStyle.BitmapFor(image);
            view.SetImageSize(image.Width, image.Height);
            displayed = image;
        }
        annotations.InvalidateVisual();
        undo.IsEnabled = document.CanUndo;
        redo.IsEnabled = document.CanRedo;
        Dimensions();
    }

    private void Dimensions() => status.Text = $"{view.Canvas.Width} × {view.Canvas.Height} px";

    private void History(bool forward)
    {
        if (points.Count > 0) return;
        if (textAnchor != null || tools.Caption.Text.Length > 0) { CancelText(); return; }
        if (forward) document.Redo(); else document.Undo();
        Refresh();
    }

    private void Select(EditorTool tool)
    {
        if (points.Count > 0) return;
        if (Selected == EditorTool.Text && textAnchor == null && !string.IsNullOrWhiteSpace(tools.Caption.Text))
        {
            if (tool != EditorTool.Text) status.Text = "请放置文字或按 Esc 取消";
            tools.Caption.Focus();
            return;
        }
        if (!CommitText()) return;
        tools.Select(tool);
        Adapt();
        Dimensions();
        view.Canvas.Cursor = tool == EditorTool.Text ? Cursors.IBeam : Cursors.Cross;
        if (tool == EditorTool.Text) tools.Caption.Focus();
    }

    private void UpdateText()
    {
        if (textAnchor is not Point anchor) return;
        preview = new EditorMark(EditorTool.Text, [anchor], tools.Ink, tools.Stroke, tools.Caption.Text);
        overlay.InvalidateVisual();
    }

    private void CancelText()
    {
        textAnchor = null;
        tools.Caption.Clear();
        preview = null;
        overlay.InvalidateVisual();
        Dimensions();
    }

    private bool CommitText()
    {
        if (Selected != EditorTool.Text) return true;
        if (!string.IsNullOrWhiteSpace(tools.Caption.Text))
        {
            if (textAnchor == null) { status.Text = "请点击图片放置文字"; return false; }
            UpdateText();
            document.Add(preview!);
            Refresh();
        }
        CancelText();
        return true;
    }

    private Point Pixel(MouseEventArgs e)
    {
        var p = e.GetPosition(view.Canvas);
        var bounded = new Point(Math.Clamp(Math.Round(p.X), 0, view.Canvas.Width), Math.Clamp(Math.Round(p.Y), 0, view.Canvas.Height));
        if (points.Count == 0 || !Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)) return bounded;
        return Constrain(Selected, points[0], bounded);
    }

    internal static Point Constrain(EditorTool tool, Point origin, Point end)
    {
        Vector v = end - origin;
        if (tool == EditorTool.Arrow)
        {
            if (Math.Abs(v.X) < Math.Abs(v.Y) * .4142) return new Point(origin.X, end.Y);
            if (Math.Abs(v.Y) < Math.Abs(v.X) * .4142) return new Point(end.X, origin.Y);
        }
        if (tool is not (EditorTool.Arrow or EditorTool.Rectangle or EditorTool.Crop)) return end;
        double side = Math.Min(Math.Abs(v.X), Math.Abs(v.Y));
        return origin + new Vector(Math.Sign(v.X) * side, Math.Sign(v.Y) * side);
    }

    private void Start(object sender, MouseButtonEventArgs e)
    {
        if (points.Count != 0) return;
        e.Handled = true;
        var p = Pixel(e);
        if (Selected == EditorTool.Text)
        {
            bool typedFirst = textAnchor == null && !string.IsNullOrWhiteSpace(tools.Caption.Text);
            textAnchor = p;
            if (typedFirst) { CommitText(); view.Canvas.Focus(); }
            else { UpdateText(); tools.Caption.Focus(); status.Text = "Enter 确认 · Esc 取消"; }
            return;
        }
        view.Canvas.Focus();
        if (!view.Canvas.CaptureMouse()) return;
        points.Add(p);
        ShowStroke();
    }

    private void ShowStroke()
    {
        overlay.InvalidateVisual();
        if (Selected == EditorTool.Pen) return;
        preview = new EditorMark(Selected, points.ToArray(), tools.Ink, tools.Stroke);
        if (Selected == EditorTool.Crop) status.Text = $"{preview.Bounds.Width} × {preview.Bounds.Height} px";
    }

    private void MoveStroke(object sender, MouseEventArgs e)
    {
        if (points.Count == 0) return;
        var p = Pixel(e);
        if (p == points[^1]) return;
        if (points.Count == 1 || Selected == EditorTool.Pen) points.Add(p);
        else points[^1] = p;
        ShowStroke();
    }

    private void Finish(object sender, MouseButtonEventArgs e)
    {
        if (points.Count == 0) return;
        MoveStroke(sender, e);
        var mark = Selected == EditorTool.Pen
            ? new EditorMark(EditorTool.Pen, points.ToArray(), tools.Ink, tools.Stroke)
            : preview!;
        CancelStroke();
        if (!mark.HasPixels) return;
        document.Add(mark);
        Refresh();
    }

    private void CancelStroke()
    {
        points.Clear();
        preview = null;
        overlay.InvalidateVisual();
        view.Canvas.ReleaseMouseCapture();
        Dimensions();
    }

    private void EditorKey(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            if (e.IsRepeat) return;
            if (points.Count > 0) CancelStroke();
            else if (view.IsMouseCaptured) view.ReleaseMouseCapture();
            else if (textAnchor != null || tools.Caption.Text.Length > 0) CancelText();
            else Close();
            return;
        }
        if (Selected == EditorTool.Text && e.Key == Key.Enter && (tools.Caption.IsKeyboardFocusWithin || textAnchor != null))
        {
            e.Handled = true;
            if (CommitText()) view.Canvas.Focus();
            return;
        }
        if (e.Key == Key.Space && !tools.Caption.IsKeyboardFocusWithin && view.IsMouseOver &&
            (view.ScrollableWidth > 0 || view.ScrollableHeight > 0))
        {
            e.Handled = true;
            return;
        }
        if (Keyboard.Modifiers != ModifierKeys.Control || points.Count > 0) return;
        if (tools.Caption.IsKeyboardFocusWithin && e.Key is (Key.Z or Key.Y or Key.C) && tools.Caption.Text.Length > 0) return;
        switch (e.Key)
        {
            case Key.Z: if (undo.IsEnabled) History(false); break;
            case Key.Y: if (redo.IsEnabled) History(true); break;
            case Key.C: if (!e.IsRepeat) copyButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); break;
            case Key.S: if (!e.IsRepeat) save.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); break;
            case Key.D0: view.SetView(null); break;
            case Key.D1: view.SetView(1); break;
            default: return;
        }
        e.Handled = true;
    }

    private void DrawPreview(DrawingContext dc)
    {
        if (points.Count > 0 && Selected == EditorTool.Pen)
        {
            EditorMark.DrawStroke(dc, points, tools.Ink, tools.Stroke);
            return;
        }
        if (preview == null) return;
        double line = 1.5 / Math.Max(.001, view.Canvas.LayoutTransform.Value.M11);
        if (preview.Tool == EditorTool.Text && preview.Text.Length == 0)
        {
            var at = preview.Points[0];
            dc.DrawLine(new Pen(DesktopStyle.Accent, line), at, at + new Vector(0, 11 + tools.Stroke * 4));
            return;
        }
        if (preview.Tool != EditorTool.Crop) { preview.Draw(dc); return; }
        var mask = new CombinedGeometry(GeometryCombineMode.Exclude,
            new RectangleGeometry(new Rect(overlay.RenderSize)), new RectangleGeometry(preview.Bounds));
        dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(125, 5, 20, 40)), null, mask);
        dc.DrawRectangle(null, new Pen(DesktopStyle.Accent, line), preview.Bounds);
    }

    private sealed class DrawingLayer(Action<DrawingContext> draw) : FrameworkElement
    {
        protected override void OnRender(DrawingContext dc) => draw(dc);
    }
}
