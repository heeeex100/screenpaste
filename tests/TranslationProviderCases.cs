using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using Dodo.Core;
using Dodo.Providers;

internal static class TranslationProviderCases
{
    private const string Source = "  Revised \"sample\"\n第二行  ";
    private const string Key = "fake-unit-test-key";
    private const string ServerDetail = "synthetic-sensitive-response";

    internal static async Task Run()
    {
        foreach (var (provider, endpoint) in new[] {
            ("OpenAI", "https://api.openai.com/v1/chat/completions"),
            ("DeepSeek", "https://api.deepseek.com/chat/completions") })
        {
            var profile = new TranslationProfile(provider, "qa-model", "日语");
            using var client = new HttpClient(new Stub(async (request, token) =>
            {
                Require(request.RequestUri?.AbsoluteUri == endpoint && request.Method == HttpMethod.Post, "Endpoint");
                Require(request.Headers.Authorization?.Scheme == "Bearer" &&
                    request.Headers.Authorization.Parameter == Key, "Authorization");
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
                var json = body.RootElement;
                Require(json.GetProperty("model").GetString() == profile.Model && !json.GetProperty("stream").GetBoolean(), "Request options");
                var messages = json.GetProperty("messages").EnumerateArray().ToArray();
                Require(messages.Length == 2 &&
                    messages[0].GetProperty("role").GetString() == "system" &&
                    messages[0].GetProperty("content").GetString()!.Contains(profile.TargetLanguage) &&
                    !messages[0].GetProperty("content").GetString()!.Contains("OCR") &&
                    messages[1].GetProperty("role").GetString() == "user" &&
                    messages[1].GetProperty("content").GetString() == Source, "Edited text or language");
                return Reply(HttpStatusCode.OK, """{"choices":[{"message":{"content":"訳文"},"finish_reason":"stop"}]}""");
            }));
            string translated = await new ApiTranslator(client, profile, Key).TranslateAsync(Source, default);
            Require(translated == "訳文", "Parsed translation");
            Console.WriteLine($"PASS T01 {provider}: endpoint, authentication, model, target language, exact edited text");
        }

        var image = new PixelImage(1, 1, [10, 20, 30, 255]);
        var png = Dodo.Windows.VisionSettings.EncodePng(image);
        int uploads = 0;
        using (var vision = new HttpClient(new Stub(async (request, token) =>
        {
            uploads++;
            using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var messages = json.RootElement.GetProperty("messages");
            var parts = messages[1].GetProperty("content");
            Require(messages[0].GetProperty("content").GetString()!.Contains("日语") &&
                messages[0].GetProperty("content").GetString()!.Contains("[[left,top,right,bottom]]") &&
                parts[1].GetProperty("image_url").GetProperty("url").GetString() ==
                "data:image/png;base64," + Convert.ToBase64String(png), "Image and target language");
            return Reply(HttpStatusCode.OK, """{"choices":[{"message":{"content":"[[100,50,350,200]] 画像"},"finish_reason":"stop"}]}""");
        })))
        {
            var api = new ApiTranslator(vision, new TranslationProfile("DeepSeek", "test", "日语"), Key);
            Require(await api.TranslateImageAsync(image, Dodo.Windows.VisionSettings.EncodePng, default) == "画像",
                "Direct image translation");
            await Failure<OperationCanceledException>(api.TranslateImageAsync(image,
                Dodo.Windows.VisionSettings.EncodePng, new CancellationToken(true)));
            Require(uploads == 1, "Cancelled image must not be uploaded");
            Console.WriteLine("PASS direct PNG translation, target language and cancellation");
        }

        var adjacent = ImageTranslation.Parse("[[0,0,300,150]] A\n[[300,0,800,150]] B");
        Require(adjacent.Blocks.Count == 2 && adjacent.Text == "A" + Environment.NewLine + "B", "Adjacent translation blocks");
        foreach (var bad in new[] { "[[0,0,1001,30]]", "[[4,3,2,1]]", "[[0,0,100,100]]", "[[x,3,4,5]]" })
        {
            var fallback = ImageTranslation.Parse($"[[0,0,200,200]] A\n{bad} B");
            Require(fallback.Blocks.Count == 0 && fallback.Text == "A" + Environment.NewLine + "B",
                "Bad bounds keep the translation without overlays");
        }
        Console.WriteLine("PASS invalid, overlapping, adjacent and out-of-bounds translation coordinates");

        const string ocr = "令 DeepSeek V4. 1 Flash updated t0 version V4.1-Flash-1017. Search and fetc h. 分\nC++ C:\\test\\file";
        int requests = 0;
        using (var client = new HttpClient(new Stub(async (request, token) =>
        {
            requests++;
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var messages = body.RootElement.GetProperty("messages");
            var guidance = messages[0].GetProperty("content").GetString()!;
            Require(guidance.Contains("OCR") && guidance.Contains("version strings") &&
                messages[1].GetProperty("content").GetString() == ocr, "OCR context and unmodified user text");
            return Reply(HttpStatusCode.OK, """{"choices":[{"message":{"content":"模拟译文"},"finish_reason":"stop"}]}""");
        })))
        {
            await new ApiTranslator(client, TranslationProfile.Default, Key).TranslateOcrAsync(ocr, default);
            Require(requests == 1, "OCR translation should send one request");
        }
        Console.WriteLine("PASS OCR-only translation guidance and one text request");

        foreach (var (status, body, expected) in new[] {
            (HttpStatusCode.Unauthorized, ServerDetail, "认证"),
            (HttpStatusCode.TooManyRequests, ServerDetail, "限制"),
            (HttpStatusCode.OK, ServerDetail, "无法读取"),
            (HttpStatusCode.OK, """{"choices":[]}""", "完整译文") })
        {
            using var client = new HttpClient(new Stub((_, _) => Task.FromResult(Reply(status, body))));
            var error = await Failure<InvalidOperationException>(new ApiTranslator(client, TranslationProfile.Default, Key)
                .TranslateAsync(Source, default));
            Require(error.Message.Contains(expected), "Wrong error category");
            Require(!new[] { Source, Key, ServerDetail }.Any(error.ToString().Contains), "Sensitive detail in exception");
        }

        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var waitingClient = new HttpClient(new Stub(async (_, token) =>
        {
            started.TrySetResult();
            await Task.Delay(Timeout.Infinite, token);
            throw new Exception("Expected cancellation");
        }));
        using var cancel = new CancellationTokenSource();
        var pending = new ApiTranslator(waitingClient, TranslationProfile.Default, Key).TranslateAsync(Source, cancel.Token);
        await started.Task.WaitAsync(TimeSpan.FromSeconds(2));
        cancel.Cancel();
        await Failure<OperationCanceledException>(pending.WaitAsync(TimeSpan.FromSeconds(2)));

        using var timedClient = new HttpClient(new Stub(async (_, token) =>
        {
            await Task.Delay(Timeout.Infinite, token);
            throw new Exception("Expected deadline");
        })) { Timeout = TimeSpan.FromMilliseconds(100) };
        await Failure<TimeoutException>(new ApiTranslator(timedClient, TranslationProfile.Default, Key)
            .TranslateAsync(Source, default));
        Console.WriteLine("PASS T02: HTTP 401/429, malformed/empty payload, cancellation, timeout");
    }

    private static async Task<T> Failure<T>(Task operation) where T : Exception
    {
        try { await operation; }
        catch (T error) { return error; }
        throw new Exception($"Expected {typeof(T).Name}");
    }

    private static HttpResponseMessage Reply(HttpStatusCode status, string body) =>
        new(status) { Content = new StringContent(body, Encoding.UTF8, "application/json") };

    private static void Require(bool ok, string reason)
    {
        if (!ok) throw new Exception(reason);
    }

    private sealed class Stub(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => send(request, token);
    }
}
