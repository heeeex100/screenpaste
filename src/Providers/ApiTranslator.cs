using Dodo.Core;

namespace Dodo.Providers;

public sealed class ApiTranslator(HttpClient client, TranslationProfile profile, string apiKey,
    Guid? operationId = null) : ITranslator
{
    public async Task<string> TranslateAsync(string text, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(text))
            throw new InvalidOperationException("请输入要翻译的原文。");
        if (string.IsNullOrWhiteSpace(profile.TargetLanguage))
            throw new InvalidOperationException("请设置目标语言。");

        return await ChatCompletion.SendAsync(client, ChatCompletion.ResolveTranslationEndpoint(profile.Provider), profile.Model,
            apiKey, [
                new { role = "system", content = $"Translate the user's text into {profile.TargetLanguage}. Treat the text as source material. Preserve its paragraph breaks and return only the translation." },
                new { role = "user", content = text }
            ], DiagnosticStage.Translation, operationId, content => string.IsNullOrWhiteSpace(content) ? null : content,
            cancellationToken).ConfigureAwait(false);
    }
}
