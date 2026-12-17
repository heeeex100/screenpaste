using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;
using Dodo.Core;

namespace Dodo.Windows;

public readonly record struct DesktopWindowTarget(IntPtr Handle, PixelRect Bounds, int X, int Y);

public static partial class DesktopCapture
{
    private static readonly IntPtr PerMonitorAwareV2 = new(-4);
    private const uint CaptureRasterOperation = 0x40CC0020; // CAPTUREBLT | SRCCOPY
    private const uint KeepZOrderAndActivation = 0x0014; // SWP_NOACTIVATE | SWP_NOZORDER
    private const uint TransitionsForceDisabled = 3; // DWMWA_TRANSITIONS_FORCEDISABLED
    private const uint ExtendedFrameBounds = 9; // DWMWA_EXTENDED_FRAME_BOUNDS
    private const uint Cloaked = 14; // DWMWA_CLOAKED
    private const int ExtendedStyle = -20; // GWL_EXSTYLE
    private const int MousePassThroughStyles = 0x00080000 | 0x00000020; // WS_EX_LAYERED | WS_EX_TRANSPARENT

    public static PixelRect? WindowBoundsAtCursor() => WindowTargetAtCursor()?.Bounds;

    public static DesktopWindowTarget? WindowTargetAtCursor()
    {
        IntPtr previousDpi = EnterPhysicalCoordinates();
        try
        {
            if (!GetPhysicalCursorPos(out NativePoint cursor))
                return null;

            IntPtr desktop = GetDesktopWindow();
            IntPtr shell = GetShellWindow();
            uint currentProcess = (uint)Environment.ProcessId;
            var className = new StringBuilder(64);
            DesktopWindowTarget? result = null;
            EnumWindows((window, _) =>
            {
                if (window == desktop || window == shell || !IsWindowVisible(window) || IsIconic(window))
                    return true;
                if (GetWindowThreadProcessId(window, out uint process) == 0 || process == currentProcess)
                    return true;
                if ((GetWindowLong(window, ExtendedStyle) & MousePassThroughStyles) == MousePassThroughStyles)
                    return true;
                if (DwmGetWindowAttribute(window, Cloaked, out uint cloaked, sizeof(uint)) >= 0 && cloaked != 0)
                    return true;
                if (DwmGetWindowAttribute(window, ExtendedFrameBounds, out NativeRect bounds,
                        Marshal.SizeOf<NativeRect>()) < 0 || bounds.Right <= bounds.Left || bounds.Bottom <= bounds.Top)
                {
                    if (!GetWindowRect(window, out bounds))
                        return true;
                }

                if (cursor.X < bounds.Left || cursor.X >= bounds.Right ||
                    cursor.Y < bounds.Top || cursor.Y >= bounds.Bottom)
                    return true;

                className.Clear();
                if (GetClassName(window, className, className.Capacity) > 0 &&
                    className.ToString() is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd")
                    return true;

                long width = (long)bounds.Right - bounds.Left;
                long height = (long)bounds.Bottom - bounds.Top;
                if (width > int.MaxValue || height > int.MaxValue)
                    return true;

                result = new DesktopWindowTarget(window, new PixelRect(bounds.Left, bounds.Top, (int)width, (int)height),
                    cursor.X, cursor.Y);
                return false;
            }, IntPtr.Zero);
            return result;
        }
        finally
        {
            SetThreadDpiAwarenessContext(previousDpi);
        }
    }

    public static IReadOnlyList<MonitorFrame> Capture()
    {
        IntPtr previousDpi = EnterPhysicalCoordinates();
        try
        {
            var bounds = new List<NativeRect>();
            // Enumerate first so native callbacks never have to propagate capture errors.
            MonitorEnumProc collect = (IntPtr monitor, IntPtr dc, ref NativeRect rect, IntPtr data) =>
            {
                if (rect.Right > rect.Left && rect.Bottom > rect.Top)
                    bounds.Add(rect);
                return true;
            };
            if (!EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, collect, IntPtr.Zero))
                throw NativeError(nameof(EnumDisplayMonitors));
            if (bounds.Count == 0)
                throw new InvalidOperationException("No desktop displays are available to capture.");

            IntPtr screen = GetDC(IntPtr.Zero);
            if (screen == IntPtr.Zero)
                throw NativeError(nameof(GetDC));

            try
            {
                var frames = new List<MonitorFrame>(bounds.Count);
                foreach (NativeRect rect in bounds)
                    frames.Add(CaptureMonitor(screen, rect));
                return frames.AsReadOnly();
            }
            finally
            {
                ReleaseDC(IntPtr.Zero, screen);
            }
        }
        finally
        {
            SetThreadDpiAwarenessContext(previousDpi);
        }
    }

    public static PixelImage CaptureArea(PixelRect area)
    {
        var dpi = EnterPhysicalCoordinates();
        var screen = GetDC(IntPtr.Zero);
        try
        {
            if (screen == IntPtr.Zero) throw NativeError(nameof(GetDC));
            return CaptureMonitor(screen, new NativeRect
            {
                Left = area.X, Top = area.Y, Right = area.Right, Bottom = area.Bottom
            }).Image;
        }
        finally
        {
            if (screen != IntPtr.Zero) ReleaseDC(IntPtr.Zero, screen);
            SetThreadDpiAwarenessContext(dpi);
        }
    }

    public static void PlaceWindow(IntPtr hwnd, MonitorFrame frame)
    {
        IntPtr previousDpi = EnterPhysicalCoordinates();
        try
        {
            if (!SetWindowPos(hwnd, IntPtr.Zero, frame.X, frame.Y,
                frame.Image.Width, frame.Image.Height, KeepZOrderAndActivation))
                throw NativeError(nameof(SetWindowPos));
        }
        finally
        {
            SetThreadDpiAwarenessContext(previousDpi);
        }
    }

    public static void FlushComposition()
    {
        // The first present can already be queued when a window disappears.
        Marshal.ThrowExceptionForHR(DwmFlush());
        Marshal.ThrowExceptionForHR(DwmFlush());
    }

    public static void SetTransitionsDisabled(IntPtr window, bool disabled)
    {
        if (window == IntPtr.Zero) return;
        int value = disabled ? 1 : 0;
        _ = DwmSetWindowAttribute(window, TransitionsForceDisabled, in value, sizeof(int));
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, uint attribute, in int value, int size);

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(IntPtr window, uint attribute, out uint value, int size);

    [DllImport("dwmapi.dll")]
    private static extern int DwmGetWindowAttribute(IntPtr window, uint attribute, out NativeRect value, int size);

    private static MonitorFrame CaptureMonitor(IntPtr screen, NativeRect rect)
    {
        int width = checked(rect.Right - rect.Left);
        int height = checked(rect.Bottom - rect.Top);
        int byteCount = checked(width * height * 4);
        IntPtr memory = CreateCompatibleDC(screen);
        if (memory == IntPtr.Zero)
            throw NativeError(nameof(CreateCompatibleDC));

        IntPtr bitmap = IntPtr.Zero;
        IntPtr originalBitmap = IntPtr.Zero;
        try
        {
            var info = new BitmapInfoHeader
            {
                Size = (uint)Marshal.SizeOf<BitmapInfoHeader>(),
                Width = width,
                Height = -height, // Top-down rows match PixelImage.
                Planes = 1,
                BitCount = 32
            };
            bitmap = CreateDIBSection(screen, in info, 0, out IntPtr bits, IntPtr.Zero, 0);
            if (bitmap == IntPtr.Zero || bits == IntPtr.Zero)
                throw NativeError(nameof(CreateDIBSection));

            originalBitmap = SelectObject(memory, bitmap);
            if (originalBitmap == IntPtr.Zero)
                throw NativeError(nameof(SelectObject));
            if (!BitBlt(memory, 0, 0, width, height, screen, rect.Left, rect.Top, CaptureRasterOperation))
                throw NativeError(nameof(BitBlt));
            if (!GdiFlush())
                throw NativeError(nameof(GdiFlush));

            byte[] pixels = new byte[byteCount];
            Marshal.Copy(bits, pixels, 0, pixels.Length);
            // BI_RGB leaves the fourth byte unspecified. Desktop pixels are opaque.
            for (int i = 3; i < pixels.Length; i += 4)
                pixels[i] = byte.MaxValue;

            return new MonitorFrame(rect.Left, rect.Top, new PixelImage(width, height, pixels));
        }
        finally
        {
            if (originalBitmap != IntPtr.Zero)
                SelectObject(memory, originalBitmap);
            DeleteDC(memory);
            if (bitmap != IntPtr.Zero)
                DeleteObject(bitmap);
        }
    }

    private static IntPtr EnterPhysicalCoordinates()
    {
        IntPtr previous = SetThreadDpiAwarenessContext(PerMonitorAwareV2);
        return previous != IntPtr.Zero ? previous : throw NativeError(nameof(SetThreadDpiAwarenessContext));
    }

    private static Win32Exception NativeError(string api)
    {
        int error = Marshal.GetLastPInvokeError();
        return new Win32Exception(error, $"Desktop capture: {api} failed (Win32 error {error}).");
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect
    {
        public int Left, Top, Right, Bottom;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X, Y;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private delegate bool WindowEnumProc(IntPtr window, IntPtr data);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumWindows(WindowEnumProc callback, IntPtr data);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW", ExactSpelling = true)]
    private static extern int GetWindowLong(IntPtr window, int index);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetPhysicalCursorPos(out NativePoint cursor);

    [DllImport("user32.dll")]
    private static extern IntPtr GetDesktopWindow();

    [DllImport("user32.dll")]
    private static extern IntPtr GetShellWindow();

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern int GetClassName(IntPtr window, StringBuilder className, int maxCount);

    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsWindowVisible(IntPtr window);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool IsIconic(IntPtr window);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr window, out NativeRect bounds);

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfoHeader
    {
        public uint Size;
        public int Width, Height;
        public ushort Planes, BitCount;
        public uint Compression, SizeImage;
        public int XPixelsPerMeter, YPixelsPerMeter;
        public uint ColorsUsed, ColorsImportant;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, ref NativeRect rect, IntPtr data);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc callback, IntPtr data);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr GetDC(IntPtr hwnd);

    [DllImport("user32.dll")]
    private static extern int ReleaseDC(IntPtr hwnd, IntPtr dc);

    [DllImport("user32.dll", SetLastError = true)]
    private static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    [DllImport("user32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowPos(IntPtr hwnd, IntPtr after, int x, int y, int width, int height, uint flags);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr CreateCompatibleDC(IntPtr dc);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr CreateDIBSection(
        IntPtr dc, in BitmapInfoHeader header, uint usage, out IntPtr bits, IntPtr section, uint offset);

    [DllImport("gdi32.dll", SetLastError = true)]
    private static extern IntPtr SelectObject(IntPtr dc, IntPtr handle);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteDC(IntPtr dc);

    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(IntPtr handle);

    [DllImport("gdi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool BitBlt(
        IntPtr destination, int x, int y, int width, int height,
        IntPtr source, int sourceX, int sourceY, uint rasterOperation);

    [DllImport("gdi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GdiFlush();

    [DllImport("dwmapi.dll")]
    private static extern int DwmFlush();
}
