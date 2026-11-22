using System;
using System.Collections.Generic;

namespace Dodo.Core;

public sealed record MonitorFrame(int X, int Y, PixelImage Image);

public static class DesktopRegion
{
    // Half-open virtual desktop coordinates. Gaps between monitors stay transparent.
    public static PixelImage Crop(IReadOnlyList<MonitorFrame> frames, PixelRect area)
    {
        if (area.Width <= 0 || area.Height <= 0)
            throw new ArgumentOutOfRangeException(nameof(area));
        var pixels = new byte[checked(area.Width * area.Height * 4)];
        foreach (var frame in frames)
        {
            int left = Math.Max(frame.X, area.X);
            int top = Math.Max(frame.Y, area.Y);
            int right = Math.Min(checked(frame.X + frame.Image.Width), area.Right);
            int bottom = Math.Min(checked(frame.Y + frame.Image.Height), area.Bottom);
            if (right <= left) continue;
            for (int y = top; y < bottom; y++)
                frame.Image.CopyRow(left - frame.X, y - frame.Y, pixels,
                    ((y - area.Y) * area.Width + left - area.X) * 4, right - left);
        }
        return new PixelImage(area.Width, area.Height, pixels);
    }
}
