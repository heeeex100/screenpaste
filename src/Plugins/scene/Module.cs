using Dodo.Providers;

namespace Capin.Extensions;

public sealed class Module : ISceneModule
{
    public string Instructions => " Silently infer context per section. Papers: preserve formulas, citations and consistent terminology. Code: keep syntax and identifiers intact, translate comments and surrounding prose. Chats: preserve speakers, turns and tone. Software: retain original UI labels alongside concise translations. For unclear content use the selected style. Do not report the scene.";
}
