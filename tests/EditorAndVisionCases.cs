using System.IO;
using System.Net;
using System.Net.Http;
using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

internal static class EditorAndVisionCases
{
    private const BindingFlags Members = BindingFlags.Instance | BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.Public;
    private static Type DesktopType(string name) => Assembly.Load("Dodo.Desktop").GetType("Dodo.Desktop." + name, true)!;
    private static object Make(Type type, params object[] args) =>
        Activator.CreateInstance(type, Members, null, args, null)!;
    private static void Verify(bool condition, string message)
    {
        if (!condition) throw new Exception(message);
    }

    internal static async Task Run()
    {
        const int width = 48, height = 36;
        var bytes = new byte[width * height * 4];
        for (int i = 0; i < bytes.Length; i += 4)
        {
            bytes[i] = (byte)(i / 4 % width + 40);
            bytes[i + 1] = (byte)(i / 4 / width + 60);
            bytes[i + 2] = 190;
            bytes[i + 3] = 255;
        }
        var type = DesktopType("EditorDocument");
        var doc = Make(type, new PixelImage(width, height, bytes));
        object Call(string name, params object[] args) => type.GetMethod(name, Members)!.Invoke(doc, args);
        PixelImage Flatten() => (PixelImage)Call("Flatten");
        void Mark(string tool, Color color)
        {
            Call("Add", Make(DesktopType("EditorMark"), Enum.Parse(DesktopType("EditorTool"), tool),
                new Point[] { new(4, 4), new(20, 16) }, color, 2, "QA"));
        }
        foreach (var tool in new[] { "Rectangle", "Arrow", "Pen", "Text", "Mosaic" })
        {
            Mark(tool, Colors.Blue);
            Verify(!Flatten().CopyPixels().SequenceEqual(bytes), tool + " did not change image");
            Call("Undo");
            Verify(Flatten().CopyPixels().SequenceEqual(bytes), tool + " undo");
        }
        Mark("Redact", Colors.Black);
        var expected = (byte[])bytes.Clone();
        for (int y = 4; y < 16; y++)
        for (int x = 4; x < 20; x++)
            Array.Clear(expected, (y * width + x) * 4, 3);
        Verify(Flatten().CopyPixels().SequenceEqual(expected), "Redaction changed outside the marked area or left pixels exposed");
        Call("Undo");
        Verify(Flatten().CopyPixels().SequenceEqual(bytes), "Redaction undo");
        Call("Redo");
        var final = Flatten();
        using var output = new MemoryStream();
        type.GetMethod("WritePng", Members)!.Invoke(null, [final, output]);
        byte[] Decode(byte[] png)
        {
            using var input = new MemoryStream(png);
            var image = new PngBitmapDecoder(input, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
            Verify(image.PixelWidth == width && image.PixelHeight == height, "Unexpected PNG size");
            var rgba = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
            var pixels = new byte[expected.Length];
            rgba.CopyPixels(pixels, width * 4, 0);
            return pixels;
        }
        var exported = Decode(output.ToArray());
        Verify(exported.SequenceEqual(expected), "Exported PNG differs from redacted image");
        var profile = VisionProfile.Default;
        int keyCalls = 0, localCalls = 0, httpCalls = 0;
        using var client = new HttpClient(new Handler(async request =>
        {
            httpCalls++;
            Verify(request.Method == HttpMethod.Post && request.RequestUri!.AbsoluteUri == "https://qa.invalid/v1/chat/completions"
                && request.Headers.Authorization?.Parameter == "fixture-key", "Vision endpoint or authorization");
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            Verify(body.RootElement.GetProperty("model").GetString() == "fixture-model", "Vision model");
            var content = body.RootElement.GetProperty("messages")[0].GetProperty("content");
            Verify(content[0].GetProperty("text").GetString()!.Contains("line breaks"), "Missing line preservation instruction");
            var uri = content[1].GetProperty("image_url").GetProperty("url").GetString()!;
            const string prefix = "data:image/png;base64,";
            Verify(uri.StartsWith(prefix) && Decode(Convert.FromBase64String(uri[prefix.Length..])).SequenceEqual(exported),
                "OCR request differs from exported redacted PNG");
            return Reply("line one\nline two");
        }));
        var options = (ITextRecognizer)Make(DesktopType("RecognitionOptions"), client, (Func<VisionProfile>)(() => profile),
            (Func<string,string>)(endpoint => { keyCalls++; Verify(endpoint == profile.BaseUrl, "Wrong key scope"); return "fixture-key"; }),
            (Func<PixelImage,CancellationToken,Task<string>>)((image, _) =>
            { localCalls++; Verify(image.CopyPixels().SequenceEqual(expected), "Local OCR pixels"); return Task.FromResult("local"); }));
        Verify(await options.RecognizeAsync(final, default) == "local" && httpCalls == 0 && keyCalls == 0, "Local OCR unexpectedly used provider");
        profile = new VisionProfile(true, "https://qa.invalid/v1", "fixture-model");
        Verify(await options.RecognizeAsync(final, default) == "line one\nline two" && httpCalls == 1 && keyCalls == 1 && localCalls == 1,
            "Vision routing or transcription");
        Console.WriteLine("PASS F02: six annotations, opaque redaction, PNG export and both OCR routes match 1728 pixels");

        int notesCalls = 0;
        using var notesClient = new HttpClient(new Handler(async request =>
        {
            notesCalls++;
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            using var inputs = JsonDocument.Parse(body.RootElement.GetProperty("messages")[1].GetProperty("content").GetString()!);
            Verify(inputs.RootElement.GetProperty("source").GetString() == "original" &&
                inputs.RootElement.GetProperty("translation").GetString() == "译文", "Notes bound to wrong inputs");
            return Reply(notesCalls == 1 ? """{"meaning":"句意","expressions":"表达","vocabulary":"词汇"}""" : """{"meaning":"句意"}""");
        }));
        var notes = new ApiLearningNotes(notesClient, TranslationProfile.Default, "notes-fixture-key");
        Verify(await notes.GenerateAsync("original","译文",default) == new LearningNotes("句意","表达","词汇"), "Notes parsing");
        try { await notes.GenerateAsync("original","译文",default); }
        catch (InvalidOperationException) { Console.WriteLine("PASS F03: notes source and result pairing, schema and missing fields"); return; }
        throw new Exception("Incomplete learning notes accepted");
    }

    private sealed class Handler(Func<HttpRequestMessage,Task<HttpResponseMessage>> respond) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken token) => respond(request);
    }

    private static HttpResponseMessage Reply(string content) => new(HttpStatusCode.OK)
    {
        Content = new StringContent(JsonSerializer.Serialize(new { choices = new[] { new { message = new { content } } } }),
            Encoding.UTF8, "application/json")
    };
}
