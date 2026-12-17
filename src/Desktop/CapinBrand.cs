using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Dodo.Desktop;

internal static class CapinBrand
{
    internal const string Name = "Capin";
    private const int BorderColorAttribute = 34;
    private const int CaptionColorAttribute = 35;
    private const int TextColorAttribute = 36;
    private const int SystemBackdropType = 38;
    private const int DesktopAcrylic = 3;

    internal static void SetWindowIcon(Window window)
    {
        using var stream = OpenIcon();
        var icon = new IconBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
        window.Icon = icon.Frames[0];
    }

    internal static System.Drawing.Icon CreateTrayIcon()
    {
        using var stream = OpenIcon();
        using var icon = new System.Drawing.Icon(stream, System.Windows.Forms.SystemInformation.SmallIconSize);
        return (System.Drawing.Icon)icon.Clone();
    }

    private static Stream OpenIcon() => typeof(CapinBrand).Assembly.GetManifestResourceStream("Capin.ico")
        ?? throw new InvalidOperationException("The Capin icon resource is missing.");

    internal static void TintCaption(Window window)
    {
        if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000) || SystemParameters.HighContrast)
            return;

        window.SourceInitialized += (_, _) =>
        {
            var handle = new WindowInteropHelper(window).Handle;
            if (OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22621) &&
                window.Background == DesktopStyle.Glass && !window.AllowsTransparency &&
                HwndSource.FromHwnd(handle)?.CompositionTarget is { } target)
            {
                var backdrop = DesktopAcrylic;
                var margins = new Margins(-1, -1, -1, -1);
                if (DwmSetWindowAttribute(handle, SystemBackdropType, ref backdrop, sizeof(int)) == 0 &&
                    DwmExtendFrameIntoClientArea(handle, ref margins) == 0)
                {
                    // Only dialog chrome may reveal the system backdrop. Pin pixels stay opaque.
                    target.BackgroundColor = Colors.Transparent;
                    var tint = DesktopStyle.Glass.Clone();
                    tint.Opacity = 0.84;
                    window.Background = tint;
                }
            }
            SetCaptionColor(handle, BorderColorAttribute, DesktopStyle.GlassEdge);
            SetCaptionColor(handle, CaptionColorAttribute, DesktopStyle.Caption);
            SetCaptionColor(handle, TextColorAttribute, DesktopStyle.Ink);
        };
    }

    private static void SetCaptionColor(IntPtr handle, int attribute, SolidColorBrush brush)
    {
        if (SystemParameters.HighContrast) return;
        var color = brush.Color;
        int colorRef = color.R | color.G << 8 | color.B << 16;
        _ = DwmSetWindowAttribute(handle, attribute, ref colorRef, sizeof(int));
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct Margins(int Left, int Right, int Top, int Bottom);

    [DllImport("dwmapi.dll")]
    private static extern int DwmExtendFrameIntoClientArea(IntPtr window, ref Margins margins);

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr window, int attribute, ref int value, int size);
}
