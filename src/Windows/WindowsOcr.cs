using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using Dodo.Core;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace Dodo.Windows;

public sealed partial class WindowsOcr : ITextLayoutRecognizer
{
    private const int ShortCropPadding = 12;
    public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
        => RecognizeAsync(image, OcrLanguage.Automatic, cancellationToken);

    public Task<string> RecognizeAsync(PixelImage image, OcrLanguage language, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(image);
        return Task.Run(async () => (await RecognizeOnWorkerAsync(
            image, language, includeLayout: false, cancellationToken).ConfigureAwait(false)).Text, cancellationToken);
    }

    public Task<RecognizedTextLayout> RecognizeLayoutAsync(PixelImage image, CancellationToken cancellationToken)
        => RecognizeLayoutAsync(image, OcrLanguage.Automatic, cancellationToken);

    public Task<RecognizedTextLayout> RecognizeLayoutAsync(
        PixelImage image, OcrLanguage language, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(image);
        return Task.Run(async () =>
        {
            var result = await RecognizeOnWorkerAsync(image, language, includeLayout: true, cancellationToken)
                .ConfigureAwait(false);
            return new RecognizedTextLayout(result.Text, result.Spans);
        }, cancellationToken);
    }

    public static IReadOnlyList<OcrLanguage> GetAvailableLanguages() =>
        OcrEngine.AvailableRecognizerLanguages
            .Select(language => LanguageFamily(language.LanguageTag))
            .OfType<OcrLanguage>()
            .Distinct()
            .ToArray();

    private static async Task<(string Text, IReadOnlyList<RecognizedTextSpan> Spans)> RecognizeOnWorkerAsync(
        PixelImage image, OcrLanguage requested, bool includeLayout, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var candidates = GetCandidates(requested);
        image = SeparateColoredIcons(image, cancellationToken);
        int maxDimension = (int)OcrEngine.MaxImageDimension;
        using SoftwareBitmap bitmap = ToSoftwareBitmap(image, maxDimension);
        bool readShortLabels = requested is OcrLanguage.Automatic or OcrLanguage.English &&
            candidates.FirstOrDefault(engine => LanguageFamily(engine.RecognizerLanguage.LanguageTag)
                == OcrLanguage.English) is not null && HasDarkBackground(image);
        bool checkSparse = requested == OcrLanguage.Automatic && image.Height >= 110 && image.Width >= 150 &&
            (long)image.Width * image.Height <= 4_000_000;
        var selected = await ReadCandidateAsync(bitmap, candidates, requested, includeLayout || readShortLabels || checkSparse, cancellationToken)
            .ConfigureAwait(false);
        RecognizedTextLayout? supplemented = null;
        if (readShortLabels)
        {
            var english = candidates.First(engine => LanguageFamily(engine.RecognizerLanguage.LanguageTag)
                == OcrLanguage.English);
            var source = ReadSourceSpans(selected, image, bitmap, 0, cancellationToken);
            supplemented = await ReadDarkLabelsAsync(image, selected.Text, source, english, cancellationToken)
                .ConfigureAwait(false);
        }
        if (checkSparse && !string.IsNullOrWhiteSpace(selected.Text))
        {
            var source = supplemented ?? new RecognizedTextLayout(selected.Text,
                ReadSourceSpans(selected, image, bitmap, 0, cancellationToken));
            supplemented = await ReadSparseLabelsAsync(image, source, readShortLabels, cancellationToken)
                .ConfigureAwait(false) ?? supplemented;
        }
        if (supplemented is { } result)
            return (result.Text, includeLayout ? result.Spans : []);
        if (string.IsNullOrWhiteSpace(selected.Text) && image.Width <= 512 && image.Height <= 128)
        {
            byte[] pixels = image.CopyPixels();
            if (HasColorVariation(pixels))
            {
                uint background = FindBorderColor(image, pixels);
                foreach (int enlargement in new[] { 3, 2 })
                {
                    cancellationToken.ThrowIfCancellationRequested();
                    if (Math.Max(image.Width, image.Height) * enlargement + 2 * ShortCropPadding > maxDimension)
                        continue;
                    using SoftwareBitmap padded = ToPaddedBitmap(image, pixels, enlargement, background);
                    var retry = await ReadCandidateAsync(padded, candidates, requested, includeLayout: true, cancellationToken)
                        .ConfigureAwait(false);
                    if (!retry.Text.Any(char.IsLetterOrDigit))
                        continue;
                    var spans = ReadSourceSpans(retry, image, padded, ShortCropPadding, cancellationToken);
                    if (spans.Count > 0)
                        return (retry.Text, includeLayout ? spans : []);
                }
                if (requested is OcrLanguage.Automatic or OcrLanguage.Chinese &&
                    candidates.FirstOrDefault(engine => LanguageFamily(engine.RecognizerLanguage.LanguageTag)
                        == OcrLanguage.Chinese) is { } chinese &&
                    FindSingleGlyph(image, pixels, background) is { } glyph)
                {
                    var single = await ReadSingleHanAsync(image, pixels, glyph, background, chinese, cancellationToken)
                        .ConfigureAwait(false);
                    if (single is { } character)
                        return (character, includeLayout ? [new(0, 1, glyph.X, glyph.Y, glyph.Width, glyph.Height)] : []);
                }
            }
        }
        return (selected.Text, includeLayout ? ReadSourceSpans(selected, image, bitmap, 0, cancellationToken) : []);
    }

    private static async Task<CandidateResult> ReadCandidateAsync(SoftwareBitmap bitmap,
        IReadOnlyList<OcrEngine> candidates, OcrLanguage requested, bool includeLayout, CancellationToken cancellationToken)
    {
        var best = new CandidateResult(string.Empty, null, false);
        int highest = int.MinValue;
        CandidateResult? english = null;
        bool cjkDetected = false;
        foreach (OcrEngine engine in candidates)
        {
            cancellationToken.ThrowIfCancellationRequested();
            OcrResult result = await engine.RecognizeAsync(bitmap).AsTask(cancellationToken).ConfigureAwait(false);
            OcrLanguage? family = LanguageFamily(engine.RecognizerLanguage.LanguageTag);
            bool cjk = family is OcrLanguage.Chinese or OcrLanguage.Japanese or OcrLanguage.Korean;
            var lines = OrderColumns(result.Lines.Select(line => new LayoutLine(line.Text,
                line.Words.Where(word => word.Text.Length != 0).ToArray())).ToArray());
            string text = string.Join("\n", lines.Select(line => ReadLine(line, cjk)));
            var recognized = new CandidateResult(text, includeLayout ? lines : null, cjk);
            if (family == OcrLanguage.English && text.Any(char.IsLetter))
                english = recognized;
            bool hasCjk = text.Any(IsCjkLetter);
            cjkDetected |= hasCjk;
            int score = Score(text, family);
            if (hasCjk)
                score += text.Count(IsCjkLetter) * 2;
            if (score > highest)
            {
                best = recognized;
                highest = score;
            }
        }
        cancellationToken.ThrowIfCancellationRequested();
        return requested == OcrLanguage.Automatic && english is { } preferred &&
            (!cjkDetected || best.Cjk && LooksLikeEnglishProse(best.Text, preferred.Text))
            ? preferred : best;
    }

    // A logo or arrow read as a single Han glyph can outweigh several English
    // recognition errors. Switch the whole candidate, including its word boxes.
    private static bool LooksLikeEnglishProse(string mixed, string english)
    {
        if (english.Length < 80 || english.Any(IsCjkLetter) || mixed.Length < 80 ||
            Math.Abs(english.Length - mixed.Length) > english.Length / 5 ||
            mixed.Count(IsCjkLetter) * 25 > mixed.Length) return false;

        var body = mixed.AsSpan().Trim();
        for (int i = 0; i < body.Length; i++)
        {
            if (!IsCjkLetter(body[i])) continue;
            if (i == 0 && body.Length > 1 && body[1] == ' ' && !char.IsLetterOrDigit(english[0])) continue;
            if (i == body.Length - 1 && i > 1 && body[i - 1] == ' ' &&
                body[i - 2] is '.' or '!' or '?' && char.IsPunctuation(english[^1])) continue;
            // A dash or vertical stroke embedded in a Latin identifier.
            if (body[i] is '一' or '丨' && i > 0 && i + 1 < body.Length &&
                char.IsAsciiLetterOrDigit(body[i - 1]) && char.IsAsciiLetterOrDigit(body[i + 1])) continue;
            return false;
        }

        static HashSet<string> Words(string text) => text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries)
            .Where(word => word.Length >= 3 && word.All(char.IsAsciiLetter))
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        var words = Words(english);
        var other = Words(mixed);
        int largest = Math.Max(words.Count, other.Count);
        words.IntersectWith(other);
        return words.Count >= 10 && words.Count * 4 >= largest * 3;
    }

    private static IReadOnlyList<RecognizedTextSpan> ReadSourceSpans(CandidateResult selected, PixelImage image,
        SoftwareBitmap bitmap, int padding, CancellationToken cancellationToken) =>
        selected.Lines is { } lines
            ? ReadSpans(lines, selected.Cjk, image, bitmap, padding, cancellationToken)
            : [];

    private static IReadOnlyList<RecognizedTextSpan> ReadSpans(
        LayoutLine[] lines, bool cjk, PixelImage image, SoftwareBitmap bitmap, int padding,
        CancellationToken cancellationToken)
    {
        double scaleX = (double)image.Width / (bitmap.PixelWidth - 2 * padding);
        double scaleY = (double)image.Height / (bitmap.PixelHeight - 2 * padding);
        var spans = new List<RecognizedTextSpan>();
        int lineStart = 0;
        foreach (LayoutLine line in lines)
        {
            int[]? wordStarts = cjk ? new int[line.Words.Length] : null;
            if (wordStarts is not null) Array.Fill(wordStarts, -1);
            string text = ReadLine(line, cjk, wordStarts);
            int nextStart = 0;
            for (int index = 0; index < line.Words.Length; index++)
            {
                cancellationToken.ThrowIfCancellationRequested();
                OcrWord word = line.Words[index];
                string wordText = word.Text;
                int start = wordStarts?[index] ?? -1;
                if (start < 0) start = text.IndexOf(wordText, nextStart, StringComparison.Ordinal);
                if (start < 0)
                    continue;
                nextStart = start + wordText.Length;

                var bounds = word.BoundingRect;
                double left = (bounds.Left - padding) * scaleX;
                double top = (bounds.Top - padding) * scaleY;
                double right = (bounds.Right - padding) * scaleX;
                double bottom = (bounds.Bottom - padding) * scaleY;
                if (!double.IsFinite(left) || !double.IsFinite(top)
                    || !double.IsFinite(right) || !double.IsFinite(bottom))
                    continue;

                left = Math.Max(0, left);
                top = Math.Max(0, top);
                right = Math.Min(image.Width, right);
                bottom = Math.Min(image.Height, bottom);
                if (right > left && bottom > top)
                    spans.Add(new(lineStart + start, wordText.Length, left, top, right - left, bottom - top));
            }
            lineStart += text.Length + 1;
        }
        cancellationToken.ThrowIfCancellationRequested();
        return spans.AsReadOnly();
    }

    private static string ReadLine(LayoutLine line, bool cjk, int[]? wordStarts = null) =>
        cjk ? ReadCjkLine(line, wordStarts) : line.Text;

    private readonly record struct CandidateResult(string Text, LayoutLine[]? Lines, bool Cjk);

    private readonly record struct LayoutLine(string Text, OcrWord[] Words)
    {
        public double Top => Words.Min(word => word.BoundingRect.Top);
        public double Left => Words.Min(word => word.BoundingRect.Left);
    }

    private static LayoutLine[] OrderColumns(LayoutLine[] original)
    {
        if (original.Length < 2 || original.Any(line => line.Words.Length == 0))
            return original;

        var lines = original.OrderBy(line => line.Top).ThenBy(line => line.Left).ToArray();
        var heights = lines.SelectMany(line => line.Words).Select(word => word.BoundingRect.Height).Order().ToArray();
        double height = heights[heights.Length / 2];
        if (height <= 0)
            return original;

        // Ignore one possible heading and footer while projecting OCR word boxes onto the x axis.
        var body = lines.Length > 2 ? lines[1..^1] : lines;
        var boxes = body.SelectMany(line => line.Words).Select(word => word.BoundingRect)
            .OrderBy(box => box.Left).ToArray();
        double rightEdge = boxes[0].Right;
        double widestGap = height * 3;
        double gutter = 0;
        foreach (var box in boxes)
        {
            double gap = box.Left - rightEdge;
            if (gap > widestGap)
            {
                widestGap = gap;
                gutter = (box.Left + rightEdge) / 2;
            }
            rightEdge = Math.Max(rightEdge, box.Right);
        }
        if (gutter == 0)
            return original;

        var left = new List<LayoutLine>();
        var right = new List<LayoutLine>();
        var spanning = new List<LayoutLine>();
        foreach (LayoutLine line in lines)
        {
            // Windows OCR may return one line containing text from both columns on an aligned row.
            var before = line.Words.Where(word => word.BoundingRect.Right <= gutter).ToArray();
            var after = line.Words.Where(word => word.BoundingRect.Left >= gutter).ToArray();
            if (before.Length + after.Length != line.Words.Length ||
                (before.Length > 0 && after.Length > 0 &&
                 after.Min(word => word.BoundingRect.Left) - before.Max(word => word.BoundingRect.Right) < height * 3))
            {
                spanning.Add(line);
                continue;
            }
            if (before.Length > 0)
                left.Add(before.Length == line.Words.Length ? line : SplitLine(before));
            if (after.Length > 0)
                right.Add(after.Length == line.Words.Length ? line : SplitLine(after));
        }

        if (left.Count < 2 || right.Count < 2 ||
            left.Max(line => line.Left) - left.Min(line => line.Left) > height * 2 ||
            right.Max(line => line.Left) - right.Min(line => line.Left) > height * 2)
            return original;

        left = left.OrderBy(line => line.Top).ToList();
        right = right.OrderBy(line => line.Top).ToList();
        double top = Math.Min(left[0].Top, right[0].Top);
        double bottom = Math.Max(left[^1].Top, right[^1].Top);
        if (left[^1].Top <= right[0].Top || right[^1].Top <= left[0].Top ||
            spanning.Any(line => line.Top >= top && line.Top <= bottom))
            return original;

        return [.. spanning.Where(line => line.Top < top), .. left, .. right,
            .. spanning.Where(line => line.Top > bottom)];
    }

    private static LayoutLine SplitLine(OcrWord[] words) =>
        new(string.Join(" ", words.Select(word => word.Text)), words);

    private static string ReadCjkLine(LayoutLine line, int[]? wordStarts)
    {
        var words = line.Words;
        if (words.Length < 2)
            return line.Text;

        // Windows inserts separators between OCR word boxes even for contiguous Han glyphs.
        // Retain the separator if it represents a visibly wide gap or separates Latin words.
        double[] heights = words.Select(word => word.BoundingRect.Height).Where(height => height > 0).Order().ToArray();
        if (heights.Length == 0)
            return line.Text;
        double characterHeight = heights[heights.Length / 2];
        if (TryReadTimestampLine(words, characterHeight, wordStarts) is { } timestamp)
            return timestamp;

        var text = new StringBuilder(words[0].Text);
        for (int index = 1; index < words.Length; index++)
        {
            OcrWord previous = words[index - 1];
            OcrWord next = words[index];
            char left = previous.Text[^1], right = next.Text[0];
            var before = previous.BoundingRect;
            var after = next.BoundingRect;
            bool latinWords = (IsLatinLetter(left) && (IsLatinLetter(right) || char.IsDigit(right)))
                || (char.IsDigit(left) && IsLatinLetter(right));
            double gap = after.X - before.Right;
            // Full-width punctuation can leave most of its glyph cell blank on one side.
            bool punctuationBetweenCjk = index >= 2 && char.IsPunctuation(left) && IsCjkLetter(right)
                && IsCjkLetter(words[index - 2].Text[^1]);
            double gapRatio = IsCjkPunctuation(left) || IsCjkPunctuation(right) || punctuationBetweenCjk ? 0.80
                : char.IsDigit(left) && char.IsDigit(right) ? 0.55 : 0.27;
            double visibleGap = Math.Max(2, characterHeight * gapRatio);
            if (latinWords || gap >= visibleGap)
                text.Append(' ');
            if (wordStarts is not null) wordStarts[index] = text.Length;
            text.Append(next.Text);
        }
        if (wordStarts is not null) wordStarts[0] = 0;
        return text.ToString();
    }

    private static string? TryReadTimestampLine(OcrWord[] words, double characterHeight, int[]? wordStarts)
    {
        // A standalone timestamp can arrive as separate digit and punctuation boxes.
        // Require a valid calendar date, a valid clock time and a visible boundary between them.
        if (words.Length > 16 || words.Any(word => word.Text.Any(character =>
                character is not (>= '0' and <= '9' or '/' or ':' or '：'))))
            return null;
        string compact = string.Concat(words.Select(word => word.Text)).Replace('：', ':');
        if (compact.Length is < 12 or > 15 || compact.Count(character => character == '/') != 2 ||
            compact.Count(character => character == ':') != 1)
            return null;

        int offset = words[0].Text.Length;
        int split = 0;
        for (int index = 1; index < words.Length; index++)
        {
            var previous = words[index - 1].BoundingRect;
            var next = words[index].BoundingRect;
            double gap = next.Left - previous.Right;
            if (gap >= Math.Max(2, characterHeight * 0.30) && gap <= characterHeight &&
                Math.Min(previous.Bottom, next.Bottom) > Math.Max(previous.Top, next.Top) &&
                DateOnly.TryParseExact(compact.AsSpan(0, offset), "yyyy/M/d", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out _) &&
                TimeOnly.TryParseExact(compact.AsSpan(offset), "H:mm", CultureInfo.InvariantCulture,
                    DateTimeStyles.None, out _))
            {
                if (split != 0) return null;
                split = offset;
            }
            offset += words[index].Text.Length;
        }
        if (split == 0) return null;

        if (wordStarts is not null)
        {
            offset = 0;
            for (int index = 0; index < words.Length; index++)
            {
                wordStarts[index] = offset < split ? offset : offset + 1;
                offset += words[index].Text.Length;
            }
        }
        return compact.Insert(split, " ");
    }

    private static bool IsLatinLetter(char value) =>
        value is >= 'A' and <= 'Z' or >= 'a' and <= 'z' or >= '\u00C0' and <= '\u024F';

    private static bool IsCjkLetter(char value) =>
        value is >= '\u3400' and <= '\u9FFF' or >= '\u3041' and <= '\u30FA' or >= '\uAC00' and <= '\uD7A3';

    private static bool IsCjkPunctuation(char value) =>
        (value is >= '\u3000' and <= '\u303F' or >= '\uFF01' and <= '\uFF65') && char.IsPunctuation(value);

    private static IReadOnlyList<OcrEngine> GetCandidates(OcrLanguage requested)
    {
        OcrEngine? preferred = OcrEngine.TryCreateFromUserProfileLanguages();
        OcrLanguage? preferredFamily = preferred is null ? null : LanguageFamily(preferred.RecognizerLanguage.LanguageTag);
        var candidates = new List<OcrEngine>();
        var families = new HashSet<OcrLanguage>();
        if (preferred is not null && preferredFamily is OcrLanguage family
            && (requested == OcrLanguage.Automatic || requested == family))
        {
            candidates.Add(preferred);
            families.Add(family);
        }

        Language? other = null;
        foreach (var language in OcrEngine.AvailableRecognizerLanguages)
        {
            if (LanguageFamily(language.LanguageTag) is not OcrLanguage familyOfLanguage)
            {
                other ??= language;
                continue;
            }
            if ((requested != OcrLanguage.Automatic && requested != familyOfLanguage)
                || families.Contains(familyOfLanguage))
                continue;
            OcrEngine? engine = OcrEngine.TryCreateFromLanguage(language);
            if (engine is not null)
            {
                candidates.Add(engine);
                families.Add(familyOfLanguage);
            }
        }

        if (requested == OcrLanguage.Automatic && candidates.Count == 0)
        {
            OcrEngine? fallback = preferred ?? (other is null ? null : OcrEngine.TryCreateFromLanguage(other));
            if (fallback is not null)
                candidates.Add(fallback);
        }

        if (candidates.Count > 0)
            return candidates;

        string missing = requested switch
        {
            OcrLanguage.Chinese => "没有可用的中文文字识别语言包。",
            OcrLanguage.English => "没有可用的英文文字识别语言包。",
            OcrLanguage.Japanese => "没有可用的日文文字识别语言包。",
            OcrLanguage.Korean => "没有可用的韩文文字识别语言包。",
            _ => "没有可用的 Windows 文字识别语言。"
        };
        throw new InvalidOperationException(
            missing + "请打开「设置 → 时间和语言 → 语言和区域」，在对应语言的「语言选项」中安装「光学字符识别」。");
    }

    private static OcrLanguage? LanguageFamily(string tag) => tag.Split('-', 2)[0].ToLowerInvariant() switch
    {
        "zh" => OcrLanguage.Chinese,
        "en" => OcrLanguage.English,
        "ja" => OcrLanguage.Japanese,
        "ko" => OcrLanguage.Korean,
        _ => null
    };

    private static int Score(string text, OcrLanguage? language)
    {
        // Kana and Hangul distinguish the Japanese and Korean results from shared Han ideographs.
        // On a tie, keep the earlier result so that the installed profile language has priority.
        int value = 0;
        foreach (char character in text)
        {
            if (char.IsLetterOrDigit(character))
                value += 2;
            if ((language == OcrLanguage.Japanese && character is >= '\u3041' and <= '\u30FA')
                || (language == OcrLanguage.Korean && character is >= '\uAC00' and <= '\uD7A3'))
                value += 2;
            if (character == '\uFFFD' || char.IsSymbol(character))
                value--;
        }
        return value;
    }

    private static bool HasColorVariation(byte[] pixels)
    {
        var colors = MemoryMarshal.Cast<byte, uint>(pixels);
        uint first = colors[0] & 0x00ffffff;
        foreach (uint color in colors)
        {
            if ((color & 0x00ffffff) != first)
                return true;
        }
        return false;
    }

    private static uint FindBorderColor(PixelImage image, byte[] pixels)
    {
        var colors = MemoryMarshal.Cast<byte, uint>(pixels);
        var counts = new Dictionary<uint, int>();
        uint background = colors[0];
        int highest = 0;

        void Add(uint color)
        {
            uint rgb = color & 0x00ffffff;
            int count = counts.GetValueOrDefault(rgb) + 1;
            counts[rgb] = count;
            if (count > highest)
            {
                highest = count;
                background = color;
            }
        }

        int lastRow = (image.Height - 1) * image.Width;
        for (int x = 0; x < image.Width; x++)
        {
            Add(colors[x]);
            Add(colors[lastRow + x]);
        }
        for (int y = 1; y < image.Height - 1; y++)
        {
            int offset = y * image.Width;
            Add(colors[offset]);
            Add(colors[offset + image.Width - 1]);
        }
        return background;
    }

    private static Int32Rect? FindSingleGlyph(PixelImage image, byte[] pixels, uint background)
    {
        if (image.Width > 64 || image.Height > 64) return null;
        var colors = MemoryMarshal.Cast<byte, uint>(pixels);
        int left = image.Width, top = image.Height, right = -1, bottom = -1;
        int foreground = 0;
        for (int y = 0; y < image.Height; y++)
        for (int x = 0; x < image.Width; x++)
        {
            uint color = colors[y * image.Width + x];
            int contrast = Math.Max(Math.Abs((int)(color & 255) - (int)(background & 255)),
                Math.Max(Math.Abs((int)((color >> 8) & 255) - (int)((background >> 8) & 255)),
                    Math.Abs((int)((color >> 16) & 255) - (int)((background >> 16) & 255))));
            if (contrast < 32) continue;
            foreground++;
            left = Math.Min(left, x);
            right = Math.Max(right, x);
            top = Math.Min(top, y);
            bottom = Math.Max(bottom, y);
        }
        int width = right - left + 1, height = bottom - top + 1;
        if (width is < 5 or > 32 || height is < 5 or > 32 || width * 3 < height * 2 || height * 3 < width * 2 ||
            foreground * 5 >= width * height * 4)
            return null;
        return new Int32Rect(left, top, width, height);
    }

    private static async Task<string?> ReadSingleHanAsync(PixelImage image, byte[] pixels, Int32Rect glyph,
        uint background, OcrEngine engine, CancellationToken cancellationToken)
    {
        const int enlargement = 2;
        const int gap = 8;
        int width = glyph.Width * enlargement;
        int height = glyph.Height * enlargement;
        using var sample = ToPaddedBitmap(image, pixels, enlargement, background, glyph, copies: 3, gap);
        cancellationToken.ThrowIfCancellationRequested();
        var result = await engine.RecognizeAsync(sample).AsTask(cancellationToken).ConfigureAwait(false);
        cancellationToken.ThrowIfCancellationRequested();

        // The native engine can discard a lone Han glyph. Require agreement at distinct copies.
        var characters = new string?[3];
        foreach (var word in result.Lines.SelectMany(line => line.Words))
        {
            if (word.Text is not [>= '\u3400' and <= '\u9fff']) continue;
            var bounds = word.BoundingRect;
            for (int copy = 0; copy < characters.Length; copy++)
            {
                int left = ShortCropPadding + copy * (width + gap);
                if (bounds.Left >= left - 2 && bounds.Right <= left + width + 2 &&
                    bounds.Top >= ShortCropPadding - 2 && bounds.Bottom <= ShortCropPadding + height + 2 &&
                    bounds.Width >= width / 2d && bounds.Height >= height / 2d)
                    characters[copy] = word.Text;
            }
        }
        if (characters[0] is { } first && (first == characters[1] || first == characters[2])) return first;
        return characters[1] == characters[2] ? characters[1] : null;
    }

    private static SoftwareBitmap ToPaddedBitmap(PixelImage image, byte[] pixels, int enlargement, uint background,
        Int32Rect? crop = null, int copies = 1, int gap = 0)
    {
        var source = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Bgra32,
            null, pixels, image.Width * 4);
        if (crop is { } rectangle) source = new CroppedBitmap(source, rectangle);
        var enlarged = new TransformedBitmap(source, new ScaleTransform(enlargement, enlargement));
        int step = enlarged.PixelWidth + gap;
        int width = copies * step - gap + 2 * ShortCropPadding;
        int height = enlarged.PixelHeight + 2 * ShortCropPadding;
        int stride = width * 4;
        var padded = new byte[stride * height];
        MemoryMarshal.Cast<byte, uint>(padded.AsSpan()).Fill(background);
        for (int copy = 0; copy < copies; copy++)
            enlarged.CopyPixels(Int32Rect.Empty, padded, stride, ShortCropPadding * (stride + 4) + copy * step * 4);
        return CreateSoftwareBitmap(padded, width, height);
    }

    private static SoftwareBitmap ToSoftwareBitmap(PixelImage image, int maxDimension)
    {
        int width = image.Width;
        int height = image.Height;
        byte[] pixels = image.CopyPixels();

        int longerSide = Math.Max(width, height);
        if (longerSide > maxDimension)
        {
            double scale = (double)maxDimension / longerSide;
            int targetWidth = Math.Max(1, (int)Math.Round(width * scale));
            int targetHeight = Math.Max(1, (int)Math.Round(height * scale));
            BitmapSource original = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgra32, null, pixels, width * 4);
            var resized = new TransformedBitmap(original,
                new ScaleTransform((double)targetWidth / width, (double)targetHeight / height));
            width = resized.PixelWidth;
            height = resized.PixelHeight;
            int stride = checked(width * 4);
            pixels = new byte[checked(stride * height)];
            resized.CopyPixels(pixels, stride, 0);
        }

        return CreateSoftwareBitmap(pixels, width, height);
    }

    private static SoftwareBitmap CreateSoftwareBitmap(byte[] pixels, int width, int height)
    {
        using var writer = new DataWriter();
        writer.WriteBytes(pixels);
        return SoftwareBitmap.CreateCopyFromBuffer(
            writer.DetachBuffer(), BitmapPixelFormat.Bgra8, width, height, BitmapAlphaMode.Ignore);
    }
}
