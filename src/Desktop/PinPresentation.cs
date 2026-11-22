using System;
using System.Runtime.InteropServices;

namespace Dodo.Desktop;

internal static class PinPresentation
{
    private const int ExtendedStyle = -20;
    private const int Transparent = 0x00000020;
    private const int NoActivate = 0x08000000;

    internal static void Apply(IntPtr handle, bool clickThrough)
    {
        if (handle == IntPtr.Zero) return;
        var existing = GetWindowLongW(handle, ExtendedStyle);
        var desired = existing & ~(Transparent | NoActivate);
        if (clickThrough) desired |= Transparent | NoActivate;
        if (existing != desired) SetWindowLongW(handle, ExtendedStyle, desired);
    }

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern int GetWindowLongW(IntPtr handle, int index);

    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern int SetWindowLongW(IntPtr handle, int index, int value);

}
