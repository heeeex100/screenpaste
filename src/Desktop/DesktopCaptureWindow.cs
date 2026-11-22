using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Dodo.Core;
using Microsoft.Win32;

namespace Dodo.Desktop;

internal sealed class DesktopSelection(IReadOnlyList<MonitorFrame> frames, Action<IntPtr, MonitorFrame> placeWindow,
    string confirmText = "钉住")
{
    private readonly TaskCompletionSource<PixelImage?> completion = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly List<DesktopCaptureWindow> windows = new();
    private DesktopCaptureWindow? dragWindow;
    private DesktopCaptureWindow? magnifierWindow;
    private PhysicalPoint dragStart;
    private PixelRect area;
    private PixelRect dragArea;
    private (int X, int Y) resizeEdges;
    private bool movingArea;
    private EditorTool tool;
    private Color color = Colors.OrangeRed;
    private int lineWidth = 3;
    private EditorDocument? document;
    private BitmapSource? composite;
    private readonly List<Point> points = new();
    private bool ready;
    private bool finished;

    internal string ConfirmText => DefaultCopies ? "钉住" : confirmText;
    internal bool DefaultCopies => confirmText == "截图";
    internal EditorTool Tool => tool;
    internal bool CanUndo => document?.CanUndo == true;
    internal bool CanRedo => document?.CanRedo == true;
    internal Color MarkColor => color;
    internal int LineWidth => lineWidth;

    internal Task<PixelImage?> SelectAsync()
    {
        try
        {
            foreach (var frame in frames)
            {
                var window = new DesktopCaptureWindow(this, frame);
                windows.Add(window);
                var handle = new WindowInteropHelper(window).EnsureHandle();
                placeWindow(handle, frame);
                window.Show();
            }

            var active = GetCursorPos(out var cursor) ? WindowAt(cursor) : windows[0];
            active.UpdateSelection(default, showToolbar: true);
            ready = true;
            active.Activate();
            active.FocusSurface();
        }
        catch (Exception error)
        {
            Finish(null, error);
        }

        return completion.Task;
    }

    internal bool BeginDrag(DesktopCaptureWindow window)
    {
        if (!ready || finished || !GetCursorPos(out var cursor))
        {
            return false;
        }

        if (tool != EditorTool.Selection && !Inside(area, cursor)) return true;
        if (tool == EditorTool.Text)
        {
            var text = window.PromptForAnnotation();
            if (!string.IsNullOrWhiteSpace(text))
            {
                CommitMark(new EditorMark(tool, new[] { LocalPoint(cursor) }, color, lineWidth, text), window);
            }
            return true;
        }
        if (!window.CaptureSelectionMouse()) return false;

        dragStart = cursor;
        dragWindow = window;
        dragArea = area;
        if (tool == EditorTool.Selection)
        {
            resizeEdges = SelectionEdges(cursor);
            movingArea = Keyboard.Modifiers.HasFlag(ModifierKeys.Control) && Inside(area, cursor);
            Update(movingArea || resizeEdges != default ? area : default, null);
            ShowMagnifier(cursor);
        }
        else
        {
            points.Clear();
            points.Add(LocalPoint(cursor));
            Update(area, null, CurrentMark());
        }
        return true;
    }

    internal void MoveDrag(DesktopCaptureWindow window)
    {
        if (!ready || finished || !GetCursorPos(out var cursor)) return;
        if (dragWindow == window)
        {
            if (tool == EditorTool.Selection)
            {
                Update(DraggedArea(cursor), null);
                ShowMagnifier(cursor);
            }
            else
            {
                AddPoint(cursor);
                Update(area, null, CurrentMark());
            }
        }
        else if (tool == EditorTool.Selection && dragWindow is null && area.Width <= 0)
        {
            ShowMagnifier(cursor);
        }
    }

    internal bool EndDrag(DesktopCaptureWindow window)
    {
        if (dragWindow != window)
        {
            return false;
        }

        dragWindow = null;
        HideMagnifier();
        window.ReleaseSelectionMouse();
        if (GetCursorPos(out var cursor))
        {
            var active = WindowAt(cursor);
            if (tool == EditorTool.Selection)
            {
                var next = DraggedArea(cursor);
                if (!movingArea && resizeEdges == default)
                {
                    document = null;
                    composite = null;
                }
                else
                {
                    ChangeDocumentBounds(dragArea, next);
                }
                Update(next, active);
            }
            else
            {
                AddPoint(cursor);
                var mark = CurrentMark();
                if (mark.HasPixels) CommitMark(mark, active);
                else Update(area, active);
            }
        }
        else
        {
            Update(dragArea, window);
        }
        return true;
    }

    internal void LostCapture(DesktopCaptureWindow window)
    {
        if (dragWindow == window)
        {
            dragWindow = null;
            HideMagnifier();
            Update(dragArea, window);
        }
    }

    internal void SubmitDefault(DesktopCaptureWindow window)
    {
        if (DefaultCopies) Copy(window);
        else Confirm();
    }

    internal void Confirm()
    {
        if (finished || dragWindow is not null || area.Width <= 0 || area.Height <= 0)
        {
            return;
        }

        try
        {
            Finish(FinalImage());
        }
        catch (Exception error)
        {
            Finish(null, error);
        }
    }

    internal void ChooseTool(EditorTool next, DesktopCaptureWindow window)
    {
        if (dragWindow is not null) return;
        tool = next;
        HideMagnifier();
        window.FocusSurface();
        Update(area, window);
    }

    internal void ChooseColor(Color selected) => color = selected;
    internal void ChooseLineWidth(int selected) => lineWidth = selected;

    internal void Undo(DesktopCaptureWindow window, bool redo)
    {
        if (dragWindow is not null || document is null) return;
        if (redo) document.Redo();
        else document.Undo();
        RefreshComposite();
        Update(area, window);
    }

    internal void Nudge(DesktopCaptureWindow window, int dx, int dy)
    {
        if (dragWindow is not null || area.Width <= 0 || area.Height <= 0) return;
        var next = MoveWithinDesktop(area, dx, dy);
        if (next == area) return;
        ChangeDocumentBounds(area, next);
        Update(next, windows.Find(candidate => candidate.Contains(next.X, next.Y)) ?? window);
    }

    internal void Copy(DesktopCaptureWindow window) => Output(window, image =>
    {
        using var png = new MemoryStream();
        EditorDocument.WritePng(image, png);
        png.Position = 0;
        var data = new DataObject();
        data.SetImage(DesktopStyle.BitmapFor(image));
        data.SetData("PNG", png, autoConvert: false);
        Clipboard.SetDataObject(data, copy: true);
        return true;
    });

    internal void Save(DesktopCaptureWindow window) => Output(window, image =>
    {
        var dialog = new SaveFileDialog { Filter = "PNG 图像 (*.png)|*.png", DefaultExt = ".png", AddExtension = true };
        if (dialog.ShowDialog(window) != true) return false;
        using var file = new FileStream(dialog.FileName, FileMode.Create, FileAccess.Write);
        EditorDocument.WritePng(image, file);
        return true;
    });

    private void Output(DesktopCaptureWindow window, Func<PixelImage, bool> write)
    {
        if (finished || dragWindow is not null || area.Width <= 0 || area.Height <= 0) return;
        try
        {
            if (write(FinalImage())) Finish(null);
        }
        catch (Exception)
        {
            window.Report("无法导出截图，请重试。");
        }
    }

    private PixelImage FinalImage() => document?.Flatten() ?? DesktopRegion.Crop(frames, area);

    private PixelRect DraggedArea(PhysicalPoint cursor)
    {
        if (movingArea) return MoveWithinDesktop(dragArea, cursor.X - dragStart.X, cursor.Y - dragStart.Y);
        if (resizeEdges == default) return Between(dragStart, cursor);
        var left = resizeEdges.X < 0 ? Math.Min(cursor.X, dragArea.Right - 1) : dragArea.X;
        var top = resizeEdges.Y < 0 ? Math.Min(cursor.Y, dragArea.Bottom - 1) : dragArea.Y;
        var right = resizeEdges.X > 0 ? Math.Max(ExclusiveEndX(cursor), left + 1) : dragArea.Right;
        var bottom = resizeEdges.Y > 0 ? Math.Max(ExclusiveEndY(cursor), top + 1) : dragArea.Bottom;
        return new PixelRect(left, top, right - left, bottom - top);
    }

    private PixelRect MoveWithinDesktop(PixelRect rectangle, int dx, int dy)
    {
        var x = Math.Clamp(rectangle.X + dx, frames.Min(frame => frame.X), frames.Max(frame => frame.X + frame.Image.Width) - rectangle.Width);
        var y = Math.Clamp(rectangle.Y + dy, frames.Min(frame => frame.Y), frames.Max(frame => frame.Y + frame.Image.Height) - rectangle.Height);
        var shifted = rectangle with { X = x, Y = y };
        return frames.Any(frame => shifted.X < frame.X + frame.Image.Width && shifted.Right > frame.X &&
            shifted.Y < frame.Y + frame.Image.Height && shifted.Bottom > frame.Y) ? shifted : rectangle;
    }

    private (int X, int Y) SelectionEdges(PhysicalPoint cursor)
    {
        const int radius = 6;
        if (area.Width <= 0 || area.Height <= 0 || cursor.X < area.X - radius || cursor.X > area.Right + radius ||
            cursor.Y < area.Y - radius || cursor.Y > area.Bottom + radius) return default;
        var dx = Math.Abs(cursor.X - area.X) <= radius ? -1 : Math.Abs(cursor.X - area.Right) <= radius ? 1 : 0;
        var dy = Math.Abs(cursor.Y - area.Y) <= radius ? -1 : Math.Abs(cursor.Y - area.Bottom) <= radius ? 1 : 0;
        return (dx, dy);
    }

    private static bool Inside(PixelRect rectangle, PhysicalPoint p) => p.X >= rectangle.X && p.X < rectangle.Right &&
        p.Y >= rectangle.Y && p.Y < rectangle.Bottom;

    private Point LocalPoint(PhysicalPoint cursor) => new(Math.Clamp(cursor.X - area.X, 0, area.Width),
        Math.Clamp(cursor.Y - area.Y, 0, area.Height));

    private void AddPoint(PhysicalPoint cursor)
    {
        var point = LocalPoint(cursor);
        if (points[^1] == point) return;
        if (tool == EditorTool.Pen || points.Count == 1) points.Add(point);
        else points[^1] = point;
    }

    private EditorMark CurrentMark()
    {
        var local = points.ToArray();
        if (local.Length == 2 && tool is EditorTool.Redact or EditorTool.Mosaic)
        {
            var right = local[0].X > local[1].X ? 0 : 1;
            var bottom = local[0].Y > local[1].Y ? 0 : 1;
            if (local[0].X != local[1].X && local[right].X == area.Width - 1 &&
                !Covered(area.Right, area.Y + (int)local[right].Y)) local[right].X++;
            if (local[0].Y != local[1].Y && local[bottom].Y == area.Height - 1 &&
                !Covered(area.X + (int)local[bottom].X, area.Bottom)) local[bottom].Y++;
        }
        return new EditorMark(tool, local, tool == EditorTool.Redact ? Colors.Black : color, lineWidth);
    }

    private void CommitMark(EditorMark mark, DesktopCaptureWindow window)
    {
        document ??= new EditorDocument(DesktopRegion.Crop(frames, area));
        document.Add(mark);
        RefreshComposite();
        Update(area, window);
    }

    private void ChangeDocumentBounds(PixelRect previous, PixelRect next)
    {
        if (document is null || next == previous) return;
        document.ReplaceSource(DesktopRegion.Crop(frames, next), previous.X - next.X, previous.Y - next.Y);
        RefreshComposite();
    }

    private void RefreshComposite() => composite = CanUndo ? DesktopStyle.BitmapFor(document!.Flatten()) : null;

    internal void Cancel() => Finish(null);

    internal void ScheduleDisplayChange(Dispatcher dispatcher)
    {
        if (ready && !finished)
        {
            dispatcher.BeginInvoke(new Action(() => Finish(null, new InvalidOperationException("显示器布局已改变。"))));
        }
    }

    private DesktopCaptureWindow WindowAt(PhysicalPoint point) =>
        windows.Find(window => window.Contains(point.X, point.Y)) ?? windows[0];

    private void ShowMagnifier(PhysicalPoint point)
    {
        var target = WindowAt(point);
        if (magnifierWindow != target) magnifierWindow?.SetMagnifier(null);
        magnifierWindow = target;
        target.SetMagnifier(new Int32Rect(point.X, point.Y, 1, 1));
    }

    private void HideMagnifier()
    {
        magnifierWindow?.SetMagnifier(null);
        magnifierWindow = null;
    }

    private void Update(PixelRect next, DesktopCaptureWindow? toolbarWindow, EditorMark? preview = null)
    {
        area = next;
        foreach (var window in windows)
        {
            window.UpdateSelection(area, window == toolbarWindow, tool == EditorTool.Selection && dragWindow is not null ? null : composite, preview);
        }
    }

    private void Finish(PixelImage? image, Exception? error = null)
    {
        if (finished)
        {
            return;
        }

        finished = true;
        HideMagnifier();
        var captured = dragWindow;
        dragWindow = null;
        captured?.ReleaseSelectionMouse();
        foreach (var window in windows)
        {
            if (!window.IsClosed)
            {
                window.Close();
            }
        }
        windows.Clear();

        if (error is null)
        {
            completion.TrySetResult(image);
        }
        else
        {
            completion.TrySetException(error);
        }
    }

    private PixelRect Between(PhysicalPoint start, PhysicalPoint end)
    {
        if (start.X == end.X || start.Y == end.Y)
        {
            return default;
        }

        var left = Math.Min(start.X, end.X);
        var top = Math.Min(start.Y, end.Y);
        var right = start.X > end.X ? start : end;
        var bottom = start.Y > end.Y ? start : end;
        // The cursor stops on the last addressable pixel. Convert an exposed right or bottom edge to its exclusive bound.
        var endX = ExclusiveEndX(right);
        var endY = ExclusiveEndY(bottom);
        return new PixelRect(left, top, endX - left, endY - top);
    }

    private int ExclusiveEndX(PhysicalPoint p) => Covered(p.X, p.Y) && !Covered(p.X + 1, p.Y) ? p.X + 1 : p.X;
    private int ExclusiveEndY(PhysicalPoint p) => Covered(p.X, p.Y) && !Covered(p.X, p.Y + 1) ? p.Y + 1 : p.Y;

    private bool Covered(int x, int y) => windows.Exists(window => window.Contains(x, y));

    [StructLayout(LayoutKind.Sequential)]
    private struct PhysicalPoint
    {
        internal int X;
        internal int Y;
    }

    [DllImport("user32.dll", ExactSpelling = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetCursorPos(out PhysicalPoint point);
}

internal sealed class DesktopCaptureWindow : Window
{
    private readonly MonitorFrame frame;
    private readonly DesktopSelection selection;
    private readonly FrameSurface surface;
    private readonly Border toolbar;
    private readonly TextBlock status = DesktopStyle.Label("拖动框选桌面", 13, DesktopStyle.Ink, emphasized: true);
    private readonly Button pin;
    private readonly Button undo = DesktopStyle.Action("撤销", "DesktopEditorUndoButton");
    private readonly Button redo = DesktopStyle.Action("重做", "DesktopEditorRedoButton");
    private readonly Button copy;
    private readonly Button save = DesktopStyle.Action("保存", "DesktopEditorSaveButton");
    private readonly WrapPanel tools = new();
    private readonly List<(EditorTool Tool, Button Button)> toolButtons = new();
    private readonly ComboBox colorPicker = new();
    private readonly ComboBox widthPicker = new();
    private static readonly (string Name, Color Value)[] ColorsPalette =
    {
        ("朱红", Colors.OrangeRed), ("深绿", Colors.SeaGreen), ("亮蓝", Colors.DodgerBlue),
        ("黄色", Colors.Gold), ("黑色", Colors.Black), ("白色", Colors.White)
    };

    internal DesktopCaptureWindow(DesktopSelection selection, MonitorFrame frame)
    {
        this.selection = selection;
        this.frame = frame;
        pin = DesktopStyle.Action(selection.ConfirmText, "DesktopCaptureConfirmButton", primary: !selection.DefaultCopies);
        copy = DesktopStyle.Action("复制", "DesktopEditorCopyButton", primary: selection.DefaultCopies);
        Title = "多多翻译 · 桌面框选";
        FontFamily = DesktopStyle.Font;
        WindowStartupLocation = WindowStartupLocation.Manual;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        UseLayoutRounding = true;
        AutomationProperties.SetAutomationId(this, "DesktopCaptureWindow");

        surface = new FrameSurface(frame);
        surface.MouseLeftButtonDown += (_, e) => e.Handled = selection.BeginDrag(this);
        surface.MouseMove += (_, _) => selection.MoveDrag(this);
        surface.MouseLeftButtonUp += (_, e) => e.Handled = selection.EndDrag(this);
        surface.LostMouseCapture += (_, _) => selection.LostCapture(this);

        var contents = new Grid();
        contents.Children.Add(surface);
        var floating = new Canvas();
        toolbar = CreateToolbar();
        floating.Children.Add(toolbar);
        contents.Children.Add(floating);
        Content = contents;
        SizeChanged += (_, _) => PlaceToolbar();

        PreviewKeyDown += (_, e) =>
        {
            var control = Keyboard.Modifiers.HasFlag(ModifierKeys.Control);
            if (colorPicker.IsDropDownOpen || widthPicker.IsDropDownOpen) return;
            if (e.Key == Key.Escape)
            {
                e.Handled = true;
                selection.Cancel();
            }
            else if (e.Key == Key.Enter && Keyboard.FocusedElement is not (Button or ComboBox))
            {
                e.Handled = true;
                selection.SubmitDefault(this);
            }
            else if (e.Key is Key.Left or Key.Right or Key.Up or Key.Down && Keyboard.FocusedElement is not ComboBox)
            {
                e.Handled = true;
                var dx = e.Key == Key.Left ? -1 : e.Key == Key.Right ? 1 : 0;
                var dy = e.Key == Key.Up ? -1 : e.Key == Key.Down ? 1 : 0;
                selection.Nudge(this, dx, dy);
            }
            else if (control && e.Key is Key.Z or Key.Y or Key.C or Key.S)
            {
                e.Handled = true;
                switch (e.Key)
                {
                    case Key.Z: selection.Undo(this, Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)); break;
                    case Key.Y: selection.Undo(this, redo: true); break;
                    case Key.C: selection.Copy(this); break;
                    case Key.S: selection.Save(this); break;
                }
            }
        };
    }

    internal bool IsClosed { get; private set; }

    internal bool Contains(int x, int y) => x >= frame.X && x < frame.X + frame.Image.Width &&
        y >= frame.Y && y < frame.Y + frame.Image.Height;

    internal void FocusSurface() => surface.Focus();

    internal bool CaptureSelectionMouse()
    {
        FocusSurface();
        return surface.CaptureMouse();
    }

    internal void ReleaseSelectionMouse() => surface.ReleaseMouseCapture();

    internal void SetMagnifier(Int32Rect? location) => surface.SetMagnifier(location);

    internal void UpdateSelection(PixelRect area, bool showToolbar, BitmapSource? composite = null, EditorMark? preview = null)
    {
        var hasArea = area.Width > 0 && area.Height > 0;
        surface.Update(area, composite, preview, showToolbar && selection.Tool == EditorTool.Selection);
        pin.IsEnabled = copy.IsEnabled = save.IsEnabled = hasArea;
        undo.IsEnabled = selection.CanUndo;
        redo.IsEnabled = selection.CanRedo;
        status.Text = hasArea ? $"{area.Width} × {area.Height} 像素" : "拖动框选桌面";
        tools.Visibility = hasArea ? Visibility.Visible : Visibility.Collapsed;
        toolbar.Visibility = showToolbar ? Visibility.Visible : Visibility.Collapsed;
        if (showToolbar)
        {
            foreach (var (tool, button) in toolButtons)
            {
                button.Background = tool == selection.Tool ? DesktopStyle.Accent : DesktopStyle.Pale;
                button.Foreground = tool == selection.Tool ? DesktopStyle.White : DesktopStyle.Ink;
            }
            colorPicker.SelectedIndex = Array.FindIndex(ColorsPalette, entry => entry.Value == selection.MarkColor);
            widthPicker.SelectedItem = selection.LineWidth;
            PlaceToolbar();
        }
    }

    internal void Report(string message) => status.Text = message;

    internal string? PromptForAnnotation()
    {
        var input = new TextBox
        {
            MinWidth = 240, Padding = new Thickness(8), Margin = new Thickness(0, 0, 0, 12),
            Background = DesktopStyle.Surface, Foreground = DesktopStyle.Ink, BorderBrush = DesktopStyle.Line
        };
        AutomationProperties.SetAutomationId(input, "DesktopEditorTextInput");
        AutomationProperties.SetName(input, "标注文字");
        var confirm = DesktopStyle.Action("放置文字", "DesktopEditorTextConfirmButton", primary: true);
        confirm.IsDefault = true;
        var cancel = DesktopStyle.Action("取消", "DesktopEditorTextCancelButton");
        cancel.IsCancel = true;
        confirm.Margin = new Thickness(8, 0, 0, 0);
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        buttons.Children.Add(cancel);
        buttons.Children.Add(confirm);
        var panel = new StackPanel();
        panel.Children.Add(input);
        panel.Children.Add(buttons);
        var dialog = new Window
        {
            Owner = this, ShowInTaskbar = false, Topmost = true, Title = "添加文字", FontFamily = DesktopStyle.Font,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ResizeMode = ResizeMode.NoResize,
            SizeToContent = SizeToContent.WidthAndHeight, Background = DesktopStyle.Background,
            Content = DesktopStyle.Card(panel)
        };
        confirm.Click += (_, _) => dialog.DialogResult = true;
        dialog.Loaded += (_, _) => input.Focus();
        return dialog.ShowDialog() == true ? input.Text : null;
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        HwndSource.FromHwnd(new WindowInteropHelper(this).Handle)?.AddHook(DisplayMessages);
    }

    protected override void OnClosed(EventArgs e)
    {
        IsClosed = true;
        selection.Cancel();
        base.OnClosed(e);
    }

    private IntPtr DisplayMessages(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        const int displayChange = 0x007e;
        const int dpiChanged = 0x02e0;
        if (message == displayChange || message == dpiChanged)
        {
            selection.ScheduleDisplayChange(Dispatcher);
        }
        return IntPtr.Zero;
    }

    private Border CreateToolbar()
    {
        AddTool("选区", "Selection", EditorTool.Selection, "拖动边缘调整，Ctrl+拖动选区，方向键微调");
        AddTool("矩形", "Rectangle", EditorTool.Rectangle);
        AddTool("箭头", "Arrow", EditorTool.Arrow);
        AddTool("画笔", "Pen", EditorTool.Pen);
        AddTool("文字", "Text", EditorTool.Text);
        AddTool("遮挡", "Redact", EditorTool.Redact);
        AddTool("马赛克", "Mosaic", EditorTool.Mosaic);
        colorPicker.ItemsSource = Array.ConvertAll(ColorsPalette, entry => entry.Name);
        colorPicker.MinWidth = 68;
        colorPicker.Margin = new Thickness(4, 2, 2, 2);
        colorPicker.ToolTip = "标注颜色";
        AutomationProperties.SetAutomationId(colorPicker, "DesktopEditorColorInput");
        AutomationProperties.SetName(colorPicker, "标注颜色");
        colorPicker.SelectionChanged += (_, _) =>
        {
            if (colorPicker.SelectedIndex >= 0) selection.ChooseColor(ColorsPalette[colorPicker.SelectedIndex].Value);
        };
        tools.Children.Add(colorPicker);
        widthPicker.ItemsSource = new[] { 1, 3, 5, 8, 12 };
        widthPicker.MinWidth = 45;
        widthPicker.Margin = new Thickness(2);
        widthPicker.ToolTip = "线宽（像素）";
        AutomationProperties.SetAutomationId(widthPicker, "DesktopEditorLineWidthInput");
        AutomationProperties.SetName(widthPicker, "线宽（像素）");
        widthPicker.SelectionChanged += (_, _) =>
        {
            if (widthPicker.SelectedItem is int selected) selection.ChooseLineWidth(selected);
        };
        tools.Children.Add(widthPicker);
        undo.Click += (_, _) => selection.Undo(this, redo: false);
        redo.Click += (_, _) => selection.Undo(this, redo: true);
        undo.ToolTip = "撤销（Ctrl+Z）";
        redo.ToolTip = "重做（Ctrl+Y）";
        AddCompact(tools, undo);
        AddCompact(tools, redo);

        var controls = new WrapPanel();
        status.VerticalAlignment = VerticalAlignment.Center;
        status.Margin = new Thickness(4, 0, 8, 0);
        controls.Children.Add(status);
        pin.ToolTip = selection.DefaultCopies ? "钉住" : $"{selection.ConfirmText}（Enter）";
        pin.Click += (_, _) => selection.Confirm();
        copy.Click += (_, _) => selection.Copy(this);
        copy.ToolTip = selection.DefaultCopies ? "复制（Enter 或 Ctrl+C）" : "复制（Ctrl+C）";
        AddCompact(controls, selection.DefaultCopies ? copy : pin);
        AddCompact(controls, selection.DefaultCopies ? pin : copy);
        save.Click += (_, _) => selection.Save(this);
        save.ToolTip = "保存 PNG（Ctrl+S）";
        AddCompact(controls, save);
        var cancel = DesktopStyle.Action("取消", "DesktopCaptureCancelButton");
        cancel.ToolTip = "取消（Esc）";
        cancel.Click += (_, _) => selection.Cancel();
        AddCompact(controls, cancel);

        var rows = new StackPanel();
        rows.Children.Add(tools);
        rows.Children.Add(new Border
        {
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 1, 0, 0),
            Padding = new Thickness(0, 4, 0, 0),
            Margin = new Thickness(0, 4, 0, 0),
            Child = controls
        });
        var card = DesktopStyle.Card(rows);
        card.Padding = new Thickness(8);
        card.CornerRadius = new CornerRadius(12);
        card.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(card, "DesktopCaptureToolbar");
        return card;
    }

    private void AddTool(string label, string id, EditorTool tool, string? hint = null)
    {
        var button = DesktopStyle.Action(label, $"DesktopEditor{id}Button");
        button.ToolTip = hint ?? label;
        button.Click += (_, _) => selection.ChooseTool(tool, this);
        toolButtons.Add((tool, button));
        AddCompact(tools, button);
    }

    private static void AddCompact(Panel parent, Button button)
    {
        button.Margin = new Thickness(2);
        button.MinHeight = 28;
        button.Padding = new Thickness(8, 0, 8, 0);
        parent.Children.Add(button);
    }

    private void PlaceToolbar()
    {
        if (toolbar.Visibility != Visibility.Visible || ActualWidth <= 0 || ActualHeight <= 0)
        {
            return;
        }

        const double margin = 12;
        toolbar.MaxWidth = Math.Max(25, ActualWidth - 2 * margin);
        toolbar.Measure(new Size(toolbar.MaxWidth, double.PositiveInfinity));
        var width = toolbar.DesiredSize.Width;
        var height = toolbar.DesiredSize.Height;
        var maxLeft = Math.Max(0, ActualWidth - width - margin);
        var maxTop = Math.Max(0, ActualHeight - height - margin);
        var bounds = surface.LocalSelection;
        var left = bounds.IsEmpty ? maxLeft : Math.Clamp(bounds.Right - width, 0, maxLeft);
        var top = bounds.IsEmpty ? maxTop : bounds.Bottom + margin;
        if (top > maxTop)
        {
            top = bounds.Top - height - margin;
        }
        Canvas.SetLeft(toolbar, left);
        Canvas.SetTop(toolbar, Math.Clamp(top, 0, maxTop));
    }

    private sealed class FrameSurface : FrameworkElement
    {
        private static readonly Brush Shade = new SolidColorBrush(Color.FromArgb(130, 16, 30, 26));
        private static readonly Pen Edge = new(DesktopStyle.Brush(0x8FE9BC), 2);
        private readonly MonitorFrame frame;
        private readonly BitmapSource bitmap;
        private PixelRect area;
        private BitmapSource? composite;
        private EditorMark? preview;
        private bool showHandles;
        private Int32Rect? magnifier;

        internal FrameSurface(MonitorFrame frame)
        {
            this.frame = frame;
            bitmap = DesktopStyle.BitmapFor(frame.Image);
            RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.NearestNeighbor);
            Cursor = Cursors.Cross;
            Focusable = true;
            AutomationProperties.SetAutomationId(this, "DesktopCaptureSurface");
            AutomationProperties.SetName(this, "桌面截图框选区域");
        }

        internal void SetMagnifier(Int32Rect? location)
        {
            if (magnifier == location) return;
            magnifier = location;
            InvalidateVisual();
        }

        internal void Update(PixelRect next, BitmapSource? rendered, EditorMark? pending, bool handles)
        {
            area = next;
            composite = rendered;
            preview = pending;
            showHandles = handles;
            InvalidateVisual();
        }

        internal Rect LocalSelection
        {
            get
            {
                if (area.Width <= 0 || area.Height <= 0)
                {
                    return Rect.Empty;
                }

                var scaleX = ActualWidth / frame.Image.Width;
                var scaleY = ActualHeight / frame.Image.Height;
                return new Rect((area.X - frame.X) * scaleX, (area.Y - frame.Y) * scaleY,
                    area.Width * scaleX, area.Height * scaleY);
            }
        }

        protected override AutomationPeer OnCreateAutomationPeer() => new SurfacePeer(this);

        protected override void OnRender(DrawingContext context)
        {
            base.OnRender(context);
            var full = new Rect(RenderSize);
            var selected = LocalSelection;
            context.DrawImage(bitmap, full);
            if (selected.IsEmpty || !full.IntersectsWith(selected))
            {
                context.DrawRectangle(Shade, null, full);
                DrawMagnifier(context, full);
                return;
            }

            var frameBounds = new RectangleGeometry(full);
            context.PushClip(frameBounds);
            if (composite is not null) context.DrawImage(composite, selected);
            if (preview is not null)
            {
                context.PushClip(new RectangleGeometry(selected));
                context.PushTransform(new TranslateTransform(selected.Left, selected.Top));
                context.PushTransform(new ScaleTransform(selected.Width / area.Width, selected.Height / area.Height));
                preview.Draw(context);
                context.Pop();
                context.Pop();
                context.Pop();
            }
            context.DrawGeometry(Shade, null, new CombinedGeometry(GeometryCombineMode.Exclude,
                frameBounds, new RectangleGeometry(selected)));
            context.DrawRectangle(null, Edge, selected);
            if (showHandles)
            {
                var midX = (selected.Left + selected.Right) / 2;
                var midY = (selected.Top + selected.Bottom) / 2;
                foreach (var handle in new[] { selected.TopLeft, new Point(midX, selected.Top), selected.TopRight,
                    new Point(selected.Left, midY), new Point(selected.Right, midY), selected.BottomLeft,
                    new Point(midX, selected.Bottom), selected.BottomRight })
                {
                    if (full.Contains(handle)) context.DrawEllipse(Edge.Brush, null, handle, 3, 3);
                }
            }
            context.Pop();
            DrawMagnifier(context, full);
        }

        private void DrawMagnifier(DrawingContext drawing, Rect screen)
        {
            if (magnifier is not { } p || screen.Width < 150 || screen.Height < 150) return;
            var localX = Math.Clamp(p.X - frame.X, 0, frame.Image.Width - 1);
            var localY = Math.Clamp(p.Y - frame.Y, 0, frame.Image.Height - 1);
            var x = Math.Max(0, localX - 7);
            var y = Math.Max(0, localY - 7);
            var width = Math.Min(15, frame.Image.Width - x);
            var height = Math.Min(15, frame.Image.Height - y);
            var sample = new CroppedBitmap(bitmap, new Int32Rect(x, y, width, height));

            const double cell = 6;
            const double padding = 7;
            const double offset = 23;
            var panelWidth = 104d;
            var panelHeight = 118d;
            var pointerX = localX * screen.Width / frame.Image.Width;
            var pointerY = localY * screen.Height / frame.Image.Height;
            var left = pointerX + panelWidth + offset < screen.Width ? pointerX + offset : pointerX - panelWidth - offset;
            var top = pointerY + panelHeight + offset < screen.Height ? pointerY + offset : pointerY - panelHeight - offset;
            left = Math.Clamp(left, 0, screen.Width - panelWidth);
            top = Math.Clamp(top, 0, screen.Height - panelHeight);

            drawing.DrawRoundedRectangle(DesktopStyle.Banner, null, new Rect(left, top, panelWidth, panelHeight), 7, 7);
            var sampleLeft = left + padding;
            var sampleTop = top + padding;
            drawing.DrawImage(sample, new Rect(sampleLeft, sampleTop, width * cell, height * cell));
            var center = new Rect(sampleLeft + (localX - x) * cell, sampleTop + (localY - y) * cell, cell, cell);
            drawing.DrawRectangle(null, new Pen(Brushes.Black, 2), center);
            drawing.DrawRectangle(null, new Pen(Brushes.White, 1), center);
            var label = new FormattedText($"{p.X}, {p.Y}", CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
                new Typeface(DesktopStyle.Font, FontStyles.Normal, FontWeights.Normal, FontStretches.Normal), 11,
                DesktopStyle.White, VisualTreeHelper.GetDpi(this).PixelsPerDip);
            drawing.DrawText(label, new Point(sampleLeft, top + 99));
        }

        private sealed class SurfacePeer(FrameSurface owner) : FrameworkElementAutomationPeer(owner)
        {
            protected override string GetClassNameCore() => nameof(FrameSurface);
            protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Pane;
        }
    }
}
