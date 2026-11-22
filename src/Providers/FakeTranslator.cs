using System.Text.RegularExpressions;
using Dodo.Core;

namespace Dodo.Providers;

public sealed class FakeTranslator : ITranslator
{
    public async Task<string> TranslateAsync(string text, CancellationToken cancellationToken)
    {
        await Task.Delay(75, cancellationToken).ConfigureAwait(false);

        if (string.IsNullOrWhiteSpace(text))
        {
            return "未识别到样例文字，请完整框住样例文字后重试。";
        }

        return Regex.Replace(text, @"[^\r\n]+", line => line.Value.Trim() switch
        {
            "Read the instructions." => "请阅读说明。",
            "Save your changes." => "请保存更改。",
            _ => line.Value
        });
    }
}
