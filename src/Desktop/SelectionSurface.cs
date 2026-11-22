#nullable enable

using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using Dodo.Core;

namespace Dodo.Desktop;

internal sealed class SelectionSurface : Canvas
{
    private readonly RectangleGeometry selectedArea = new();
    private readonly Path shade;
    private readonly Path border;
    private Point? dragStart;

    internal SelectionSurface(PixelImage frame)
    {
        Width = frame.Width;
        Height = frame.Height;
        Background = Brushes.Transparent;
        Focusable = true;
        Cursor = Cursors.Cross;
        ClipToBounds = true;
        AutomationProperties.SetAutomationId(this, "SelectionSurface");
        AutomationProperties.SetName(this, "截图框选区域");
        var image = new Image
        {
            Source = DesktopStyle.BitmapFor(frame),
            Width = Width,
            Height = Height,
            IsHitTestVisible = false
        };
        RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
        Children.Add(image);

        var fullFrame = new RectangleGeometry(new Rect(0, 0, Width, Height));
        fullFrame.Freeze();
        shade = new Path
        {
            Data = new CombinedGeometry(GeometryCombineMode.Exclude, fullFrame, selectedArea),
            Fill = new SolidColorBrush(Color.FromArgb(120, 23, 44, 38)),
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed
        };
        border = new Path
        {
            Data = selectedArea,
            Stroke = DesktopStyle.Accent,
            StrokeThickness = 2,
            IsHitTestVisible = false,
            Visibility = Visibility.Collapsed
        };
        Children.Add(shade);
        Children.Add(border);
    }

    internal event Action? SelectionStarted;
    internal event Action<Int32Rect>? SelectionCompleted;
    internal bool IsSelecting => dragStart.HasValue;

    internal void Clear()
    {
        dragStart = null;
        DrawSelection(Int32Rect.Empty);
        ReleaseMouseCapture();
    }

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonDown(e);
        Focus();
        if (CaptureMouse())
        {
            dragStart = ImagePoint(e);
            DrawSelection(Int32Rect.Empty);
            SelectionStarted?.Invoke();
            e.Handled = true;
        }
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (dragStart is { } start)
        {
            DrawSelection(SelectionBetween(start, ImagePoint(e)));
        }
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        base.OnMouseLeftButtonUp(e);
        if (dragStart is { } start)
        {
            var selection = SelectionBetween(start, ImagePoint(e));
            dragStart = null;
            ReleaseMouseCapture();
            DrawSelection(selection);
            SelectionCompleted?.Invoke(selection);
            e.Handled = true;
        }
    }

    protected override void OnLostMouseCapture(MouseEventArgs e)
    {
        base.OnLostMouseCapture(e);
        if (dragStart.HasValue)
        {
            dragStart = null;
            DrawSelection(Int32Rect.Empty);
            SelectionCompleted?.Invoke(Int32Rect.Empty);
        }
    }

    protected override AutomationPeer OnCreateAutomationPeer() => new SurfaceAutomationPeer(this);

    private Point ImagePoint(MouseEventArgs e)
    {
        var location = e.GetPosition(this);
        return new Point(
            Math.Clamp(Math.Round(location.X), 0, Width),
            Math.Clamp(Math.Round(location.Y), 0, Height));
    }

    private static Int32Rect SelectionBetween(Point start, Point end) => new(
        (int)Math.Min(start.X, end.X), (int)Math.Min(start.Y, end.Y),
        (int)Math.Abs(start.X - end.X), (int)Math.Abs(start.Y - end.Y));

    private void DrawSelection(Int32Rect selection)
    {
        var hasArea = selection.HasArea;
        if (hasArea)
        {
            selectedArea.Rect = new Rect(selection.X, selection.Y, selection.Width, selection.Height);
        }
        var visibility = hasArea ? Visibility.Visible : Visibility.Collapsed;
        shade.Visibility = visibility;
        border.Visibility = visibility;
    }

    private sealed class SurfaceAutomationPeer(SelectionSurface owner) : FrameworkElementAutomationPeer(owner)
    {
        protected override string GetClassNameCore() => nameof(SelectionSurface);
        protected override AutomationControlType GetAutomationControlTypeCore() => AutomationControlType.Pane;
    }
}
