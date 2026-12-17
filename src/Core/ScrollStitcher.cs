using System;
using System.Collections.Generic;

namespace Dodo.Core;

public enum ScrollStep { Same, Added, Unmatched, Limit }

public sealed class ScrollStitcher
{
    private readonly List<PixelImage> parts = new();
    private PixelImage previous;
    public int Height { get; private set; }
    public int Count => parts.Count;

    public ScrollStitcher(PixelImage first)
    {
        previous = first;
        parts.Add(first);
        Height = first.Height;
    }

    // Match the longest suffix of the old frame to a prefix of the new one.
    // KMP keeps the work linear even on a blank page. Reject ambiguous repeated rows.
    public ScrollStep Append(PixelImage next)
    {
        int w = previous.Width, h = previous.Height, stride = w * 4;
        if (w != next.Width || h != next.Height) return ScrollStep.Unmatched;
        if (next.Pixels.SequenceEqual(previous.Pixels)) return ScrollStep.Same;
        int min = Math.Max(24, h / 5);
        var prefix = new int[h];
        bool Equal(PixelImage source, int row, int index) =>
            source.Pixels.Slice(row * stride, stride).SequenceEqual(next.Pixels.Slice(index * stride, stride));
        int Advance(PixelImage source, int row, int length)
        {
            while (length > 0 && !Equal(source, row, length)) length = prefix[length - 1];
            return Equal(source, row, length) ? length + 1 : 0;
        }
        for (int i = 1; i < h; i++) prefix[i] = Advance(next, i, prefix[i - 1]);
        int overlap = 0;
        for (int i = 0; i < h; i++) overlap = Advance(previous, i, overlap);
        if (overlap < min || prefix[overlap - 1] >= min) return ScrollStep.Unmatched;
        int changes = 0;
        for (int i = 1; i < overlap && changes < 6; i++)
            if (!Equal(next, i, i - 1)) changes++;
        if (changes < 6) return ScrollStep.Unmatched;
        int added = h - overlap;
        if (Height + added > 32000 || (long)w * (Height + added) > 32_000_000) return ScrollStep.Limit;
        parts.Add(next.Crop(new PixelRect(0, overlap, w, added)));
        previous = next;
        Height += added;
        return ScrollStep.Added;
    }

    public PixelImage Finish()
    {
        if (parts.Count == 1) return parts[0];
        var pixels = new byte[checked(previous.Width * Height * 4)];
        int offset = 0;
        foreach (var part in parts)
        {
            part.Pixels.CopyTo(pixels.AsSpan(offset));
            offset += part.Pixels.Length;
        }
        return new PixelImage(previous.Width, Height, pixels);
    }
}
