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
        using var plugins = new PluginFixture();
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
            var plugin = Dodo.Desktop.PluginCatalog.Current.Translation;
            foreach (bool enabled in new[] { false, true })
            {
                Require(plugin.SetEnabled(enabled), "Toggle image translation");
                pin.ContextMenu.PlacementTarget = pin;
                pin.ContextMenu.IsOpen = true;
                pin.ContextMenu.UpdateLayout();
                Require((Find<MenuItem>(pin.ContextMenu,"PinTranslateImage").Visibility == Visibility.Visible) == enabled,
                    "Existing pin menu follows plugin state");
                pin.ContextMenu.IsOpen = false;
            }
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
            return Dodo.Desktop.PluginCatalog.Current.Translation.Module.Parse(await request.Result.Task.WaitAsync(token));
        }
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.ImageTranslationWindow", true)!;
        var window = (Window)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [image, settings, (Func<PixelImage, TranslationProfile, CancellationToken, Task<ImageTranslation>>)Translate], null)!;
        var notes = new ControlledTranslator(settings);
        type.GetProperty("NotesProvider",BindingFlags.NonPublic|BindingFlags.Instance)!.SetValue(window,notes);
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
            settings.Save(settings.Load(), "replacement-fixture");
            Click(window, submit);
            Require(calls.Count == 0, "New credential requires fresh image confirmation");
            Click(window, submit);
            Click(window, submit);
            await Until(() => calls.Count == 1 && calls[0].Token.IsCancellationRequested &&
                Find<Button>(window, "ImageTranslationSettings").IsEnabled, "Send and cancel");
            Click(window, submit);
            calls[1].Result.SetResult("测试译文");
            await Until(() => Find<TextBox>(window, "ImageTranslationResult").Text == "测试译文", "Translation result");
            Require(!Find<Button>(window,"ToggleLearningNotes").IsEnabled, "Missing source disables notes");
            Click(window, submit);
            Require(calls.Count == 2, "Retry requires confirmation");
            Click(window,"ImageTranslationBack");
            Click(window,submit);
            Click(window,submit);
            calls[2].Result.SetResult("Settings\nText recognition\n<<<TRANSLATION>>>\n设置\n文字识别");
            var text = Find<TextBox>(window, "ImageTranslationResult");
            await Until(() => text.Text.Contains("文字识别"), "Translated text");
            var height = window.Height;
            Evidence("desktop");
            Click(window,"ToggleLearningNotes");
            var query = notes.Notes.Single();
            Require(query.Source.Contains("Settings") && query.Translation.Contains("设置"), "Use vision response pair");
            query.Result.SetResult(new LearningNotes("查看文字识别设置。","Text recognition 指文字识别。","Settings · 设置"));
            var meaning = Find<TextBlock>(window,"NoteMeaning");
            await Until(()=>meaning.IsVisible && meaning.Text.Length>0,"Notes in third pane");
            Require(height==window.Height && Find<Image>(window,"ImageTranslationPreview").IsVisible && text.IsVisible,"No vertical expansion");
            Evidence("notes");
            Click(window,"CloseLearningNotes");
            Click(window,"ToggleLearningNotes");
            Require(notes.Notes.Count==1,"Reuse cached notes");
            var learning = Dodo.Desktop.PluginCatalog.Current.Learning;
            Require(learning.SetEnabled(false) && !Find<Button>(window,"ToggleLearningNotes").IsVisible &&
                text.IsVisible && text.Text.Contains("文字识别"), "Disable notes keeps translation");
            Require(learning.SetEnabled(true) && notes.Notes.Count == 1, "No automatic requests on resume");
            window.UpdateLayout();
            Click(window,"ToggleLearningNotes");
            Require(notes.Notes.Count == 2 && learning.SetEnabled(false) && notes.Notes[1].Token.IsCancellationRequested,
                "Disable notes cancels request");
            notes.Notes[1].Result.SetCanceled();
            learning.SetEnabled(true);
            Console.WriteLine("PASS notes independent disable, cancellation and lazy resume");
            Click(window,"ImageTranslationFit");
            Click(window,"ImageTranslationCopy");
            Require(copied==text.Text && image.CopyPixels().SequenceEqual(pixels) && calls.Count==3,"No uploads on local actions");
            Console.WriteLine("PASS vision source, notes cache, stable height and image pixels");
            Click(window, submit);
            Click(window, submit);
            calls[3].Result.SetException(new TimeoutException());
            await Until(() => Find<Button>(window, "ImageTranslationBack").IsVisible, "Timeout retains earlier result");
            Click(window, "ImageTranslationBack");
            Require(text.Text == copied, "Failed retry must not replace the existing translation");
            Click(window, submit);
            Click(window, submit);
            var gate = Dodo.Desktop.PluginCatalog.Current.Translation;
            try
            {
                gate.SetEnabled(false);
                await Until(()=>calls[4].Token.IsCancellationRequested && !window.IsVisible,"Disable cancels and closes");
            }
            finally { gate.SetEnabled(true); }
            Console.WriteLine("PASS disable cancels in-flight upload");
        }
        finally { if(window.IsVisible) window.Close(); }
        Require(calls[4].Token.IsCancellationRequested, "Closing cancels the upload");
        Console.WriteLine("PASS local preview, send, cancel, retry, result and close");
    }

    private static void ExerciseSavedKey()
    {
        var settings = new MemorySettings();
        settings.Save(new TranslationProfile("DeepSeek", "deepseek-flash", "简体中文"), "fixture");
        var shell = new Dodo.Desktop.MainWindow(()=>[], (_,_)=>{}, new FixtureOcr(), settings, new ControlledTranslator(settings));
        shell.ShowActivated = false;
        shell.Show();
        try
        {
            Click(shell,"PluginsNav");
            shell.Dispatcher.Invoke(() => {}, DispatcherPriority.ApplicationIdle);
            shell.UpdateLayout();
            Require(Find<CheckBox>(shell,"EnableImageTranslation").IsVisible &&
                Find<TextBlock>(shell,"TranslationStyleExample").Text.Length>0,"Separate model translation preferences");
            Require(Find<ScrollViewer>(shell,"SettingsView").ScrollableHeight < 1,"Default model translation page fits");
            if(Environment.GetEnvironmentVariable("CAPIN_COMPARE_EVIDENCE") is { } dir)
            {
                var content=(Grid)shell.Content;
                content.Background = shell.Background;
                var visual=new RenderTargetBitmap((int)Math.Ceiling(content.ActualWidth*1.5),(int)Math.Ceiling(content.ActualHeight*1.5),144,144,System.Windows.Media.PixelFormats.Pbgra32);
                var background = new System.Windows.Media.DrawingVisual();
                using (var dc = background.RenderOpen())
                    dc.DrawRectangle(shell.Background, null, new Rect(content.RenderSize));
                visual.Render(background);
                visual.Render(content);
                var encoder=new PngBitmapEncoder();
                encoder.Frames.Add(BitmapFrame.Create(visual));
                using var file=System.IO.File.Create(System.IO.Path.Combine(dir,"plugins.png"));
                encoder.Save(file);
            }
            var catalog = Dodo.Desktop.PluginCatalog.Current;
            var toggle = Find<CheckBox>(shell,"EnableLearningNotes");
            var parent = Find<CheckBox>(shell,"EnableImageTranslation");
            void Switch(CheckBox control)
            {
                control.IsChecked = !control.IsChecked;
                control.RaiseEvent(new RoutedEventArgs(CheckBox.ClickEvent));
                shell.UpdateLayout();
            }
            var scene = Find<CheckBox>(shell,"EnableScene");
            Require(scene.IsChecked == false, "Scene defaults off");
            Switch(scene);
            Require(catalog.Scene.Enabled, "Scene switch");
            Switch(parent);
            Require(!catalog.Scene.Enabled && !scene.IsEnabled, "Scene paused with translation");
            Require(!toggle.IsEnabled && !catalog.Learning.Enabled && catalog.Learning.Requested &&
                !Find<Button>(shell,"TranslationSettingsNav").IsVisible, "Pause dependency and hide service");
            Switch(parent);
            Require(catalog.Scene.Enabled && scene.IsEnabled, "Scene resumes");
            Require(toggle.IsChecked == true && catalog.Learning.Enabled, "Restore dependent plugin");
            Switch(toggle);
            Switch(parent);
            Switch(parent);
            Require(!catalog.Learning.Enabled && toggle.IsEnabled, "Respect independent disable");
            Switch(toggle);
            var page = Elements(shell).OfType<Dodo.Desktop.PluginsPage>().Single();
            bool accepted = false;
            page.ConfirmRemoval = _ => accepted;
            Click(shell, "Manage-image-translation");
            Require(catalog.Translation.Installed, "Cancelled uninstall");
            accepted = true;
            Click(shell, "Manage-image-translation");
            shell.UpdateLayout();
            Require(!catalog.Translation.Installed && !catalog.Learning.Enabled && !parent.IsVisible &&
                !Find<Button>(shell, "TranslationSettingsNav").IsVisible, "Remove module, suspend dependents");
            Click(shell, "Manage-image-translation");
            shell.UpdateLayout();
            Require(catalog.Translation.Installed && catalog.Learning.Enabled && parent.IsVisible, "Reinstall via button");
            Click(shell, "Manage-scene");
            shell.UpdateLayout();
            Require(!catalog.Scene.Installed && !scene.IsVisible && catalog.Translation.Enabled, "Remove scene independently");
            Click(shell, "Manage-scene");
            Require(catalog.Scene.Enabled, "Restore preferred scene state");
            Console.WriteLine("PASS plugin switches, install, cancel, uninstall, reinstall and service visibility");
            Click(shell,"OpenModelService");
            shell.UpdateLayout();
            Require(Find<TextBlock>(shell,"TranslationKeyState").IsVisible && Find<ScrollViewer>(shell,"SettingsView").ScrollableHeight < 1,
                "Service page opens and fits");
            Console.WriteLine("PASS separate model preferences, service navigation, default page dimensions");
        }
        finally { shell.Close(); }
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.TranslationSettingsForm", true)!;
        var form = (FrameworkElement)Activator.CreateInstance(type, BindingFlags.Instance | BindingFlags.NonPublic,
            null, [settings, null], null)!;
        var window = new Window { Width = 446, Height = 405, Content = form, ShowActivated = false };
        window.Show();
        try
        {
            Require(!Elements(form).OfType<CheckBox>().Any(b=>AutomationProperties.GetAutomationId(b)=="EnableImageTranslation"),"Model services are separate from translation behavior");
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
            Require(!Elements(pin).OfType<Button>().Any(b=>AutomationProperties.GetAutomationId(b)=="TranslateRecognitionButton"),
                "Local text has no translation action");
            Click(pin, "CollapsePinText");
            OpenPinTextFromMenu(pin);
            Require(editor.Text==first && translator.Requests.Count==0,"Keep offline draft without translation");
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
        public string ReadKey(string provider) => KeyPresent ? $"fixture-{KeyWrites}" : throw new InvalidOperationException();
        public void Save(TranslationProfile profile, string newKey)
        {
            saved = profile;
            if (newKey.Length > 0) { KeyPresent = true; KeyWrites++; }
        }
    }

    private sealed record Request(string Text, CancellationToken Token, TaskCompletionSource<string> Result);

    private sealed class ControlledTranslator(MemorySettings settings) : IStudyTranslator, ILearningNotesProvider
    {
        public async Task<StudyTranslation> TranslateForStudyAsync(string text, CancellationToken token)
        {
            var translation = await TranslateAsync(text, token);
            return new StudyTranslation(translation, ct => GenerateAsync(text, translation, ct));
        }

        public List<(string Source, string Translation, CancellationToken Token, TaskCompletionSource<LearningNotes> Result)> Notes { get; } = [];
        public Task<LearningNotes> GenerateAsync(string source, string translation, CancellationToken token)
        {
            var pending = new TaskCompletionSource<LearningNotes>(TaskCreationOptions.RunContinuationsAsynchronously);
            Notes.Add((source, translation, token, pending));
            return pending.Task;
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
