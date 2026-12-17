using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;
using Windows.Media.Ocr;

namespace Dodo.Windows;

public sealed partial class WindowsOcr
{
    private readonly record struct LabelEdit(int Start, int Length, string Prefix, string Word, string Suffix, Int32Rect Bounds);

    private static bool HasDarkBackground(PixelImage image)
    {
        if ((long)image.Width * image.Height > 4_000_000) return false;
        byte[] pixels = image.CopyPixels();
        int dark = 0, total = 0;
        for (int y = 0; y < image.Height; y += Math.Max(1, image.Height / 16))
        for (int x = 0; x < image.Width; x += Math.Max(1, image.Width / 16))
        {
            int offset = (y * image.Width + x) * 4;
            if (Math.Max(pixels[offset], Math.Max(pixels[offset + 1], pixels[offset + 2])) < 104) dark++;
            total++;
        }
        return dark * 5 >= total * 4;
    }

    private static bool IsLabelInk(byte[] pixels, int offset)
    {
        int blue = pixels[offset], green = pixels[offset + 1], red = pixels[offset + 2];
        int max = Math.Max(blue, Math.Max(green, red)), min = Math.Min(blue, Math.Min(green, red));
        return (blue + 2 * green + red) / 4 >= 90 && max - min <= 70;
    }

    private static async Task<RecognizedTextLayout?> ReadDarkLabelsAsync(PixelImage image, string text,
        IReadOnlyList<RecognizedTextSpan> spans, OcrEngine engine, CancellationToken token)
    {
        // Keep the native result at source resolution; normalize only the dark-label analysis.
        var heights = spans.Select(span => span.Height).Order().ToArray();
        double medianHeight = heights.Length >= 4 ? heights[heights.Length / 2] : 0;
        if (medianHeight <= 26)
            return await ReadDarkLabelsAtAnalysisScaleAsync(image, text, spans, engine, token).ConfigureAwait(false);

        token.ThrowIfCancellationRequested();
        double scale = Math.Max(0.25, 17 / medianHeight);
        var source = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Bgra32,
            null, image.CopyPixels(), image.Width * 4);
        var resized = new TransformedBitmap(source, new ScaleTransform(scale, scale));
        int width = resized.PixelWidth, height = resized.PixelHeight;
        var pixels = new byte[width * height * 4];
        resized.CopyPixels(pixels, width * 4, 0);
        var analysis = new PixelImage(width, height, pixels);
        double scaleX = (double)width / image.Width, scaleY = (double)height / image.Height;
        var layout = await ReadDarkLabelsAtAnalysisScaleAsync(analysis, text,
            spans.Select(span => ScaleSpan(span, scaleX, scaleY)).ToArray(), engine, token, normalized: true)
            .ConfigureAwait(false);
        return layout is null ? null : new RecognizedTextLayout(layout.Text,
            layout.Spans.Select(span => ScaleSpan(span, 1 / scaleX, 1 / scaleY)).ToArray());
    }

    private static RecognizedTextSpan ScaleSpan(RecognizedTextSpan span, double x, double y) =>
        span with { X = span.X * x, Y = span.Y * y, Width = span.Width * x, Height = span.Height * y };

    private static async Task<RecognizedTextLayout?> ReadDarkLabelsAtAnalysisScaleAsync(PixelImage image, string text,
        IReadOnlyList<RecognizedTextSpan> spans, OcrEngine engine, CancellationToken token, bool normalized = false)
    {
        byte[] pixels = image.CopyPixels();
        var edits = new List<LabelEdit>();
        var discarded = new HashSet<RecognizedTextSpan>();
        var candidates = FindDarkLabelCandidates(image, pixels, token);
        bool single = candidates.Count == 1 && image.Height <= 64;
        foreach (var span in spans)
        {
            if (!char.IsAsciiDigit(text[span.Start]) || !IsColoredShape(image, pixels, span) ||
                !spans.Any(label => label.X >= span.X + span.Width &&
                    label.X - span.X - span.Width <= span.Height * 2 &&
                    Math.Abs(label.Y + label.Height / 2 - span.Y - span.Height / 2) <= span.Height / 2 &&
                    text.AsSpan(label.Start, label.Length).IndexOfAnyInRange('A', 'z') >= 0)) continue;
            discarded.Add(span);
            int end = span.Start + span.Length;
            while (end < text.Length && text[end] == ' ') end++;
            edits.Add(new(span.Start, end - span.Start, "", "", "", default));
        }
        var baseline = spans.Where(span => !discarded.Contains(span)).ToArray();
        int attempts = 0;
        foreach (var rect in candidates)
        {
            token.ThrowIfCancellationRequested();
            var existing = baseline.FirstOrDefault(span => Overlaps(span, rect));
            bool listColumn = candidates.Count(other => Math.Abs(other.X - rect.X) <= rect.Height) >= 3;
            bool verifyNormalized = normalized && image.Width <= 128 && listColumn && existing.Length >= 5;
            if (existing.Length != 0 && !single && !verifyNormalized) continue;
            if (!listColumn && !string.IsNullOrWhiteSpace(text) &&
                !(single && baseline.Length == 1 && existing.Length != 0)) continue;
            if (attempts++ == 24) break;
            var label = verifyNormalized
                ? await ReadRepeatedLabelVariantAsync(image, pixels, rect, engine, true, token).ConfigureAwait(false)
                : await ReadRepeatedLabelAsync(image, pixels, rect, engine, token).ConfigureAwait(false);
            if (label is null && existing.Length == 0)
                label = await ReadIsolatedLabelAsync(image, rect, engine, token).ConfigureAwait(false);
            if (label is null) continue;
            if (existing.Length != 0)
            {
                string old = text.Substring(existing.Start, existing.Length);
                bool normalizedMatch = verifyNormalized && old.Length == label.Length &&
                    old.Zip(label).Count(pair => pair.First != pair.Second) == 1 &&
                    label == await ReadRepeatedLabelVariantAsync(image, pixels, rect, engine, false, token)
                        .ConfigureAwait(false);
                if (!string.Equals(old, label, StringComparison.Ordinal) &&
                    (string.Equals(old, label, StringComparison.OrdinalIgnoreCase) || normalizedMatch))
                    edits.Add(new(existing.Start, existing.Length, "", label, "", rect));
                continue;
            }
            edits.Add(PlaceLabel(text, baseline, candidates, rect, label));
        }
        return edits.Count == 0 ? null : ApplyLabelEdits(text, baseline, edits);
    }

    private static bool Overlaps(RecognizedTextSpan span, Int32Rect rect) =>
        SameRow(span, rect) && (Math.Abs(span.X - rect.X) <= Math.Max(14, rect.Height) ||
            Math.Min(span.X + span.Width, rect.X + rect.Width) - Math.Max(span.X, rect.X) >= Math.Min(span.Width, rect.Width) * 0.35);

    private static bool SameRow(RecognizedTextSpan span, Int32Rect rect) =>
        Math.Abs(span.Y + span.Height / 2 - rect.Y - rect.Height / 2d) <= Math.Max(span.Height, rect.Height) * 0.55;

    private static bool IsColoredShape(PixelImage image, byte[] pixels, RecognizedTextSpan span)
    {
        if (span.Length > 2 || span.Width < 6 || span.Height < 6) return false;
        int left = Math.Max(0, (int)Math.Floor(span.X)), top = Math.Max(0, (int)Math.Floor(span.Y));
        int right = Math.Min(image.Width, (int)Math.Ceiling(span.X + span.Width));
        int bottom = Math.Min(image.Height, (int)Math.Ceiling(span.Y + span.Height));
        int colored = 0, ink = 0;
        for (int y = top; y < bottom; y++)
        for (int x = left; x < right; x++)
        {
            int i = (y * image.Width + x) * 4;
            if (IsLabelInk(pixels, i) && (pixels[i] + 2 * pixels[i + 1] + pixels[i + 2]) / 4 >= 105) ink++;
            int max = Math.Max(pixels[i], Math.Max(pixels[i + 1], pixels[i + 2]));
            int min = Math.Min(pixels[i], Math.Min(pixels[i + 1], pixels[i + 2]));
            if (max >= 155 && max - min >= 82) colored++;
        }
        int area = (right - left) * (bottom - top);
        return colored * 10 >= area * 7 && ink * 10 < area;
    }

    private static List<Int32Rect> FindDarkLabelCandidates(PixelImage image, byte[] pixels, CancellationToken token)
    {
        int width = image.Width, height = image.Height;
        var activeRows = new bool[height];
        for (int y = 0; y < height; y++)
        {
            token.ThrowIfCancellationRequested();
            for (int x = 0; x < width; x++)
            {
                if (!IsLabelInk(pixels, (y * width + x) * 4)) continue;
                activeRows[y] = true;
                break;
            }
        }
        var candidates = new List<Int32Rect>();
        var columns = new bool[width];
        int bandStart = 0;
        while (bandStart < height)
        {
            if (!activeRows[bandStart]) { bandStart++; continue; }
            int bottom = bandStart + 1, lastRow = bandStart;
            while (bottom < height && bottom - lastRow <= 4)
            {
                if (activeRows[bottom]) lastRow = bottom;
                bottom++;
            }
            bottom = lastRow + 1;
            int bandHeight = bottom - bandStart;
            if (bandHeight is >= 7 and <= 38)
            {
                Array.Clear(columns);
                for (int y = bandStart; y < bottom; y++)
                for (int x = 0; x < width; x++)
                    columns[x] |= IsLabelInk(pixels, (y * width + x) * 4);
                int left = 0;
                while (left < width)
                {
                    if (!columns[left]) { left++; continue; }
                    int right = left + 1, lastInk = left;
                    int gap = Math.Max(5, bandHeight / 2);
                    while (right < width && right - lastInk <= gap)
                    {
                        if (columns[right]) lastInk = right;
                        right++;
                    }
                    if (lastInk - left + 1 is >= 6 and <= 110)
                    {
                        int top = bottom, end = bandStart, count = 0;
                        for (int y = bandStart; y < bottom; y++)
                        for (int x = left; x <= lastInk; x++)
                        {
                            if (!IsLabelInk(pixels, (y * width + x) * 4)) continue;
                            top = Math.Min(y, top);
                            end = Math.Max(y, end);
                            count++;
                        }
                        int labelWidth = lastInk - left + 1, labelHeight = end - top + 1;
                        if (labelHeight >= 7 && labelWidth <= labelHeight * 6 &&
                            count >= 8 && count * 5 < labelWidth * labelHeight * 4)
                            candidates.Add(new(left, top, labelWidth, labelHeight));
                    }
                    left = lastInk + 1;
                }
            }
            bandStart = bottom;
        }
        return candidates;
    }

    private static async Task<string?> ReadRepeatedLabelAsync(PixelImage image, byte[] source,
        Int32Rect rect, OcrEngine engine, CancellationToken token)
    {
        foreach (bool binarize in new[] { true, false })
        {
            var label = await ReadRepeatedLabelVariantAsync(image, source, rect, engine, binarize, token)
                .ConfigureAwait(false);
            if (label is not null) return label;
        }
        return null;
    }

    private static async Task<string?> ReadIsolatedLabelAsync(PixelImage image, Int32Rect rect,
        OcrEngine engine, CancellationToken token)
    {
        const int margin = 4;
        int x = Math.Max(0, rect.X - margin), y = Math.Max(0, rect.Y - margin);
        int right = Math.Min(image.Width, rect.X + rect.Width + margin);
        int bottom = Math.Min(image.Height, rect.Y + rect.Height + margin);
        PixelImage crop = image.Crop(new PixelRect(x, y, right - x, bottom - y));
        byte[] pixels = crop.CopyPixels();
        using var canvas = ToPaddedBitmap(crop, pixels, 3, FindBorderColor(crop, pixels));
        var result = await engine.RecognizeAsync(canvas).AsTask(token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        var words = result.Lines.SelectMany(line => line.Words).ToArray();
        if (words.Length != 1 || !IsShortLabel(words[0].Text)) return null;
        var bounds = words[0].BoundingRect;
        double center = (bounds.Left + bounds.Right) / 2;
        return center >= ShortCropPadding + (rect.X - x) * 3 &&
            center <= ShortCropPadding + (rect.X + rect.Width - x) * 3 &&
            bounds.Width >= rect.Width * 2 && bounds.Height >= rect.Height * 1.5 ? words[0].Text : null;
    }

    private static bool IsShortLabel(string value) => value.Length is >= 2 and <= 16 && value.Any(IsLatinLetter) &&
        value.All(c => IsLatinLetter(c) || char.IsAsciiDigit(c) || c is '-' or '_' or '.');

    private static async Task<RecognizedTextLayout?> ReadSparseLabelsAsync(PixelImage image, RecognizedTextLayout layout,
        bool dark, CancellationToken token)
    {
        var spans = layout.Spans.ToArray();
        if (spans.Length < 8) return null;
        var pixels = image.CopyPixels();
        if (!dark)
        {
            int light = 0, total = 0;
            for (int y = 0; y < image.Height; y += Math.Max(1, image.Height / 16))
            for (int x = 0; x < image.Width; x += Math.Max(1, image.Width / 16))
            {
                int offset = (y * image.Width + x) * 4;
                if (Math.Min(pixels[offset], Math.Min(pixels[offset + 1], pixels[offset + 2])) > 180) light++;
                total++;
            }
            if (light * 5 < total * 4) return null;
            token.ThrowIfCancellationRequested();
            for (int i = 0; i < pixels.Length; i += 4)
            {
                pixels[i] = (byte)(255 - pixels[i]);
                pixels[i + 1] = (byte)(255 - pixels[i + 1]);
                pixels[i + 2] = (byte)(255 - pixels[i + 2]);
            }
        }

        var candidates = FindDarkLabelCandidates(image, pixels, token)
            .Where(rect => rect.Width <= 64 && rect.Height <= 26)
            .ToList();
        var edits = new List<LabelEdit>();
        int attempts = 0;
        foreach (var rect in candidates)
        {
            if (spans.Any(span => Overlaps(span, rect))) continue;
            var column = candidates.Where(other => Math.Abs(other.X - rect.X) <= 5 &&
                spans.Count(span => span.X >= other.X + other.Width + 36 && SameRow(span, other)) >= 3).ToArray();
            bool alignedColumn = column.Length >= 3 && column.Any(other => spans.Any(span => Overlaps(span, other)));
            var row = candidates.Where(other => Math.Abs(other.Y + other.Height / 2d - rect.Y - rect.Height / 2d)
                <= Math.Max(other.Height, rect.Height) / 3d).ToArray();
            bool isolatedRow = row.Length >= 3 && row.Any(other => spans.Any(span => Overlaps(span, other))) &&
                spans.Count(span => span.Y + span.Height < rect.Y - 20) >= 3 &&
                spans.Count(span => span.Y > rect.Y + rect.Height + 20) >= 3;
            if (!alignedColumn && !isolatedRow) continue;
            if (attempts++ == 8) break;
            var first = await ReadSparseCropAsync(image, rect, 4, token).ConfigureAwait(false);
            if (first is null) continue;
            var confirmation = await ReadSparseCropAsync(image, rect, 8, token).ConfigureAwait(false);
            if (first == confirmation)
                edits.Add(PlaceLabel(layout.Text, spans, candidates, rect, first));
        }
        return edits.Count == 0 ? null : ApplyLabelEdits(layout.Text, spans, edits);
    }

    private static async Task<string?> ReadSparseCropAsync(PixelImage image, Int32Rect rect, int margin,
        CancellationToken token)
    {
        int x = Math.Max(0, rect.X - margin), y = Math.Max(0, rect.Y - margin);
        int right = Math.Min(image.Width, rect.X + rect.Width + margin);
        int bottom = Math.Min(image.Height, rect.Y + rect.Height + margin);
        var crop = image.Crop(new PixelRect(x, y, right - x, bottom - y));
        var result = await RecognizeOnWorkerAsync(crop, OcrLanguage.Automatic, true, token).ConfigureAwait(false);
        string word = result.Text;
        if (word.Length is < 1 or > 4 ||
            (!word.All(IsLatinLetter) && !word.All(c => c is >= '\u3400' and <= '\u9fff'))) return null;
        if (result.Spans.Count == 0) return null;
        double left = result.Spans.Min(span => span.X), end = result.Spans.Max(span => span.X + span.Width);
        double top = result.Spans.Min(span => span.Y), lower = result.Spans.Max(span => span.Y + span.Height);
        return left >= rect.X - x - 3 && end <= rect.X + rect.Width - x + 3 && end - left >= rect.Width * 0.65 &&
            top >= rect.Y - y - 3 && lower <= rect.Y + rect.Height - y + 3 && lower - top >= rect.Height * 0.55
            ? word : null;
    }

    private static async Task<string?> ReadRepeatedLabelVariantAsync(PixelImage image, byte[] source,
        Int32Rect rect, OcrEngine engine, bool binarize, CancellationToken token)
    {
        const int gap = 12;
        const int enlargement = 2;
        const int copies = 3;
        int stride = rect.Width * 4;
        var normalized = new byte[rect.Height * stride];
        for (int y = 0; y < rect.Height; y++)
        for (int x = 0; x < rect.Width; x++)
        {
            int i = ((rect.Y + y) * image.Width + rect.X + x) * 4;
            int gray = (source[i] + 2 * source[i + 1] + source[i + 2]) / 4;
            int dest = y * stride + x * 4;
            normalized[dest] = normalized[dest + 1] = normalized[dest + 2] =
                binarize ? (gray >= 145 ? (byte)0 : (byte)255) : (byte)(255 - gray);
            normalized[dest + 3] = 255;
        }
        var compact = new PixelImage(rect.Width, rect.Height, normalized);
        using var canvas = ToPaddedBitmap(compact, normalized, enlargement, uint.MaxValue, copies: copies, gap: gap);
        var result = await engine.RecognizeAsync(canvas).AsTask(token).ConfigureAwait(false);
        token.ThrowIfCancellationRequested();
        var matches = new string?[copies];
        foreach (var word in result.Lines.SelectMany(line => line.Words))
        {
            string value = word.Text;
            if (!IsShortLabel(value)) continue;
            for (int copy = 0; copy < copies; copy++)
            {
                int left = ShortCropPadding + copy * (rect.Width * enlargement + gap);
                var bounds = word.BoundingRect;
                if (bounds.Left >= left - 4 && bounds.Right <= left + rect.Width * enlargement + 4 &&
                    bounds.Width >= rect.Width * enlargement * 0.63 && bounds.Height >= rect.Height * enlargement * 0.6)
                    matches[copy] = value;
            }
        }
        if (matches[0] is { } first && (first == matches[1] || first == matches[2])) return first;
        return matches[1] == matches[2] ? matches[1] : null;
    }

    private static LabelEdit PlaceLabel(string text, RecognizedTextSpan[] spans, List<Int32Rect> candidates,
        Int32Rect rect, string label)
    {
        double y = rect.Y + rect.Height / 2d;
        var column = spans.Where(span => Math.Abs(span.X - rect.X) <= Math.Max(14, rect.Height))
            .OrderBy(span => span.Y).ToArray();
        if (column.Length > 0 && candidates.Count(other => Math.Abs(other.X - rect.X) <= rect.Height) >= 2)
        {
            foreach (var span in column)
            {
                if (span.Y > y)
                    return new(LineStart(text, span.Start), 0, "", label, "\n", rect);
            }
            var last = column[^1];
            int nextLine = text.IndexOf('\n', last.Start + last.Length);
            return new(nextLine < 0 ? text.Length : nextLine, 0, "\n", label, "", rect);
        }
        var row = spans.Where(span => SameRow(span, rect)).OrderBy(span => span.X).ToArray();
        foreach (var span in row)
        {
            if (span.X > rect.X)
                return new(span.Start, 0, "", label, " ", rect);
        }
        if (row.Length > 0)
        {
            var last = row[^1];
            return new(last.Start + last.Length, 0, " ", label, "", rect);
        }
        var below = spans.FirstOrDefault(span => span.Y > y);
        if (below.Length > 0)
        {
            return new(LineStart(text, below.Start), 0, "", label, "\n", rect);
        }
        return new(text.Length, 0, text.Length > 0 || spans.Length == 0 ? "\n" : "", label, "", rect);
    }

    private static int LineStart(string text, int offset) => offset == 0 ? 0 : text.LastIndexOf('\n', offset - 1) + 1;

    private static RecognizedTextLayout ApplyLabelEdits(string text, RecognizedTextSpan[] spans, List<LabelEdit> edits)
    {
        var result = new StringBuilder();
        var mapped = new List<RecognizedTextSpan>();
        int source = 0, index = 0;
        foreach (var edit in edits.OrderBy(edit => edit.Start).ThenBy(edit => edit.Length != 0)
                     .ThenBy(edit => edit.Bounds.Y).ThenBy(edit => edit.Bounds.X))
        {
            if (edit.Start < source) continue;
            AppendOld(edit.Start);
            if (edit.Word.Length > 0)
            {
                if (result.Length > 0 || edit.Prefix != "\n") result.Append(edit.Prefix);
                mapped.Add(new(result.Length, edit.Word.Length, edit.Bounds.X, edit.Bounds.Y,
                    edit.Bounds.Width, edit.Bounds.Height));
                result.Append(edit.Word).Append(edit.Suffix);
            }
            source = edit.Start + edit.Length;
            while (index < spans.Length && spans[index].Start < source) index++;
        }
        AppendOld(text.Length + 1);
        return new(result.ToString(), mapped);

        void AppendOld(int until)
        {
            int offset = result.Length - source;
            while (index < spans.Length && spans[index].Start < until)
            {
                var span = spans[index++];
                mapped.Add(span with { Start = span.Start + offset });
            }
            result.Append(text, source, Math.Min(until, text.Length) - source);
            source = Math.Min(until, text.Length);
        }
    }
}
