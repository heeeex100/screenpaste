using Dodo.Core;

namespace Dodo.Providers;

// A completed translation knows which service can explain it. Opening the
// workbench, pinning, and copying do not trigger another network request.
public sealed record StudyTranslation(string Text, Func<CancellationToken, Task<LearningNotes>> ExplainAsync);

public interface IStudyTranslator : ITranslator
{
    Task<StudyTranslation> TranslateForStudyAsync(string text, CancellationToken token);
}
