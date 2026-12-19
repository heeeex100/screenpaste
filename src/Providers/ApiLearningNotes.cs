using System.Text.Json;
using Dodo.Core;

namespace Dodo.Providers;

public sealed record LearningNotes(string Meaning, string Expressions, string Vocabulary);

public interface ILearningNotesProvider
{
    Task<LearningNotes> GenerateAsync(string source, string translation, CancellationToken cancellationToken);
}

public sealed class ApiLearningNotes(INotesModule module, HttpClient client, TranslationProfile profile, string apiKey, Guid? operationId = null)
{
    public async Task<LearningNotes> GenerateAsync(string source, string translation, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (string.IsNullOrWhiteSpace(source) || string.IsNullOrWhiteSpace(translation))
            throw new InvalidOperationException("请先完成翻译。");
        return await ChatCompletion.SendAsync(client, ChatCompletion.ResolveTranslationEndpoint(profile.Provider), profile.Model,
            apiKey, [
                new
                {
                    role = "system",
                    content = module.Instruction(profile.TargetLanguage)
                },
                new { role = "user", content = JsonSerializer.Serialize(new { source, translation }) }
            ], DiagnosticStage.Notes, operationId, module.Parse, cancellationToken).ConfigureAwait(false);
    }
}
