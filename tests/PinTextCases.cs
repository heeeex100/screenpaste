using System.Reflection;
using System.Runtime.InteropServices;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;
using Dodo.Windows;

internal static partial class TranslationWindowCases
{
    internal static void RunPinText(bool physicalInput, bool legacy, bool moveGrip, bool bottomDrag, bool bottomBaseline)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ExercisePinText(physicalInput, legacy, moveGrip, bottomDrag, bottomBaseline); }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Pin text regression", failure);
    }

    private static async Task ExercisePinText(bool physicalInput, bool legacy, bool moveGrip, bool bottomDrag, bool bottomBaseline)
    {
        var clipboard = new List<string>();
        var copiedImages = new List<PixelImage>();
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        const int width = 360, height = 180;
        var snapshot = WindowsOcrLayoutCases.Draw([
            (20, 20, "Read"), (100, 20, "this"), (180, 20, "page"),
            (20, 90, "Save"), (100, 90, "your"), (180, 90, "work")
        ], width, height);
        var pixels = snapshot.CopyPixels();
        var layout = new RecognizedTextLayout("Read this page\nSave your work", [
            new(0, 4, 20, 20, 58, 36), new(5, 4, 100, 20, 58, 36), new(10, 4, 180, 20, 58, 36),
            new(15, 4, 20, 90, 58, 36), new(20, 4, 100, 90, 58, 36), new(25, 4, 180, 90, 58, 36),
        ]);

        Window Open(ITextLayoutRecognizer ocr)
        {
            var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
                [snapshot, ocr, translator, settings, 1, (Action<string>)clipboard.Add], null)!;
            type.GetProperty("ImageClipboard", BindingFlags.Instance | BindingFlags.NonPublic)!
                .SetValue(pin, (Action<PixelImage>)copiedImages.Add);
            pin.ShowActivated = physicalInput;
            var workArea = SystemParameters.WorkArea;
            pin.Left = workArea.Left + workArea.Width / 4;
            pin.Top = workArea.Top + workArea.Height / 4;
            pin.Show();
            return pin;
        }

        var pending = new PinTextOcr();
        // A shell-launched test process may not own the foreground. Simulate the
        // active selection surface first, without clicking the resulting pin.
        Window pin;
        if (physicalInput && !legacy)
        {
            var target = new Image();
            var overlay = new Window { Content = target, Width = 320, Height = 200, Topmost = true,
                WindowStartupLocation = WindowStartupLocation.CenterScreen, Title = "Capin · 框选测试" };
            overlay.Show();
            try
            {
                await ActivatePinForMouse(overlay, target, new WindowInteropHelper(overlay).Handle);
                pin = Open(pending);
                pin.Activate();
            }
            finally { overlay.Close(); }
        }
        else pin = Open(pending);
        try
        {
            await Until(() => pending.Input != null, "Background OCR starts without using the sidebar");
            Require(pending.Input.Width == width && pending.Input.Height == height &&
                pending.Input.CopyPixels().SequenceEqual(pixels) && clipboard.Count == 0,
                "Background OCR consumes the original image and leaves the clipboard unchanged");
            var image = Find<Image>(pin, "PinnedImage");
            var bitmap = (BitmapSource)image.Source;
            var output = new byte[pixels.Length];
            bitmap.CopyPixels(output, width * 4, 0);
            Require(output.SequenceEqual(pixels), "Displayed bitmap pixels match original");
            if (!legacy)
            {
                Require(!HasVisible(pin, "PinnedBackgroundRecognitionStatus"), "Fast start has no OCR wait hint");
                var hint = Find<TextBlock>(pin, "PinnedBackgroundRecognitionStatus");
                await Until(() => hint.IsVisible && hint.Text == "识别中", "Slow OCR updates its passive wait status");
                Require(!hint.IsHitTestVisible && !hint.Focusable, "Wait hint never intercepts input");
                CheckSelectionOnly(pin);
                if (physicalInput)
                {
                    var handle = new WindowInteropHelper(pin).Handle;
                    await Until(() => GetForegroundWindow() == handle, "Pin takes focus automatically");
                    Require(copiedImages.Count == 0, "Opening a pin does not copy");
                    PinTextCopy(handle);
                    await Until(() => copiedImages.Count == 1, "Immediate Ctrl+C before mouse input");
                    Require(copiedImages[0].CopyPixels().SequenceEqual(pixels), "First Ctrl+C copies unmodified pixels");
                    Console.WriteLine("PASS Ctrl+C copies the new pin before the first mouse click.");
                }
                if (physicalInput) await CheckStationary(pin, "pending");
            }
            pending.Result.SetResult(layout);
            var layer = (Panel)VisualTreeHelper.GetParent(image);
            var highlight = layer.Children.Cast<FrameworkElement>()
                .Single(element => element.GetType().Name == "PinImageTextSelection");
            const BindingFlags members = BindingFlags.Instance | BindingFlags.NonPublic;
            var state = highlight.GetType();
            int Hit(double x, double y) => (int)state.GetMethod("HitTestWord", members)!.Invoke(highlight,
                [new Point(x * image.ActualWidth / width, y * image.ActualHeight / height)])!;
            await Until(() => Hit(125, 38) == 1, "OCR result reaches the pin image selection");
            Require(clipboard.Count == 0, "Recognized layout did not copy");
            if (!legacy)
            {
                var done = Find<TextBlock>(pin, "PinnedBackgroundRecognitionStatus");
                await Until(() => !done.IsVisible && string.IsNullOrEmpty(done.Text),
                    "Completed OCR leaves the passive status hidden while words are selectable");
                CheckSelectionOnly(pin);
            }

            if (physicalInput)
            {
                var handle = new WindowInteropHelper(pin).Handle;
                pin.Activate();
                await Until(() => GetForegroundWindow() == handle, "Foreground test fixture");
                var oldPointer = System.Windows.Forms.Cursor.Position;
                try
                {
                    Point PointAt(double x, double y) =>
                        image.PointToScreen(new Point(x * image.ActualWidth / width, y * image.ActualHeight / height));

                    async Task Select(int startY, int endY)
                    {
                        var expectedCount = clipboard.Count + 1;
                        var imagesBefore = copiedImages.Count;
                        var before = (pin.Left, pin.Top);
                        await PinTextDrag(handle, PointAt(125, startY), PointAt(125, endY));
                        Require(before == (pin.Left, pin.Top), "Text selection keeps the pin stationary");
                        Require(clipboard.Count == expectedCount - 1, "Selection preserves clipboard");
                        PinTextCopy(handle);
                        await Until(() => clipboard.Count == expectedCount, "Ctrl+C copies the same selection");
                        Require(clipboard[^1].Replace("\r\n", "\n") == "this page\nSave your", "Ctrl+C keeps the same selected text");
                        Require(copiedImages.Count == imagesBefore, "Selected text does not copy an image");
                    }

                    await Select(38, 108);
                    await Select(108, 38);
                    var beforeWidth = image.ActualWidth;
                    MovePinTextPointer(handle, PointAt(125, 38));
                    SendPinTextMouse(0x0800, 360);
                    await Task.Delay(100);
                    Require(legacy || image.ActualWidth == beforeWidth, "Wheel preserves physical image width");
                    await Select(38, 108);
                    if (!legacy)
                    {
                        var copiedStatus = Find<TextBlock>(pin, "PinnedBackgroundRecognitionStatus");
                        Require(copiedStatus.IsVisible && copiedStatus.Text == "已复制",
                            "Completed selection still announces the copy");
                        await Until(() => !copiedStatus.IsVisible && string.IsNullOrEmpty(copiedStatus.Text),
                            "Copy confirmation expires to a clean toolbar");
                        Require(GetForegroundWindow() == handle && Keyboard.Modifiers == ModifierKeys.None,
                            "Only send Escape to the active fixture");
                        var escape = new Input { Type = 1, Data = new Payload { Key = new KeyInput { Code = 0x1B } } };
                        var release = escape;
                        release.Data.Key.Flags = 2;
                        Require(SendInput(3, [escape, escape, release], Marshal.SizeOf<Input>()) == 3, "Repeat Escape input");
                        await Task.Delay(150);
                        Require(pin.IsVisible && state.GetMethod("CurrentSelection", members)!.Invoke(highlight, null) is null,
                            "Holding Escape clears selection without also closing the pin");
                        Console.WriteLine("PASS repeated Escape clears selection only.");
                        var beforeCopy = copiedImages.Count;
                        PinTextCopy(handle);
                        await Until(() => copiedImages.Count == beforeCopy + 1, "Ctrl+C after Escape copies the image");
                        await CheckStationary(pin, "blank area in a recognized image");
                        double beforeDrag;
                        var frame = (Border)pin.Content;
                        var framePoint = frame.PointToScreen(new Point(0, frame.ActualHeight / 2));
                        beforeDrag = pin.Left;
                        await PinTextDrag(handle, framePoint, framePoint + new Vector(60, 0));
                        await Until(() => pin.Left > beforeDrag + 4, "Outer frame drags the pin");
                        Console.WriteLine("PASS PI02 outer frame move the pin.");
                        if (bottomDrag) await CheckBottomDrag(pin, frame, handle, bottomBaseline);
                    }
                    Console.WriteLine("PASS PI01–02 fixture selection, reverse selection, fixed size after wheel, and in-memory Ctrl+C.");
                }
                finally { System.Windows.Forms.Cursor.Position = oldPointer; }
            }
            else
            {
                var viewport = (ScrollViewer)LogicalTreeHelper.GetParent(layer);
                var oldWidth = image.ActualWidth;
                viewport.RaiseEvent(new MouseWheelEventArgs(Mouse.PrimaryDevice, Environment.TickCount, 360)
                    { RoutedEvent = UIElement.PreviewMouseWheelEvent });
                if (!legacy) Require(image.ActualWidth == oldWidth, "Routed wheel leaves source width unchanged");
                Require(Hit(125, 38) == 1 && Hit(125, 108) == 4 && Hit(305, 65) == -1,
                    "Hit testing uses original coordinates for both lines and blank areas");

                // The sandbox blocks native pointer movement. Seed drag endpoints, then exercise
                // the production selection text and renderer using the real WPF visual.
                state.GetField("anchor", members)!.SetValue(highlight, 4);
                state.GetField("end", members)!.SetValue(highlight, 1);
                pin.Activate();
                image.Focus();
                await Until(() => image.IsKeyboardFocused, "Image focus for range retrieval");
                var selected = (string)state.GetMethod("GetFocusedSelection", members)!.Invoke(highlight, null)!;
                Require(selected.Replace("\r\n", "\n") == "this page\nSave your",
                    "Reverse drag endpoints resolve to reading-order text");
                highlight.InvalidateVisual();
                await Task.Delay(100);
                var drawing = VisualTreeHelper.GetDrawing(highlight);
                var boxes = drawing.Children.OfType<GeometryDrawing>().ToArray();
                Require(boxes.Length == 4 && boxes.All(box =>
                    SystemParameters.HighContrast || box.Brush is SolidColorBrush fill && fill.Color.B > fill.Color.R),
                    "Selection renders four word highlights");
                var evidence = Environment.GetEnvironmentVariable("SCREENPASTE_PIN_TEXT_EVIDENCE");
                if (!string.IsNullOrEmpty(evidence))
                {
                    var dpi = VisualTreeHelper.GetDpi(image);
                    var visual = new DrawingVisual();
                    using (var context = visual.RenderOpen())
                    {
                        context.DrawImage(bitmap, new Rect(0, 0, image.ActualWidth, image.ActualHeight));
                        context.DrawDrawing(drawing);
                    }
                    var screenshot = new RenderTargetBitmap((int)Math.Ceiling(image.ActualWidth * dpi.DpiScaleX),
                        (int)Math.Ceiling(image.ActualHeight * dpi.DpiScaleY), dpi.PixelsPerInchX, dpi.PixelsPerInchY,
                        PixelFormats.Pbgra32);
                    screenshot.Render(visual);
                    var encoder = new PngBitmapEncoder();
                    encoder.Frames.Add(BitmapFrame.Create(screenshot));
                    using var outputFile = File.Create(evidence);
                    encoder.Save(outputFile);
                    Console.WriteLine($"Pin text evidence DPI: {dpi.PixelsPerInchX}");
                }
                Console.WriteLine("PASS PT01–02 fixture original coordinates, reverse range and four WPF word highlights.");
            }

            if (!legacy)
            {
                var copies = clipboard.Count;
                var original = Find<TextBox>(pin, "PinnedRecognitionText");
                OpenPinTextFromMenu(pin);
                await Until(() => original.IsVisible && original.Text == layout.Text, "More menu shows complete OCR");
                Require(pending.RequestCount == 1 && clipboard.Count == copies,
                    "Viewing reuses background OCR without copying");
                if (physicalInput)
                {
                    var prior = copiedImages.Count;
                    original.Focus();
                    original.Select(0, 0);
                    PinTextCopy(new WindowInteropHelper(pin).Handle);
                    await Task.Delay(100);
                    Require(copiedImages.Count == prior, "Ctrl+C in an editor never copies the picture");
                }
                OpenPinTextFromMenu(pin, "PinRetryRecognition");
                await Until(() => pending.RequestCount == 2 && original.IsVisible && original.Text == layout.Text,
                    "More menu retry requests fresh recognition");
                Require(clipboard.Count == copies, "Retry never copies automatically");
                Console.WriteLine("PASS DS03 more menu view reuses OCR; retry requests OCR with no copy.");
            }
        }
        finally { pin.Close(); }

        var closing = new PinTextOcr();
        var oldPin = Open(closing);
        await Until(() => closing.Input != null, "Closing fixture has OCR in flight");
        oldPin.Close();
        Require(closing.Token.IsCancellationRequested, "Closing the pin cancels its OCR");
        closing.Result.SetResult(layout);
        var empty = new PinTextOcr();
        var newPin = Open(empty);
        try
        {
            await Until(() => empty.Input != null, "A new pin starts separate OCR");
            empty.Result.SetException(new InvalidOperationException("Injected OCR failure"));
            await Task.Delay(100);
            if (!legacy)
            {
                await CheckPassiveStatus(newPin, "识别失败");
                CheckSelectionOnly(newPin);
                if (physicalInput) await CheckStationary(newPin, "failed");
            }
            Require(newPin.IsVisible && Find<Image>(newPin, "PinnedImage").IsVisible,
                "A failed background OCR leaves the replacement pin usable");
        }
        finally { newPin.Close(); }
        Console.WriteLine("PASS PT01/PT03 automatic raw-image OCR without clipboard and close/start/failure isolation.");

        if (!legacy)
        {
            var emptyOcr = new PinTextOcr();
            var emptyPin = Open(emptyOcr);
            try
            {
                await Until(() => emptyOcr.Input != null, "Empty fixture has OCR in flight");
                emptyOcr.Result.SetResult(new RecognizedTextLayout("", []));
                await CheckPassiveStatus(emptyPin, "未识别到文字");
                CheckSelectionOnly(emptyPin);
                if (physicalInput) await CheckStationary(emptyPin, "empty");
            }
            finally { emptyPin.Close(); }
        }

        if (physicalInput && WindowsOcr.GetAvailableLanguages().Contains(OcrLanguage.English))
        {
            var native = new WindowsOcr();
            var expected = await native.RecognizeLayoutAsync(snapshot, CancellationToken.None);
            Require(expected.Text.Replace("\r\n", "\n") == "Read this page\nSave your work",
                $"Automatic Windows OCR returned [{expected.Text}]");
            var nativePin = Open(native);
            var oldPointer = System.Windows.Forms.Cursor.Position;
            try
            {
                var image = Find<Image>(nativePin, "PinnedImage");
                Point ImagePoint(double x, double y) => image.PointToScreen(
                    new Point(x * image.ActualWidth / width, y * image.ActualHeight / height));
                var first = expected.Spans[1];
                var last = expected.Spans[4];
                var handle = new WindowInteropHelper(nativePin).Handle;
                nativePin.Activate();
                await Until(() => GetForegroundWindow() == handle, "Foreground native OCR pin");
                var highlight = ((Panel)VisualTreeHelper.GetParent(image)).Children.Cast<FrameworkElement>()
                    .Single(element => element.GetType().Name == "PinImageTextSelection");
                var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
                await Until(() => (int)hit.Invoke(highlight, [new Point(
                    (first.X + first.Width / 2) * image.ActualWidth / width,
                    (first.Y + first.Height / 2) * image.ActualHeight / height)])! == 1,
                    "Actual Windows OCR result arrives in the same pin");
                Console.WriteLine($"Native fixture DPI: {VisualTreeHelper.GetDpi(image).PixelsPerInchX}");
                async Task SelectNative(bool reverse, bool nearWord)
                {
                    var position = (nativePin.Left, nativePin.Top);
                    int previousCopies = clipboard.Count;
                    var start = ImagePoint(first.X + first.Width / 2, first.Y + (nearWord ? -2 : first.Height / 2));
                    var finish = ImagePoint(last.X + last.Width / 2, last.Y + (nearWord ? last.Height + 2 : last.Height / 2));
                    Require(ReferenceEquals(nativePin.InputHitTest(nativePin.PointFromScreen(start)), image) &&
                        ReferenceEquals(nativePin.InputHitTest(nativePin.PointFromScreen(finish)), image),
                        $"Both source word endpoints are visible on the pin image: {start} to {finish}.");
                    var clipboardSequence = GetClipboardSequenceNumber();
                    await PinTextDrag(handle, reverse ? finish : start, reverse ? start : finish, async () =>
                    {
                        await Until(() => VisualTreeHelper.GetDrawing(highlight)?.Children.OfType<GeometryDrawing>().Count() == 4,
                            "Four native OCR words highlighted before release");
                        if (!legacy) CheckSelectionOnly(nativePin);
                    });
                    Require(GetClipboardSequenceNumber() == clipboardSequence, "In-memory copy leaves the system clipboard sequence");
                    Require(position == (nativePin.Left, nativePin.Top) && clipboard.Count == previousCopies,
                        $"Actual OCR text drag stays put and copies on release. Width {image.ActualWidth}, " +
                        $"input {start} to {finish}, position {position} to {(nativePin.Left, nativePin.Top)}, " +
                        $"copy count {previousCopies} to {clipboard.Count}.");
                    if (!legacy) CheckSelectionOnly(nativePin);
                    PinTextCopy(handle);
                    await Until(() => clipboard.Count == previousCopies + 1, "Native OCR pin Ctrl+C copies");
                    Require(clipboard[^1].Replace("\r\n", "\n") == "this page\nSave your",
                        "Actual Windows OCR pin copies only the selected text");
                    await Until(() => VisualTreeHelper.GetDrawing(highlight)?.Children.OfType<GeometryDrawing>().Count() == 4,
                        "Actual Windows OCR pin draws four word highlights");
                }

                await SelectNative(reverse: false, nearWord: !legacy);
                if (legacy)
                {
                    var before = nativePin.Left;
                    var blank = ImagePoint(145, 75);
                    await PinTextDrag(handle, blank, blank + new Vector(-60, 0));
                    Require(Math.Abs(nativePin.Left - before) > 4, "Legacy blank area moves the native OCR pin");
                    var near = ImagePoint(first.X + first.Width / 2, first.Y - 2);
                    var previousCopies = clipboard.Count;
                    var beforeTop = nativePin.Top;
                    await PinTextDrag(handle, near, ImagePoint(last.X + last.Width / 2, last.Y + last.Height + 2));
                    Require(Math.Abs(nativePin.Top - beforeTop) > 4, "Legacy near-word drag moves the native OCR pin");
                    PinTextCopy(handle);
                    await Task.Delay(100);
                    Require(clipboard.Count == previousCopies, "Legacy near-word drag yields no copied text");
                    Console.WriteLine("REPRO legacy blank and near-word drags move the native OCR pin. A word-center drag still selects.");
                }
                else
                {
                    await SelectNative(reverse: true, nearWord: true);
                    var beforeWidth = image.ActualWidth;
                    MovePinTextPointer(handle, ImagePoint(first.X + first.Width / 2, first.Y + first.Height / 2));
                    SendPinTextMouse(0x0800, 360);
                    await Task.Delay(100);
                    Require(image.ActualWidth == beforeWidth, "Native OCR pin retains its original width after wheel input");
                    var viewport = (ScrollViewer)LogicalTreeHelper.GetParent(VisualTreeHelper.GetParent(image));
                    viewport.ScrollToLeftEnd();
                    viewport.ScrollToTop();
                    await nativePin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                    await SelectNative(reverse: false, nearWord: false);
                    Console.WriteLine("PASS DS01 Windows OCR, near-word forward and reverse drag, original size, persistent highlight, Ctrl+C.");

                    var copyCount = clipboard.Count;
                    ContextMenu OpenMenu() => nativePin.ContextMenu.IsOpen ? nativePin.ContextMenu : null;
                    PinTextShortcut(handle, 0x79, 0x10);
                    await Until(() => OpenMenu() != null, "Shift+F10 opens the pin menu");
                    var context = OpenMenu();
                    await nativePin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                    Require((string)Find<MenuItem>(context, "PinCopy").Header == "复制图片",
                        "The image command explicitly identifies its clipboard format");
                    Require(Find<MenuItem>(context, "PinCopySelection").IsVisible,
                        "More menu offers a separate selected-text command");
                    context.IsOpen = false;
                    await Until(() => context.PlacementTarget == null, "Closing more menu clears its anchor");
                    Require(clipboard.Count == copyCount, "Canceling the menu leaves the clipboard unchanged");
                    nativePin.Activate();
                    await Until(() => GetForegroundWindow() == handle, "Restore native OCR pin after options menu");
                    await SelectNative(reverse: true, nearWord: false);
                    var selection = clipboard[^1];
                    copyCount = clipboard.Count;
                    var rightClick = ImagePoint(last.X + last.Width / 2, last.Y + last.Height / 2);
                    MovePinTextPointer(handle, rightClick);
                    Require(WindowFromPoint(new ScreenPoint((int)Math.Round(rightClick.X), (int)Math.Round(rightClick.Y))) == handle,
                        "Right-click targets the pin fixture");
                    SendPinTextMouse(0x0008);
                    SendPinTextMouse(0x0010);
                    await Until(() => (context = OpenMenu()) != null, "Right-click opens pin context menu");
                    var copySelection = Find<MenuItem>(context, "PinCopySelection");
                    Require(copySelection.IsVisible && clipboard.Count == copyCount, "Opening the menu does not copy");
                    var copyPoint = copySelection.PointToScreen(new Point(copySelection.ActualWidth / 2, copySelection.ActualHeight / 2));
                    MovePinTextPointer(handle, copyPoint);
                    await Until(() => copySelection.IsMouseOver, "Pointer is over the selected-text command");
                    SendPinTextMouse(2);
                    SendPinTextMouse(4);
                    await Until(() => !context.IsOpen && clipboard.Count > copyCount, "Click copies text and dismisses the menu");
                    copyCount++;
                    Require(clipboard.Count == copyCount && clipboard[^1] == selection,
                        "The menu copies the original selection after keyboard focus changes");
                    Console.WriteLine("PASS copy selection and image are separate in both pin menus.");
                    nativePin.Activate();
                    await Until(() => GetForegroundWindow() == handle, "Return to pin after copy");
                    MovePinTextPointer(handle, rightClick);
                    SendPinTextMouse(0x0008);
                    SendPinTextMouse(0x0010);
                    await Until(() => (context = OpenMenu()) != null, "Reopen without selection");
                    Require(!context.Items.OfType<MenuItem>().Any(item =>
                        System.Windows.Automation.AutomationProperties.GetAutomationId(item) == "PinCopySelection"),
                        "A new menu cannot reuse an old selection");
                    var viewText = Find<MenuItem>(context, "PinViewRecognizedText");
                    Require(viewText.IsEnabled && Find<MenuItem>(context, "PinRetryRecognition").IsEnabled,
                        "Context menu offers view and retry");
                    viewText.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, viewText));
                    context.IsOpen = false;
                    var editor = Find<TextBox>(nativePin, "PinnedRecognitionText");
                    await Until(() => editor.IsVisible && editor.Text.Replace("\r\n", "\n") == expected.Text.Replace("\r\n", "\n"),
                        "Right-click menu opens complete recognized original");
                    Require(!editor.IsReadOnly && clipboard.Count == copyCount, "Full original is editable without copying");
                    Console.WriteLine("PASS DS03 physical right-click opens the original text menu and viewing does not copy.");
                    editor.Text = "edited full draft";
                    Click(nativePin, "CollapsePinText");
                    await nativePin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                    nativePin.Activate();
                    await SelectNative(reverse: false, nearWord: false);
                    int beforeTranslation = translator.Requests.Count;
                    SendControlEnter(handle);
                    await Until(() => translator.Requests.Count == beforeTranslation + 1, "Selected translation sent once");
                    var sent = translator.Requests[^1];
                    Require(sent.Text == clipboard[^1] &&
                        sent.Text.Replace("\r\n", "\n") == "this page\nSave your", "Only selected words sent");
                    sent.Result.SetResult("选区译文");
                    await Until(() => Find<TextBox>(nativePin, "PinnedLiveTranslationText").Text == "选区译文",
                        "Selection result appears below the image");
                    OpenPinTextFromMenu(nativePin);
                    Require(editor.Text == "edited full draft", "Viewing full text restores existing edits");
                    Console.WriteLine("PASS selection-only Ctrl+Enter translation and draft preservation.");
                }
            }
            finally
            {
                System.Windows.Forms.Cursor.Position = oldPointer;
                nativePin.Close();
            }
        }
        else if (physicalInput)
        {
            Console.WriteLine("Native English OCR and input skipped: English language pack unavailable.");
        }

        async Task CheckPassiveStatus(Window window, string caption)
        {
            var status = Find<TextBlock>(window, "PinnedBackgroundRecognitionStatus");
            await Until(() => status.IsVisible && status.Text == caption, $"Passive status [{caption}] is visible");
            Require(!status.IsHitTestVisible && !status.Focusable, "Background status never intercepts input");
        }

        static bool HasVisible(Window window, string id) =>
            Elements(window).OfType<FrameworkElement>().Any(element =>
                System.Windows.Automation.AutomationProperties.GetAutomationId(element) == id && element.IsVisible);

        static void CheckSelectionOnly(Window window)
        {
            Require(!HasVisible(window, "RecognizePinButton"), "No standalone recognition button");
            Require(!HasVisible(window, "PinnedRecognitionStatus") && !HasVisible(window, "PinnedRecognitionText"),
                "Automatic recognition and selection do not open the original text panel");
        }

        async Task CheckStationary(Window window, string state)
        {
            var image = Find<Image>(window, "PinnedImage");
            var handle = new WindowInteropHelper(window).Handle;
            await ActivatePinForMouse(window, image, handle);
            var pointer = System.Windows.Forms.Cursor.Position;
            try
            {
                var start = image.PointToScreen(new Point(image.ActualWidth * 0.4, image.ActualHeight * 0.42));
                var before = window.Left;
                var clipboardCount = clipboard.Count;
                await PinTextDrag(handle, start, start + new Vector(-40, 0));
                Require(Math.Abs(window.Left - before) > 4, $"{state}: dragging empty image moves the pin");
                var prior = copiedImages.Count;
                PinTextCopy(handle);
                await Until(() => copiedImages.Count == prior + 1, $"{state}: Ctrl+C copies the picture");
                Require(clipboardCount == clipboard.Count && copiedImages[^1].CopyPixels().SequenceEqual(pixels),
                    $"{state}: original pixels only");
                Console.WriteLine($"PASS PI01 {state}: blank drag moves, Ctrl+C copies exact original pixels.");
            }
            finally { System.Windows.Forms.Cursor.Position = pointer; }
        }
    }

    internal static void RunShortPin(bool baseline, bool systemClipboard) =>
        RunPinFixture(() => ExerciseShortPin(baseline, systemClipboard), "Short pin selection regression");

    internal static void RunFolderPin(string path, bool baseline) =>
        RunPinFixture(() => ExerciseFolderPin(path, baseline), "Folder screenshot selection regression");

    private static void RunPinFixture(Func<Task> exercise, string label)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await exercise(); }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception(label, failure);
    }

    private static async Task ExerciseFolderPin(string path, bool baseline)
    {
        var snapshot = WindowsOcrLayoutCases.LoadFolderScreenshot(path);
        var ocr = new WindowsOcr();
        var layout = await ocr.RecognizeLayoutAsync(snapshot, CancellationToken.None);
        var settings = new MemorySettings();
        var copies = new List<string>();
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [snapshot, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)copies.Add], null)!;
        var workArea = SystemParameters.WorkArea;
        pin.Left = workArea.Left + 32;
        pin.Top = workArea.Top + 32;
        var pointer = System.Windows.Forms.Cursor.Position;
        pin.Show();
        try
        {
            var image = Find<Image>(pin, "PinnedImage");
            Point InImage(double x, double y) =>
                new(x * image.ActualWidth / snapshot.Width, y * image.ActualHeight / snapshot.Height);
            var highlight = ((Panel)VisualTreeHelper.GetParent(image)).Children.Cast<FrameworkElement>()
                .Single(element => element.GetType().Name == "PinImageTextSelection");
            var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
            var handle = new WindowInteropHelper(pin).Handle;
            pin.Activate();
            await Until(() => GetForegroundWindow() == handle, "Source screenshot pin is active");
            Console.WriteLine($"Folder fixture DPI: {VisualTreeHelper.GetDpi(image).PixelsPerInchX}");

            if (baseline)
            {
                var lastRow = WindowsOcrLayoutCases.FolderRowCenters[11];
                await Until(() => (int)hit.Invoke(highlight, [InImage(90, lastRow)])! >= 0,
                    "Old pin OCR is ready before negative selection checks");
            }

            (int First, int Last)[] cases = baseline ? [(0, 0), (8, 8), (11, 11)] :
                Enumerable.Range(0, WindowsOcrLayoutCases.FolderNames.Length).Select(i => (i, i)).Append((0, 1)).ToArray();
            foreach (var (firstRow, lastRow) in cases)
            {
                var name = string.Join("\n", WindowsOcrLayoutCases.FolderNames[firstRow..(lastRow + 1)]);
                int center = WindowsOcrLayoutCases.FolderRowCenters[firstRow];
                int finishCenter = WindowsOcrLayoutCases.FolderRowCenters[lastRow];
                var spans = WindowsOcrLayoutCases.FolderSpans(layout, center, 51, 155);
                if (lastRow != firstRow)
                    spans = spans.Concat(WindowsOcrLayoutCases.FolderSpans(layout, finishCenter, 51, 155)).ToArray();
                if (baseline && firstRow != 11)
                {
                    Require(spans.Length == 0, $"Previous pin unexpectedly recognized {name}");
                    int beforeMissing = copies.Count;
                    await PinTextDrag(handle, image.PointToScreen(InImage(56, center)),
                        image.PointToScreen(InImage(120, center)));
                    PinTextCopy(handle);
                    await Task.Delay(100);
                    Require(copies.Count == beforeMissing, $"Previous pin copied missing name {name}");
                    Console.WriteLine($"REPRO FO03 original screenshot: missing [{name}] cannot be selected or copied.");
                    continue;
                }

                Require(spans.Length > 0, $"Full-image OCR is missing {name}");
                var first = spans[0];
                var last = spans[^1];
                Require(layout.Text[first.Start..(last.Start + last.Length)] == name, $"Full-image OCR did not recognize {name} exactly");
                var centerPoint = InImage(first.X + first.Width / 2, first.Y + first.Height / 2);
                await Until(() => (int)hit.Invoke(highlight, [centerPoint])! >= 0, $"Same pin has OCR boxes for {name}");
                var start = image.PointToScreen(InImage(first.X + 1, center));
                var finish = image.PointToScreen(InImage(last.X + last.Width + 2, finishCenter));
                Require(ReferenceEquals(pin.InputHitTest(pin.PointFromScreen(start)), image) &&
                    ReferenceEquals(pin.InputHitTest(pin.PointFromScreen(finish)), image),
                    $"Both mouse endpoints for {name} are on the visible image");
                var location = (pin.Left, pin.Top);
                int before = copies.Count;
                uint clipboardSequence = GetClipboardSequenceNumber();
                await PinTextDrag(handle, start, finish);
                await Until(() => VisualTreeHelper.GetDrawing(highlight)?.Children.OfType<GeometryDrawing>().Count() == spans.Length,
                    $"{name} remains highlighted");
                Require(location == (pin.Left, pin.Top) && copies.Count == before &&
                    GetClipboardSequenceNumber() == clipboardSequence && !Find<TextBox>(pin, "PinnedRecognitionText").IsVisible,
                    "Mouse release keeps the pin fixed, selects the name and leaves the original panel closed");
                PinTextCopy(handle);
                await Until(() => copies.Count == before + 1, $"Ctrl+C copies {name}");
                Require(copies[^1] == name, $"Expected exact copy [{name}], got [{copies[^1]}]");
                Console.WriteLine($"PASS FO03 isolated system keyboard and mouse select and copy [{name}].");
                if (baseline || firstRow != lastRow) continue;
                var corner = image.PointToScreen(InImage(50, center - 15));
                var opposite = image.PointToScreen(InImage(151, center + 15));
                await Until(() => Keyboard.Modifiers == ModifierKeys.None && GetForegroundWindow() == handle,
                    "Wait for Ctrl+C release on active folder pin");
                MovePinTextPointer(handle, corner);
                var shift = new Input { Type = 1, Data = new Payload { Key = new KeyInput { Code = 0x10 } } };
                Require(SendInput(1, [shift], Marshal.SizeOf<Input>()) == 1, "Press Shift");
                try
                {
                    await Task.Delay(40);
                    SendPinTextMouse(2);
                    await Task.Delay(40);
                    System.Windows.Forms.Cursor.Position = new System.Drawing.Point((int)Math.Round(opposite.X), (int)Math.Round(opposite.Y));
                    await Task.Delay(60);
                }
                finally
                {
                    SendPinTextMouse(4);
                    shift.Data.Key.Flags = 2;
                    SendInput(1, [shift], Marshal.SizeOf<Input>());
                }
                var current = highlight.GetType().GetMethod("CurrentSelection", BindingFlags.Instance | BindingFlags.NonPublic)!;
                await Until(() => current.Invoke(highlight, null) is string, $"Local OCR returned {name}");
                Require(copies.Count == before + 1 && location == (pin.Left, pin.Top) &&
                    GetClipboardSequenceNumber() == clipboardSequence, "Region keeps position and clipboard");
                var box = VisualTreeHelper.GetDrawing(highlight).Bounds;
                Require(box.Contains(InImage((spans[0].X + spans[0].Width / 2), center)) &&
                    box.Right < InImage(155, center).X, $"Local highlight on {name} only: {box}");
                PinTextCopy(handle);
                await Until(() => copies.Count == before + 2, "Manual region copy");
                Require(copies[^1] == name, $"Region expected {name}, got {copies[^1]}");
                Console.WriteLine($"PASS Shift region {name}");
            }
        }
        finally
        {
            System.Windows.Forms.Cursor.Position = pointer;
            pin.Close();
        }
    }

    private static async Task ExerciseShortPin(bool baseline, bool systemClipboard)
    {
        const string sample = "Save now";
        const string expected = "Save";
        var snapshot = WindowsOcrLayoutCases.DrawShortText(sample, 16, 16);
        var ocr = new WindowsOcr();
        var layout = baseline
            ? new RecognizedTextLayout(sample, [new(0, 4, 16, 16, 34, 11), new(5, 3, 55, 16, 27, 11)])
            : await ocr.RecognizeLayoutAsync(snapshot, CancellationToken.None);
        Require(layout.Text == sample && layout.Spans.Count == 2 &&
            layout.Text.Substring(layout.Spans[0].Start, layout.Spans[0].Length) == expected,
            $"Expected selectable words [{sample}], got [{layout.Text}] ({layout.Spans.Count})");
        var fixture = new PinTextOcr();
        fixture.Result.SetResult(layout);
        var settings = new MemorySettings();
        var copies = new List<string>();
        OcrTestClipboard clipboardGuard = null;
        void RecordCopy(string text)
        {
            clipboardGuard?.SetMarker(text);
            copies.Add(text);
        }

        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [snapshot, baseline ? fixture : (ITextLayoutRecognizer)ocr, new ControlledTranslator(settings), settings,
                1, (Action<string>)RecordCopy], null)!;
        var workArea = SystemParameters.WorkArea;
        pin.Left = workArea.Left + workArea.Width / 4;
        pin.Top = workArea.Top + workArea.Height / 4;
        var pointer = System.Windows.Forms.Cursor.Position;
        pin.Show();
        try
        {
            var image = Find<Image>(pin, "PinnedImage");
            Point At(double x, double y) => image.PointToScreen(
                new Point(x * image.ActualWidth / snapshot.Width, y * image.ActualHeight / snapshot.Height));
            var highlight = ((Panel)VisualTreeHelper.GetParent(image)).Children.Cast<FrameworkElement>()
                .Single(element => element.GetType().Name == "PinImageTextSelection");
            var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
            var span = layout.Spans[0];
            double y = span.Y + span.Height / 2;
            await Until(() => (int)hit.Invoke(highlight, [image.PointFromScreen(At(span.X + span.Width / 2, y))])! == 0,
                "Short OCR word is ready in the same pin");
            var handle = new WindowInteropHelper(pin).Handle;
            pin.Activate();
            await Until(() => GetForegroundWindow() == handle, "Short test pin is active");

            if (systemClipboard && !baseline)
            {
                try
                {
                    clipboardGuard = new OcrTestClipboard(handle, Environment.ProcessId);
                    clipboardGuard.SetMarker("screenpaste-short-test-" + Guid.NewGuid());
                }
                catch (Exception error) when (error.Message.StartsWith("SKIP:", StringComparison.Ordinal))
                {
                    clipboardGuard?.Dispose();
                    clipboardGuard = null;
                    Console.WriteLine(error.Message);
                }
            }

            int Highlights() => VisualTreeHelper.GetDrawing(highlight)?.Children.OfType<GeometryDrawing>().Count() ?? 0;
            var clipboardSequence = GetClipboardSequenceNumber();
            var start = At(1, y);
            var finish = At(span.X + span.Width + 1, y);
            if (!baseline)
            {
                await PinTextDrag(handle, start, start, steps: 1);
                Require(Highlights() == 0, "Blank click does not select neighboring words");
                var beforeBlank = pin.Left;
                await PinTextDrag(handle, At(1, 1), At(snapshot.Width - 2, 1), steps: 1);
                Require(Highlights() == 0, "A drag outside the word does not select it");
                Require(Math.Abs(pin.Left - beforeBlank) > 4, "A drag outside the word moves the pin");
                start = At(1, y);
                finish = At(span.X + span.Width + 1, y);
                await PinTextDrag(handle, finish, start, steps: 1);
                await Until(() => Highlights() == 1, "Reverse drag selects the short word across one pointer step");
                start = At(span.X + span.Width / 2, y);
            }
            var position = (pin.Left, pin.Top);
            int copiesBeforeSelection = copies.Count;
            await PinTextDrag(handle, start, finish, steps: 1);
            if (baseline)
            {
                Require(Highlights() == 0, "Old pin misses the word when dragging through from the leading space");
                PinTextCopy(handle);
                await Task.Delay(100);
                Require(copies.Count == 0, "Old pin produces no selected copy");
                Console.WriteLine("REPRO ST02 previous pin with seeded word bounds: drag from blank crosses Save but selects nothing.");
                return;
            }

            await Until(() => Highlights() == 1, "Crossed short word remains highlighted after release");
            Require(position == (pin.Left, pin.Top) && copies.Count == copiesBeforeSelection &&
                !Find<TextBox>(pin, "PinnedRecognitionText").IsVisible,
                "Short drag stays put, selects the word and leaves the original panel closed");
            if (clipboardGuard == null)
                Require(GetClipboardSequenceNumber() == clipboardSequence, "In-memory short copy leaves the system clipboard");
            PinTextCopy(handle);
            await Until(() => copies.Count == copiesBeforeSelection + 1 && copies[^1] == expected, "Ctrl+C copies the selected short word");
            await Task.Delay(System.Windows.Forms.SystemInformation.DoubleClickTime + 50);
            var middle = At(span.X + span.Width / 2, y);
            MovePinTextPointer(handle, middle);
            for (int click = 0; click < 2; click++)
            {
                SendPinTextMouse(2);
                SendPinTextMouse(4);
                await Task.Delay(55);
            }
            Require(copies.Count == copiesBeforeSelection + 1, "Double-click only selects");
            PinTextCopy(handle);
            await Until(() => copies.Count == copiesBeforeSelection + 2 && copies[^1] == expected,
                "Actual double-click copies one word");
            if (clipboardGuard != null)
            {
                var target = new TextBox();
                var destination = new Window
                {
                    Content = target, Width = 180, Height = 75, Topmost = true, ShowInTaskbar = false,
                    Left = pin.Left + 200, Top = pin.Top, Title = "Short-text test paste target"
                };
                destination.Show();
                try
                {
                    destination.Activate();
                    target.Focus();
                    var targetHandle = new WindowInteropHelper(destination).Handle;
                    await Until(() => GetForegroundWindow() == targetHandle && target.IsKeyboardFocused,
                        "Controlled paste text box is focused");
                    PinTextShortcut(targetHandle, 0x56);
                    await Until(() => target.Text == expected, "Ctrl+V pastes only the selected short word");
                    Console.WriteLine("PASS ST02 actual Ctrl+C and Ctrl+V through the system clipboard into the controlled text box.");
                }
                finally { destination.Close(); }
            }
            else Console.WriteLine("PASS ST02 short word selected from leading space and copied to in-memory clipboard.");
        }
        finally
        {
            clipboardGuard?.Dispose();
            System.Windows.Forms.Cursor.Position = pointer;
            pin.Close();
        }
    }

    private static async Task CheckBottomDrag(Window pin, FrameworkElement frame, IntPtr handle, bool baseline)
    {
        foreach (double fraction in new[] { 0.1, 0.5, 0.9 })
        {
            var point = frame.PointToScreen(new Point(frame.ActualWidth * fraction, frame.ActualHeight - 2));
            var left = pin.Left;
            await PinTextDrag(handle, point, point + new Vector(-32, 0));
            await Until(() => pin.Left < left - 4, $"Bottom edge at {fraction} moves pin");
        }
        Console.WriteLine("PASS bottom edge left, middle and right");
    }

    internal static void RunFolderIconPin(string path) =>
        RunPinFixture(() => ExerciseFolderIconPin(path), "Icon-inclusive folder name copy");

    private static async Task ExerciseFolderIconPin(string path)
    {
        var source = WindowsOcrLayoutCases.LoadFolderScreenshot(path);
        var settings = new MemorySettings();
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var ocr = new WindowsOcr();
        var pointer = System.Windows.Forms.Cursor.Position;
        try
        {
            foreach (var (name, row) in new[] { ("ko", 354), ("pl", 405), ("zh-Hant", 660) })
            {
                var snapshot = source.Crop(new PixelRect(14, row - 13, 142, 26));
                var layout = await ocr.RecognizeLayoutAsync(snapshot, CancellationToken.None);
                Require(layout.Text == name && layout.Spans.Count > 0 && layout.Spans.All(span => span.X >= 37),
                    $"Only name [{name}] recognized with boxes outside icon, got [{layout.Text}]");
                var copies = new List<string>();
                var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
                    [snapshot, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)copies.Add], null)!;
                pin.Left = 220;
                pin.Top = 200;
                pin.ShowActivated = true;
                pin.Show();
                try
                {
                    var handle = new WindowInteropHelper(pin).Handle;
                    pin.Activate();
                    var image = Find<Image>(pin, "PinnedImage");
                    var activationPoint = image.PointToScreen(new Point(image.ActualWidth / 2, image.ActualHeight / 2));
                    var pixel = new ScreenPoint((int)Math.Round(activationPoint.X), (int)Math.Round(activationPoint.Y));
                    if (GetForegroundWindow() != handle && WindowFromPoint(pixel) == handle)
                    {
                        System.Windows.Forms.Cursor.Position = new System.Drawing.Point(pixel.X, pixel.Y);
                        SendPinTextMouse(2);
                        SendPinTextMouse(4);
                    }
                    await Until(() => GetForegroundWindow() == handle, "Folder crop fixture is foreground");
                    var highlight = ((Panel)VisualTreeHelper.GetParent(image)).Children.Cast<FrameworkElement>()
                        .Single(element => element.GetType().Name == "PinImageTextSelection");
                    var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
                    var span = layout.Spans[0];
                    double y = span.Y + span.Height / 2;
                    Point ImagePoint(double x, double sourceY) => new(x * image.ActualWidth / snapshot.Width,
                        sourceY * image.ActualHeight / snapshot.Height);
                    Point ScreenPointAt(double x, double sourceY) => image.PointToScreen(ImagePoint(x, sourceY));
                    await Until(() => (int)hit.Invoke(highlight, [ImagePoint(span.X + span.Width / 2, y)])! >= 0,
                        "Name word boxes have loaded in the actual pin");
                    var icon = ScreenPointAt(12, y);
                    foreach (var end in new[] { icon, ScreenPointAt(30, y) })
                    {
                        var beforeIcon = pin.Left;
                        await PinTextDrag(handle, icon, end, steps: 1);
                        await Task.Delay(80);
                        Require(copies.Count == 0, "Icon-only click and drag have no copy");
                        if (end != icon)
                            Require(Math.Abs(pin.Left - beforeIcon) > 4, "Dragging the icon area moves the pin");
                    }
                    var nameEnd = ScreenPointAt(layout.Spans[^1].X + layout.Spans[^1].Width - 1, y);
                    uint sequence = GetClipboardSequenceNumber();
                    var position = (pin.Left, pin.Top);
                    var nameStart = ScreenPointAt(span.X + 1, y);
                    foreach (var (start, finish) in new[] { (nameStart, nameEnd), (nameEnd, nameStart) })
                    {
                        var before = copies.Count;
                        await PinTextDrag(handle, start, finish, () =>
                        {
                            Console.WriteLine($"FN02 {name} drag {start} to {finish}: captured={image.IsMouseCaptured}, " +
                                $"focused={image.IsKeyboardFocused}, boxes={VisualTreeHelper.GetDrawing(highlight)?.Children.Count ?? 0}.");
                            return Task.CompletedTask;
                        });
                        Require(GetClipboardSequenceNumber() == sequence && copies.Count == before, "Drag release preserves clipboard");
                        PinTextCopy(handle);
                        await Until(() => copies.Count == before + 1, "Ctrl+C copies short name");
                        Require(copies[^1] == name, $"Expected [{name}], got [{copies[^1]}]");
                    }
                    Require(position == (pin.Left, pin.Top), "Name gestures keep the pin in place");
                    Console.WriteLine($"PASS FN02 [{name}] box x={span.X:0.##}, icon ends by x=33, each physical gesture copies only the name.");
                }
                finally { pin.Close(); }
            }
        }
        finally { System.Windows.Forms.Cursor.Position = pointer; }
    }

    internal static void RunPinShortEdge(bool baseline) =>
        RunPinFixture(() => ExercisePinShortEdge(baseline), "Short word edge selection");

    private static async Task ExercisePinShortEdge(bool baseline)
    {
        var snapshot = WindowsOcrLayoutCases.Draw([(24, 30, "Read it now")], 360, 120);
        var ocr = new WindowsOcr();
        var layout = await ocr.RecognizeLayoutAsync(snapshot, CancellationToken.None);
        var span = layout.Spans.Single(word => layout.Text.Substring(word.Start, word.Length) == "it");
        var copies = new List<string>();
        var settings = new MemorySettings();
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [snapshot, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)copies.Add], null)!;
        var cursor = System.Windows.Forms.Cursor.Position;
        pin.Left = 220;
        pin.Top = 200;
        pin.Show();
        try
        {
            var handle = new WindowInteropHelper(pin).Handle;
            pin.Activate();
            await Until(() => GetForegroundWindow() == handle, "Short edge fixture has focus");
            var image = Find<Image>(pin, "PinnedImage");
            double sx = image.ActualWidth / snapshot.Width, sy = image.ActualHeight / snapshot.Height;
            var selection = ((Panel)VisualTreeHelper.GetParent(image)).Children.Cast<FrameworkElement>()
                .Single(element => element.GetType().Name == "PinImageTextSelection");
            var middle = new Point((span.X + span.Width / 2) * sx, span.Y * sy - 2);
            var hit = selection.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
            await Until(() => (int)hit.Invoke(selection, [middle])! >= 0, "Near short word is within OCR hover tolerance");
            MovePinTextPointer(handle, image.PointToScreen(middle));
            await Until(() => image.Cursor == Cursors.IBeam, "The real pointer shows IBeam above the short word");
            var left = image.PointToScreen(new Point(span.X * sx, middle.Y));
            var right = image.PointToScreen(new Point((span.X + span.Width) * sx, middle.Y));
            var position = (pin.Left, pin.Top);
            foreach (var (start, finish) in new[] { (left, right), (right, left) })
            {
                var before = copies.Count;
                await PinTextDrag(handle, start, finish);
                if (baseline)
                {
                    PinTextCopy(handle);
                    await Task.Delay(100);
                    Require(copies.Count == before, "Old build edge swipe does not select the word");
                }
                else
                {
                    PinTextCopy(handle);
                    await Until(() => copies.Count == before + 1, "Edge swipe copies short word");
                    Require(copies[^1] == "it", "Near-word drag selects only the short word");
                }
            }
            Require(position == (pin.Left, pin.Top), "Word-edge swipes do not move the pin");
            var beforeBlank = copies.Count;
            await Task.Delay(System.Windows.Forms.SystemInformation.DoubleClickTime + 50);
            await PinTextDrag(handle, image.PointToScreen(middle), image.PointToScreen(middle));
            Require(copies.Count == beforeBlank, "Near click produces no text");
            await PinTextDrag(handle, image.PointToScreen(new Point(middle.X - 12, middle.Y - 12)),
                image.PointToScreen(new Point(middle.X + 12, middle.Y - 12)));
            Require(copies.Count == beforeBlank, "Far blank swipe produces no text");
            if (!baseline) Require(position != (pin.Left, pin.Top), "Far blank swipe moves the pin");
            Console.WriteLine($"FT04 native words [{layout.Text}], it box [{span.X},{span.Y},{span.Width},{span.Height}]; " +
                $"IBeam 2 DIP outside actual box; forward/reverse {(baseline ? "no selection" : "copy it")}; near click and far blank do not copy.");
        }
        finally
        {
            System.Windows.Forms.Cursor.Position = cursor;
            pin.Close();
        }
    }

    internal static void RunFirstPinSelection(bool baseline) =>
        RunPinFixture(() => ExerciseFirstPinSelection(baseline), "First pin selection during automatic OCR");

    private static async Task ExerciseFirstPinSelection(bool baseline)
    {
        var settings = new MemorySettings();
        var copies = new List<string>();
        const int width = 320, height = 100;
        var snapshot = WindowsOcrLayoutCases.Draw([(80, 30, "Ready"), (180, 30, "now")], width, height);
        var layout = new RecognizedTextLayout("Ready now", [new(0, 5, 79, 30, 85, 42), new(6, 3, 179, 30, 64, 42)]);
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var work = SystemParameters.WorkArea;
        var cursor = System.Windows.Forms.Cursor.Position;

        Window Show(ITextLayoutRecognizer ocr)
        {
            var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
                [snapshot, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)copies.Add], null)!;
            pin.Left = work.Left + work.Width / 4;
            pin.Top = work.Top + work.Height / 4;
            pin.Show();
            pin.Activate();
            return pin;
        }

        var measured = new TimedPinOcr();
        var realPin = Show(measured);
        try
        {
            var result = await measured.Completed.Task;
            Require(result.Spans.Count >= 2, $"Native first OCR returns controlled words: [{result.Text}]");
            Console.WriteLine($"FT01 direct Windows automatic OCR first call in attached pin: {measured.Elapsed.TotalMilliseconds:0.0} ms.");
        }
        finally { realPin.Close(); }

        async Task Exercise(bool completeWhilePressed, bool loseFocus = false, bool clickOnly = false)
        {
            var pending = new PinTextOcr();
            var pin = Show(pending);
            try
            {
                var handle = new WindowInteropHelper(pin).Handle;
                await Until(() => GetForegroundWindow() == handle && pending.Input != null, "Pin has started delayed OCR");
                var image = Find<Image>(pin, "PinnedImage");
                Point ImagePoint(double x) => image.PointToScreen(new Point(x * image.ActualWidth / width, image.ActualHeight * 0.5));
                var layer = (Panel)VisualTreeHelper.GetParent(image);
                var highlight = layer.Children.Cast<FrameworkElement>().Single(element => element.GetType().Name == "PinImageTextSelection");
                var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
                var position = (pin.Left, pin.Top);
                var clipboardSequence = GetClipboardSequenceNumber();
                int before = copies.Count;
                int Highlights() => VisualTreeHelper.GetDrawing(highlight)?.Children.OfType<GeometryDrawing>().Count() ?? 0;
                async Task Complete()
                {
                    pending.Result.SetResult(layout);
                    await Until(() => (int)hit.Invoke(highlight, [image.PointFromScreen(ImagePoint(112))])! == 0, "Delayed OCR result applied");
                    await pin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                }

                await PinTextDrag(handle, ImagePoint(clickOnly ? 112 : 45), ImagePoint(clickOnly ? 112 : 145), async () =>
                {
                    Require(!pending.Result.Task.IsCompleted && Highlights() == 0, "Physical drag reaches the word before OCR");
                    if (completeWhilePressed) await Complete();
                });
                if (loseFocus)
                {
                    pin.Focus();
                    await Until(() => !image.IsKeyboardFocused, "Focus left the image before the OCR result");
                }
                if (!completeWhilePressed) await Complete();
                var moved = Math.Abs(pin.Left - position.Left) > 4;
                Require((clickOnly ? !moved : moved) && GetClipboardSequenceNumber() == clipboardSequence &&
                    copies.Count == before && Highlights() == 0 && !Find<TextBox>(pin, "PinnedRecognitionText").IsVisible,
                    clickOnly
                        ? "A click before OCR does not select or copy"
                        : "A drag that starts before OCR moves the pin and does not become a selection");
                Console.WriteLine($"FT02 held={completeWhilePressed}, focus lost={loseFocus}, click-only={clickOnly}: before recognition, a drag moves and a click does not select.");
            }
            finally { pin.Close(); }
        }

        try
        {
            await Exercise(completeWhilePressed: true);
            await Exercise(completeWhilePressed: false);
            if (!baseline)
            {
                await Exercise(completeWhilePressed: false, loseFocus: true);
                await Exercise(completeWhilePressed: false, clickOnly: true);
            }
        }
        finally { System.Windows.Forms.Cursor.Position = cursor; }
    }

    private sealed class TimedPinOcr : ITextLayoutRecognizer
    {
        private readonly WindowsOcr recognizer = new();
        internal TaskCompletionSource<RecognizedTextLayout> Completed { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);
        internal TimeSpan Elapsed { get; private set; }

        public async Task<RecognizedTextLayout> RecognizeLayoutAsync(PixelImage image, CancellationToken cancellationToken)
        {
            var timer = System.Diagnostics.Stopwatch.StartNew();
            try
            {
                var result = await recognizer.RecognizeLayoutAsync(image, cancellationToken);
                Elapsed = timer.Elapsed;
                Completed.TrySetResult(result);
                return result;
            }
            catch (Exception error)
            {
                Completed.TrySetException(error);
                throw;
            }
        }

        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken) =>
            recognizer.RecognizeAsync(image, cancellationToken);
    }

    internal static void RunPinViewportSelection(bool baseline) =>
        RunPinFixture(() => ExercisePinViewportSelection(baseline), "Pin selection clips to visible viewport");

    private static async Task ExercisePinViewportSelection(bool baseline)
    {
        var settings = new MemorySettings();
        var copies = new List<string>();
        var ocr = new PinTextOcr();
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var snapshot = WindowsOcrLayoutCases.Draw([(20, 20, "Viewport test")], 360, 3200);
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [snapshot, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)copies.Add], null)!;
        var work = SystemParameters.WorkArea;
        pin.Left = work.Left + 36;
        pin.Top = work.Top + 10;
        var cursor = System.Windows.Forms.Cursor.Position;
        pin.Show();
        try
        {
            var handle = new WindowInteropHelper(pin).Handle;
            var image = Find<Image>(pin, "PinnedImage");
            await ActivatePinForMouse(pin, image, handle);
            await Until(() => ocr.Input != null, "Viewport OCR receives its input");
            var layer = (Panel)VisualTreeHelper.GetParent(image);
            var viewport = (ScrollViewer)LogicalTreeHelper.GetParent(layer);
            await pin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            var presenter = (System.Windows.Controls.ScrollContentPresenter)viewport.Template.FindName("PART_ScrollContentPresenter", viewport);
            Require(viewport.ExtentHeight > viewport.ViewportHeight, "Pin image actually scrolls");
            var imageOrigin = image.PointToScreen(new Point(0, 0));
            var workspaceBottom = presenter.PointToScreen(new Point(0, presenter.ActualHeight)).Y;
            var target = new Point(imageOrigin.X + 100, workspaceBottom + 18);
            var origin = new Point(target.X, workspaceBottom - 5);
            Require(target.Y > workspaceBottom + 8 &&
                ReferenceEquals(pin.InputHitTest(pin.PointFromScreen(origin)), image) &&
                !ReferenceEquals(pin.InputHitTest(pin.PointFromScreen(target)), image),
                "First OCR word is partly visible while the second projects onto the toolbar outside the viewport");
            var pixelsPerDipY = VisualTreeHelper.GetDpi(image).DpiScaleY;
            double SourceY(Point point) => image.PointFromScreen(point).Y * snapshot.Height / image.ActualHeight;
            double sourceX = image.PointFromScreen(origin).X * snapshot.Width / image.ActualWidth;
            ocr.Result.SetResult(new RecognizedTextLayout("alpha\nbeta", [
                new(0, 5, sourceX - 24, SourceY(origin) - 7, 48, 24),
                new(6, 4, sourceX - 24, SourceY(target) - 8, 48, 16)
            ]));
            var highlight = layer.Children.Cast<FrameworkElement>().Single(element => element.GetType().Name == "PinImageTextSelection");
            var hit = highlight.GetType().GetMethod("HitTestWord", BindingFlags.Instance | BindingFlags.NonPublic)!;
            await Until(() => (int)hit.Invoke(highlight, [image.PointFromScreen(origin)])! == 0, "Visible word ready for selection");
            var position = (pin.Left, pin.Top);
            await PinTextDrag(handle, origin, target);
            Require(position == (pin.Left, pin.Top), "Drag started on visible text and did not move the pin");
            PinTextCopy(handle);
            await Until(() => copies.Count == 1, "Viewport selection produces a copied result");
            Console.WriteLine($"Viewport clip at y={workspaceBottom:0.##}, visible word y={origin.Y:0.##}, " +
                $"hidden word y={target.Y:0.##}, DPI scale={pixelsPerDipY:0.##}; copied [{copies[0].Replace("\n", " / ")}].");
            Require(copies[0].Replace("\r\n", "\n") == (baseline ? "alpha\nbeta" : "alpha"),
                baseline ? "Old build copies the invisible word" : "Only the partly visible word is selected");

            if (!baseline)
            {
                double betaSourceY = SourceY(target);
                var originalImage = (image.ActualWidth, image.ActualHeight);
                var originalWindow = (pin.ActualWidth, pin.ActualHeight);
                var wheelPoint = presenter.PointToScreen(new Point(presenter.ActualWidth / 2, presenter.ActualHeight / 2));
                MovePinTextPointer(handle, wheelPoint);
                await Task.Delay(100);
                SendPinTextMouse(0x0800, unchecked((uint)-240));
                await Until(() => viewport.VerticalOffset >= 25, "Actual wheel scrolls the hidden word into view");
                Point BetaAt(double x) => image.PointToScreen(new Point(x * image.ActualWidth / snapshot.Width,
                    betaSourceY * image.ActualHeight / snapshot.Height));
                var betaStart = BetaAt(sourceX - 10);
                var betaEnd = BetaAt(sourceX + 10);
                Require(ReferenceEquals(pin.InputHitTest(pin.PointFromScreen(betaStart)), image), "Scrolled word is physically visible");
                await PinTextDrag(handle, betaStart, betaEnd);
                PinTextCopy(handle);
                await Until(() => copies.Count == 2, "Ctrl+C copies the scrolled word");
                Require(copies[1] == "beta", "Scrolled-in word can be selected without neighboring text");
                Require(originalImage == (image.ActualWidth, image.ActualHeight) &&
                    originalWindow == (pin.ActualWidth, pin.ActualHeight), "Wheel scroll preserves image and window dimensions");
                Console.WriteLine($"PASS IR04 real wheel offset {viewport.VerticalOffset:0.##}; scrolled-in beta at {betaStart} to {betaEnd} copied exactly.");
            }
        }
        finally
        {
            System.Windows.Forms.Cursor.Position = cursor;
            pin.Close();
        }
    }

    internal static void RunPinButtons(string evidenceDirectory, bool requireClamp) =>
        RunPinFixture(() => ExercisePinButtons(evidenceDirectory, requireClamp), "Pin button desktop pixels and hit testing");

    private static async Task ExercisePinButtons(string evidenceDirectory, bool requireClamp)
    {
        Directory.CreateDirectory(evidenceDirectory);
        var area = SystemParameters.WorkArea;
        var background = new Window
        {
            WindowStyle = WindowStyle.None, ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            Topmost = true, ShowActivated = false, Left = area.Left, Top = area.Top,
            Width = area.Width, Height = area.Height
        };
        var settings = new MemorySettings();
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", true)!;
        var pointer = System.Windows.Forms.Cursor.Position;
        var theme = Microsoft.Win32.Registry.GetValue(
            @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize", "AppsUseLightTheme", 1);
        Console.WriteLine($"Windows AppsUseLightTheme={theme}; high contrast={SystemParameters.HighContrast}");
        background.Show();
        try
        {
            foreach (var (tone, backgroundBrush) in new[] { ("light", Brushes.WhiteSmoke), ("dark", Brushes.Black) })
            foreach (var (name, width, height, nearBottom, nearRight) in new[]
            {
                ("small", 24, 18, false, false), ("near-bottom", 160, 120, true, false),
                ("near-right", 160, 120, false, true), ("large", 1800, 1100, false, false)
            })
            {
                background.Background = backgroundBrush;
                var bitmap = WindowsOcrLayoutCases.Draw([(3, 2, "A")], width, height, 12);
                var ocr = new PinTextOcr();
                ocr.Result.SetResult(new RecognizedTextLayout("", []));
                var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
                    [bitmap, ocr, new ControlledTranslator(settings), settings, 1, (Action<string>)(_ => { })], null)!;
                pin.Left = nearRight ? area.Right - 8 : area.Left + 40;
                pin.Top = nearBottom ? area.Bottom - 8 : area.Top + 40;
                pin.Show();
                try
                {
                    var handle = new WindowInteropHelper(pin).Handle;
                    pin.Activate();
                    await ActivatePinForMouse(pin, Find<Image>(pin, "PinnedImage"), handle);
                    await pin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                    var image = Find<Image>(pin, "PinnedImage");
                    var frame = (FrameworkElement)pin.Content;
                    Require(!Elements(pin).OfType<FrameworkElement>().Any(item =>
                        System.Windows.Automation.AutomationProperties.GetAutomationId(item) is "PinOptionsButton" or "PinDragHandle" or "ClosePinButton"),
                        "No footer controls");
                    await Task.Delay(120);
                    var topLeft = frame.PointToScreen(new Point(0, 0));
                    var bottomRight = frame.PointToScreen(new Point(frame.ActualWidth, frame.ActualHeight));
                    var rect = new System.Drawing.Rectangle((int)Math.Ceiling(topLeft.X), (int)Math.Ceiling(topLeft.Y),
                        (int)Math.Floor(bottomRight.X) - (int)Math.Ceiling(topLeft.X),
                        (int)Math.Floor(bottomRight.Y) - (int)Math.Ceiling(topLeft.Y));
                    var work = System.Windows.Forms.Screen.FromHandle(handle).WorkingArea;
                    Require(work.Contains(rect), $"Whole {tone}/{name} frame is inside the physical work area");
                    using var captured = new System.Drawing.Bitmap(rect.Width, rect.Height);
                    using (var graphics = System.Drawing.Graphics.FromImage(captured))
                        graphics.CopyFromScreen(rect.Location, System.Drawing.Point.Empty, rect.Size);
                    captured.Save(Path.Combine(evidenceDirectory, $"{tone}-{name}.png"), System.Drawing.Imaging.ImageFormat.Png);
                    if (name == "small")
                        Require(rect.Width <= width + 26 && rect.Height <= height + 26, "No footer on small pin");
                    var original = image.ActualWidth;
                    var wheelPoint = image.PointToScreen(new Point(Math.Min(image.ActualWidth / 2, 40),
                        Math.Min(image.ActualHeight / 2, 40)));
                    MovePinTextPointer(handle, wheelPoint);
                    SendPinTextMouse(0x0800, 120);
                    await Task.Delay(100);
                    Require(Math.Abs(image.ActualWidth - original) < 0.01, "Actual wheel preserves original image dimensions");
                    SendPinTextMouse(0x0008);
                    SendPinTextMouse(0x0010);
                    await Until(() => pin.ContextMenu.IsOpen, "Physical right click opens menu");
                    pin.ContextMenu.IsOpen = false;
                    await Until(() => pin.ContextMenu.PlacementTarget is null, "Right-click popup released its target");
                    await Task.Delay(220);
                    pin.Activate();
                    pin.Focus();
                    await Until(() => GetForegroundWindow() == handle, "Pin activates after closing menu");
                    if (nearBottom || nearRight)
                    {
                        var originalLocation = (pin.Left, pin.Top);
                        var gripCenter = frame.PointToScreen(new Point(frame.ActualWidth / 2, 2));
                        var end = nearBottom ? new Point(gripCenter.X, work.Bottom - 1) : new Point(work.Right - 1, gripCenter.Y);
                        await PinTextDrag(handle, gripCenter, end);
                        var frameEdge = frame.PointToScreen(new Point(frame.ActualWidth, frame.ActualHeight));
                        var clipped = nearBottom ? frameEdge.Y > work.Bottom : frameEdge.X > work.Right;
                        Console.WriteLine($"BV03 {tone}/{name}: frame edge {frameEdge}, work area {work}; clipped={clipped}.");
                        if (requireClamp) Require(!clipped, "Dragging toward the screen edge leaves the frame in the work area");
                        if (clipped)
                        {
                            pin.Left = originalLocation.Left;
                            pin.Top = originalLocation.Top;
                            await pin.Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
                        }
                    }
                    PinTextShortcut(handle, 0x79, 0x10);
                    await Until(() => pin.ContextMenu.IsOpen, "Keyboard opens menu");
                    var close = Find<MenuItem>(pin.ContextMenu, "PinClose");
                    var point = close.PointToScreen(new Point(close.ActualWidth / 2, close.ActualHeight / 2));
                    System.Windows.Forms.Cursor.Position = new System.Drawing.Point((int)point.X, (int)point.Y);
                    SendPinTextMouse(0x0002);
                    SendPinTextMouse(0x0004);
                    await Until(() => !pin.IsVisible, "Menu closes the pin");
                    Console.WriteLine($"PASS BV01–02 {tone}/{name} compact frame and menu.");
                }
                finally { if (pin.IsVisible) pin.Close(); }
            }
        }
        finally
        {
            System.Windows.Forms.Cursor.Position = pointer;
            background.Close();
        }
    }

    private static async Task ActivatePinForMouse(Window pin, Image image, IntPtr handle)
    {
        pin.Activate();
        if (GetForegroundWindow() == handle) return;
        var point = image.PointToScreen(new Point(8, 8));
        var pixel = new ScreenPoint((int)Math.Round(point.X), (int)Math.Round(point.Y));
        Require(WindowFromPoint(pixel) == handle, "Only activate the visible pin fixture with a mouse click");
        System.Windows.Forms.Cursor.Position = new System.Drawing.Point(pixel.X, pixel.Y);
        SendPinTextMouse(2);
        SendPinTextMouse(4);
        await Until(() => GetForegroundWindow() == handle, "Actual mouse click activates the fixture pin");
    }

    private static void MovePinTextPointer(IntPtr handle, Point point)
    {
        Require(GetForegroundWindow() == handle && Keyboard.Modifiers == ModifierKeys.None,
            "Only move and click over the active test pin");
        var native = new System.Drawing.Point((int)Math.Round(point.X), (int)Math.Round(point.Y));
        System.Windows.Forms.Cursor.Position = native;
        Require(System.Windows.Forms.Cursor.Position == native, "The environment must allow pointer positioning");
    }

    private static async Task PinTextDrag(IntPtr handle, Point from, Point to, Func<Task> beforeRelease = null, int steps = 8)
    {
        MovePinTextPointer(handle, from);
        await Task.Delay(70);
        Require(GetForegroundWindow() == handle && Keyboard.Modifiers == ModifierKeys.None &&
            WindowFromPoint(new ScreenPoint((int)Math.Round(from.X), (int)Math.Round(from.Y))) == handle,
            "Only start a pointer drag on the visible test pin");
        SendPinTextMouse(2);
        try
        {
            for (var step = 1; step <= steps; step++)
            {
                MovePinTextPointer(handle, from + (to - from) * ((double)step / steps));
                await Task.Delay(25);
            }
            if (beforeRelease != null) await beforeRelease();
        }
        finally { SendPinTextMouse(4); }
        await Task.Delay(80);
    }

    private static void SendPinTextMouse(uint flags, uint data = 0)
    {
        Input[] inputs = [new() { Data = new Payload { Mouse = new MouseInput { Flags = flags, Data = data } } }];
        Require(SendInput(1, inputs, Marshal.SizeOf<Input>()) == 1, "Pin fixture mouse input failed");
    }

    private static void PinTextCopy(IntPtr handle) => PinTextShortcut(handle, 0x43);

    private static void PinTextShortcut(IntPtr handle, ushort key, ushort modifier = 0x11)
    {
        static Input Key(ushort code, uint flags = 0) =>
            new() { Type = 1, Data = new Payload { Key = new KeyInput { Code = code, Flags = flags } } };
        Require(GetForegroundWindow() == handle && Keyboard.Modifiers == ModifierKeys.None,
            "Only send clipboard shortcuts to the active test window");
        Input[] keys = [Key(modifier), Key(key), Key(key, 2), Key(modifier, 2)];
        Require(SendInput((uint)keys.Length, keys, Marshal.SizeOf<Input>()) == keys.Length, "Test clipboard shortcut input failed");
    }

    private sealed class PinTextOcr : ITextLayoutRecognizer
    {
        internal PixelImage Input { get; private set; }
        internal int RequestCount { get; private set; }
        internal CancellationToken Token { get; private set; }
        internal TaskCompletionSource<RecognizedTextLayout> Result { get; } =
            new(TaskCreationOptions.RunContinuationsAsynchronously);

        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken) =>
            Task.FromResult("independent sidebar result");

        public Task<RecognizedTextLayout> RecognizeLayoutAsync(PixelImage image, CancellationToken cancellationToken)
        {
            RequestCount++;
            Token = cancellationToken;
            Input = image;
            return Result.Task;
        }
    }
}
