using System;

namespace Dodo.Core;

// Conservative fallback for a drawn card with four visible sides. Work on the
// original frozen pixels, independent of overlay tint, zoom and monitor DPI.
public static class VisualRegion
{
    public static PixelRect? FindCard(MonitorFrame frame, PixelRect window, int x, int y)
    {
        var image = frame.Image;
        int left = Math.Max(window.X, frame.X), top = Math.Max(window.Y, frame.Y);
        int right = Math.Min(window.Right, frame.X + image.Width);
        int bottom = Math.Min(window.Bottom, frame.Y + image.Height);
        if (x < left || x >= right || y < top || y >= bottom) return null;

        // Boundary coordinate belongs to the right/bottom side of a transition.
        bool Edge(bool vertical, int boundary, int along)
        {
            int col = (vertical ? boundary : along) - frame.X;
            int row = (vertical ? along : boundary) - frame.Y;
            int i = (row * image.Width + col) * 4;
            int j = i - (vertical ? 4 : image.Width * 4);
            var pixels = image.Pixels;
            return Math.Abs(pixels[i] - pixels[j]) + Math.Abs(pixels[i + 1] - pixels[j + 1]) +
                Math.Abs(pixels[i + 2] - pixels[j + 2]) >= 30;
        }

        int? Scan(bool vertical, int direction)
        {
            int start = vertical ? x : y;
            int across = vertical ? y : x;
            int low = vertical ? left : top, high = vertical ? right : bottom;
            int a = Math.Max(vertical ? top : left, across - 16);
            int b = Math.Min(vertical ? bottom : right, across + 17);
            if (b - a < 18) return null;
            for (int pos = start + (direction > 0 ? 1 : 0);
                pos > low && pos < high && Math.Abs(pos - start) <= 1600; pos += direction)
            {
                if (!Edge(vertical, pos, across)) continue;
                int hits = 0;
                for (int k = a; k < b; k++)
                    if (Edge(vertical, pos, k)) hits++;
                if (hits >= (b - a) * 0.65) return pos;
            }
            return null;
        }

        bool Continuous(bool vertical, int pos, int from, int to)
        {
            int hits = 0;
            for (int i = 0; i < 32; i++)
                if (Edge(vertical, pos, from + (to - from) * (2 * i + 1) / 64)) hits++;
            return hits >= 26;
        }

        if (Scan(true, -1) is not int l || Scan(true, 1) is not int r || r - l < 64 ||
            Scan(false, -1) is not int t || Scan(false, 1) is not int b || b - t < 36 ||
            (long)(r - l) * (b - t) > (long)(right - left) * (bottom - top) * 0.8)
            return null;
        return Continuous(true, l, t, b) && Continuous(true, r, t, b) &&
            Continuous(false, t, l, r) && Continuous(false, b, l, r)
            ? new PixelRect(l, t, r - l, b - t) : null;
    }
}
