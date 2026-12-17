using System.Text;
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
        ReadOnlySpan<byte> remaining = Encoding.UTF8.GetBytes(content);
        while (remaining.IndexOf((byte)'{') is int start && start >= 0)
        {
            remaining = remaining[start..];
            int consumed = 1;
            try
            {
                var reader = new Utf8JsonReader(remaining);
                if (JsonDocument.TryParseValue(ref reader, out var parsed))
                {
                    using var document = parsed;
                    consumed = (int)reader.BytesConsumed;
                    var notes = document.RootElement.Deserialize<LearningNotes>(ChatCompletion.JsonOptions);
                    if (notes is not null)
                    {
                        var normalized = new LearningNotes(notes.Meaning?.Trim() ?? string.Empty,
                            notes.Expressions?.Trim() ?? string.Empty, notes.Vocabulary?.Trim() ?? string.Empty);
                        if (normalized.Meaning.Length > 0 || normalized.Expressions.Length > 0 ||
                            normalized.Vocabulary.Length > 0)
                            return normalized;
                    }
                }

            }
            catch (JsonException)
            {
                // Explanatory prose may have braces or example objects before the notes.
            }
            remaining = remaining[consumed..];
        }
        return null;
    }
}
