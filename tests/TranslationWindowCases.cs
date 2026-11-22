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
    internal static void Run()
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        Exception failure = null;
        app.Dispatcher.InvokeAsync(async () =>
        {
            try { await ExercisePin(); await ExerciseWorkbench(); await EditorAndVisionCases.Run(); }
            catch (Exception error) { failure = error; }
            finally { app.Shutdown(); }
        });
        app.Run();
        if (failure != null) throw new Exception("Translation pin regression", failure);
    }

    private static async Task ExercisePin()
    {
        var clipboard = new List<string>();
        var settings = new MemorySettings();
        var translator = new ControlledTranslator(settings);
        var type = Assembly.Load("Dodo.Desktop").GetType("Dodo.Desktop.PinWindow", throwOnError: true)!;
        var pin = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [new PixelImage(80, 40, new byte[80 * 40 * 4]), new FixtureOcr(), translator, settings,
                1, (Action<string>)clipboard.Add], null)!;
        pin.Topmost = false;
        pin.ShowActivated = false;
        pin.Show();
        try
        {
            Click(pin, "RecognizePinButton");
            var editor = Find<TextBox>(pin, "PinnedRecognitionText");
            await Until(() => editor.Text == "unrevised OCR", "OCR result");
            Require(!editor.IsReadOnly && clipboard.SequenceEqual(["unrevised OCR"]), "Editable OCR and fake auto-copy");
            var originalStatus = Find<TextBlock>(pin, "PinnedRecognitionStatus");
            var copySource = Find<Button>(pin, "CopyRecognizedTextButton");
            Require(originalStatus.Text == "已复制原文。", "OCR initial copy status");
            editor.Text = " ";
            Require(originalStatus.Text == "原文为空。" && !copySource.IsEnabled, "Empty edit status and disabled copy");
            const string first = "Corrected product A";
            editor.Text = first;
            Require(originalStatus.Text == "原文已编辑。" && copySource.IsEnabled &&
                clipboard.SequenceEqual(["unrevised OCR"]), "Edit must update status without copying");
            Click(pin, "CopyRecognizedTextButton");
            Require(originalStatus.Text == "已复制原文。" && clipboard.SequenceEqual(["unrevised OCR", first]),
                "Explicit copy must store revised source and restore copy status");
            Console.WriteLine("PASS T03 source status: OCR copied, blank, edited, explicit edited copy");
            Click(pin, "TranslateRecognitionButton");
            await Until(() => translator.Requests.Count == 1, "First translation request");
            Require(translator.Requests[0].Text == first, "Submitted stale OCR");
            translator.Requests[0].Result.SetResult("产品甲");
            var translated = Find<TextBox>(pin, "PinnedLiveTranslationText");
            await Until(() => translated.Text == "产品甲", "First translation displayed");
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
            Require(editor.Text == "Retry this edit" && Find<Button>(pin, "PinTranslationSettingsButton").IsVisible,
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

            editor.Text = "Keyboard revision";
            pin.Activate();
            editor.Focus();
            var handle = new WindowInteropHelper(pin).Handle;
            await Until(() => GetForegroundWindow() == handle && editor.IsKeyboardFocused, "Isolated editor keyboard focus");
            SendControlEnter(handle);
            await Until(() => translator.Requests.Count == 6, "Ctrl+Enter submission");
            Require(translator.Requests[5].Text == "Keyboard revision", "Ctrl+Enter sent stale input");
            translator.Requests[5].Result.SetResult("键盘提交成功");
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

    private static async Task ConfigureViaDialog(Window pin)
    {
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
        Click(pin, "PinTranslationSettingsButton");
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

    private sealed class FixtureOcr : ITextRecognizer
    {
        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken) =>
            Task.FromResult("unrevised OCR");
    }

    private sealed class MemorySettings : ITranslationSettings
    {
        public bool KeyPresent { get; set; } = true;
        private TranslationProfile saved = TranslationProfile.Default;
        public TranslationProfile Load() => saved;
        public bool HasKey(string provider) => KeyPresent;
        public void Save(TranslationProfile profile, string newKey)
        {
            saved = profile;
            KeyPresent = !string.IsNullOrEmpty(newKey);
        }
    }

    private sealed record Request(string Text, CancellationToken Token, TaskCompletionSource<string> Result);

    private sealed class ControlledTranslator(MemorySettings settings) : ITranslator
    {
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
