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
    public Task<string> TranslateAsync(string text, CancellationToken cancellationToken)
        => Bind(Guid.NewGuid()).Translation.TranslateAsync(text,cancellationToken);

    internal (ApiTranslator Translation, ApiLearningNotes Notes) Bind(Guid operation)
    {
        var profile = settings.Load();
        var key=settings.ReadKey(profile.Provider);
        return (new ApiTranslator(client,profile,key,operation),new ApiLearningNotes(client,profile,key,operation));
    }
}
