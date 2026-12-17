using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;
using Dodo.Desktop;
using Dodo.Windows;
using ZXing;

internal static partial class TranslationWindowCases
{
    internal static void RunScrollQr()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ExerciseScrollQr(); }
            catch (Exception ex) { failure = ex; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Scroll / QR regression", failure);
    }

    private static async Task ExerciseScrollQr()
    {
        const BindingFlags flags = BindingFlags.Instance | BindingFlags.NonPublic;
        var assembly = typeof(MainWindow).Assembly;
        var pixels = new byte[384 * 1100 * 4];
        new Random(43).NextBytes(pixels);
        for (int i = 3; i < pixels.Length; i += 4) pixels[i] = 255;
        var page = new PixelImage(384, 1100, pixels);
        PixelImage Part(int y) => page.Crop(new PixelRect(0, y, 384, 400));
        var stitch = new ScrollStitcher(Part(0));
        Require(stitch.Append(Part(0)) == ScrollStep.Same && stitch.Append(Part(151)) == ScrollStep.Added &&
            stitch.Append(Part(31)) == ScrollStep.Unmatched && stitch.Append(Part(700)) == ScrollStep.Unmatched &&
            stitch.Append(Part(450)) == ScrollStep.Added && stitch.Append(Part(700)) == ScrollStep.Added &&
            stitch.Finish().SamePixels(page), "No lost or duplicated pixels, reverse and excessive scroll refused");
        var repeated = new byte[100 * 400 * 4];
        for (int i = 0; i < 400; i++) repeated[i * 400] = (byte)(i % 16);
        var pattern = new PixelImage(100, 400, repeated);
        Require(new ScrollStitcher(pattern.Crop(new(0, 0, 100, 270))).Append(pattern.Crop(new(0, 3, 100, 270))) ==
            ScrollStep.Unmatched, "Reject ambiguous repetition");
        Console.WriteLine("PASS exact pixel stitching, duplicate, reverse, skipped, repeated rows");

        var picture = new Image { Source = BitmapSource.Create(384, 1100, 96, 96, PixelFormats.Bgra32, null, pixels, 384 * 4),
            Stretch = Stretch.None, VerticalAlignment = VerticalAlignment.Top };
        var view = new ScrollViewer { Content = picture, VerticalScrollBarVisibility = ScrollBarVisibility.Hidden };
        var target = new Window { WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize,
            Width = 380, Height = 300, Topmost = true, Left = 90, Top = 180, Content = view };
        target.Show();
        Window bar = null;
        try
        {
            await Task.Delay(350);
            var origin = target.PointToScreen(new Point(20, 20));
            var area = new PixelRect((int)origin.X, (int)origin.Y, 270, 240);
            var first = DesktopCapture.CaptureArea(area);
            var type = assembly.GetType("Dodo.Desktop.ScrollCaptureWindow", true);
            bar = (Window)Activator.CreateInstance(type, flags, null, [area, first], null);
            var completion = (Task<PixelImage>)type.GetProperty("Completion", flags).GetValue(bar);
            bar.Show();
            await Task.Delay(350);
            view.ScrollToVerticalOffset(64);
            await Task.Delay(950);
            var last = DesktopCapture.CaptureArea(area);
            var message = Find<TextBlock>(bar, "ScrollProgress").Text;
            Console.WriteLine("Scroll test: " + message);
            Click(bar, "ScrollFinish");
            var actual = await completion;
            Require(actual.Height > first.Height && actual.Crop(new(0, 0, 270, 240)).SamePixels(first)
                && actual.Crop(new(0, actual.Height - 240, 270, 240)).SamePixels(last), "Live WPF viewport stitched in physical pixels");
        }
        finally { if (bar?.IsVisible == true) bar.Close(); target.Close(); }

        var matrix = new ZXing.QrCode.QRCodeWriter().encode("https://example.invalid/Capin", BarcodeFormat.QR_CODE, 256, 256);
        var code = new byte[256 * 256 * 4];
        for (int i = 0; i < 256 * 256; i++)
        {
            code[i * 4] = code[i * 4 + 1] = code[i * 4 + 2] = matrix[i % 256, i / 256] ? (byte)0 : (byte)255;
            code[i * 4 + 3] = 255;
        }
        var settings = new MemorySettings();
        var pin = (Window)Activator.CreateInstance(assembly.GetType("Dodo.Desktop.PinWindow", true), flags, null,
            [new PixelImage(256,256,code), new FixtureOcr(), new ControlledTranslator(settings), settings, 1, (Action<string>)(_=>{})], null);
        var seq = GetClipboardSequenceNumber();
        pin.Show();
        try
        {
            OpenPinTextFromMenu(pin, "PinQr");
            await Until(() => pin.OwnedWindows.Count == 1 && Find<TextBox>(pin.OwnedWindows[0], "QrContent").Text ==
                "https://example.invalid/Capin", "Decode QR from pin menu");
            Require(seq == GetClipboardSequenceNumber(), "No implicit clipboard writes");
            Click(pin.OwnedWindows[0], "QrClose");
            Require(pin.IsVisible, "Keep source pin");
            Console.WriteLine("PASS live scroll and QR menu, exact result, unchanged clipboard");
        }
        finally { pin.Close(); }
    }
}
