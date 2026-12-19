using System.IO;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Dodo.Desktop;
using Dodo.Core;

internal static partial class TranslationWindowCases
{
    internal static void RunFrostUi()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
#pragma warning disable WPF0001
        app.ThemeMode = ThemeMode.Light;
#pragma warning restore WPF0001
        Exception error = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ExerciseFrostUi(); }
            catch (Exception ex) { error = ex; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (error != null) throw error;
        Console.WriteLine("PASS preview windows closed");
    }

    private static async Task ExerciseFrostUi()
    {
        const BindingFlags flags = BindingFlags.NonPublic | BindingFlags.Public | BindingFlags.Instance;
        var assembly = typeof(MainWindow).Assembly;
        var settings = new MemorySettings();
        var pointer = System.Windows.Forms.Cursor.Position;
        var dir = Directory.CreateDirectory(Path.Combine("obj", "frost-ui")).FullName;
        using var plugins = new PluginFixture();
        var languageFile = Path.Combine(dir, Guid.NewGuid().ToString("N") + ".txt");
        var ocr = new RecognitionOptions(languageFile);
        var main = new MainWindow(() => [], (_, _) => {}, ocr, settings, new ControlledTranslator(settings));
        main.Topmost = true;
        main.Show();
        var background = main.Background.Clone();
        background.Opacity = 1;
        ((Panel)main.Content).Background = background;
        try
        {
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            SaveVisual((FrameworkElement)main.Content, Path.Combine(dir, "general.png"));
            Require(!Elements(main).Any(e => System.Windows.Automation.AutomationProperties.GetAutomationId(e) == "RecognitionSettingsNav"), "No separate language navigation");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            var lang = Find<ComboBox>(main, "VisionLocalLanguage");
            Require(lang.ActualWidth is >= 120 and <= 197, "Compact OCR language selector");
            SaveVisual((FrameworkElement)main.Content, Path.Combine(dir, "ocr.png"));
            var langCenter = lang.PointToScreen(new Point(lang.ActualWidth / 2, lang.ActualHeight / 2));
            var mainHandle = new System.Windows.Interop.WindowInteropHelper(main).Handle;
            main.Activate();
            if (!main.IsActive)
            {
                var safe = main.PointToScreen(new Point(40, 300));
                SendMouse(0, safe);
                Require(WindowFromPoint(new ScreenPoint((int)safe.X, (int)safe.Y)) == mainHandle, "Foreground test");
                SendClick();
                await Until(() => main.IsActive, "Activate settings test");
            }
            SendMouse(0, langCenter);
            await Task.Delay(120);
            Require(WindowFromPoint(new ScreenPoint((int)langCenter.X, (int)langCenter.Y)) == mainHandle,
                "Test picker is unobstructed");
            SendPinTextMouse(2);
            await Task.Delay(70);
            SendPinTextMouse(4);
            await Until(() => lang.IsDropDownOpen, "Mouse opens combo");
            await Task.Delay(250);
            var list = (Popup)lang.Template.FindName("PART_Popup", lang);
            Require(list.IsOpen && list.Child.RenderSize.Width >= lang.ActualWidth - 1, "Accessible picker width");
            SaveVisual((FrameworkElement)list.Child, Path.Combine(dir, "picker.png"));
            var last = (ComboBoxItem)lang.ItemContainerGenerator.ContainerFromIndex(4);
            var lastPoint = last.PointToScreen(new Point(last.ActualWidth / 2, last.ActualHeight / 2));
            SendMouse(0, lastPoint);
            await Until(() => last.IsMouseOver, "Moving onto dropdown option");
            SendClick();
            await Until(() => lang.SelectedIndex == 4 && !lang.IsDropDownOpen, "Language chosen");
            await Task.Delay(250);
            Require(new RecognitionOptions(languageFile).Language == Dodo.Core.OcrLanguage.Korean, "Local language saved immediately");
            File.Delete(languageFile);
            Directory.CreateDirectory(languageFile);
            lang.SelectedIndex = 1;
            Require(lang.SelectedIndex == 4 && Find<TextBlock>(main, "VisionSettingsStatus").Text.Length > 0, "Failed save restores language");
            Directory.Delete(languageFile);
            Click(main, "TranslationSettingsNav");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            SaveVisual((FrameworkElement)main.Content, Path.Combine(dir, "settings.png"));
            var page = Find<ScrollViewer>(main, "SettingsView");
            Require(page.ScrollableHeight < 1, "Translation page fits the standard window");
            main.MinHeight = 0; // Simulate a work area below the normal desktop minimum.
            main.Height = 310;
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(page.ScrollableHeight > 0, "Shortened page scrolls");
        }
        finally { main.Hide(); System.Windows.Forms.Cursor.Position = pointer; }

        using var client = new System.Net.Http.HttpClient();
        var configured = Activator.CreateInstance(assembly.GetType("Dodo.Desktop.ConfiguredTranslator", true)!,
            flags, null, [client, new Dodo.Windows.TranslationSettings()], null);
        var pixels = new byte[1000 * 1050 * 4];
        for (int p = 0; p < pixels.Length; p += 4)
        {
            var shade = (byte)((p / 4000 % 36 < 16 && (p / 4) % 18 < 14) ? 255 : 25);
            pixels[p] = pixels[p + 1] = pixels[p + 2] = shade;
            pixels[p + 3] = 255;
        }
        var pin = (Window)Activator.CreateInstance(assembly.GetType("Dodo.Desktop.PinWindow", true)!, flags, null,
            [new PixelImage(1000,1050,pixels),new FixtureOcr(),configured,settings,1,(Action<string>)(_=>{})],null)!;
        pin.WindowStartupLocation = WindowStartupLocation.CenterScreen;
        pin.Show();
        try
        {
            var menu = pin.ContextMenu;
            menu.PlacementTarget = pin;
            menu.Placement = PlacementMode.Center;
            menu.IsOpen = true;
            await Task.Delay(350);
            Require(menu.IsVisible && Find<MenuItem>(menu, "PinTopmost").IsChecked, "Topmost tick");
            var dpi = VisualTreeHelper.GetDpi(menu);
            var screen = menu.PointToScreen(new Point());
            var width = (int)Math.Floor(menu.ActualWidth * dpi.DpiScaleX);
            var height = (int)Math.Floor(menu.ActualHeight * dpi.DpiScaleY);
            var window = new System.Windows.Interop.WindowInteropHelper(pin).Handle;
            var pos = pin.PointToScreen(new Point());
            Require(screen.X >= pos.X && screen.Y >= pos.Y && window != IntPtr.Zero, "Popup on test image");
            var root = (System.Windows.Interop.HwndSource)PresentationSource.FromVisual(menu);
            Require(WindowFromPoint(new ScreenPoint((int)screen.X + 36, (int)screen.Y + 36)) == root.Handle,
                "Only capture the test popup");
            using (var desktop = new System.Drawing.Bitmap(width - 12, height - 12))
            {
                using (var g = System.Drawing.Graphics.FromImage(desktop))
                    g.CopyFromScreen((int)screen.X + 6, (int)screen.Y + 6, 0, 0, desktop.Size);
                for (int y = 20; y < desktop.Height - 20; ++y)
                    Require(desktop.GetPixel(6, y).R >= 224, "No dark test stripes through the menu");
                desktop.Save(Path.Combine(dir, "actual.png"), System.Drawing.Imaging.ImageFormat.Png);
            }
            var shot = new RenderTargetBitmap(width, height, dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
            shot.Render(menu);
            var buffer = new byte[width * height * 4];
            shot.CopyPixels(buffer, width * 4, 0);
            for (int y = 22; y < height - 22; y++)
                for (int x = 22; x < width - 22; x++)
                    Require(buffer[(y * width + x) * 4 + 3] == 255, "Popup interior must be opaque");
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(shot));
            using (var output = File.Create(Path.Combine(dir, "menu.png"))) encoder.Save(output);
            Console.WriteLine($"PASS Light theme popup {width}x{height}, opaque interior, checked pin and settings picker");
            menu.IsOpen = false;
            await Task.Delay(250);
        }
        finally { pin.Close(); main.Close(); }
    }
}
