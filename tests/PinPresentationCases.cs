using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Desktop;
using Dodo.Windows;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

internal static partial class TranslationWindowCases
{
    internal static void RunPinPresentation(bool fixtureOnly = false, bool checkSquareControls = false)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try
            {
                if (fixtureOnly) await ExercisePinFirstFixture(checkSquareControls);
                else await ExercisePinPresentation();
            }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Pin presentation regression", failure);
    }

    private static async Task ExercisePinFirstFixture(bool checkSquareControls)
    {
        const BindingFlags instance = BindingFlags.Instance | BindingFlags.NonPublic;
        var pixels = new byte[320 * 240 * 4];
        for (var y = 0; y < 240; y++)
        for (var x = 0; x < 320; x++)
        {
            var index = (y * 320 + x) * 4;
            pixels[index] = (byte)x;
            pixels[index + 1] = (byte)y;
            pixels[index + 3] = 255;
        }
        var frame = new MonitorFrame(17, 23, new PixelImage(320, 240, pixels));
        var bounds = new PixelRect(42, 64, 80, 40);
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var recognizedImages = new List<PixelImage>();
        var ocr = new PinEdgeOcr(recognizedImages);
        DesktopWindowTarget? target = null;
        var main = new MainWindow(() => [frame], (_, _) => { }, ocr, settings, translator, () => bounds, () => target);
        var desktop = typeof(MainWindow).Assembly;
        var pinType = desktop.GetType("Dodo.Desktop.PinWindow", true)!;
        Window Pin() => Application.Current.Windows.Cast<Window>().SingleOrDefault(pinType.IsInstanceOfType);
        var clipboardSequence = GetClipboardSequenceNumber();

        void VerifyPixels(int width, int height, byte[] actual)
        {
            Require(width == bounds.Width && height == bounds.Height,
                "Image dimensions must match the injected physical bounds");
            for (var y = 0; y < bounds.Height; y++)
            {
                var offset = ((bounds.Y - frame.Y + y) * frame.Image.Width + bounds.X - frame.X) * 4;
                Require(actual.AsSpan(y * bounds.Width * 4, bounds.Width * 4)
                    .SequenceEqual(pixels.AsSpan(offset, bounds.Width * 4)), $"Captured row {y} does not match");
            }
        }

        void VerifySquareBorder(Border border, string label)
        {
            if (checkSquareControls)
                Require(border.CornerRadius == new CornerRadius(0), $"{label} must have square corners");
        }

        void VerifySquareButton(Button button, string label)
        {
            if (!checkSquareControls) return;
            button.ApplyTemplate();
            VerifySquareBorder((Border)VisualTreeHelper.GetChild(button, 0), label);
        }

        void SaveSquareEvidence(FrameworkElement control, string name, Int32Rect? crop = null)
        {
            var folder = Environment.GetEnvironmentVariable("SCREENPASTE_SQUARE_EVIDENCE");
            if (string.IsNullOrEmpty(folder)) return;
            Directory.CreateDirectory(folder);
            var root = (FrameworkElement)Window.GetWindow(control).Content;
            root.UpdateLayout();
            var origin = control.TranslatePoint(new Point(0, 0), root);
            var bitmap = new RenderTargetBitmap((int)Math.Ceiling(root.ActualWidth),
                (int)Math.Ceiling(root.ActualHeight), 96, 96, PixelFormats.Pbgra32);
            bitmap.Render(root);
            var local = crop ?? new Int32Rect(0, 0, (int)Math.Floor(control.ActualWidth),
                (int)Math.Floor(control.ActualHeight));
            var bounds = new Int32Rect((int)Math.Floor(origin.X) + local.X,
                (int)Math.Floor(origin.Y) + local.Y, local.Width, local.Height);
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(new CroppedBitmap(bitmap, bounds)));
            using var output = File.Create(Path.Combine(folder, name));
            encoder.Save(output);
        }

        static IEnumerable<GeometryDrawing> Geometries(System.Windows.Media.Drawing drawing)
        {
            if (drawing is GeometryDrawing shape) yield return shape;
            if (drawing is DrawingGroup group)
                foreach (var child in group.Children)
                    foreach (var geometry in Geometries(child)) yield return geometry;
        }

        async Task VerifyMagnifier(Window overlay, Type overlayType)
        {
            var surface = Find<FrameworkElement>(overlay, "DesktopCaptureSurface");
            var setMagnifier = overlayType.GetMethod("SetMagnifier", instance)!;
            setMagnifier.Invoke(overlay, [new Int32Rect(frame.X + 60, frame.Y + 40, 1, 1)]);
            await overlay.Dispatcher.InvokeAsync(() => overlay.UpdateLayout(), DispatcherPriority.ContextIdle);
            var panel = Geometries(VisualTreeHelper.GetDrawing(surface))
                .Select(shape => shape.Geometry)
                .OfType<RectangleGeometry>()
                .Single(shape => shape.Rect.Width == 104 && shape.Rect.Height == 118);
            Require(panel.RadiusX == 0 && panel.RadiusY == 0, "Screenshot magnifier must have square corners");
            var rect = panel.Rect;
            SaveSquareEvidence(surface, "magnifier.png", new Int32Rect((int)Math.Floor(rect.X) - 2,
                (int)Math.Floor(rect.Y) - 2, (int)rect.Width + 5, (int)rect.Height + 5));
            setMagnifier.Invoke(overlay, [null]);
        }

        void SavePinEdgeEvidence(Window pin, FrameworkElement image, string route)
        {
            var folder = Environment.GetEnvironmentVariable("SCREENPASTE_PIN_EDGE_EVIDENCE");
            if (string.IsNullOrEmpty(folder)) return;
            Directory.CreateDirectory(folder);
            var root = (FrameworkElement)pin.Content;
            var dpi = VisualTreeHelper.GetDpi(root);
            var origin = image.PointToScreen(new Point(0, 0));
            var end = image.PointToScreen(new Point(image.ActualWidth, image.ActualHeight));
            Require(Math.Abs(end.X - origin.X - bounds.Width) < 0.01 &&
                Math.Abs(end.Y - origin.Y - bounds.Height) < 0.01, "Pin edge must preserve 1:1 image sizing");
            const int padding = 8;
            var contentBounds = new Rect(padding, padding, root.ActualWidth, root.ActualHeight);
            var canvasBounds = new Rect(0, 0, root.ActualWidth + 2 * padding, root.ActualHeight + 2 * padding);
            foreach (var (name, background) in new[] { ("light", Brushes.WhiteSmoke), ("dark", Brushes.Black) })
            {
                var visual = new DrawingVisual();
                using (var drawing = visual.RenderOpen())
                {
                    drawing.DrawRectangle(background, null, canvasBounds);
                    drawing.DrawRectangle(new VisualBrush(root), null, contentBounds);
                }
                var render = new RenderTargetBitmap((int)Math.Ceiling(canvasBounds.Width * dpi.DpiScaleX),
                    (int)Math.Ceiling(canvasBounds.Height * dpi.DpiScaleY), dpi.PixelsPerInchX, dpi.PixelsPerInchY,
                    PixelFormats.Pbgra32);
                render.Render(visual);
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(render));
                using var output = File.Create(Path.Combine(folder, $"pin-{route}-{name}.png"));
                encoder.Save(output);
            }
            Console.WriteLine($"PASS PE02 {route}: {bounds.Width}x{bounds.Height} physical pixels at {dpi.DpiScaleX:P0}");
        }

        async Task VerifyPin(string route)
        {
            var pin = Pin()!;
            try
            {
                if (checkSquareControls)
                {
                    await pin.Dispatcher.InvokeAsync(() => pin.UpdateLayout(), DispatcherPriority.ContextIdle);
                    var dpi = VisualTreeHelper.GetDpi(pin);
                    Require(pin.ActualWidth * dpi.DpiScaleX <= bounds.Width + 24 &&
                        pin.ActualHeight * dpi.DpiScaleY <= bounds.Height + 24,
                        "Compact pin has no footer or minimum toolbar width");
                    Require(pin.ContextMenu.Items.OfType<MenuItem>().Any(item =>
                        AutomationProperties.GetAutomationId(item) == "PinClose"), "Context menu closes the pin");
                }
                var image = Find<System.Windows.Controls.Image>(pin, "PinnedImage");
                var bitmap = (BitmapSource)image.Source;
                var stride = bitmap.PixelWidth * 4;
                var actual = new byte[stride * bitmap.PixelHeight];
                bitmap.CopyPixels(actual, stride, 0);
                VerifyPixels(bitmap.PixelWidth, bitmap.PixelHeight, actual);
                Require(GetClipboardSequenceNumber() == clipboardSequence, "Pinning changed the clipboard sequence");
                await Until(() => recognizedImages.Count > 0, "Pin background recognition receives its source image");
                var recognized = recognizedImages.Single();
                VerifyPixels(recognized.Width, recognized.Height, recognized.CopyPixels());
                Require(GetClipboardSequenceNumber() == clipboardSequence, "Pin recognition changed the clipboard sequence");
                recognizedImages.Clear();
                if (!string.IsNullOrEmpty(Environment.GetEnvironmentVariable("SCREENPASTE_PIN_EDGE_EVIDENCE")))
                {
                    await pin.Dispatcher.InvokeAsync(() => pin.UpdateLayout(), DispatcherPriority.ContextIdle);
                    SavePinEdgeEvidence(pin, image, route);
                }
            }
            finally { pin.Close(); }
        }

        async Task SelectAndClick(string command, string action)
        {
            typeof(MainWindow).GetMethod(command, instance)!.Invoke(main, null);
            var selectionField = typeof(MainWindow).GetField("desktopSelection", instance)!;
            await Until(() => selectionField.GetValue(main) is not null, "Screenshot command opened selection");
            var selection = selectionField.GetValue(main)!;
            if (command == "StartCapture") selection.GetType().GetMethod("BeginAnnotation", instance)!.Invoke(selection, null);
            var overlayType = desktop.GetType("Dodo.Desktop.DesktopCaptureWindow", true)!;
            var overlay = Application.Current.Windows.Cast<Window>().Single(overlayType.IsInstanceOfType);
            selection.GetType().GetField("area", instance)!.SetValue(selection, bounds);
            if (checkSquareControls)
            {
                overlayType.GetMethod("UpdateSelection", instance)!.Invoke(overlay, [bounds, true, null, null]);
                var toolbar = Find<Border>(overlay, "DesktopCaptureToolbar");
                Require(toolbar.IsVisible, "Editing entry must show the screenshot toolbar");
                VerifySquareBorder(toolbar, "Screenshot toolbar");
                foreach (var button in Elements(toolbar).OfType<Button>())
                    VerifySquareButton(button, AutomationProperties.GetAutomationId(button));
                if (command == "StartTranslate")
                {
                    await overlay.Dispatcher.InvokeAsync(() => overlay.UpdateLayout(), DispatcherPriority.ContextIdle);
                    SaveSquareEvidence(toolbar, "editor-toolbar.png");
                    await VerifyMagnifier(overlay, overlayType);
                }
            }
            Find<Button>(overlay, action).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        }

        try
        {
            typeof(MainWindow).GetMethod("PinWindowAtCursor", instance)!.Invoke(main, null);
            await Until(() => Pin()?.IsVisible == true, "Injected window bounds produce an immediate pin");
            await VerifyPin("window");
            Console.WriteLine("PASS PF06: direct command pinned all pixels from exact injected bounds without touching the clipboard");

            await SelectAndClick("StartCapture", "DesktopCaptureConfirmButton");
            await Until(() => Pin()?.IsVisible == true, "Screenshot secondary pin action opened a pin");
            await VerifyPin("region");
            Console.WriteLine("PASS PF07: screenshot secondary pin action pinned the selected pixels without touching the clipboard");

            async Task<bool> CaptureKey(Key key)
            {
                typeof(MainWindow).GetMethod("StartCapture", instance)!.Invoke(main, null);
                var field = typeof(MainWindow).GetField("desktopSelection", instance)!;
                await Until(() => field.GetValue(main) != null, "Reopen region overlay");
                var overlay = Application.Current.Windows.Cast<Window>().Single(w => w.GetType().Name == "DesktopCaptureWindow");
                var input = new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(overlay),
                    Environment.TickCount, key) { RoutedEvent = Keyboard.PreviewKeyDownEvent };
                overlay.RaiseEvent(input);
                if (!input.Handled) field.GetValue(main)!.GetType().GetMethod("Cancel", instance)!.Invoke(field.GetValue(main), null);
                await Until(() => field.GetValue(main) == null, "Finish region overlay");
                return input.Handled;
            }
            Require(await CaptureKey(Key.Escape), "Cancel preserves last region");
            for (int i = 2; i < pixels.Length; i += 4) pixels[i] = 83;
            frame = new MonitorFrame(17, 23, new PixelImage(320, 240, pixels));
            Require(await CaptureKey(Key.R), "R repeats a successful region");
            await Until(() => Pin()?.IsVisible == true, "Repeat produced a pin");
            await VerifyPin("repeat");
            frame = new MonitorFrame(-303, 23, frame.Image);
            Require(!await CaptureKey(Key.R) && Pin() == null, "Layout change disables repeat");
            frame = new MonitorFrame(17, 23, frame.Image);
            Console.WriteLine("PASS R captures fresh pixels after cancellation and ignores invalid display layout");

            var cursor = Forms.Cursor.Position;
            var originalBounds = bounds;
            var originalFrame = frame;
            frame = new MonitorFrame(cursor.X - 120, cursor.Y - 100, frame.Image);
            bounds = new PixelRect(cursor.X - 80, cursor.Y - 20, 160, 40);
            var outer = new PixelRect(frame.X, frame.Y, 320, 240);
            var inner = new PixelRect(cursor.X - 20, cursor.Y - 10, 40, 20);
            target = new DesktopWindowTarget(IntPtr.Zero, outer, cursor.X, cursor.Y);
            typeof(MainWindow).GetMethod("StartCapture", instance)!.Invoke(main, null);
            var session = typeof(MainWindow).GetField("desktopSelection", instance)!;
            await Until(() => session.GetValue(main) != null, "Open overlay for level cycling");
            var selection = session.GetValue(main)!;
            var overlay = Application.Current.Windows.Cast<Window>().Single(w => w.GetType().Name == "DesktopCaptureWindow");
            var type = selection.GetType();
            var revision = type.GetField("hoverRevision", instance)!.GetValue(selection);
            type.GetMethod("RegionProbeCompleted", instance)!.Invoke(selection,
                [target.Value, revision, new[] { inner, inner, bounds, outer }]);
            PixelRect? Preview() => (PixelRect?)type.GetField("hoverArea", instance)!.GetValue(selection);
            Require(Preview() == inner, "Initially highlight smallest available rectangle");
            void Tab()
            {
                var input = new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(overlay),
                    Environment.TickCount, Key.Tab) { RoutedEvent = Keyboard.PreviewKeyDownEvent };
                overlay.RaiseEvent(input);
                Require(input.Handled, "Tab consumed by overlay");
            }
            Tab();
            Require(Preview() == bounds, "Skip duplicate cell");
            Tab();
            Require(Preview() == outer, "Reach whole window");
            Tab();
            Require(Preview() == inner, "Wrap to cell");
            for (int step = 0; step < 2; step++)
                type.GetMethod("CycleLevel", instance)!.Invoke(selection, [true]);
            Require(Preview() == bounds, "Reverse cycle to row");
            type.GetMethod("BeginDrag", instance)!.Invoke(selection, [overlay]);
            type.GetMethod("EndDrag", instance)!.Invoke(selection, [overlay]);
            await Until(() => Pin()?.IsVisible == true, "Click pins highlighted level");
            await VerifyPin("levels");
            target = null;
            frame = originalFrame;
            bounds = originalBounds;
            Console.WriteLine("PASS Tab forward, reverse, wrap, duplicate removal and exact click pixels");

            if (checkSquareControls)
            {
                await SelectAndClick("StartCapture", "DesktopCaptureCancelButton");
                var field = typeof(MainWindow).GetField("desktopSelection", instance)!;
                await Until(() => field.GetValue(main) is null, "Cancel closed the screenshot selection");
                Require(Pin() is null && GetClipboardSequenceNumber() == clipboardSequence,
                    "Cancel must preserve the clipboard and leave no pin");
            }

            await SelectAndClick("StartTranslate", "DesktopCaptureConfirmButton");
            await Until(() => Pin()?.IsVisible == true && recognizedImages.Count > 0, "Translation capture pins the selection");
            var recognizedPin = Pin()!;
            var source = Find<TextBox>(recognizedPin, "PinnedRecognitionText");
            await Until(() => source.IsVisible && source.Text == "unrevised OCR", "Translation capture shows the original text on the pin");
            var recognizedImage = recognizedImages.Single();
            VerifyPixels(recognizedImage.Width, recognizedImage.Height, recognizedImage.CopyPixels());
            Require(!source.IsReadOnly, "Recognition must show an editable source");
            await Until(() => translator.Requests.Count == 1, "Translation capture automatically submits the recognized source");
            Require(translator.Requests[0].Text == source.Text && recognizedImages.Count == 1,
                "Translation must submit the complete source without repeating OCR");
            translator.Requests[0].Result.SetResult("已翻译");
            var translation = Find<TextBox>(recognizedPin, "PinnedLiveTranslationText");
            await Until(() => translation.IsVisible && translation.Text == "已翻译", "Pin translation result");
            await recognizedPin.Dispatcher.InvokeAsync(() => recognizedPin.UpdateLayout(), DispatcherPriority.ContextIdle);
            if (checkSquareControls)
            {
                foreach (var box in new[] { source, translation })
                {
                    box.ApplyTemplate();
                    VerifySquareBorder((Border)VisualTreeHelper.GetChild(box, 0), AutomationProperties.GetAutomationId(box));
                }
                foreach (var button in Elements(recognizedPin).OfType<Button>().Where(b => b.IsVisible))
                    VerifySquareButton(button, AutomationProperties.GetAutomationId(button));
                var panel = (Border)Elements(recognizedPin).OfType<Border>().Single(b =>
                    b.Child is ScrollViewer viewer && viewer.Content is StackPanel && Elements(viewer).Contains(source));
                VerifySquareBorder(panel, "Translation panel");
                Console.WriteLine("PASS square translation panel, fields and controls");
            }
            var photo = Find<Image>(recognizedPin, "PinnedImage");
            Require(source.PointToScreen(new Point()).Y >= photo.PointToScreen(new Point(0, photo.ActualHeight)).Y &&
                translation.PointToScreen(new Point()).Y >= source.PointToScreen(new Point(0, source.ActualHeight)).Y,
                "The original must follow the image and the translation must follow the original");
            SaveSquareEvidence((FrameworkElement)recognizedPin.Content, "pin-source-and-translation.png");
            source.Text = "Edited original";
            Require(!translation.IsVisible && translation.Text.Length == 0, "Editing the original invalidates its translation");
            Click(recognizedPin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 2, "Edited original can be submitted again");
            Require(translator.Requests[1].Text == "Edited original", "The second request uses the revised source");
            Click(recognizedPin, "CancelLiveTranslationButton");
            translator.Requests[1].Result.TrySetResult("Delayed translation");
            await recognizedPin.Dispatcher.InvokeAsync(() => { }, DispatcherPriority.ApplicationIdle);
            Require(!translation.IsVisible && translation.Text.Length == 0, "A cancelled request cannot show its late translation");
            Console.WriteLine("PASS RP04 fixture: selected pixels, original text and fixed translation shown in order");
            if (checkSquareControls)
                Console.WriteLine("PASS SQ01–SQ02 fixture: compact pin, editor toolbar, action buttons and magnifier use square corners");
        }
        finally { main.Close(); }
    }

    [DllImport("user32.dll")]
    private static extern uint GetClipboardSequenceNumber();

    private sealed class PinEdgeOcr(List<PixelImage> recognizedImages) : ITextRecognizer
    {
        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
        {
            recognizedImages.Add(image);
            return Task.FromResult("unrevised OCR");
        }
    }

    private static async Task ExercisePinPresentation()
    {
        const BindingFlags instance = BindingFlags.Instance | BindingFlags.NonPublic;
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var main = new MainWindow(() => [new MonitorFrame(0, 0, new PixelImage(320, 240, new byte[320 * 240 * 4]))],
            (_, _) => { }, new FixtureOcr(), settings, translator);
        var desktop = typeof(MainWindow).Assembly;
        var commandsType = desktop.GetType("Dodo.Desktop.ShellCommands", true)!;
        var getPins = typeof(MainWindow).GetMethod("GetTrayPins", instance)!;
        var pinsType = typeof(Func<>).MakeGenericType(getPins.ReturnType);
        Action unused = () => { };
        var commands = Activator.CreateInstance(commandsType, unused,
            (Action)typeof(MainWindow).GetMethod("StartTranslate", instance)!.CreateDelegate(typeof(Action), main),
            unused,
            (Action)typeof(MainWindow).GetMethod("RestorePins", instance)!.CreateDelegate(typeof(Action), main),
            getPins.CreateDelegate(pinsType, main), unused,
            (Action)typeof(MainWindow).GetMethod("StartCapture", instance)!.CreateDelegate(typeof(Action), main), unused);
        string settingsPath = Path.GetFullPath(Path.Combine("obj", "pin-presentation-fixture", "hotkeys.json"));
        Directory.CreateDirectory(Path.GetDirectoryName(settingsPath)!);
        File.WriteAllText(settingsPath, """{"0":null,"2":null,"3":null,"4":null,"5":null}""");
        using var shell = (IDisposable)Activator.CreateInstance(desktop.GetType("Dodo.Desktop.ShellIntegration", true)!,
            instance, null, [main, commands, settingsPath, (Action<string>)(_ => { })], null)!;
        var menu = (Forms.ContextMenuStrip)shell.GetType().GetField("menu", instance)!.GetValue(shell)!;
        var closePins = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "关闭贴图");
        var restorePins = menu.Items.OfType<Forms.ToolStripMenuItem>()
            .Single(item => item.Text == "显示单独隐藏的贴图");
        var resetThrough = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "取消所有鼠标穿透");
        var toggle = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "临时隐藏贴图");
        var refresh = typeof(Forms.ToolStripDropDown).GetMethod("OnOpening", instance)!;
        void RefreshTray() => refresh.Invoke(menu, [new System.ComponentModel.CancelEventArgs()]);
        bool Closed(Window window) => new WindowInteropHelper(window).Handle == IntPtr.Zero;

        var pinType = desktop.GetType("Dodo.Desktop.PinWindow", true)!;
        var showPin = typeof(MainWindow).GetMethod("ShowPin", instance)!;
        PixelImage SolidImage(int width, int height)
        {
            var pixels = new byte[width * height * 4];
            for (var i = 0; i < pixels.Length; i += 4)
            {
                pixels[i + 2] = 255;
                pixels[i + 3] = 255;
            }
            return new PixelImage(width, height, pixels);
        }
        var image = SolidImage(80, 40);
        Window Fixture(int number, PixelImage fixture = null)
        {
            var pin = (Window)Activator.CreateInstance(pinType, instance, null,
                [fixture ?? image, new FixtureOcr(), translator, settings, number, (Action<string>)(_ => throw new Exception("Unexpected clipboard write"))], null)!;
            showPin.Invoke(main, [pin, false]);
            return pin;
        }

        var target = new Window
        {
            WindowStyle = WindowStyle.None, Background = Brushes.Blue, ShowInTaskbar = false,
            Left = 100, Top = 100, Width = 360, Height = 240, Topmost = true, ShowActivated = false
        };
        target.Show();
        try
        {
            var trayCapture = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "截图");
            trayCapture.PerformClick();
            var selection = typeof(MainWindow).GetField("desktopSelection", instance)!;
            await Until(() => selection.GetValue(main) is not null, "Tray screenshot opens the common capture");
            var session = selection.GetValue(main)!;
            session.GetType().GetMethod("Cancel", BindingFlags.Instance | BindingFlags.Public | BindingFlags.NonPublic)!.Invoke(session, null);
            await Until(() => selection.GetValue(main) is null, "Cancel closes the tray screenshot");
            Console.WriteLine("PASS RP04 fixture: tray screenshot opens the common selection and can be cancelled");
            RefreshTray();
            Require(!closePins.Enabled, "Empty tray starts disabled");
            var first = Fixture(1);
            var second = Fixture(2);
            first.Left = 120;
            first.Top = 120;
            second.Left = 120;
            second.Top = 420;
            var options = first.ContextMenu;
            void ActionFor(string id)
            {
                var item = options.Items.OfType<MenuItem>().Single(item => AutomationProperties.GetAutomationId(item) == id);
                item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, item));
            }

            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            var pinnedImage = Find<System.Windows.Controls.Image>(first, "PinnedImage");
            void RequirePhysicalSize(System.Windows.Controls.Image rendered, int width, int height)
            {
                var origin = rendered.PointToScreen(new Point(0, 0));
                var end = rendered.PointToScreen(new Point(rendered.ActualWidth, rendered.ActualHeight));
                Require(Math.Abs(end.X - origin.X - width) < 0.01 &&
                        Math.Abs(end.Y - origin.Y - height) < 0.01,
                    $"Expected {width}x{height} physical pixels, found {end.X - origin.X}x{end.Y - origin.Y}");
            }
            void Wheel(int delta)
            {
                pinnedImage.RaiseEvent(new MouseWheelEventArgs(Mouse.PrimaryDevice, Environment.TickCount, delta)
                {
                    RoutedEvent = Mouse.PreviewMouseWheelEvent
                });
                first.UpdateLayout();
            }
            RequirePhysicalSize(pinnedImage, 80, 40);
            Wheel(120);
            RequirePhysicalSize(pinnedImage, 80, 40);
            Wheel(-120);
            RequirePhysicalSize(pinnedImage, 80, 40);
            Console.WriteLine($"PASS P09: 80x40 original physical pixels at {VisualTreeHelper.GetDpi(first).PixelsPerInchX / 96:P0}; wheel preserves dimensions");
            var position = pinnedImage.PointToScreen(new Point(pinnedImage.ActualWidth / 2, pinnedImage.ActualHeight / 2));
            var screenPoint = new ScreenPoint((int)position.X, (int)position.Y);
            var firstHandle = new WindowInteropHelper(first).Handle;
            var targetHandle = new WindowInteropHelper(target).Handle;
            Require(WindowFromPoint(screenPoint) == firstHandle, "Opaque fixture must own the image point");
            await Until(() => ReadDesktopPixel(screenPoint).ToArgb() == Drawing.Color.Red.ToArgb(), "Opaque pin matches fixture pixels");
            for (var step = 0; step < 5; step++) ActionFor("PinOpacityDecrease");
            await Until(() =>
            {
                var color = ReadDesktopPixel(screenPoint);
                return Math.Abs(color.R - 128) <= 2 && color.G <= 2 && Math.Abs(color.B - 128) <= 2;
            }, "50% opacity mixes pin red and target blue");
            ActionFor("PinOpacityReset");
            await Until(() => ReadDesktopPixel(screenPoint).ToArgb() == Drawing.Color.Red.ToArgb(), "Opacity reset restores exact color");
            Require(new WindowInteropHelper(first).Handle == firstHandle, "Opacity reset recreated pin");
            Console.WriteLine("PASS P06: captured desktop pixel verifies 100%, 50% and restored 100% opacity");

            ActionFor("PinClickThrough");
            await Until(() => WindowFromPoint(screenPoint) == targetHandle, "Hit passes to controlled background");
            await Until(() => ReadDesktopPixel(screenPoint).ToArgb() == Drawing.Color.Red.ToArgb(),
                "The narrow pin stays visible at its original position in click-through");
            for (var step = 0; step < 5; step++) ActionFor("PinOpacityDecrease");
            await Until(() =>
            {
                var color = ReadDesktopPixel(screenPoint);
                return Math.Abs(color.R - 128) <= 2 && color.G <= 2 && Math.Abs(color.B - 128) <= 2;
            }, "Transparent input mirror preserves 50% opacity");
            ActionFor("PinOpacityReset");
            Wheel(120);
            RequirePhysicalSize(pinnedImage, 80, 40);
            Wheel(-120);
            RequirePhysicalSize(pinnedImage, 80, 40);
            await Until(() => ReadDesktopPixel(screenPoint).ToArgb() == Drawing.Color.Red.ToArgb(),
                "The narrow pin preserves exact screen color after wheel input in click-through");
            second.Hide();
            ActionFor("PinOpacityDecrease");
            RefreshTray();
            toggle.PerformClick();
            await Until(() => !first.IsVisible, "Temporarily hide visible pin");
            RefreshTray();
            toggle.PerformClick();
            await Until(() => first.IsVisible && !second.IsVisible && WindowFromPoint(screenPoint) == targetHandle,
                "Restore preserves click-through and individual hide");
            Require(Math.Abs(first.Opacity - 0.9) < 0.01, "Preserve opacity on temporary restore");
            ActionFor("PinOpacityReset");
            RefreshTray();
            restorePins.PerformClick();
            await Until(() => second.IsVisible, "Restore individually hidden pin");
            Require(WindowFromPoint(screenPoint) == targetHandle, "Restore does not cancel click-through");
            resetThrough.PerformClick();
            await Until(() => WindowFromPoint(screenPoint) == firstHandle, "Tray restore returns native hit to pin");
            var secondPosition = (second.Left, second.Top);
            ActionFor("PinHide");
            second.Hide();
            Require(!first.IsVisible && !second.IsVisible, "Both pins can be hidden");
            RefreshTray();
            restorePins.PerformClick();
            await Until(() => first.IsVisible && second.IsVisible, "Tray restore shows both hidden pins");
            Require((second.Left, second.Top) == secondPosition &&
                (first.Left, first.Top) == (120d, 120d), "Tray restore retains both pin positions");
            await Until(() => ReadDesktopPixel(screenPoint).ToArgb() == Drawing.Color.Red.ToArgb(),
                "The restored pin renders at the original pixel position");
            ActionFor("PinClickThrough");
            await Until(() => WindowFromPoint(screenPoint) == targetHandle, "Restored pin can enter click-through again");
            RefreshTray();
            Require(closePins.Enabled && closePins.DropDownItems.Count == 2, "Expected two numbered close items");
            var firstItem = (Forms.ToolStripMenuItem)closePins.DropDownItems[0];
            Require(firstItem.Text.Contains("1") && closePins.DropDownItems[1].Text.Contains("2"), "Close items must identify numbered fixtures");
            firstItem.PerformClick();
            await Until(() => Closed(first), "Close selected click-through pin");
            Require(second.IsVisible, "Close selection incorrectly affected the second pin");
            RefreshTray();
            Require(closePins.DropDownItems.Count == 1 && closePins.DropDownItems[0].Text.Contains("2"), "Closed pin still listed");
            Console.WriteLine("PASS P07: native hit test passes through; tray restore re-enables input; tray close affects only selected pin");

            second.Hide();
            RefreshTray();
            Require(closePins.Enabled && closePins.DropDownItems.Count == 1, "Hidden pin must remain available");
            ((Forms.ToolStripMenuItem)closePins.DropDownItems[0]).PerformClick();
            await Until(() => Closed(second), "Close hidden pin");
            RefreshTray();
            Require(!closePins.Enabled && closePins.DropDownItems.Count == 0, "Empty tray does not reset");
            Console.WriteLine("PASS P08: hidden pin closes from tray; empty tray disabled");

            var workArea = Forms.Screen.FromHandle(new WindowInteropHelper(target).Handle).WorkingArea;
            (System.Windows.Controls.Image Rendered, ScrollViewer Viewport) GetImageViewport(Window pin)
            {
                pin.UpdateLayout();
                var rendered = Find<System.Windows.Controls.Image>(pin, "PinnedImage");
                DependencyObject ancestor = rendered;
                while (ancestor is not null && ancestor is not ScrollViewer)
                    ancestor = VisualTreeHelper.GetParent(ancestor);
                Require(ancestor is ScrollViewer, "Pin has no scroll viewport");
                return (rendered, (ScrollViewer)ancestor!);
            }
            var tall = SolidImage(80, workArea.Height - 150);
            var fitting = Fixture(3, tall);
            try
            {
                var (rendered, viewport) = GetImageViewport(fitting);
                RequirePhysicalSize(rendered, tall.Width, tall.Height);
                Require(viewport.ScrollableHeight == 0, "Fitting tall pin should have no vertical scroll");
            }
            finally { fitting.Close(); }
            var wide = SolidImage(workArea.Width + 64, workArea.Height + 64);
            var oversized = Fixture(4, wide);
            try
            {
                var (rendered, viewport) = GetImageViewport(oversized);
                RequirePhysicalSize(rendered, wide.Width, wide.Height);
                Require(viewport.ScrollableWidth > 0 && viewport.ScrollableHeight > 0,
                    "Oversized pin must scroll on both axes");
                viewport.ScrollToRightEnd();
                viewport.ScrollToBottom();
                oversized.UpdateLayout();
                Require(viewport.HorizontalOffset > 0 && viewport.VerticalOffset > 0,
                    "Oversized pin did not reach a scrolled position");
                Console.WriteLine("PASS P10: fitting tall pin needs no vertical scrolling; oversized pin keeps physical size and scrolls on both axes");
            }
            finally { oversized.Close(); }

            var recent = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "最近关闭");
            var pointer = Forms.Cursor.Position;
            try
            {
                var hover = Fixture(100, SolidImage(320, 180));
                hover.Left = 160;
                hover.Top = 160;
                await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                var picture = Find<Image>(hover, "PinnedImage");
                await ActivatePinForMouse(hover, picture, new WindowInteropHelper(hover).Handle);
                target.Left = 520;
                target.Activate();
                await Until(() => target.IsActive && !hover.IsActive, "Other window active before hovering");
                var button = Find<Button>(hover, "PinHoverClose");
                var middle = picture.PointToScreen(new Point(40, 40));
                var corner = picture.PointToScreen(new Point(picture.ActualWidth - 16, 16));
                SendMouse(0, middle);
                await Until(() => !button.IsVisible, "Close hidden over text");
                SendMouse(0, corner);
                await Until(() => button.IsVisible && button.IsMouseOver, "Close appears at upper right");
                SendMouse(0, middle);
                await Until(() => !button.IsVisible, "Moving away hides close");
                SendMouse(0, corner);
                await Until(() => button.IsMouseOver, "Close again");
                Require(WindowFromPoint(new ScreenPoint((int)corner.X, (int)corner.Y)) ==
                    new WindowInteropHelper(hover).Handle, "Close click targets only test image");
                await Task.Delay(180);
                Require(button.IsMouseOver && WindowFromPoint(new ScreenPoint(Forms.Cursor.Position.X, Forms.Cursor.Position.Y)) ==
                    new WindowInteropHelper(hover).Handle, "Mouse still over fixture");
                SendPinTextMouse(2);
                await Task.Delay(80);
                SendPinTextMouse(4);
                await Until(() => Closed(hover), "Physical click closes pin");
                RefreshTray();
                Require(recent.DropDownItems[0].Text.Contains("320×180"), "Hover close adds image");
                Console.WriteLine("PASS upper-right hover, leave, click and history");
                var tiny = Fixture(99, SolidImage(24, 18));
                await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                var smallImage = Find<Image>(tiny, "PinnedImage");
                RequirePhysicalSize(smallImage, 24, 18);
                SendMouse(0, smallImage.PointToScreen(new Point(smallImage.ActualWidth - 3, 3)));
                await Until(() => Find<Button>(tiny, "PinHoverClose").IsMouseOver, "Tiny screenshot hover");
                tiny.Close();
                Console.WriteLine("PASS 24 x 18 hover without extra padding");
                for (int i = 0; i < 11; i++)
                {
                    var entry = Fixture(101 + i, SolidImage(80 + i, 40));
                    entry.Left = 178;
                    entry.Top = 192;
                    entry.Close();
                }
                var hidden = Fixture(112);
                hidden.Hide();
                RefreshTray();
                Require(recent.Enabled && recent.DropDownItems.Count == 12 &&
                    recent.DropDownItems[0].Text.Contains("90×40") && recent.DropDownItems[9].Text.Contains("81×40")
                    && recent.DropDownItems[0].Image != null, "Latest ten in order, hide excluded");
                recent.DropDownItems[0].PerformClick();
                await Until(() => Application.Current.Windows.Cast<Window>().Any(w => pinType.IsInstanceOfType(w) && w.IsVisible),
                    "Restore image from tray");
                var restored = Application.Current.Windows.Cast<Window>().Single(w => pinType.IsInstanceOfType(w) && w.IsVisible);
                await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                RequirePhysicalSize(Find<Image>(restored, "PinnedImage"), 90, 40);
                Require(Math.Abs(restored.Left - 178) < 1 && Math.Abs(restored.Top - 192) < 1, "Reopen at saved position");
                hidden.Show();
                hidden.Left = restored.Left + restored.ActualWidth + 4;
                hidden.Top = restored.Top + 3;
                await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
                pinType.GetMethod("SnapAfterMove", instance)!.Invoke(hidden, null);
                Require(Math.Abs(hidden.Left - restored.Left - restored.ActualWidth) < 1 &&
                    Math.Abs(hidden.Top - restored.Top) < 1, "Snap adjacent edges and align top");
                hidden.Hide();
                RefreshTray();
                Require(recent.DropDownItems.Count == 11, "Restored image no longer in closed list");
                restored.Close();
                RefreshTray();
                Require(recent.DropDownItems.Count == 12 && recent.DropDownItems[0].Text.Contains("90×40"),
                    "Reclosed image returns to front");
                hidden.Close();
                Console.WriteLine("PASS tray history thumbnail, ten-image limit, order, hide, original size and reclose");
                var undo = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "恢复上次关闭的贴图");
                undo.PerformClick();
                await Until(() => Application.Current.Windows.Cast<Window>().Any(w => pinType.IsInstanceOfType(w) && w.IsVisible),
                    "Undo last close via tray");
                var latest = Application.Current.Windows.Cast<Window>().Single(w => pinType.IsInstanceOfType(w) && w.IsVisible);
                RequirePhysicalSize(Find<Image>(latest, "PinnedImage"), 80, 40);
                latest.Close();
                var historyPath = Path.Combine(Path.GetDirectoryName(settingsPath)!, Guid.NewGuid().ToString("N") + ".dat");
                var store = Activator.CreateInstance(desktop.GetType("Dodo.Desktop.PinHistoryStore", true)!, historyPath)!;
                var attach = typeof(MainWindow).GetMethod("AttachHistory", instance)!;
                var history = typeof(MainWindow).GetProperty("RecentPins", instance)!;
                var setting = typeof(MainWindow).GetField("rememberHistory", instance)!;
                void SetHistory(MainWindow window, bool value)
                {
                    var box = (CheckBox)setting.GetValue(window)!;
                    box.IsChecked = value;
                    box.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent));
                }
                attach.Invoke(main, [store]);
                Require(!File.Exists(historyPath), "History is memory-only by default");
                SetHistory(main, true);
                main.Close();
                Require(File.ReadAllBytes(historyPath).Length > 4, "Exit persists opted-in history");
                var reopened = new MainWindow(() => [], (_, _) => { }, new FixtureOcr(), settings, translator);
                try
                {
                    attach.Invoke(reopened, [store]);
                    var entries = (System.Collections.IList)history.GetValue(reopened)!;
                    Require(entries.Count == 10, "Encrypted history loaded");
                    var saved = (PixelImage)entries[0].GetType().GetProperty("Image")!.GetValue(entries[0])!;
                    Require(saved.CopyPixels().SequenceEqual(image.CopyPixels()), "Encrypted pixels round-trip");
                    typeof(MainWindow).GetMethod("ClearHistory", instance)!.Invoke(reopened, null);
                    Require(entries.Count == 0, "Clear history");
                    SetHistory(reopened, false);
                    Require(!File.Exists(historyPath), "Disabling storage removes the history file");
                    Console.WriteLine("PASS undo, encrypted history round-trip, clear and opt out");
                }
                finally { reopened.Close(); }
            }
            finally { Forms.Cursor.Position = pointer; }
        }
        finally { main.Close(); target.Close(); }
    }

    internal static void RunToolbarHit()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception? failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ProbeToolbarHits(); }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Toolbar hit probe", failure);
    }

    private static async Task ProbeToolbarHits()
    {
        const BindingFlags instance = BindingFlags.Instance | BindingFlags.NonPublic;
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var screen = SystemParameters.WorkArea;
        int width = Math.Max(200, (int)screen.Width);
        int height = Math.Max(200, (int)screen.Height);
        var pixels = new byte[width * height * 4];
        for (var i = 3; i < pixels.Length; i += 4) pixels[i] = 255;
        var frame = new MonitorFrame((int)screen.Left, (int)screen.Top, new PixelImage(width, height, pixels));
        var main = new MainWindow(() => [frame], DesktopCapture.PlaceWindow, new FixtureOcr(), settings, translator);
        main.Show();
        try
        {
            typeof(MainWindow).GetMethod("StartCapture", instance)!.Invoke(main, null);
            var selectionField = typeof(MainWindow).GetField("desktopSelection", instance)!;
            await Until(() => selectionField.GetValue(main) is not null, "Copy selection opened");
            var selection = selectionField.GetValue(main)!;
            var overlayType = typeof(MainWindow).Assembly.GetType("Dodo.Desktop.DesktopCaptureWindow", true)!;
            var overlay = Application.Current.Windows.Cast<Window>().Single(overlayType.IsInstanceOfType);
            selection.GetType().GetMethod("BeginAnnotation", instance)!.Invoke(selection, null);
            var bounds = new PixelRect(80, 80, 420, 220);
            selection.GetType().GetField("area", instance)!.SetValue(selection, bounds);
            overlayType.GetMethod("UpdateSelection", instance)!.Invoke(overlay, [bounds, true, null, null]);
            await overlay.Dispatcher.InvokeAsync(() => overlay.UpdateLayout(), DispatcherPriority.ContextIdle);
            var toolbar = Find<Border>(overlay, "DesktopCaptureToolbar");
            Console.WriteLine($"dpi={VisualTreeHelper.GetDpi(overlay).PixelsPerInchX}");
            Console.WriteLine($"capture toolbar visible={toolbar.IsVisible} size={toolbar.ActualWidth:0.#}x{toolbar.ActualHeight:0.#} " +
                $"at={toolbar.PointToScreen(new Point())}");
            foreach (var button in Elements(toolbar).OfType<Button>().Take(6))
                ReportHit(overlay, button, "capture");
            var confirm = Find<Button>(overlay, "DesktopCaptureConfirmButton");
            var folder = Path.Combine("obj", "toolbar-hit");
            Directory.CreateDirectory(folder);
            SaveVisual(toolbar, Path.Combine(folder, "capture-toolbar.png"));
            SaveVisual((FrameworkElement)overlay.Content, Path.Combine(folder, "capture-window.png"));
            var clicked = false;
            var cancel = Find<Button>(overlay, "DesktopCaptureCancelButton");
            cancel.Click += (_, _) => clicked = true;
            var point = cancel.PointToScreen(new Point(cancel.ActualWidth / 2, cancel.ActualHeight / 2));
            var native = new ScreenPoint((int)Math.Round(point.X), (int)Math.Round(point.Y));
            var overlayHandle = new WindowInteropHelper(overlay).Handle;
            Console.WriteLine($"cancel screen={native} windowFromPoint={WindowFromPoint(native) == overlayHandle} foreground={GetForegroundWindow() == overlayHandle}");
            System.Windows.Forms.Cursor.Position = new System.Drawing.Point(native.X, native.Y);
            SendClick();
            await Task.Delay(200);
            Console.WriteLine($"cancel Click fired={clicked} overlay closed={overlay.IsVisible == false}");
        }
        finally { main.Close(); }

        var type = typeof(MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var bitmap = new byte[160 * 90 * 4];
        for (var i = 3; i < bitmap.Length; i += 4) bitmap[i] = 255;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [new PixelImage(160, 90, bitmap), new FixtureOcr(), translator, settings, 1, (Action<string>)(_ => { })], null)!;
        pin.Left = 80;
        pin.Top = 80;
        pin.Show();
        try
        {
            pin.Activate();
            await pin.Dispatcher.InvokeAsync(() => pin.UpdateLayout(), DispatcherPriority.ContextIdle);
            SaveVisual((FrameworkElement)pin.Content, Path.Combine("obj", "toolbar-hit", "pin.png"));
            Require(pin.ContextMenu != null && !Elements(pin).OfType<FrameworkElement>().Any(el =>
                AutomationProperties.GetAutomationId(el) is "PinDragHandle" or "PinOptionsButton" or "ClosePinButton"),
                "Pin only exposes context actions");
        }
        finally { if (pin.IsVisible) pin.Close(); }
    }

    private static void SaveVisual(FrameworkElement element, string path)
    {
        element.UpdateLayout();
        var width = Math.Max(1, (int)Math.Ceiling(element.ActualWidth));
        var height = Math.Max(1, (int)Math.Ceiling(element.ActualHeight));
        var bitmap = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(element);
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var output = File.Create(path);
        encoder.Save(output);
    }

    private static void SampleButton(Window window, Button button, string label)
    {
        var border = (FrameworkElement)VisualTreeHelper.GetChild(button, 0);
        Console.WriteLine($"{label} button={button.ActualWidth:0.#}x{button.ActualHeight:0.#} border={border.ActualWidth:0.#}x{border.ActualHeight:0.#}");
        foreach (var (name, point) in new[]
        {
            ("center", new Point(button.ActualWidth / 2, button.ActualHeight / 2)),
            ("pad-left", new Point(2, button.ActualHeight / 2)),
            ("pad-right", new Point(button.ActualWidth - 2, button.ActualHeight / 2)),
            ("pad-top", new Point(button.ActualWidth / 2, 2)),
            ("pad-bottom", new Point(button.ActualWidth / 2, button.ActualHeight - 2))
        })
        {
            var hit = window.InputHitTest(window.PointFromScreen(button.PointToScreen(point))) as DependencyObject;
            var inside = hit != null && (ReferenceEquals(hit, button) || button.IsAncestorOf(hit));
            Console.WriteLine($"  {label} {name} inside={inside} hit={Describe(hit)}");
        }
    }

    private static void ReportHit(Window window, Button button, string kind)
    {
        var center = new Point(button.ActualWidth / 2, button.ActualHeight / 2);
        var hit = window.InputHitTest(window.PointFromScreen(button.PointToScreen(center))) as DependencyObject;
        var id = AutomationProperties.GetAutomationId(button);
        Console.WriteLine($"{kind} {id} enabled={button.IsEnabled} hitVisible={button.IsHitTestVisible} " +
            $"size={button.ActualWidth:0.#}x{button.ActualHeight:0.#} bg={button.Background} " +
            $"hit={Describe(hit)} inside={hit != null && (ReferenceEquals(hit, button) || button.IsAncestorOf(hit))}");
    }

    private static string Describe(DependencyObject? hit)
    {
        if (hit is null) return "none";
        var names = new List<string>();
        for (DependencyObject? node = hit; node != null && names.Count < 6; node = VisualTreeHelper.GetParent(node))
        {
            var id = node is FrameworkElement element ? AutomationProperties.GetAutomationId(element) : "";
            names.Add(string.IsNullOrEmpty(id) ? node.GetType().Name : id);
        }
        return string.Join(">", names);
    }

    private static void SendClick()
    {
        SendMouse(2, new Point(0, 0), move: false);
        SendMouse(4, new Point(0, 0), move: false);
    }

    private static void SendMouse(uint flags, Point point, bool move = true)
    {
        var inputs = new List<Input>();
        if (move)
        {
            System.Windows.Forms.Cursor.Position = new System.Drawing.Point((int)Math.Round(point.X), (int)Math.Round(point.Y));
        }
        if (flags != 0)
            inputs.Add(new Input { Data = new Payload { Mouse = new MouseInput { Flags = flags } } });
        if (inputs.Count > 0)
            SendInput((uint)inputs.Count, inputs.ToArray(), Marshal.SizeOf<Input>());
    }

    private static Drawing.Color ReadDesktopPixel(ScreenPoint point)
    {
        using var bitmap = new Drawing.Bitmap(1, 1);
        using var graphics = Drawing.Graphics.FromImage(bitmap);
        graphics.CopyFromScreen(point.X, point.Y, 0, 0, new Drawing.Size(1, 1),
            Drawing.CopyPixelOperation.SourceCopy);
        return bitmap.GetPixel(0, 0);
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly record struct ScreenPoint(int X, int Y);

    [DllImport("user32.dll")]
    private static extern IntPtr WindowFromPoint(ScreenPoint point);
}
