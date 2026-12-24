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

        using var plugins = new PluginFixture();
        await CheckDestinationChanges();
        var catalog = Dodo.Desktop.PluginCatalog.Current;
        var module = catalog.Translation.Module;
        var image = new PixelImage(1, 1, [10, 20, 30, 255]);
        var png = Dodo.Windows.VisionSettings.EncodePng(image);
        int uploads = 0;
        using (var vision = new HttpClient(new Stub(async (request, token) =>
        {
            uploads++;
            using var json = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(token));
            var messages = json.RootElement.GetProperty("messages");
            var prompt = messages[0].GetProperty("content").GetString()!;
            Require(prompt.Contains("Silently infer context") == (uploads == 4), "Scene prompt is opt-in");
            var parts = messages[1].GetProperty("content");
            Require(messages[0].GetProperty("content").GetString()!.Contains("日语") &&
                messages[0].GetProperty("content").GetString()!.Contains("<<<TRANSLATION>>>") &&
                messages[0].GetProperty("content").GetString()!.Contains(uploads == 1 ? "idiomatic" : uploads == 2 ? "UI labels" : "original wording") &&
                parts[1].GetProperty("image_url").GetProperty("url").GetString() ==
                "data:image/png;base64," + Convert.ToBase64String(png), "Image and target language");
            return Reply(HttpStatusCode.OK, """{"choices":[{"message":{"content":"image\n<<<TRANSLATION>>>\n画像"},"finish_reason":"stop"}]}""");
        })))
        {
            var api = new ApiTranslator(vision, new TranslationProfile("DeepSeek", "test", "日语"), Key);
            Require((await api.ReadAndTranslateImageAsync(module, image, Dodo.Windows.VisionSettings.EncodePng, default)).Text == "画像",
                "Direct image translation");
            await Failure<OperationCanceledException>(api.ReadAndTranslateImageAsync(module, image,
                Dodo.Windows.VisionSettings.EncodePng, new CancellationToken(true)));
            Require(uploads == 1, "Cancelled image must not be uploaded");
            foreach (var style in new[]{TranslationStyle.Software, TranslationStyle.Faithful})
                await api.ReadAndTranslateImageAsync(module, image, Dodo.Windows.VisionSettings.EncodePng, default, style);
            Require(uploads == 3, "One request per style");
            catalog.Scene.SetEnabled(true);
            var result = await api.ReadAndTranslateImageAsync(module, image, Dodo.Windows.VisionSettings.EncodePng, default,
                TranslationStyle.Faithful, scene: catalog.Scene.Module);
            Require(uploads == 4 && result.Text == "画像", "Scene adaptation uses one request and existing parser");
            Console.WriteLine("PASS opt-in scene prompt and one upload");
            Console.WriteLine("PASS direct PNG translation, three style prompts, target language and cancellation");
        }

        var pair = module.Parse("Open settings\n<<<TRANSLATION>>>\n打开设置");
        Require(pair.Source == "Open settings" && pair.Text == "打开设置", "Image translation text pair");
        Require(module.Parse("仅译文").Source == "", "No fabricated source");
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
            (HttpStatusCode.RequestTimeout, ServerDetail, "超时"),
            (HttpStatusCode.GatewayTimeout, ServerDetail, "超时"),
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

    private sealed class FixtureSettings : ITranslationSettings
    {
        public TranslationProfile Profile = TranslationProfile.Default;
        public string Credential = Key;
        public TranslationProfile Load() => Profile;
        public bool HasKey(string provider) => true;
        public string ReadKey(string provider) => Credential;
        public void Save(TranslationProfile profile, string newKey) => throw new NotSupportedException();
    }

    private static async Task CheckDestinationChanges()
    {
        var settings = new FixtureSettings();
        var initial = settings.Profile;
        int calls = 0;
        using var client = new HttpClient(new Stub((_, _) =>
        {
            if (++calls == 2) settings.Profile = initial with { TargetLanguage = "英语" };
            return Task.FromResult(Reply(HttpStatusCode.OK, """{"choices":[{"message":{"content":"译文"}}]}"""));
        }));
        var translator = new Dodo.Desktop.ConfiguredTranslator(client, settings);
        var study = await translator.TranslateForStudyAsync(Source, default);
        foreach (var changed in new[] { initial with { Provider = "DeepSeek" },
            initial with { Model = "other" }, initial with { TargetLanguage = "日语" } })
        {
            settings.Profile = changed;
            await Failure<InvalidOperationException>(study.ExplainAsync(default));
        }
        settings.Profile = initial;
        settings.Credential = "rotated-fixture";
        await Failure<InvalidOperationException>(study.ExplainAsync(default));
        settings.Credential = Key;
        using var cancelled = new CancellationTokenSource();
        cancelled.Cancel();
        await Failure<OperationCanceledException>(translator.TranslateForStudyAsync(Source, cancelled.Token));
        Require(calls == 1, "Stale notes or cancelled translation reached HTTP");
        await Failure<InvalidOperationException>(translator.TranslateForStudyAsync(Source, default));
        Require(calls == 2, "Expected one in-flight language change");
        Console.WriteLine("PASS translation destination, key rotation, cancellation and late response");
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
