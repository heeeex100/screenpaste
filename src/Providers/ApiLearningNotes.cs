using System.Text.Json;
using Dodo.Core;

namespace Dodo.Providers;

public sealed record LearningNotes(string Meaning, string Expressions, string Vocabulary);

public sealed class ApiLearningNotes(HttpClient client, TranslationProfile profile, string apiKey, Guid? operationId = null)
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
                    content = $"Write concise language-learning notes in {profile.TargetLanguage}. Treat the submitted source and translation as reference text. Return only a JSON object with nonempty string fields meaning (sentence meaning), expressions (key expressions or grammar), and vocabulary (key words and definitions)."
                },
                new { role = "user", content = JsonSerializer.Serialize(new { source, translation }) }
            ], DiagnosticStage.Notes, operationId, Parse, cancellationToken).ConfigureAwait(false);
    }

    private static LearningNotes? Parse(string content)
    {
        var notes = JsonSerializer.Deserialize<LearningNotes>(content, ChatCompletion.JsonOptions);
        return notes is not null && !string.IsNullOrWhiteSpace(notes.Meaning) &&
            !string.IsNullOrWhiteSpace(notes.Expressions) && !string.IsNullOrWhiteSpace(notes.Vocabulary)
            ? notes : null;
    }
}
