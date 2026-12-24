using System.Net.Http;
using System;
using System.Threading;
using System.Threading.Tasks;
using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

namespace Dodo.Desktop;

internal sealed class ConfiguredTranslator(HttpClient client, ITranslationSettings settings) : IStudyTranslator, ILearningNotesProvider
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

    public async Task<StudyTranslation> TranslateForStudyAsync(string text, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var profile = settings.Load();
        var key = settings.ReadKey(profile.Provider);
        var id = Guid.NewGuid();

        void CheckDestination(CancellationToken cancellation)
        {
            cancellation.ThrowIfCancellationRequested();
            if (settings.Load() != profile || settings.ReadKey(profile.Provider) != key)
                throw new InvalidOperationException("目标语言或模型服务已修改，请重新翻译。");
        }

        var translated = await new ApiTranslator(client, profile, key, id).TranslateAsync(text, token);
        CheckDestination(token);
        return new StudyTranslation(translated, async retryToken =>
        {
            CheckDestination(retryToken);
            var learning = PluginCatalog.Current.Learning;
            if (!learning.Enabled) throw new InvalidOperationException("深入理解已关闭。");
            var notes = await new ApiLearningNotes(learning.Module, client, profile, key, id)
                .GenerateAsync(text, translated, retryToken);
            CheckDestination(retryToken);
            return notes;
        });
    }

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
