using System;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using Dodo.Core;

namespace Dodo.Desktop;

internal sealed class PinImageTextSelection : FrameworkElement
{
    private const double WordHitTolerance = 5;
    private static readonly Brush SelectionFill = new SolidColorBrush(Color.FromArgb(104, 69, 147, 248));
    private readonly Image image;
    private readonly int pixelWidth;
    private readonly int pixelHeight;
    private string text = string.Empty;
    private RecognizedTextSpan[] spans = [];
    private int anchor = -1;
    private int end = -1;
    private int nearDragOrigin = -1;
    private Point lastDragScreenPoint;
    private Point? regionOrigin;
    private Rect region = Rect.Empty;
    private RecognizedTextLayout? local;
    private CancellationTokenSource? pending;
    internal bool IsSelectingRegion => !region.IsEmpty;
    internal Func<PixelRect, CancellationToken, Task<RecognizedTextLayout>>? ReadRegion;
    internal Action<string>? Notify;
    private ScrollViewer? viewport;
    private readonly Action<object, MouseButtonEventArgs> dragPin;

    internal PinImageTextSelection(Image image, int pixelWidth, int pixelHeight, Action<object, MouseButtonEventArgs> dragPin)
    {
        this.image = image;
        this.pixelWidth = pixelWidth;
        this.pixelHeight = pixelHeight;
        this.dragPin = dragPin;
        IsHitTestVisible = false;
        image.Focusable = true;
        KeyboardNavigation.SetIsTabStop(image, false);
        image.MouseEnter += (_, e) => UpdateCursor(HitTestWord(e.GetPosition(image)));
        image.MouseLeftButtonDown += BeginSelection;
        image.MouseMove += (_, e) =>
        {
            var point = e.GetPosition(image);
            UpdateCursor(HitTestWord(point));
            if (!image.IsMouseCaptured || e.LeftButton != MouseButtonState.Pressed) return;
            if (regionOrigin is { } origin)
            {
                region = ClipRegion(origin, point);
                InvalidateVisual();
                return;
            }
            ExtendSelection(point);
        };
        image.MouseLeftButtonUp += (_, e) =>
        {
            if (!image.IsMouseCaptured) return;
            var point = e.GetPosition(image);
            if (regionOrigin is { } origin)
            {
                regionOrigin = null;
                region = ClipRegion(origin, point);
                image.ReleaseMouseCapture();
                e.Handled = true;
                _ = RecognizeRegionAsync();
                return;
            }
            ExtendSelection(point);
            image.ReleaseMouseCapture();
            e.Handled = true;
        };
        image.LostKeyboardFocus += (_, _) => ClearSelection();
        image.LostMouseCapture += (_, _) => { if (regionOrigin.HasValue) ClearSelection(); };
        image.Unloaded += (_, _) => ClearSelection();
    }

    internal void BeginRecognition()
    {
        ClearSelection();
        SetLayout(new RecognizedTextLayout(string.Empty, []));
    }

    internal void SetLayout(RecognizedTextLayout layout)
    {
        // Full-frame OCR can finish during a manual region request.
        text = layout.Text;
        spans = layout.Spans
            .Where(span => span.Start >= 0 && span.Length > 0 && span.Start <= text.Length - span.Length &&
                span.Width > 0 && span.Height > 0)
            .OrderBy(span => span.Start)
            .ToArray();
        if (image.IsMouseOver) UpdateCursor(HitTestWord(Mouse.GetPosition(image)));
    }

    internal void EnableViewportSelection(ScrollViewer viewport)
    {
        this.viewport = viewport;
        viewport.Background = Brushes.Transparent;
        viewport.MouseLeftButtonDown += (_, e) =>
        {
            if (ScrollPresenter() is { } presenter &&
                new Rect(presenter.RenderSize).Contains(e.GetPosition(presenter)))
            {
                BeginSelection(viewport, e);
            }
        };
    }

    internal bool ClearSelection()
    {
        var hadSelection = anchor >= 0 || image.IsMouseCaptured || regionOrigin.HasValue || !region.IsEmpty;
        regionOrigin = null;
        region = Rect.Empty;
        local = null;
        var request = pending;
        pending = null;
        request?.Cancel();
        if (!hadSelection) return false;
        anchor = end = -1;
        if (image.IsMouseCaptured) image.ReleaseMouseCapture();
        InvalidateVisual();
        return true;
    }

    internal bool HasSelectableText => spans.Length > 0;

    internal string? GetFocusedSelection() => image.IsKeyboardFocused ? CurrentSelection() : null;

    internal string? CurrentSelection()
    {
        if (local is not null) return local.Text.Trim();
        if (anchor < 0 || spans.Length == 0) return null;
        var first = spans[Math.Min(anchor, end)];
        var last = spans[Math.Max(anchor, end)];
        return text[first.Start..(last.Start + last.Length)];
    }

    protected override void OnRender(DrawingContext drawingContext)
    {
        base.OnRender(drawingContext);
        var fill = SystemParameters.HighContrast ? null : SelectionFill;
        var outline = SystemParameters.HighContrast ? new Pen(SystemColors.HighlightBrush, 2) : null;
        if (!region.IsEmpty)
        {
            if (local is null)
                drawingContext.DrawRectangle(fill, new Pen(SystemColors.HighlightBrush, 1), region);
            else foreach (var span in local.Spans)
                drawingContext.DrawRectangle(fill, outline, WordBounds(span));
            return;
        }
        if (anchor < 0) return;
        for (var index = Math.Min(anchor, end); index <= Math.Max(anchor, end); index++)
        {
            drawingContext.DrawRectangle(fill, outline, WordBounds(spans[index]));
        }
    }

    private void BeginSelection(object sender, MouseButtonEventArgs e)
    {
        var point = e.GetPosition(image);
        if (Keyboard.Modifiers == ModifierKeys.Shift && ReadRegion is not null)
        {
            e.Handled = true;
            ClearSelection();
            image.Focus();
            if (image.CaptureMouse()) regionOrigin = point;
            return;
        }
        if (HitTestWord(point) < 0)
        {
            ClearSelection();
            dragPin(sender, e);
            return;
        }
        ClearSelection();

        if (!image.CaptureMouse()) return;
        image.Focus();
        StartSelection(point);
        e.Handled = true;
    }

    private Rect ClipRegion(Point origin, Point point) =>
        Rect.Intersect(new Rect(origin, point), Rect.Intersect(ViewportBounds(), new Rect(image.RenderSize)));

    private async Task RecognizeRegionAsync()
    {
        if (region.Width < 2 || region.Height < 2 || ReadRegion is null)
        {
            ClearSelection();
            return;
        }
        var sx = pixelWidth / image.ActualWidth;
        var sy = pixelHeight / image.ActualHeight;
        var x = (int)Math.Floor(region.Left * sx);
        var y = (int)Math.Floor(region.Top * sy);
        var crop = new PixelRect(x, y, Math.Min(pixelWidth, (int)Math.Ceiling(region.Right * sx)) - x,
            Math.Min(pixelHeight, (int)Math.Ceiling(region.Bottom * sy)) - y);
        using var request = new CancellationTokenSource();
        pending = request;
        InvalidateVisual();
        try
        {
            var result = await ReadRegion(crop, request.Token);
            if (request.IsCancellationRequested) return;
            if (string.IsNullOrWhiteSpace(result.Text))
            {
                ClearSelection();
                Notify?.Invoke("未识别到文字，按 Shift 重新框选");
                return;
            }
            var mapped = result.Spans.Select(s => s with { X = x + s.X, Y = y + s.Y }).ToArray();
            local = new(result.Text, mapped.Length > 0 ? mapped :
                [new RecognizedTextSpan(0, result.Text.Length, x, y, crop.Width, crop.Height)]);
            Notify?.Invoke("已选中 · Ctrl+C 复制");
        }
        catch (Exception) when (!request.IsCancellationRequested)
        {
            ClearSelection();
            Notify?.Invoke("局部识别失败，请重试");
        }
        catch (Exception) when (request.IsCancellationRequested) { }
        finally
        {
            if (pending == request) pending = null;
            InvalidateVisual();
        }
    }

    private void StartSelection(Point point)
    {
        lastDragScreenPoint = image.PointToScreen(point);
        nearDragOrigin = HitTestWord(point);
        var word = FindWord(point, exact: true, ViewportBounds());
        if (word >= 0)
        {
            anchor = end = word;
            InvalidateVisual();
        }
    }

    private int HitTestWord(Point point) => FindWord(point, exact: false, ViewportBounds());

    private int FindWord(Point point, bool exact, Rect viewportBounds)
    {
        if (!viewportBounds.Contains(point)) return -1;
        var nearest = -1;
        var nearestDistanceSquared = WordHitTolerance * WordHitTolerance;
        for (var index = 0; index < spans.Length; index++)
        {
            var bounds = VisibleWordBounds(index, viewportBounds);
            if (bounds.IsEmpty) continue;
            if (bounds.Contains(point)) return index;
            if (exact) continue;
            var dx = Math.Max(0, Math.Max(bounds.Left - point.X, point.X - bounds.Right));
            var dy = Math.Max(0, Math.Max(bounds.Top - point.Y, point.Y - bounds.Bottom));
            var distanceSquared = dx * dx + dy * dy;
            if (distanceSquared < nearestDistanceSquared)
            {
                nearest = index;
                nearestDistanceSquared = distanceSquared;
            }
        }
        return nearest;
    }

    private void ExtendSelection(Point point)
    {
        var screenPoint = image.PointToScreen(point);
        if (lastDragScreenPoint == screenPoint) return;
        var start = image.PointFromScreen(lastDragScreenPoint);
        lastDragScreenPoint = screenPoint;

        var viewportBounds = ViewportBounds();
        var first = -1;
        var last = -1;
        var firstEntry = double.PositiveInfinity;
        var lastEntry = double.NegativeInfinity;
        var swept = -1;
        var sweptDistance = WordHitTolerance;
        var movement = point - start;
        for (var index = 0; index < spans.Length; index++)
        {
            var bounds = VisibleWordBounds(index, viewportBounds);
            if (bounds.IsEmpty) continue;
            double entry = 0;
            double exit = 1;
            if (!IntersectAxis(start.X, movement.X, bounds.Left, bounds.Right, ref entry, ref exit) ||
                !IntersectAxis(start.Y, movement.Y, bounds.Top, bounds.Bottom, ref entry, ref exit))
            {
                if (anchor < 0 && movement.X != 0 && Math.Abs(movement.X) >= Math.Abs(movement.Y))
                {
                    var middle = (bounds.Left + bounds.Right) / 2;
                    var crossing = (middle - start.X) / movement.X;
                    if (crossing >= 0 && crossing <= 1)
                    {
                        var crossingPoint = new Point(middle, start.Y + crossing * movement.Y);
                        var distance = Math.Max(bounds.Top - crossingPoint.Y, crossingPoint.Y - bounds.Bottom);
                        if (distance >= 0 && distance < sweptDistance && viewportBounds.Contains(crossingPoint))
                        {
                            swept = index;
                            sweptDistance = distance;
                        }
                    }
                }
                continue;
            }

            if (entry < firstEntry)
            {
                firstEntry = entry;
                first = index;
            }
            if (entry > lastEntry)
            {
                lastEntry = entry;
                last = index;
            }
        }

        if (anchor < 0)
        {
            if (first < 0)
            {
                if (swept < 0) return;
                anchor = end = swept;
                InvalidateVisual();
                return;
            }
            anchor = nearDragOrigin >= 0 && !VisibleWordBounds(nearDragOrigin, viewportBounds).IsEmpty
                ? nearDragOrigin : first;
        }
        var nearby = FindWord(point, exact: false, viewportBounds);
        if (nearby >= 0) last = nearby;
        if (last < 0 || end == last) return;
        end = last;
        InvalidateVisual();
    }

    private static bool IntersectAxis(double start, double movement, double min, double max,
        ref double entry, ref double exit)
    {
        if (movement == 0) return start >= min && start <= max;
        var atMin = (min - start) / movement;
        var atMax = (max - start) / movement;
        entry = Math.Max(entry, Math.Min(atMin, atMax));
        exit = Math.Min(exit, Math.Max(atMin, atMax));
        return entry <= exit;
    }

    private void UpdateCursor(int word) => image.Cursor = regionOrigin.HasValue || Keyboard.Modifiers == ModifierKeys.Shift
        ? Cursors.Cross : word >= 0 ? Cursors.IBeam : Cursors.Arrow;

    private ScrollContentPresenter? ScrollPresenter() =>
        viewport?.Template?.FindName("PART_ScrollContentPresenter", viewport) as ScrollContentPresenter;

    private Rect ViewportBounds()
    {
        if (ScrollPresenter() is not { } presenter) return new Rect(image.RenderSize);
        return presenter.TransformToVisual(image).TransformBounds(new Rect(presenter.RenderSize));
    }

    private Rect VisibleWordBounds(int index, Rect viewportBounds)
    {
        var bounds = Rect.Intersect(WordBounds(spans[index]), viewportBounds);
        return bounds.Width > 0 && bounds.Height > 0 ? bounds : Rect.Empty;
    }

    private Rect WordBounds(RecognizedTextSpan span)
    {
        var scaleX = image.ActualWidth / pixelWidth;
        var scaleY = image.ActualHeight / pixelHeight;
        return new Rect(span.X * scaleX, span.Y * scaleY, span.Width * scaleX, span.Height * scaleY);
    }
}
