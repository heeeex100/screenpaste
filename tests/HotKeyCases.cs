using System.Collections;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Dodo.Desktop;
using Expression = System.Linq.Expressions.Expression;
using Forms = System.Windows.Forms;

internal static class HotKeyCases
{
    private delegate object ParseSettings(ReadOnlySpan<byte> content);

    internal static void RunNotice(string settingsPath)
    {
        var desktop = typeof(MainWindow).Assembly;
        var shell = desktop.GetType("Dodo.Desktop.ShellIntegration", true)!;
        var commandsType = desktop.GetType("Dodo.Desktop.ShellCommands", true)!;
        var pinsType = commandsType.GetProperty("GetPins")!.PropertyType;
        var pinListType = pinsType.GenericTypeArguments[0];
        var emptyPins = Array.CreateInstance(pinListType.GenericTypeArguments[0], 0);
        var getPins = Expression.Lambda(pinsType, Expression.Constant(emptyPins, pinListType)).Compile();
        Action noop = () => { };
        var commands = Activator.CreateInstance(commandsType, noop, noop, noop, noop, getPins, noop, noop, noop);
        settingsPath = Path.GetFullPath(settingsPath);
        Directory.CreateDirectory(Path.GetDirectoryName(settingsPath)!);
        var main = new Window();
        string Probe(Key key, bool inspectSettings = false, bool activeShortcut = false)
        {
            string gesture = JsonSerializer.Serialize(new { Modifiers = ModifierKeys.Control | ModifierKeys.Shift, Key = key });
            string json = $$"""{"0":null,"2":null,"3":null,"4":{{gesture}},"5":null}""";
            File.WriteAllText(settingsPath, json);
            var notices = new List<string>();
            using var instance = (IDisposable)Activator.CreateInstance(shell, BindingFlags.Instance | BindingFlags.NonPublic,
                null, [main, commands, settingsPath, (Action<string>)notices.Add], null)!;
            var menu = (Forms.ContextMenuStrip)shell.GetField("menu", BindingFlags.Instance | BindingFlags.NonPublic)!
                .GetValue(instance)!;
            var opening = typeof(Forms.ToolStripDropDown).GetMethod("OnOpening", BindingFlags.Instance | BindingFlags.NonPublic)!;
            void Refresh() => opening.Invoke(menu, [new System.ComponentModel.CancelEventArgs()]);
            Refresh();
            var items = menu.Items.Cast<Forms.ToolStripItem>().Select(item => item is Forms.ToolStripSeparator ? "|" : item.Text);
            Check(items.SequenceEqual(["截图", "|", "钉住剪贴板图片", "关闭贴图",
                "最近关闭", "|", "设置", "退出"]), "Unexpected tray command order");
            var capture = menu.Items.OfType<Forms.ToolStripMenuItem>().Single(item => item.Text == "截图");
            Check(capture.ShortcutKeyDisplayString == (activeShortcut ? $"Ctrl+Shift+{key}" : ""),
                "Tray should only display an actively registered shortcut");
            if (activeShortcut)
            {
                var parse = shell.GetMethod("ParseSettings", BindingFlags.Static | BindingFlags.NonPublic)!
                    .CreateDelegate<ParseSettings>();
                var cleared = parse(Encoding.UTF8.GetBytes("""{"0":null,"2":null,"3":null,"4":null,"5":null}"""));
                var applySettings = shell.GetMethod("ApplySettings", BindingFlags.Instance | BindingFlags.NonPublic)!;
                Check(applySettings.Invoke(instance, [cleared, null]) is null, "Failed to clear the fixture gesture");
                Refresh();
                Check(capture.ShortcutKeyDisplayString == "", "Tray shortcut caption is stale after clearing the gesture");
            }
            if (inspectSettings)
            {
                var createPanel = shell.GetMethod("CreateHotKeySettingsPanel", BindingFlags.Instance | BindingFlags.NonPublic)!;
                var panel = (FrameworkElement)createPanel.Invoke(instance, [])!;
                var host = new Window { Content = panel };
                host.Show();
                try
                {
                    var failed = Find<TextBlock>(panel, "PinRegionHotKeyStatus");
                    Check(failed.IsVisible && failed.Text == "注册失败",
                        "Suppression must preserve startup registration failure on its settings row");
                    Check(Find<TextBlock>(panel, "HotKeySettingsStatus").Text.Contains("Ctrl+Shift+F23"),
                        "Suppression must preserve the failed gesture in settings");
                }
                finally { host.Close(); }
            }
            return notices.SingleOrDefault();
        }

        const int firstId = 0x7212;
        const int secondId = 0x7213;
        uint modifiers = (uint)(ModifierKeys.Control | ModifierKeys.Shift);
        uint firstVk = (uint)KeyInterop.VirtualKeyFromKey(Key.F23);
        uint secondVk = (uint)KeyInterop.VirtualKeyFromKey(Key.F24);
        Check(RegisterHotKey(IntPtr.Zero, firstId, modifiers, firstVk), "Could not reserve Ctrl+Shift+F23");
        try
        {
            var first = Probe(Key.F23);
            Check(first?.Contains("Ctrl+Shift+F23") == true, "First OS conflict must notify");
            Check(Probe(Key.F23, inspectSettings: true) is null, "Same OS conflict from new registration must stay quiet");

            Check(RegisterHotKey(IntPtr.Zero, secondId, modifiers, secondVk), "Could not reserve Ctrl+Shift+F24");
            try
            {
                var changed = Probe(Key.F24);
                Check(changed?.Contains("Ctrl+Shift+F24") == true,
                    "A changed OS conflict must notify");
                Check(Probe(Key.F24) is null, "A repeated changed conflict must stay quiet");
            }
            finally { UnregisterHotKey(IntPtr.Zero, secondId); }
        }
        finally { UnregisterHotKey(IntPtr.Zero, firstId); }
        var resolved = Probe(Key.F23, activeShortcut: true);
        Check(resolved is null, "Successful registration must clear without notifying");
        Check(RegisterHotKey(IntPtr.Zero, secondId, modifiers, secondVk), "Could not reserve Ctrl+Shift+F24 again");
        try
        {
            var recurring = Probe(Key.F24);
            Check(recurring?.Contains("Ctrl+Shift+F24") == true, "Resolved conflict must notify if it returns");
        }
        finally { UnregisterHotKey(IntPtr.Zero, secondId); }
        Check(Probe(Key.F24, activeShortcut: true) is null, "Fixture cleanup must stay quiet");
        Console.WriteLine("PASS HN01–03: actual Windows conflicts, notification count through shell startup, resolution, and settings status");
        Console.WriteLine("PASS RF02: tray grouping and refresh of active, failed and cleared shortcut captions");
    }

    internal static void Run()
    {
        using var plugins = new PluginFixture();
        var desktop = typeof(MainWindow).Assembly;
        var shell = desktop.GetType("Dodo.Desktop.ShellIntegration", true)!;
        var parse = shell.GetMethod("ParseSettings", BindingFlags.Static | BindingFlags.NonPublic)!
            .CreateDelegate<ParseSettings>();
        string Gesture(Key key) => JsonSerializer.Serialize(new { Modifiers = ModifierKeys.Control | ModifierKeys.Shift, Key = key });
        string old = $$"""
            {
              "0": {{Gesture(Key.F23)}},
              "1": {{Gesture(Key.F23)}},
              "2": null,
              "3": {{Gesture(Key.F24)}},
              "4": null,
              "5": null
            }
            """;
        var legacy = (IDictionary)parse(Encoding.UTF8.GetBytes(old));
        var dictionaryType = legacy.GetType();
        var commandType = dictionaryType.GenericTypeArguments[0];
        object Command(int number) => Enum.ToObject(commandType, number);
        var screenshot = (IDictionary)parse(Encoding.UTF8.GetBytes(
            $$"""{"0":null,"2":{{Gesture(Key.F23)}},"3":null,"4":null,"5":null}"""));
        Check(screenshot[Command(4)]?.ToString() == "Ctrl+Shift+F23" && screenshot[Command(2)] is null,
            "A lone screenshot key becomes the unified shortcut");
        var both = (IDictionary)parse(Encoding.UTF8.GetBytes(
            $$"""{"0":null,"2":{{Gesture(Key.F23)}},"3":null,"4":{{Gesture(Key.F24)}},"5":null}"""));
        Check(both[Command(4)]?.ToString() == "Ctrl+Shift+F24" && both[Command(2)]?.ToString() == "Ctrl+Shift+F23",
            "Both existing screenshot shortcuts remain available");
        Check(legacy.Count == 7 && !legacy.Contains(Command(1)), "Retired numeric shortcut must be discarded");
        Check(legacy[Command(0)]?.ToString() == "Ctrl+Shift+F23" && legacy[Command(3)]?.ToString() == "Ctrl+Shift+F24",
            "Migration lost legacy bindings");
        foreach (int number in new[] { 2, 4, 5, 6, 7 })
            Check(legacy.Contains(Command(number)) && legacy[Command(number)] is null, "Migration lost an explicit null binding");
        string named = JsonSerializer.Serialize(legacy, dictionaryType)
            .Insert(1, $"\"TranslateClipboard\":{Gesture(Key.F23)},");
        foreach (var json in new[] { named, JsonSerializer.Serialize(legacy, dictionaryType) })
        {
            var reopened = (IDictionary)parse(Encoding.UTF8.GetBytes(json));
            Check(reopened.Count == 7 && !reopened.Contains(Command(1)), "Retired named shortcut must be discarded");
            foreach (DictionaryEntry entry in legacy)
                Check(reopened.Contains(entry.Key) && Equals(reopened[entry.Key], entry.Value), "Saved bindings failed to round-trip");
        }
        Console.WriteLine("PASS HS04: numeric and named legacy shortcuts are discarded and valid bindings/null values round-trip");

        var registrationType = desktop.GetType("Dodo.Desktop.HotKeyRegistration", true)!;
        var dispatchType = registrationType.GetConstructors().Single().GetParameters().Single().ParameterType;
        var parameters = dispatchType.GenericTypeArguments.Select(type => Expression.Parameter(type));
        var dispatch = Expression.Lambda(dispatchType, Expression.Empty(), parameters).Compile();
        using var registration = (IDisposable)Activator.CreateInstance(registrationType, dispatch)!;
        var load = registrationType.GetMethod("Load")!;
        var apply = registrationType.GetMethod("Apply")!;
        var isActive = registrationType.GetMethod("IsActive")!;
        object first = Command(3);
        object second = Command(0);
        object original = legacy[second]!;
        object replacement = legacy[first]!;
        var initial = (IDictionary)Activator.CreateInstance(dictionaryType)!;
        initial.Add(first, original);
        Check(load.Invoke(registration, [initial, null]) is null, "Fixture could not register Ctrl+Shift+F23");
        var proposed = (IDictionary)Activator.CreateInstance(dictionaryType)!;
        foreach (DictionaryEntry entry in legacy)
            proposed.Add(entry.Key, null);
        proposed[second] = replacement;
        bool saved = false;
        Action persist = () => saved = true;
        const int fixtureId = 0x7211;
        Check(RegisterHotKey(IntPtr.Zero, fixtureId, (uint)(ModifierKeys.Control | ModifierKeys.Shift), (uint)KeyInterop.VirtualKeyFromKey(Key.F24)),
            "Fixture could not reserve Ctrl+Shift+F24");
        try
        {
            object error = apply.Invoke(registration, [proposed, persist])!;
            Check(error is not null && Equals(error.GetType().GetProperty("Command")!.GetValue(error), second),
                "System conflict must identify the affected row");
            Check(!saved && (bool)isActive.Invoke(registration, [first, original])!, "Conflict must keep the previous binding");
            var current = (IDictionary)Activator.CreateInstance(dictionaryType)!;
            foreach (DictionaryEntry entry in proposed)
                current.Add(entry.Key, null);
            current[first] = original;
            CheckPanelError(desktop, registration, isActive, apply, current, replacement, persist);
            Check(!saved && (bool)isActive.Invoke(registration, [first, original])!, "Panel conflict must keep the previous binding");
        }
        finally { UnregisterHotKey(IntPtr.Zero, fixtureId); }
        Action failSave = () => throw new IOException("Fixture storage failure");
        try
        {
            apply.Invoke(registration, [proposed, failSave]);
            throw new InvalidOperationException("Persistence failure must propagate to settings");
        }
        catch (TargetInvocationException error) when (error.InnerException is IOException)
        {
            Check((bool)isActive.Invoke(registration, [first, original])! &&
                !(bool)isActive.Invoke(registration, [second, replacement])!, "Persistence failure must roll back the candidate binding");
        }
        Check(apply.Invoke(registration, [proposed, persist]) is null && saved, "Retry must persist after conflict is released");
        Check(!(bool)isActive.Invoke(registration, [first, original])! && (bool)isActive.Invoke(registration, [second, replacement])!,
            "Successful save must replace the active binding");
        Console.WriteLine("PASS HS02: external Windows registration conflict identifies its row and preserves the previous binding until successful retry");
        var gate = PluginCatalog.Current.Translation;
        var filtered = shell.GetMethod("EnabledBindings",BindingFlags.Static|BindingFlags.NonPublic)!;
        foreach (bool enabled in new[] {false,true})
        {
            Check(gate.SetEnabled(enabled), "Persist plugin choice");
            var activeSet = filtered.Invoke(null,[proposed]);
            Check(apply.Invoke(registration,[activeSet,persist]) is null &&
                (bool)isActive.Invoke(registration,[second,replacement])! == enabled &&
                Equals(proposed[second],replacement),"Translation toggle retains shortcut");
        }
        Console.WriteLine("PASS toggle releases and restores translation hotkey without changing saved gesture");
        proposed[second] = null;
        proposed[Command(6)] = original;
        proposed[Command(7)] = replacement;
        Check(apply.Invoke(registration, [proposed, persist]) is null &&
            (bool)isActive.Invoke(registration, [Command(6), original])! &&
            (bool)isActive.Invoke(registration, [Command(7), replacement])!, "New pin shortcuts register independently");
        Console.WriteLine("PASS temporary visibility and undo-close bindings registered");
    }

    private static void CheckPanelError(Assembly desktop, IDisposable registration, MethodInfo isActive,
        MethodInfo apply, IDictionary current, object replacement, Action persist)
    {
        var panelType = desktop.GetType("Dodo.Desktop.HotKeySettingsPanel", true)!;
        var constructor = panelType.GetConstructors().Single();
        var constructorParameters = constructor.GetParameters();
        var applyType = constructorParameters[3].ParameterType;
        var bindings = Expression.Parameter(current.GetType(), "bindings");
        var editedCommand = Expression.Parameter(applyType.GenericTypeArguments[1], "editedCommand");
        var applyAction = Expression.Lambda(applyType,
            Expression.Call(Expression.Constant(registration), apply, bindings, Expression.Constant(persist)),
            bindings, editedCommand).Compile();
        var panel = (FrameworkElement)constructor.Invoke(
            [current, isActive.CreateDelegate(constructorParameters[1].ParameterType, registration), null, applyAction]);
        var window = new Window
        {
            MaxHeight = 240,
            Width = 650,
            Content = new ScrollViewer { Content = panel, VerticalScrollBarVisibility = ScrollBarVisibility.Auto }
        };
        window.Show();
        try
        {
            var footer = Find<TextBlock>(window, "HotKeySettingsStatus");
            string previousStatus = footer.Text;
            var keycap = Find<Button>(window, "CaptureTranslateHotKeyGesture");
            foreach (bool enabled in new[] { false, true })
            {
                Check(PluginCatalog.Current.Translation.SetEnabled(enabled), "Toggle plugin in panel");
                ((HotKeySettingsPanel)panel).Refresh(HotKeyCommand.CaptureTranslate);
                Check(keycap.IsVisible == enabled, "Shortcut row follows plugin state");
            }
            var row = Find<TextBlock>(window, "CaptureTranslateHotKeyStatus");
            Check(Equals(keycap.Content, "未设置") && !row.IsVisible,
                "An empty binding must display only its unassigned keycap");
            var originalKeycap = Find<Button>(window, "PinClipboardHotKeyGesture");
            var originalStatus = Find<TextBlock>(window, "PinClipboardHotKeyStatus");
            Check(Equals(originalKeycap.Content, "Ctrl+Shift+F23") && !originalStatus.IsVisible,
                "An active binding must display its gesture without a separate status label");
            keycap.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Check(row.IsVisible && row.Text == "录制中", "Recording must show its status on the edited row");
            panelType.GetMethod("Record")!.Invoke(panel, [replacement]);
            Check(row.IsVisible && row.Text.Contains("已被占用"), "Conflict must be shown in the affected row");
            Check(Equals(keycap.Content, "未设置"), "Conflict must keep the previous keycap");
            Check(footer.Text == previousStatus, "A row conflict must leave the footer unchanged");
            window.Dispatcher.Invoke(DispatcherPriority.ApplicationIdle, new Action(window.UpdateLayout));
            var detail = Find<TextBlock>(window, "CaptureTranslateHotKeyDetail");
            Check(detail.IsVisible && detail.Text.Contains("Ctrl+Shift+F24"), "Conflict detail must identify the unavailable gesture");
            DependencyObject viewport = detail;
            while (viewport is not ScrollContentPresenter)
                viewport = VisualTreeHelper.GetParent(viewport);
            var presenter = (ScrollContentPresenter)viewport;
            var bounds = detail.TransformToAncestor(presenter).TransformBounds(new Rect(detail.RenderSize));
            Check(bounds.Top >= -1 && bounds.Bottom <= presenter.ActualHeight + 1,
                "A conflict on the last row must scroll its explanation fully into view");
        }
        finally { window.Close(); }
    }

    private static T Find<T>(DependencyObject root, string id) where T : FrameworkElement
    {
        if (root is T element && AutomationProperties.GetAutomationId(element) == id)
            return element;
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var match = Find<T>(VisualTreeHelper.GetChild(root, i), id);
            if (match is not null) return match;
        }
        return null;
    }

    private static void Check(bool condition, string message)
    {
        if (!condition) throw new InvalidOperationException(message);
    }

    [DllImport("user32.dll")]
    private static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);

    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(IntPtr window, int id);
}
