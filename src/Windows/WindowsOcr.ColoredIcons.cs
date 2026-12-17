using System.Windows;
using Dodo.Core;

namespace Dodo.Windows;

public sealed partial class WindowsOcr
{
    private static PixelImage SeparateColoredIcons(PixelImage image, CancellationToken token)
    {
        if (image.Width is < 28 or > 320 || image.Height > 4096)
            return image;
        byte[] pixels = image.CopyPixels();
        int width = image.Width, height = image.Height, first = -1;
        var icons = new List<Int32Rect>();
        for (int y = 0; y <= height; y++)
        {
            token.ThrowIfCancellationRequested();
            int colored = 0;
            if (y < height)
            {
                for (int x = 0; x < width; x++)
                    if (IsSaturated(pixels, (y * width + x) * 4)) colored++;
            }
            if (colored >= 4)
            {
                if (first < 0) first = y;
                continue;
            }
            if (first < 0) continue;
            if (y - first is >= 8 and <= 64)
            {
                var icon = FindColoredIcon(pixels, width, first, y);
                if (icon is { } rect && HasSeparateLabel(pixels, width, height, rect))
                    icons.Add(rect);
            }
            first = -1;
        }

        foreach (var icon in icons)
        {
            for (int y = Math.Max(0, icon.Y - 1); y < Math.Min(height, icon.Y + icon.Height + 1); y++)
            {
                int offset = (y * width + icon.X + icon.Width + 2) * 4;
                for (int x = Math.Max(0, icon.X - 1); x <= icon.X + icon.Width; x++)
                    Array.Copy(pixels, offset, pixels, (y * width + x) * 4, 4);
            }
        }
        if (icons.Count * 80 >= height && icons.Count(icon =>
            Luma(pixels, ((icon.Y + icon.Height / 2) * width + icon.X + icon.Width + 2) * 4) >= 175) * 2
            >= icons.Count)
        {
            // Use the same polarity for recognized label crops regardless of the shell theme.
            for (int i = 0; i < pixels.Length; i += 4)
            {
                if (Math.Abs(pixels[i] - pixels[i + 1]) > 18 ||
                    Math.Abs(pixels[i + 1] - pixels[i + 2]) > 18) continue;
                pixels[i] = (byte)(255 - pixels[i]);
                pixels[i + 1] = (byte)(255 - pixels[i + 1]);
                pixels[i + 2] = (byte)(255 - pixels[i + 2]);
            }
        }
        return icons.Count > 0 ? new PixelImage(width, height, pixels) : image;
    }

    private static Int32Rect? FindColoredIcon(byte[] pixels, int width, int top, int bottom)
    {
        int height = bottom - top;
        var columns = new int[width];
        for (int y = top; y < bottom; y++)
        for (int x = 0; x < width; x++)
        {
            if (IsSaturated(pixels, (y * width + x) * 4)) columns[x]++;
        }
        int cutoff = Math.Max(2, height / 5);
        int left = Array.FindIndex(columns, count => count >= cutoff);
        if (left < 0) return null;
        int right = left, count = columns[left];
        while (right + 1 < width && columns[right + 1] >= cutoff)
            count += columns[++right];
        int iconWidth = right - left + 1;
        if (iconWidth is < 10 or > 66 || iconWidth > height * 2 || height > iconWidth * 2 ||
            right + 8 >= width || left > width / 3 || count * 10 < iconWidth * height * 7)
            return null;
        int tabRows = 0, bodyRows = 0;
        for (int y = top; y < bottom; y++)
        {
            int row = y * width * 4;
            int rowInk = 0;
            for (int x = left; x <= right; x++)
                if (IsSaturated(pixels, row + x * 4)) rowInk++;
            if (y - top < height / 3 && rowInk * 10 >= iconWidth * 2 && rowInk * 10 <= iconWidth * 7 &&
                (IsSaturated(pixels, row + left * 4) || IsSaturated(pixels, row + (left + 1) * 4)) &&
                !IsSaturated(pixels, row + (right - 1) * 4))
                tabRows++;
            if (y - top >= height / 3 && rowInk * 10 >= iconWidth * 8)
                bodyRows++;
        }
        if (tabRows < 2 || bodyRows < height / 2) return null;
        return new Int32Rect(left, top, iconWidth, height);
    }

    private static bool HasSeparateLabel(byte[] pixels, int width, int height, Int32Rect icon)
    {
        int start = icon.X + icon.Width;
        int end = Math.Min(width, start + icon.Width * 2);
        int foreground = 0, activeRows = 0, separatorInk = 0;
        for (int y = Math.Max(0, icon.Y - icon.Height / 4); y < Math.Min(height, icon.Y + icon.Height + icon.Height / 4); y++)
        {
            int row = y * width * 4;
            int background = row + (start + 2) * 4;
            if (IsSaturated(pixels, background)) return false;
            int level = Luma(pixels, background);
            if (Math.Abs(Luma(pixels, background - 4) - level) > 28 ||
                Math.Abs(Luma(pixels, background + 4) - level) > 28)
                separatorInk++;
            int ink = 0;
            for (int x = start + 4; x < end; x++)
            {
                int offset = row + x * 4;
                if (!IsSaturated(pixels, offset) && Math.Abs(Luma(pixels, offset) - level) >= 65)
                    ink++;
            }
            if (ink > 0) activeRows++;
            foreground += ink;
        }
        return separatorInk <= 1 && foreground >= icon.Height && activeRows >= icon.Height / 3;
    }

    private static int Luma(byte[] pixels, int offset) =>
        (pixels[offset] + 2 * pixels[offset + 1] + pixels[offset + 2]) / 4;

    private static bool IsSaturated(byte[] pixels, int offset)
    {
        int blue = pixels[offset], green = pixels[offset + 1], red = pixels[offset + 2];
        int max = Math.Max(blue, Math.Max(green, red)), min = Math.Min(blue, Math.Min(green, red));
        return max >= 153 && max - min >= 82;
    }
}
