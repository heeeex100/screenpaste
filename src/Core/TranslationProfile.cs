namespace Dodo.Core;

public sealed record TranslationProfile(string Provider, string Model, string TargetLanguage)
{
    public static TranslationProfile Default { get; } = new("OpenAI", "gpt-4o-mini", "简体中文");
}

public interface ITranslationSettings
{
    TranslationProfile Load();
    bool HasKey(string provider);
    string ReadKey(string provider);
    void Save(TranslationProfile profile, string newKey);
}
