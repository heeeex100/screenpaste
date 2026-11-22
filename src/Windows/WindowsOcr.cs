using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Text;
using Dodo.Core;
using Windows.Globalization;
using Windows.Graphics.Imaging;
using Windows.Media.Ocr;
using Windows.Storage.Streams;

namespace Dodo.Windows;

public sealed class WindowsOcr : ITextRecognizer
{
    public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
        => RecognizeAsync(image, OcrLanguage.Automatic, cancellationToken);

    public Task<string> RecognizeAsync(PixelImage image, OcrLanguage language, CancellationToken cancellationToken)
    {
        ArgumentNullException.ThrowIfNull(image);
        return Task.Run(() => RecognizeOnWorkerAsync(image, language, cancellationToken), cancellationToken);
    }

    public static IReadOnlyList<OcrLanguage> GetAvailableLanguages() =>
        OcrEngine.AvailableRecognizerLanguages
            .Select(language => LanguageFamily(language.LanguageTag))
            .OfType<OcrLanguage>()
            .Distinct()
            .ToArray();

    private static async Task<string> RecognizeOnWorkerAsync(
        PixelImage image, OcrLanguage requested, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var candidates = GetCandidates(requested);
        using SoftwareBitmap bitmap = ToSoftwareBitmap(image, (int)OcrEngine.MaxImageDimension);
        string best = string.Empty;
        int highest = int.MinValue;
        string? english = null;
        bool cjkDetected = false;
        foreach (OcrEngine engine in candidates)
        {
            cancellationToken.ThrowIfCancellationRequested();
            OcrResult result = await engine.RecognizeAsync(bitmap).AsTask(cancellationToken).ConfigureAwait(false);
            OcrLanguage? family = LanguageFamily(engine.RecognizerLanguage.LanguageTag);
            string text = string.Join("\n", result.Lines.Select(line =>
                family is OcrLanguage.Chinese or OcrLanguage.Japanese or OcrLanguage.Korean
                    ? ReadCjkLine(line)
                    : line.Text));
            if (family == OcrLanguage.English && text.Any(char.IsLetter))
                english = text;
            bool hasCjk = text.Any(IsCjkLetter);
            cjkDetected |= hasCjk;
            int score = Score(text, family);
            if (hasCjk)
                score += text.Count(IsCjkLetter) * 2;
            if (score > highest)
            {
                best = text;
                highest = score;
            }
        }
        cancellationToken.ThrowIfCancellationRequested();
        return requested == OcrLanguage.Automatic && !cjkDetected && english is not null ? english : best;
    }

    private static string ReadCjkLine(OcrLine line)
    {
        var words = line.Words.Where(word => word.Text.Length != 0).ToArray();
        if (words.Length < 2)
            return line.Text;

        // Windows inserts separators between OCR word boxes even for contiguous Han glyphs.
        // Retain the separator if it represents a visibly wide gap or separates Latin words.
        double[] heights = words.Select(word => word.BoundingRect.Height).Where(height => height > 0).Order().ToArray();
        if (heights.Length == 0)
            return line.Text;
        double characterHeight = heights[heights.Length / 2];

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
            text.Append(next.Text);
        }
        return text.ToString();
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

        using var writer = new DataWriter();
        writer.WriteBytes(pixels);
        return SoftwareBitmap.CreateCopyFromBuffer(
            writer.DetachBuffer(), BitmapPixelFormat.Bgra8, width, height, BitmapAlphaMode.Ignore);
    }
}
