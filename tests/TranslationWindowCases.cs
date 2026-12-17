using System.Windows.Media.Imaging;
using Dodo.Providers;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;
using Dodo.Core;

internal static partial class TranslationWindowCases
{
    internal static void Run(bool physicalInput = true)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ExerciseImageTranslation(); ExerciseSavedKey(); await ExercisePin(physicalInput); await ExerciseWorkbench(physicalInput); await EditorAndVisionCases.Run(); }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Translation pin regression", failure);
    }

    private static async Task ExerciseImageTranslation()
    {
        var settings = new MemorySettings();
        settings.Save(TranslationProfile.Default, "fake");
        var source = new Canvas { Width = 600, Height = 400, Background = System.Windows.Media.Brushes.AliceBlue };
        foreach (var (label, top) in new[] { ("Settings", 40), ("Text recognition", 160) })
        {
            var title = new TextBlock { Text = label, FontSize = 26, Foreground = System.Windows.Media.Brushes.MidnightBlue };
            Canvas.SetLeft(title, top == 40 ? 60 : 120);
            Canvas.SetTop(title, top);
            source.Children.Add(title);
        }
        source.Measure(new Size(600, 400));
        source.Arrange(new Rect(0, 0, 600, 400));
        var bitmap = new RenderTargetBitmap(600, 400, 96, 96, System.Windows.Media.PixelFormats.Pbgra32);
        bitmap.Render(source);
        var pixels = new byte[600 * 400 * 4];
        bitmap.CopyPixels(pixels, 2400, 0);
        var image = new PixelImage(600, 400, pixels);
        var desktop = typeof(Dodo.Desktop.MainWindow).Assembly;
        using var client = new System.Net.Http.HttpClient();
        var configured = Activator.CreateInstance(desktop.GetType("Dodo.Desktop.ConfiguredTranslator", true)!,
            BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance, null,
            [client, new Dodo.Windows.TranslationSettings()], null);
        var pin = (Window)Activator.CreateInstance(desktop.GetType("Dodo.Desktop.PinWindow", true)!,
            BindingFlags.NonPublic | BindingFlags.Instance, null,
            [image, new FixtureOcr(), configured, settings, 1, (Action<string>)(_ => {})], null)!;
        pin.Show();
        try
        {
            OpenPinTextFromMenu(pin, "PinTranslateImage");
            await Until(() => pin.OwnedWindows.Count == 1, "Open local preview from pin context menu");
            var preview = pin.OwnedWindows[0];
            Require(Find<Button>(preview, "ImageTranslationSubmit").Content.ToString() == "发送图片并翻译",
                "Preview requires explicit submission");
            OpenPinTextFromMenu(pin, "PinTranslateImage");
            Require(pin.OwnedWindows.Count == 1 && pin.OwnedWindows[0] == preview, "One preview per pin");
            preview.Close();
            Require(pin.IsVisible, "Pin survives preview close");
            Console.WriteLine("PASS WPF pin menu, explicit upload, preview reuse and dismissal");
        }
        finally { pin.Close(); }
        var calls = new List<Request>();
        async Task<ImageTranslation> Translate(PixelImage input, TranslationProfile profile, CancellationToken token)
        {
            Require(input == image && profile == settings.Load(), "Original image and confirmed profile");
            var request = new Request("image", token, new TaskCompletionSource<string>());
            calls.Add(request);
            return ImageTranslation.Parse(await request.Result.Task.WaitAsync(token));
        }
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.ImageTranslationWindow", true)!;
        var window = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [image, settings, (Func<PixelImage, TranslationProfile, CancellationToken, Task<ImageTranslation>>)Translate], null)!;
        window.Show();
        try
        {
            string copied = null;
            type.GetProperty("CopyText", BindingFlags.NonPublic | BindingFlags.Instance)!.SetValue(window,
                (Action<string>)(value => copied = value));
            void Evidence(string file)
            {
                if (Environment.GetEnvironmentVariable("CAPIN_COMPARE_EVIDENCE") is not { } folder) return;
                var content = (FrameworkElement)window.Content;
                window.UpdateLayout();
                int width = (int)content.ActualWidth + 36, height = (int)content.ActualHeight + 36;
                var background = new System.Windows.Media.DrawingVisual();
                using (var dc = background.RenderOpen())
                    dc.DrawRectangle(window.Background, null, new Rect(0, 0, width, height));
                var render = new RenderTargetBitmap(width, height,
                    96, 96, System.Windows.Media.PixelFormats.Pbgra32);
                render.Render(background);
                render.Render(content);
                var encoder = new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(render));
                System.IO.Directory.CreateDirectory(folder);
                using var stream = System.IO.File.Create(System.IO.Path.Combine(folder, file + ".png"));
                encoder.Save(stream);
            }
            Require(calls.Count == 0, "Preview is local");
            const string submit = "ImageTranslationSubmit";
            Click(window, submit);
            Click(window, submit);
            await Until(() => calls.Count == 1 && calls[0].Token.IsCancellationRequested &&
                Find<Button>(window, "ImageTranslationSettings").IsEnabled, "Send and cancel");
            Click(window, submit);
            calls[1].Result.SetResult("测试译文");
            await Until(() => Find<TextBox>(window, "ImageTranslationResult").Text == "测试译文", "Translation result");
            Require(Find<Image>(window, "ImageTranslationPreview").IsVisible &&
                !Find<Button>(window, "ImageTranslationOverlay").IsEnabled, "Plain response keeps comparison without fake positions");
            Click(window, "ImageTranslationOriginal");
            Click(window, "ImageTranslationCompare");
            Click(window, submit);
            Require(calls.Count == 2, "Retry first asks for confirmation");
            Click(window, "ImageTranslationBack");
            Require(Find<TextBox>(window, "ImageTranslationResult").IsVisible, "Back retains previous result");
            Click(window, submit);
            Click(window, submit);
            calls[2].Result.SetResult("[[100,100,500,200]] 设置\n[[200,400,900,520]] 文字识别");
            await Until(() => Find<Button>(window, "ImageTranslationOverlay").IsEnabled, "Layout translation");
            var text = Find<TextBox>(window, "ImageTranslationResult");
            Require(text.Text == "设置" + Environment.NewLine + "文字识别", "Output excludes coordinates");
            Evidence("comparison");
            window.Width = 400;
            window.UpdateLayout();
            var preview = Find<Image>(window, "ImageTranslationPreview");
            Require(preview.IsVisible && text.IsVisible && preview.ActualHeight > 0 && text.ActualHeight > 0, "Narrow comparison");
            Evidence("narrow");
            Click(window, "ImageTranslationOverlay");
            window.UpdateLayout();
            Evidence("overlay");
            Click(window, "ImageTranslationFit");
            window.UpdateLayout();
            Click(window, "ImageTranslationFit");
            window.UpdateLayout();
            Click(window, "ImageTranslationCopy");
            Require(copied == text.Text && image.CopyPixels().SequenceEqual(pixels), "Copy clean text, leave original unchanged");
            var layer = Find<Canvas>(window, "ImageTranslationLayer");
            var box = (Border)layer.Children[0];
            Require(layer.IsVisible && layer.Children.Count == 2 && Canvas.GetLeft(box) == 60 && Canvas.GetTop(box) == 40 &&
                box.Width == 240 && box.Height == 40, "Overlay is attached to original coordinates");
            Click(window, "ImageTranslationOriginal");
            Require(!layer.IsVisible, "Original view hides translation");
            Click(window, "ImageTranslationCompare");
            Require(calls.Count == 3 && text.IsVisible && preview.IsVisible, "All view changes are local");
            Click(window, submit);
            Click(window, submit);
            calls[3].Result.SetException(new TimeoutException());
            await Until(() => Find<Button>(window, "ImageTranslationBack").IsVisible, "Timeout retains earlier result");
            Click(window, "ImageTranslationBack");
            Require(text.Text == copied, "Failed retry must not replace the existing translation");
            Click(window, submit);
            Click(window, submit);
        }
        finally { window.Close(); }
        Require(calls[4].Token.IsCancellationRequested, "Closing cancels the upload");
        Console.WriteLine("PASS local preview, send, cancel, retry, result and close");
    }

    private static void ExerciseSavedKey()
    {
        var settings = new MemorySettings();
        settings.Save(new TranslationProfile("DeepSeek", "deepseek-flash", "简体中文"), "fixture");
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.TranslationSettingsForm", true)!;
        var form = (FrameworkElement)Activator.CreateInstance(type, BindingFlags.Instance | BindingFlags.NonPublic,
            null, [settings, null], null)!;
        var window = new Window { Width = 446, Height = 405, Content = form, ShowActivated = false };
        window.Show();
        try
        {
            var key = Find<PasswordBox>(window, "TranslationApiKeyInput");
            var state = Find<TextBlock>(window, "TranslationKeyState");
            Require(!key.IsVisible && state.IsVisible && state.Text == "已保存", "Saved key has no empty password box");
            Click(window, "ChangeTranslationKey");
            Require(key.IsVisible && key.Password.Length == 0, "Never reveal the stored key");
            key.Password = "discard";
            Click(window, "ChangeTranslationKey");
            Require(!key.IsVisible && key.Password.Length == 0, "Cancel clears the replacement");
            Find<TextBox>(window, "TranslationTargetLanguageInput").Text = "日语";
            Click(window, "SaveTranslationSettingsButton");
            Require(settings.Load().TargetLanguage == "日语" && settings.KeyPresent && settings.KeyWrites == 1,
                "Language changes do not replace a saved credential");
            Click(window, "ChangeTranslationKey");
            key.Password = "discard";
            var provider = Find<ComboBox>(window, "TranslationProviderInput");
            settings.KeyPresent = false;
            provider.SelectedItem = "OpenAI";
            Require(key.IsVisible && key.Password.Length == 0, "Provider change clears any pending secret");
            key.Password = "synthetic";
            Click(window, "SaveTranslationSettingsButton");
            Require(settings.KeyWrites == 2 && !key.IsVisible && state.IsVisible, "First save conceals the key");
            Console.WriteLine("PASS stored credentials, cancel, profile-only edit and provider isolation");
        }
        finally { window.Close(); }
    }

    private static async Task ExercisePin(bool physicalInput)
    {
        var clipboard = new List<string>();
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.PinWindow", throwOnError: true)!;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [new PixelImage(80, 40, new byte[80 * 40 * 4]), new FixtureOcr(), translator, settings,
                1, (Action<string>)clipboard.Add], null)!;
        pin.Topmost = false;
        pin.ShowActivated = false;
        pin.Show();
        try
        {
            OpenPinTextFromMenu(pin);
            var editor = Find<TextBox>(pin, "PinnedRecognitionText");
            await Until(() => editor.Text == "unrevised OCR", "OCR result");
            Require(!editor.IsReadOnly && clipboard.Count == 0, "Viewing editable OCR does not copy");
            var originalStatus = Find<TextBlock>(pin, "PinnedRecognitionStatus");
            var copySource = Find<Button>(pin, "CopyRecognizedTextButton");
            Require(originalStatus.Text.Length > 0, "OCR result status is visible");
            editor.Text = " ";
            Require(originalStatus.Text == "原文为空。" && !copySource.IsEnabled, "Empty edit status and disabled copy");
            const string first = "Corrected product A";
            editor.Text = first;
            Require(originalStatus.Text == "原文已编辑。" && copySource.IsEnabled &&
                clipboard.Count == 0, "Edit must update status without copying");
            Click(pin, "CopyRecognizedTextButton");
            Require(originalStatus.Text == "已复制原文。" && clipboard.SequenceEqual([first]),
                "Explicit copy must store revised source and restore copy status");
            Console.WriteLine("PASS DS03/T03: view OCR without copying, blank and edited status, explicit copy");
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 1, "First translation request");
            Require(translator.Requests[0].Text == first, "Submitted stale OCR");
            translator.Requests[0].Result.SetResult("产品甲");
            var translated = Find<TextBox>(pin, "PinnedLiveTranslationText");
            await Until(() => translated.Text == "产品甲", "First translation displayed");
            string pinnedTranslation = null;
            var pinEvent = type.GetEvent("PinTranslation", BindingFlags.Instance | BindingFlags.NonPublic)!;
            pinEvent.GetAddMethod(true)!.Invoke(pin, [(Action<string>)(value => pinnedTranslation = value)]);
            Click(pin, "PinLiveTranslationButton");
            Require(pinnedTranslation == "产品甲" && translator.Requests.Count == 1 && clipboard.Last() == first,
                "Pin must reuse the translation without copying or sending another request");
            Click(pin, "CopyLiveTranslationButton");
            Require(clipboard.Last() == "产品甲" && editor.Text == first, "Translation copy or source changed");
            Console.WriteLine("PASS T03: real WPF edit, button submission, translation field and memory copy");

            editor.Text = "Slow request";
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 2, "Slow request dispatched");
            var slow = translator.Requests[1];
            editor.Text = "Current request";
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 3, "New request dispatched");
            var current = translator.Requests[2];
            Require(slow.Token.IsCancellationRequested && current.Text == editor.Text, "Edit did not cancel previous submission");
            current.Result.SetResult("当前译文");
            await Until(() => translated.Text == "当前译文", "New translation");
            var writes = clipboard.ToArray();
            slow.Result.SetResult("过时译文"); // The service deliberately ignores cancellation.
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(translated.Text == "当前译文" && clipboard.SequenceEqual(writes), "Late result overwrote current state");
            Console.WriteLine("PASS T04: ignored late response after edit and resubmit");

            editor.Text = "Retry this edit";
            settings.KeyPresent = false;
            Click(pin, "TranslateRecognitionButton");
            var status = Find<TextBlock>(pin, "PinnedLiveTranslationStatus");
            await Until(() => status.Text.Contains("Key", StringComparison.OrdinalIgnoreCase) || status.Text.Contains("密钥"),
                "Missing key guidance");
            Require(editor.Text == "Retry this edit" && pin.ContextMenu is not null,
                "Missing key must preserve source and offer settings");
            await ConfigureViaDialog(pin);
            Require(settings.KeyPresent && settings.Load() == new TranslationProfile("DeepSeek", "qa-deepseek", "英语"),
                "Settings dialog did not save selected profile to the in-memory store");
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 4, "Retry with configured key");
            translator.Requests[3].Result.SetException(new InvalidOperationException("测试服务暂不可用"));
            await Until(() => Find<Button>(pin, "TranslateRecognitionButton").IsEnabled && status.Text.Contains("不可用"),
                "Failure with retry enabled");
            Require(editor.Text == "Retry this edit", "Error lost edited source");
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 5, "Retry request");
            Require(translator.Requests[4].Text == editor.Text, "Retry used stale input");
            translator.Requests[4].Result.SetResult("重试成功");
            await Until(() => translated.Text == "重试成功", "Retry result");
            Console.WriteLine("PASS T05: missing key, settings entry, service error and successful retry");

            Click(pin, "CollapsePinText");
            Require(!editor.IsVisible, "Collapse hides OCR and translation together");
            OpenPinTextFromMenu(pin, "PinTranslateFullText");
            await Until(() => translator.Requests.Count == 6, "Translate already displayed full text");
            Require(translator.Requests[5].Text == editor.Text && editor.Text == "Retry this edit", "Preserve edits");
            translator.Requests[5].Result.SetResult("全文测试");
            await Until(() => translated.Text == "全文测试", "Full translation displayed");

            if (!physicalInput) return;

            editor.Text = "Keyboard revision";
            pin.Activate();
            editor.Focus();
            var handle = new WindowInteropHelper(pin).Handle;
            await Until(() => GetForegroundWindow() == handle && editor.IsKeyboardFocused, "Isolated editor keyboard focus");
            SendControlEnter(handle);
            await Until(() => translator.Requests.Count == 7, "Ctrl+Enter submission");
            Require(translator.Requests[6].Text == "Keyboard revision", "Ctrl+Enter sent stale input");
            translator.Requests[6].Result.SetResult("键盘提交成功");
            await Until(() => translated.Text == "键盘提交成功", "Ctrl+Enter result");
            Console.WriteLine("PASS T03 keyboard: physical Ctrl+Enter input reached focused test editor");
        }
        finally { pin.Close(); }
    }

    private static void Click(Window window, string id)
    {
        window.UpdateLayout();
        var button = Find<Button>(window, id);
        button.BringIntoView();
        Require(button.IsVisible && button.IsEnabled, $"Button unavailable: {id}");
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent, button));
    }

    private static void OpenPinTextFromMenu(Window pin, string action = "PinViewRecognizedText")
    {
        var menu = pin.ContextMenu;
        menu.PlacementTarget = pin;
        menu.IsOpen = true;
        var item = Find<MenuItem>(menu, action);
        Require(item.IsEnabled, $"Pin text menu action unavailable: {action}");
        item.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, item));
        menu.IsOpen = false;
    }

    private static async Task ConfigureViaDialog(Window pin)
    {
        var menu = pin.ContextMenu;
        menu.PlacementTarget = pin;
        menu.IsOpen = true;
        var settingsItem = Find<MenuItem>(menu, "PinTranslationSettingsButton");
        Require(settingsItem.IsVisible && settingsItem.IsEnabled, "Translation settings menu item unavailable");
        var fillDialog = pin.Dispatcher.InvokeAsync(() =>
        {
            var dialog = Application.Current.Windows.OfType<Window>().Single(w => w.Owner == pin);
            try
            {
                Find<ComboBox>(dialog, "TranslationProviderInput").SelectedItem = "DeepSeek";
                Find<TextBox>(dialog, "TranslationModelInput").Text = "qa-deepseek";
                Find<TextBox>(dialog, "TranslationTargetLanguageInput").Text = "英语";
                Find<PasswordBox>(dialog, "TranslationApiKeyInput").Password = "synthetic-test-value";
                Click(dialog, "SaveTranslationSettingsButton");
            }
            finally { if (dialog.IsVisible) dialog.Close(); }
        }, DispatcherPriority.ApplicationIdle);
        settingsItem.RaiseEvent(new RoutedEventArgs(MenuItem.ClickEvent, settingsItem));
        menu.IsOpen = false;
        await fillDialog;
    }

    private static T Find<T>(DependencyObject root, string id) where T : FrameworkElement
    {
        foreach (var element in Elements(root))
            if (element is T match && AutomationProperties.GetAutomationId(match) == id) return match;
        throw new Exception($"Missing {typeof(T).Name} {id}");
    }

    private static IEnumerable<DependencyObject> Elements(DependencyObject item)
    {
        yield return item;
        foreach (var child in LogicalTreeHelper.GetChildren(item).OfType<DependencyObject>())
            foreach (var descendant in Elements(child)) yield return descendant;
    }

    private static async Task Until(Func<bool> ready, string name)
    {
        var guard = System.Diagnostics.Stopwatch.StartNew();
        while (!ready())
        {
            if (guard.Elapsed > TimeSpan.FromSeconds(4)) throw new TimeoutException(name);
            await Task.Delay(15);
        }
    }

    private static void Require(bool ok, string reason)
    {
        if (!ok) throw new Exception(reason);
    }

    [DllImport("user32.dll")] private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint count, Input[] inputs, int size);

    [StructLayout(LayoutKind.Sequential)]
    private struct Input { public uint Type; public Payload Data; }
    [StructLayout(LayoutKind.Explicit)]
    private struct Payload
    {
        [FieldOffset(0)] public KeyInput Key;
        [FieldOffset(0)] public MouseInput Mouse;
    }
    [StructLayout(LayoutKind.Sequential)]
    private struct KeyInput { public ushort Code, Scan; public uint Flags, Time; public UIntPtr Extra; }
    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInput { public int X, Y; public uint Data, Flags, Time; public UIntPtr Extra; }

    private static void SendControlEnter(IntPtr handle)
    {
        static Input Key(ushort key, bool up = false) =>
            new() { Type = 1, Data = new Payload { Key = new KeyInput { Code = key, Flags = up ? 2u : 0u } } };
        Input[] keys = [Key(0x11), Key(0x0D), Key(0x0D, true), Key(0x11, true)];
        Require(GetForegroundWindow() == handle && Keyboard.Modifiers == ModifierKeys.None,
            "Only send keys to the isolated test window while physical modifiers are released");
        Require(SendInput((uint)keys.Length, keys, Marshal.SizeOf<Input>()) == keys.Length, "Ctrl+Enter input failed");
    }

    private sealed class FixtureOcr(Action<PixelImage> observe = null) : ITextRecognizer
    {
        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
        {
            observe?.Invoke(image);
            return Task.FromResult("unrevised OCR");
        }
    }

    private sealed class MemorySettings : ITranslationSettings
    {
        public bool KeyPresent { get; set; } = true;
        public int KeyWrites { get; private set; }
        private TranslationProfile saved = TranslationProfile.Default;
        public TranslationProfile Load() => saved;
        public bool HasKey(string provider) => KeyPresent;
        public void Save(TranslationProfile profile, string newKey)
        {
            saved = profile;
            if (newKey.Length > 0) { KeyPresent = true; KeyWrites++; }
        }
    }

    private sealed record Request(string Text, CancellationToken Token, TaskCompletionSource<string> Result);

    private sealed class ControlledTranslator(MemorySettings settings) : IStudyTranslator
    {
        public List<(CancellationToken Token, TaskCompletionSource<LearningNotes> Result)> Notes { get; } = [];
        public async Task<StudyTranslation> TranslateForStudyAsync(string text, CancellationToken token)
        {
            var translation = await TranslateAsync(text, token);
            return new StudyTranslation(translation, noteToken =>
            {
                var result = new TaskCompletionSource<LearningNotes>();
                Notes.Add((noteToken, result));
                return result.Task;
            });
        }

        public List<Request> Requests { get; } = [];
        public Task<string> TranslateAsync(string text, CancellationToken token)
        {
            if (!settings.KeyPresent) throw new InvalidOperationException("请输入有效的 API Key。");
            var request = new Request(text, token, new TaskCompletionSource<string>());
            Requests.Add(request);
            return request.Result.Task;
        }
    }
}
