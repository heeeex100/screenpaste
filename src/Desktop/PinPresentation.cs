using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;

namespace Dodo.Desktop;

internal sealed class PinPresentation(IntPtr owner) : IDisposable
{
    private const int Popup = unchecked((int)0x80000000);
    private const int TransparentToolWindow = 0x080000A0; // NOACTIVATE | TOOLWINDOW | TRANSPARENT
    private const uint ShowWithoutActivation = 0x0054; // SHOWWINDOW | NOACTIVATE | NOZORDER
    private const int Difference = 4;

    private HwndSource? companion;
    private Border? mirror;
    private Int32Rect screenArea;
    private Int32Rect hole;
    private int ownerWidth;
    private int ownerHeight;
    private bool updating;

    internal bool Update(FrameworkElement image, double opacity)
    {
        if (updating) return true;
        updating = true;
        try
        {
            if (!GetWindowRect(owner, out var bounds)) return false;
            var origin = image.PointToScreen(new Point());
            var far = image.PointToScreen(new Point(image.ActualWidth, image.ActualHeight));
            int left = (int)Math.Round(origin.X);
            int top = (int)Math.Round(origin.Y);
            int right = (int)Math.Round(far.X);
            int bottom = (int)Math.Round(far.Y);
            int visibleLeft = Math.Max(left, bounds.Left);
            int visibleTop = Math.Max(top, bounds.Top);
            int visibleWidth = Math.Min(right, bounds.Right) - visibleLeft;
            int visibleHeight = Math.Min(bottom, bounds.Bottom) - visibleTop;
            if (visibleWidth <= 0 || visibleHeight <= 0)
            {
                return Reset();
            }
            var visible = new Int32Rect(visibleLeft, visibleTop, visibleWidth, visibleHeight);

            if (companion is null)
            {
                // Per-pixel opacity creates a layered HWND. WS_EX_TRANSPARENT then skips this
                // entire HWND during system hit testing, including across process boundaries.
                companion = new HwndSource(new HwndSourceParameters("Capin pin image")
                {
                    ParentWindow = owner,
                    WindowStyle = Popup,
                    ExtendedWindowStyle = TransparentToolWindow,
                    UsesPerPixelOpacity = true,
                    PositionX = visible.X,
                    PositionY = visible.Y,
                    Width = visible.Width,
                    Height = visible.Height
                });
                mirror = new Border();
                companion.RootVisual = mirror;
            }

            var brush = (VisualBrush?)mirror!.Background;
            var viewbox = new Rect((double)(visible.X - left) / (right - left),
                (double)(visible.Y - top) / (bottom - top),
                (double)visible.Width / (right - left), (double)visible.Height / (bottom - top));
            if (brush is null)
            {
                brush = new VisualBrush(image) { Viewbox = viewbox };
                mirror.Background = brush;
            }
            else if (brush.Viewbox != viewbox)
            {
                brush.Viewbox = viewbox;
            }
            mirror.Opacity = opacity;

            if (screenArea != visible)
            {
                if (!SetWindowPos(companion.Handle, IntPtr.Zero, visible.X, visible.Y, visible.Width,
                        visible.Height, ShowWithoutActivation)) return false;
                screenArea = visible;
            }

            var nextHole = new Int32Rect(visible.X - bounds.Left, visible.Y - bounds.Top,
                visible.Width, visible.Height);
            int width = bounds.Right - bounds.Left;
            int height = bounds.Bottom - bounds.Top;
            if (nextHole == hole && width == ownerWidth && height == ownerHeight) return true;
            if (!CutImageRegion(nextHole, width, height)) return false;
            hole = nextHole;
            ownerWidth = width;
            ownerHeight = height;
            return true;
        }
        catch (Win32Exception)
        {
            return false;
        }
        catch (InvalidOperationException)
        {
            return false;
        }
        finally
        {
            updating = false;
        }
    }

    private bool CutImageRegion(Int32Rect area, int width, int height)
    {
        var frame = CreateRectRgn(0, 0, width, height);
        var image = CreateRectRgn(area.X, area.Y, area.X + area.Width, area.Y + area.Height);
        try
        {
            if (frame == IntPtr.Zero || image == IntPtr.Zero ||
                CombineRgn(frame, frame, image, Difference) == 0 ||
                SetWindowRgn(owner, frame, true) == 0) return false;

            // Win32 owns the region after a successful SetWindowRgn.
            frame = IntPtr.Zero;
            return true;
        }
        finally
        {
            if (frame != IntPtr.Zero) DeleteObject(frame);
            if (image != IntPtr.Zero) DeleteObject(image);
        }
    }

    internal bool Reset()
    {
        if (hole != default && SetWindowRgn(owner, IntPtr.Zero, true) == 0) return false;
        hole = default;
        ReleaseCompanion();
        return true;
    }

    private void ReleaseCompanion()
    {
        if (mirror is not null) mirror.Background = null;
        companion?.Dispose();
        companion = null;
        mirror = null;
        screenArea = default;
    }

    public void Dispose() => ReleaseCompanion();

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect { internal int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr handle, out NativeRect bounds);

    [DllImport("user32.dll")]
    private static extern int SetWindowRgn(IntPtr handle, IntPtr region, [MarshalAs(UnmanagedType.Bool)] bool redraw);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowPos(IntPtr handle, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("gdi32.dll")]
    private static extern IntPtr CreateRectRgn(int left, int top, int right, int bottom);

    [DllImport("gdi32.dll")]
    private static extern int CombineRgn(IntPtr destination, IntPtr first, IntPtr second, int mode);

    [DllImport("gdi32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool DeleteObject(IntPtr handle);
}
