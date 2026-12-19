using System.Net.Http;
using System;
using System.Threading;
using System.Threading.Tasks;
using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

namespace Dodo.Desktop;

internal sealed class ConfiguredTranslator(HttpClient client, TranslationSettings settings) : ITranslator, ILearningNotesProvider
{
    public Task<LearningNotes> GenerateAsync(string source, string translation, CancellationToken cancellationToken)
    {
        if (!PluginCatalog.Current.Learning.Enabled) throw new InvalidOperationException("深入理解已关闭。");
        var profile = settings.Load();
        return new ApiLearningNotes(PluginCatalog.Current.Learning.Module, client, profile, settings.ReadKey(profile.Provider), Guid.NewGuid())
            .GenerateAsync(source, translation, cancellationToken);
    }

    public Task<string> TranslateAsync(string text, CancellationToken cancellationToken) =>
        CreateTranslator().TranslateAsync(text, cancellationToken);

    public Task<string> TranslateOcrAsync(string text, CancellationToken cancellationToken) =>
        CreateTranslator().TranslateOcrAsync(text, cancellationToken);

    internal Task<ImageTranslation> TranslateImageAsync(PixelImage image, TranslationProfile confirmed, CancellationToken token)
    {
        if (!PluginCatalog.Current.Translation.Enabled) throw new InvalidOperationException("图片翻译已关闭。");
        // Use the exact destination shown beside the upload button.
        var key = settings.ReadKey(confirmed.Provider);
        return new ApiTranslator(client, confirmed, key, Guid.NewGuid())
            .ReadAndTranslateImageAsync(PluginCatalog.Current.Translation.Module, image, VisionSettings.EncodePng, token, ModelTranslationPage.Current,
                PluginCatalog.Current.Scene.Enabled ? PluginCatalog.Current.Scene.Module : null);
    }

    private ApiTranslator CreateTranslator()
    {
        var profile = settings.Load();
        var key = settings.ReadKey(profile.Provider);
        return new ApiTranslator(client, profile, key, Guid.NewGuid());
    }
}
