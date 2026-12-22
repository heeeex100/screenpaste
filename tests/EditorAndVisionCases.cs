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
    private static Type DesktopType(string name) => typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop." + name, true)!;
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
        var refreshed = new Dodo.Desktop.EditorDocument(new PixelImage(width, height, bytes));
        var operations = new[]
        {
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Arrow, [new(2, 3), new(27, 19)], Colors.Red, 3),
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Redact, [new(4, 2), new(19, 13)], Colors.Black, 2),
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Rectangle, [new(8, 5), new(27, 23)], Colors.Blue, 2),
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Crop, [new(28, 24), new(6, 3)], Colors.Black, 2),
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Mosaic, [new(2, 2), new(21, 15)], Colors.Black, 2),
            new Dodo.Desktop.EditorMark(Dodo.Desktop.EditorTool.Pen, [new(2, 1), new(19, 19)], Colors.Green, 2)
        };
        var states = new List<PixelImage> { refreshed.Flatten() };
        var direct = new Dodo.Desktop.EditorDocument(states[0]);
        foreach (var operation in operations)
        {
            direct.Add(operation);
            refreshed.Add(operation);
            refreshed.PreviewBase();
            states.Add(refreshed.Flatten());
        }
        Verify(direct.Flatten().SamePixels(states[^1]), "Raster cache preserves operation order");
        for (int i = states.Count - 2; i >= 0; --i)
        {
            refreshed.Undo();
            Verify(refreshed.Flatten().SamePixels(states[i]), "Undo at raster boundary");
        }
        foreach (var restored in states.Skip(1))
        {
            refreshed.Redo();
            Verify(refreshed.Flatten().SamePixels(restored), "Redo at raster boundary");
        }
        refreshed.Undo();
        refreshed.Undo();
        refreshed.Undo();
        refreshed.Add(operations[1]);
        Verify(!refreshed.CanRedo && refreshed.Flatten().Width == width, "New annotation after undo discards crop");
        Console.WriteLine("PASS raster and vector cache order, crop, undo and redo branches");
        int httpCalls = 0;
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
        var vision = new ApiVisionRecognizer(client, new Uri("https://qa.invalid/v1"), "fixture-model",
            "fixture-key", VisionSettings.EncodePng);
        Verify(await vision.RecognizeAsync(final, default) == "line one\nline two" && httpCalls == 1,
            "Vision adapter transcription");
        Console.WriteLine("PASS F02: annotation edits, opaque redaction, PNG export and isolated vision adapter match 1728 pixels");

        int notesCalls = 0;
        using var notesClient = new HttpClient(new Handler(async request =>
        {
            notesCalls++;
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync());
            using var inputs = JsonDocument.Parse(body.RootElement.GetProperty("messages")[1].GetProperty("content").GetString()!);
            Verify(inputs.RootElement.GetProperty("source").GetString() == "original" &&
                inputs.RootElement.GetProperty("translation").GetString() == "译文", "Notes bound to wrong inputs");
            return Reply(notesCalls switch
            {
                1 => """{"meaning":"句意","expressions":"表达","vocabulary":"词汇"}""",
                2 => """
                    ```json
                    {"meaning":"句意","expressions":"表达","vocabulary":"词汇"}
                    ```
                    """,
                3 => """说明 {示例}。笔记如下：{"meaning":" 句意 ","vocabulary":null} 以上 {结束}。""",
                4 => """{"meaning":" ","expressions":null}""",
                _ => """{"meaning":}"""
            });
        }));
        var notes = new ApiLearningNotes(Dodo.Desktop.PluginCatalog.Current.Learning.Module, notesClient, TranslationProfile.Default, "notes-fixture-key");
        Task<LearningNotes> GenerateNotes() => notes.GenerateAsync("original", "译文", default);
        var complete = new LearningNotes("句意", "表达", "词汇");
        Verify(await GenerateNotes() == complete, "Notes parsing");
        Verify(await GenerateNotes() == complete, "Fenced notes parsing");
        Verify(await GenerateNotes() == new LearningNotes("句意", "", ""), "Notes prose and missing fields");
        foreach (var invalidResult in new[] { "Empty", "Malformed" })
        {
            try { await GenerateNotes(); }
            catch (InvalidOperationException) { continue; }
            throw new Exception(invalidResult + " learning notes accepted");
        }
        Console.WriteLine("PASS F03: source and translation pairing, plain and fenced JSON, surrounding prose, missing fields, empty and malformed notes");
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
