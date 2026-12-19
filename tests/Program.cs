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
        if (args is ["--scroll-qr"]) { TranslationWindowCases.RunScrollQr(); return; }
        if (args is ["--region-levels", var hwnd, var left, var top, var right, var bottom, var px, var py])
        {
            var area = new PixelRect(int.Parse(left), int.Parse(top), int.Parse(right) - int.Parse(left),
                int.Parse(bottom) - int.Parse(top));
            var target = new DesktopWindowTarget(new IntPtr(long.Parse(hwnd)), area, int.Parse(px), int.Parse(py));
            var levels = Task.Run(() => DesktopCapture.FindWindowRegions(target)).GetAwaiter().GetResult();
            Console.WriteLine("LEVELS " + string.Join(" > ", levels.Select(r => $"{r.X},{r.Y},{r.Width},{r.Height}")));
            Check(levels.Length > 0, "No region found");
            return;
        }
        if (args is ["--frost-ui"])
        {
            TranslationWindowCases.RunFrostUi();
            return;
        }
        if (args.Length == 0)
        {
            var pixels = new byte[240 * 180 * 4];
            var window = new PixelRect(-240, 20, 240, 180);
            MonitorFrame Frame() => new(-240, 20, new PixelImage(240, 180, pixels));
            Check(VisualRegion.FindCard(Frame(), window, -100, 80) is null, "plain canvas");
            for (int y = 30; y < 120; y++)
                for (int x = 40; x < 200; x++)
                    pixels[(y * 240 + x) * 4] = 72;
            Check(VisualRegion.FindCard(Frame(), window, -100, 80) == new PixelRect(-200, 50, 160, 90),
                "drawn card on secondary monitor");
            Check(VisualRegion.FindCard(Frame(), window, -220, 80) is null, "outside card");
            Check(VisualRegion.FindCard(Frame(), window with { Width = 170 }, -100, 80) is null, "open edge");
            Console.WriteLine("PASS drawn card, empty canvas and clipped edge");
        }
        if (args is ["--ocr-banner", var path])
        {
            WindowsOcrLayoutCases.RunBanner(path);
            return;
        }
        if (args.SequenceEqual(new[] { "--hotkey-settings" }))
        {
            HotKeyCases.Run();
            return;
        }
        if (args is ["--hotkey-notice", var settingsPath])
        {
            HotKeyCases.RunNotice(settingsPath);
            return;
        }
        if (args is ["--folder-pin", var pinScreenshot, ..])
        {
            TranslationWindowCases.RunFolderPin(pinScreenshot, baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--folder-ocr-control"])
        {
            WindowsOcrLayoutCases.RunFolderControl();
            return;
        }
        if (args is ["--folder-icon-pin", var iconPinScreenshot])
        {
            TranslationWindowCases.RunFolderIconPin(iconPinScreenshot);
            return;
        }
        if (args is ["--folder-icon-ocr", var iconScreenshot, ..])
        {
            WindowsOcrLayoutCases.RunFolderIconOcr(iconScreenshot, baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--folder-ocr-scale", var scaledScreenshot, ..])
        {
            WindowsOcrLayoutCases.RunFolderScale(scaledScreenshot, baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--mixed-short-ocr", ..])
        {
            WindowsOcrLayoutCases.RunMixedShortLabels(baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--folder-ocr", var screenshot, ..])
        {
            WindowsOcrLayoutCases.RunFolderScreenshot(screenshot, baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--short-pin", ..])
        {
            TranslationWindowCases.RunShortPin(baseline: args.Contains("--baseline"),
                systemClipboard: args.Contains("--system-clipboard"));
            return;
        }
        if (args is ["--short-ocr", ..])
        {
            WindowsOcrLayoutCases.RunShortText(baseline: args.Contains("--baseline"),
                automatic: args.Contains("--automatic"));
            return;
        }
        if (args.SequenceEqual(new[] { "--ocr-layout" }))
        {
            WindowsOcrLayoutCases.Run();
            return;
        }
        if (args.SequenceEqual(new[] { "--translation-ui" }) ||
            args.SequenceEqual(new[] { "--translation-ui", "--no-physical-input" }))
        {
            TranslationWindowCases.Run(physicalInput: args.Length == 1);
            return;
        }
        if (args.SequenceEqual(new[] { "--pin-presentation" }))
        {
            using var plugins = new PluginFixture();
            TranslationWindowCases.RunPinPresentation();
            return;
        }
        if (args is ["--pin-short-edge", ..])
        {
            TranslationWindowCases.RunPinShortEdge(baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--pin-first-selection", ..])
        {
            TranslationWindowCases.RunFirstPinSelection(baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--pin-selection-viewport", ..])
        {
            TranslationWindowCases.RunPinViewportSelection(baseline: args.Contains("--baseline"));
            return;
        }
        if (args is ["--pin-buttons", var evidenceDirectory, ..])
        {
            TranslationWindowCases.RunPinButtons(evidenceDirectory, requireClamp: args.Contains("--require-clamp"));
            return;
        }
        if (args is ["--pin-text", ..])
        {
            TranslationWindowCases.RunPinText(physicalInput: !args.Contains("--no-physical-input"), legacy: args.Contains("--legacy"), moveGrip: args.Contains("--move-grip"),
                bottomDrag: args.Contains("--bottom-drag"), bottomBaseline: args.Contains("--bottom-baseline"));
            return;
        }
        if (args.SequenceEqual(new[] { "--toolbar-hit" }))
        {
            TranslationWindowCases.RunToolbarHit();
            return;
        }
        if (args is ["--pin-first-fixture"] or ["--pin-first-fixture", "--square-controls"])
        {
            using var plugins = new PluginFixture();
            TranslationWindowCases.RunPinPresentation(fixtureOnly: true, checkSquareControls: args.Length == 2);
            return;
        }
        ClipboardCases.Run();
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
