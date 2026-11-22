using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

internal static class Program
{
    private static void Check(bool ok, string expected)
    {
        if (!ok) throw new Exception(expected);
    }

    [STAThread]
    private static void Main(string[] args)
    {
        if (args.SequenceEqual(new[] { "--translation-ui" }))
        {
            TranslationWindowCases.Run();
            return;
        }
        var bytes = new byte[8 * 6 * 4];
        for (int y = 0; y < 6; y++)
        for (int x = 0; x < 8; x++)
        {
            int index = (y * 8 + x) * 4;
            bytes[index + 1] = (byte)y;
            bytes[index + 2] = (byte)x;
            bytes[index + 3] = 255;
        }

        var image = new PixelImage(8, 6, bytes);
        var spy = new RecordingTranslator();
        var session = new SelectionSession(new SampleFrame(image, _ => ""), spy);
        foreach (var (x1, y1, x2, y2) in new[] { (2, 1, 6, 4), (6, 4, 2, 1) })
        {
            session.SetSelection(x1, y1, x2, y2);
            var crop = session.Pin().Image;
            Check(crop.Width == 4 && crop.Height == 3, "Expected a 4x3 crop");
            var bgra = crop.CopyPixels();
            for (int y = 0; y < 3; y++)
            for (int x = 0; x < 4; x++)
            {
                var pixel = bgra.AsSpan((y * 4 + x) * 4, 4);
                Check(pixel.SequenceEqual(new byte[] { 0, (byte)(y + 1), (byte)(x + 2), 255 }),
                    $"Unexpected crop pixel at {x},{y}");
            }
        }
        Console.WriteLine("PASS G01");

        session.SetSelection(7, 5, 8, 6);
        Check(session.Pin().Image.CopyPixels().SequenceEqual(new byte[] { 0, 5, 7, 255 }), "Last pixel");
        session.SetSelection(3, 2, 3, 2);
        Check(!session.HasSelection, "Empty selection");
        Reject(() => session.Pin());
        Reject(() => session.ConfirmAsync().GetAwaiter().GetResult());
        Check(spy.Inputs.Count == 0, "Zero-area submission");
        Console.WriteLine("PASS G02");

        var frame = new SampleFrameSource().Load();
        session = new SelectionSession(frame, spy);
        session.SetSelection(55, 71, 665, 196);
        var pinned = session.Pin();
        var original = pinned.Image.CopyPixels();
        session.SetSelection(55, 225, 665, 350);
        Check(spy.Inputs.Count == 0, "Unexpected translation before confirmation");
        Check(session.ConfirmAsync().GetAwaiter().GetResult() == "请保存更改。", "B translation");
        Check(spy.Inputs.SequenceEqual(new[] { "Save your changes." }), "Only B should be translated");
        Console.WriteLine("PASS W01");

        session.Clear();
        Check(pinned.Text == "Read the instructions." && pinned.Image.Width == 610 && pinned.Image.Height == 125,
              "A snapshot text and size");
        var full = frame.Image.CopyPixels();
        for (int row = 0; row < 125; row++)
        {
            Check(full.AsSpan(((row + 71) * frame.Image.Width + 55) * 4, 610 * 4)
                .SequenceEqual(original.AsSpan(row * 610 * 4, 610 * 4)), $"Sample A row {row}");
        }
        Array.Clear(full);
        Check(pinned.Image.CopyPixels().SequenceEqual(original), "Pinned image changed");
        Check(new FakeTranslator().TranslateAsync(pinned.Text, default).GetAwaiter().GetResult() == "请阅读说明。",
              "Pinned A translation");
        Console.WriteLine("PASS W02");

        Check(frame.ReadText(new(180, 120, 344, 26)) == pinned.Text, "Exact A bounds");
        Check(frame.ReadText(new(180, 120, 343, 26)) == "", "One missing column");
        Check(frame.ReadText(new(55, 71, 610, 279)) == "Read the instructions.\nSave your changes.", "Row order");
        Console.WriteLine("PASS fixture bounds and row order");
        TestMonitorSeam();
        TranslationProviderCases.Run().GetAwaiter().GetResult();
    }

    private static void TestMonitorSeam()
    {
        MonitorFrame MakeFrame(int originX, byte screen)
        {
            byte[] pixels = new byte[64 * 40 * 4];
            for (int y = 0; y < 40; y++)
            for (int x = 0; x < 64; x++)
            {
                int at = (64 * y + x) * 4;
                pixels[at] = (byte)x;
                pixels[at + 1] = (byte)y;
                pixels[at + 2] = screen;
                pixels[at + 3] = 255;
            }
            return new MonitorFrame(originX, -7, new PixelImage(64, 40, pixels));
        }

        MonitorFrame[] screens = [MakeFrame(0, 2), MakeFrame(-64, 1)];
        var crop = DesktopRegion.Crop(screens, new PixelRect(-13, -4, 30, 23));
        Check(crop.Width == 30 && crop.Height == 23, "Unexpected two-screen crop dimensions");
        byte[] result = crop.CopyPixels();
        for (int y = 0; y < 23; y++)
        for (int x = 0; x < 30; x++)
        {
            bool left = x < 13;
            byte[] expected = [(byte)(left ? 51 + x : x - 13), (byte)(3 + y), (byte)(left ? 1 : 2), 255];
            Check(result.AsSpan((30 * y + x) * 4, 4).SequenceEqual(expected), $"Wrong seam pixel at {x},{y}");
        }
        Console.WriteLine("PASS R01: 690 pixels across negative-origin monitor seam");
    }

    private static void Reject(Action action)
    {
        try { action(); }
        catch (InvalidOperationException) { return; }
        throw new Exception("Empty selection was accepted");
    }

    private sealed class RecordingTranslator : ITranslator
    {
        public List<string> Inputs { get; } = [];
        public Task<string> TranslateAsync(string text, CancellationToken cancellationToken)
        {
            Inputs.Add(text);
            return new FakeTranslator().TranslateAsync(text, cancellationToken);
        }
    }
}
