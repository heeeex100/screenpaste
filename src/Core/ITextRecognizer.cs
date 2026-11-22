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
