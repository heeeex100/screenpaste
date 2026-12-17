using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace Dodo.Core;

public enum OcrLanguage { Automatic, Chinese, English, Japanese, Korean }

public interface ITextRecognizer
{
    Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken);

    Task<string> RecognizeAsync(PixelImage image, OcrLanguage language, CancellationToken cancellationToken) =>
        RecognizeAsync(image, cancellationToken);
}

public interface ITextLayoutRecognizer : ITextRecognizer
{
    Task<RecognizedTextLayout> RecognizeLayoutAsync(PixelImage image, CancellationToken cancellationToken);
}

public sealed record RecognizedTextLayout(string Text, IReadOnlyList<RecognizedTextSpan> Spans);

// Offsets are into Text; bounds are in original image pixels, relative to the top-left corner.
public readonly record struct RecognizedTextSpan(int Start, int Length, double X, double Y, double Width, double Height);
