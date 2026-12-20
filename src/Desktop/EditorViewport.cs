using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Dodo.Desktop;

// The drawing surface always uses image pixels. Only the scrollable view is scaled.
internal sealed class EditorViewport : ScrollViewer
{
    internal Grid Canvas { get; } = new()
    {
        Focusable = true, ClipToBounds = true, Background = Brushes.Transparent,
        Cursor = Cursors.Cross, HorizontalAlignment = HorizontalAlignment.Center,
        VerticalAlignment = VerticalAlignment.Center, UseLayoutRounding = false
    };
    private readonly ScaleTransform scale = new();
    private double? zoom;
    private bool firstLayout = true;
    private Point? panStart;
    private Vector startOffset;
    private double Dpi => VisualTreeHelper.GetDpi(this).DpiScaleX;
    private double FitRatio => Math.Min(8, Math.Min(Math.Max(1, ActualWidth - 2) / Canvas.Width,
        Math.Max(1, ActualHeight - 2) / Canvas.Height) * Dpi);
    internal double Ratio => zoom ?? FitRatio;
    internal bool Fitting => zoom == null;
    internal event Action? ViewChanged;

    internal EditorViewport()
    {
        AutomationProperties.SetAutomationId(this, "EditViewport");
        AutomationProperties.SetAutomationId(Canvas, "EditCanvas");
        Content = Canvas;
        Canvas.LayoutTransform = scale;
        Padding = new Thickness(0);
        BorderThickness = new Thickness(0);
        Background = Brushes.Transparent;
        CanContentScroll = false;
        Focusable = false;
        SizeChanged += (_, _) => ApplyScale();
        Loaded += (_, _) => ApplyScale();
        PreviewMouseWheel += (_, e) =>
        {
            if (Mouse.Captured != null) { e.Handled = true; return; }
            if (!Keyboard.Modifiers.HasFlag(ModifierKeys.Control)) return;
            ZoomBy(e.Delta > 0 ? 1.25 : .8, e.GetPosition(this));
            e.Handled = true;
        };
        PreviewMouseDown += (_, e) =>
        {
            if (Mouse.Captured != null || (ScrollableWidth <= 0 && ScrollableHeight <= 0)) return;
            if (e.ChangedButton != MouseButton.Middle &&
                (e.ChangedButton != MouseButton.Left || !Keyboard.IsKeyDown(Key.Space))) return;
            if (!CaptureMouse()) return;
            panStart = e.GetPosition(this);
            startOffset = new Vector(HorizontalOffset, VerticalOffset);
            Cursor = Cursors.Hand;
            e.Handled = true;
        };
        MouseMove += (_, e) =>
        {
            if (panStart is not Point start) return;
            Vector offset = startOffset - (e.GetPosition(this) - start);
            ScrollToHorizontalOffset(offset.X);
            ScrollToVerticalOffset(offset.Y);
            e.Handled = true;
        };
        MouseUp += (_, e) =>
        {
            if (!IsMouseCaptured) return;
            ReleaseMouseCapture();
            e.Handled = true;
        };
        LostMouseCapture += (_, _) => { panStart = null; Cursor = null; };
    }

    internal void SetImageSize(int width, int height)
    {
        if (Canvas.Width == width && Canvas.Height == height) return;
        Canvas.Width = width;
        Canvas.Height = height;
        SetView(null);
    }

    internal void SetView(double? ratio)
    {
        zoom = ratio;
        ApplyScale();
        ScrollToHome();
    }

    internal void ZoomBy(double factor, Point? position = null)
    {
        var focus = position ?? new Point(ViewportWidth / 2, ViewportHeight / 2);
        var pixel = TranslatePoint(focus, Canvas);
        var next = Math.Clamp(Ratio * factor, Math.Min(FitRatio, 1), 8);
        if (next <= FitRatio && FitRatio <= 1) { SetView(null); return; }
        zoom = next;
        ApplyScale();
        UpdateLayout();
        ScrollToHorizontalOffset(pixel.X * scale.ScaleX - focus.X);
        ScrollToVerticalOffset(pixel.Y * scale.ScaleY - focus.Y);
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        ApplyScale();
    }

    private void ApplyScale()
    {
        if (double.IsNaN(Canvas.Width) || ActualWidth < 1 || ActualHeight < 1) return;
        // Start very long captures at a readable width instead of a narrow overview.
        if (firstLayout)
        {
            firstLayout = false;
            if (Canvas.Height >= 3 * Canvas.Width && FitRatio < .5)
                zoom = Math.Min(2, Math.Max(1, ActualWidth - SystemParameters.VerticalScrollBarWidth - 2) * Dpi / Canvas.Width);
        }
        var bars = Fitting ? ScrollBarVisibility.Disabled : ScrollBarVisibility.Auto;
        HorizontalScrollBarVisibility = VerticalScrollBarVisibility = bars;
        scale.ScaleX = scale.ScaleY = Ratio / Dpi;
        ViewChanged?.Invoke();
    }
}
