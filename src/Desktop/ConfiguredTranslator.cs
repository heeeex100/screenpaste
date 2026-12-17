using System.Net.Http;
using System;
using System.Threading;
using System.Threading.Tasks;
using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

namespace Dodo.Desktop;

internal sealed class ConfiguredTranslator(HttpClient client, TranslationSettings settings) : ITranslator
{
    public Task<string> TranslateAsync(string text, CancellationToken cancellationToken) =>
        CreateTranslator().TranslateAsync(text, cancellationToken);

    public Task<string> TranslateOcrAsync(string text, CancellationToken cancellationToken) =>
        CreateTranslator().TranslateOcrAsync(text, cancellationToken);

    internal Task<ImageTranslation> TranslateImageAsync(PixelImage image, TranslationProfile confirmed, CancellationToken token)
    {
        // Use the exact destination shown beside the upload button.
        var key = settings.ReadKey(confirmed.Provider);
        return new ApiTranslator(client, confirmed, key, Guid.NewGuid())
            .TranslateImageWithLayoutAsync(image, VisionSettings.EncodePng, token);
    }

    private ApiTranslator CreateTranslator()
    {
        var profile = settings.Load();
        var key = settings.ReadKey(profile.Provider);
        return new ApiTranslator(client, profile, key, Guid.NewGuid());
    }
}
