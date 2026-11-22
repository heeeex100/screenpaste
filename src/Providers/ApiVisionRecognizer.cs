using Dodo.Core;

namespace Dodo.Providers;

public sealed class ApiVisionRecognizer(HttpClient client, Uri baseUrl, string model, string apiKey,
    Func<PixelImage, byte[]> encodePng, Guid? operationId = null) : ITextRecognizer
{
    public async Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (!baseUrl.IsAbsoluteUri ||
            !(baseUrl.Scheme == Uri.UriSchemeHttps || baseUrl.Scheme == Uri.UriSchemeHttp && baseUrl.IsLoopback) ||
            baseUrl.Host.Length == 0 || baseUrl.UserInfo.Length != 0 || baseUrl.Query.Length != 0 ||
            baseUrl.Fragment.Length != 0)
            throw new InvalidOperationException("识图服务地址无效。");

        string path = baseUrl.AbsolutePath.TrimEnd('/');
        if (!path.EndsWith("/chat/completions", StringComparison.Ordinal))
            path += "/chat/completions";
        Uri endpoint = new UriBuilder(baseUrl) { Path = path }.Uri;
        byte[] imageBytes = await Task.Run(() => encodePng(image), cancellationToken).ConfigureAwait(false);
        cancellationToken.ThrowIfCancellationRequested();
        return await ChatCompletion.SendAsync(client, endpoint, model, apiKey, [
            new
            {
                role = "user",
                content = new object[]
                {
                    new { type = "text", text = "Transcribe only the visible text exactly as written. Preserve the original language, reading order and line breaks. Do not describe the image, translate, add formatting, or invent missing text. Return an empty string if no text is visible." },
                    new { type = "image_url", image_url = new { url = "data:image/png;base64," + Convert.ToBase64String(imageBytes) } }
                }
            }
        ], DiagnosticStage.Vision, operationId, content => string.IsNullOrWhiteSpace(content) ? string.Empty : content,
            cancellationToken).ConfigureAwait(false);
    }
}
