namespace Dodo.Providers;

// Implementations are loaded only from matching packages. Network transport and keys stay in the host.
public interface IImageModule
{
    string Instruction(string language, TranslationStyle style, ISceneModule? scene);
    ImageTranslation Parse(string response);
}
public interface ISceneModule { string Instructions { get; } }
public interface INotesModule
{
    string Instruction(string language);
    LearningNotes? Parse(string content);
}
