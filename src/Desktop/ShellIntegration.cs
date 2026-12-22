using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using Forms = System.Windows.Forms;

namespace Dodo.Desktop;

internal sealed record TrayPin(string Label, Action Close);

internal sealed record ShellCommands(
    Action ShowSettings, Action CaptureTranslate,
    Action PinClipboard, Action RestorePins, Func<IReadOnlyList<TrayPin>> GetPins, Action Exit,
    Action PinRegion, Action PinWindow);

internal sealed class ShellIntegration : IDisposable
{
    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DodoScreenTranslate", "hotkeys.json");
    private readonly Window main;
    private readonly ShellCommands commands;
    private readonly HotKeyRegistration hotKeys;
    private readonly string settingsPath;
    private readonly string noticePath;
    private readonly Forms.ContextMenuStrip menu = new();
    private readonly Forms.ToolStripMenuItem recentPins = new("最近关闭");
    private readonly Forms.ToolStripMenuItem closePins = new("关闭贴图");
    private readonly List<(Forms.ToolStripMenuItem Item, HotKeyCommand Command)> shortcutHints = new();
    private readonly Forms.NotifyIcon tray;
    private readonly System.Drawing.Icon trayIcon;
    private Dictionary<HotKeyCommand, HotKeyGesture?> settings;
    private HotKeySettingsPanel? hotKeyPanel;
    private string? registrationNotice;
    private bool disposed;

    public ShellIntegration(Window main, ShellCommands commands)
        : this(main, commands, SettingsPath, null)
    {
    }

    internal ShellIntegration(Window main, ShellCommands commands, string settingsPath, Action<string>? showStartupNotice)
    {
        this.main = main;
        this.commands = commands;
        this.settingsPath = settingsPath;
        noticePath = Path.Combine(Path.GetDirectoryName(settingsPath)!, "hotkeys-registration-notice.txt");
        settings = LoadSettings();
        hotKeys = new(DispatchHotKey);
        registrationNotice = hotKeys.Load(EnabledBindings(settings), out string? failureSignature);

        PluginCatalog.Current.Translation.Changed += UpdateTranslationBinding;
        AddMenuItem("截图", commands.PinRegion, HotKeyCommand.PinRegion);
        menu.Items.Add(new Forms.ToolStripSeparator());
        AddMenuItem("钉住剪贴板", commands.PinClipboard, HotKeyCommand.PinClipboard);
        if (main is MainWindow owner)
        {
            var toggle = AddMenuItem("临时隐藏贴图", owner.TogglePins, HotKeyCommand.TogglePins);
            var restore = AddMenuItem("显示单独隐藏的贴图", commands.RestorePins);
            var reset = AddMenuItem("取消所有鼠标穿透", owner.CancelClickThrough);
            var reopen = AddMenuItem("恢复上次关闭的贴图", owner.ReopenLast, HotKeyCommand.ReopenLast);
            menu.Opening += (_, _) =>
            {
                toggle.Text = owner.HasTemporaryPins ? "恢复临时隐藏的贴图" : "临时隐藏贴图";
                toggle.Enabled = owner.HasTemporaryPins || owner.HasVisiblePins;
                restore.Visible = owner.HasHiddenPins;
                reset.Visible = owner.HasClickThrough;
                reopen.Enabled = owner.RecentPins.Count > 0;
            };
        }
        menu.Items.Add(closePins);
        menu.Items.Add(recentPins);
        menu.Items.Add(new Forms.ToolStripSeparator());
        if (main is MainWindow desktop) AddMenuItem("翻译工作台", desktop.ShowWorkbench);
        AddMenuItem("设置", RevealSettings);
        AddMenuItem("退出", () => { Dispose(); commands.Exit(); });
        menu.Opening += (_, _) =>
        {
            UpdateShortcutHints();
            PopulatePinMenu();
            TrayMenuAppearance.Apply(menu, closePins.DropDown as Forms.ToolStripDropDownMenu);
            if (recentPins.DropDown is Forms.ToolStripDropDownMenu history)
            {
                TrayMenuAppearance.Apply(history, null);
                history.ShowImageMargin = true;
            }
        };

        trayIcon = CapinBrand.CreateTrayIcon();
        tray = new Forms.NotifyIcon
        {
            Text = CapinBrand.Name,
            Icon = trayIcon,
            ContextMenuStrip = menu,
            Visible = true
        };
        tray.DoubleClick += (_, _) => Enqueue(RevealSettings);
        if (ShouldShowRegistrationNotice(noticePath, failureSignature) && registrationNotice is { } notice)
        {
            if (showStartupNotice is null)
                tray.ShowBalloonTip(5000, "快捷键", notice, Forms.ToolTipIcon.Warning);
            else
                showStartupNotice(notice);
        }
    }

    internal static bool ShouldShowRegistrationNotice(string markerPath, string? failureSignature)
    {
        try
        {
            if (failureSignature is not null)
                Directory.CreateDirectory(Path.GetDirectoryName(markerPath)!);

            using var marker = new FileStream(markerPath, failureSignature is null ? FileMode.Open : FileMode.OpenOrCreate,
                FileAccess.ReadWrite, FileShare.None);
            if (failureSignature is null)
            {
                marker.SetLength(0);
                return false;
            }

            byte[] signature = Encoding.UTF8.GetBytes(failureSignature);
            if (marker.Length == signature.Length)
            {
                byte[] previous = new byte[signature.Length];
                marker.ReadExactly(previous);
                if (previous.AsSpan().SequenceEqual(signature))
                    return false;
            }

            marker.Position = 0;
            marker.Write(signature);
            marker.SetLength(signature.Length);
            marker.Flush();
            return true;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    private void PopulatePinMenu()
    {
        var oldItems = closePins.DropDownItems.Cast<Forms.ToolStripItem>().ToArray();
        closePins.DropDownItems.Clear();
        foreach (var item in oldItems) item.Dispose();

        var pins = commands.GetPins();
        foreach (var pin in pins)
            closePins.DropDownItems.Add(pin.Label, null, (_, _) => Enqueue(pin.Close));
        closePins.Enabled = pins.Count > 0;

        ClearRecentItems();
        if (main is MainWindow owner)
        {
            foreach (var entry in owner.RecentPins)
            {
                // Bind only the identity so stale menu callbacks cannot retain evicted screenshots.
                int number = entry.Number;
                var image = entry.Image;
                var label = $"{entry.Time:HH:mm:ss}   ·   贴图 {number}   ·   {image.Width}×{image.Height}";
                var item = recentPins.DropDownItems.Add(label, Thumbnail(image), (_, _) =>
                    Enqueue(() => owner.ReopenPin(number)));
                item.ImageScaling = Forms.ToolStripItemImageScaling.None;
            }
        }
        recentPins.Enabled = recentPins.DropDownItems.Count != 0;
        if (recentPins.Enabled && main is MainWindow window)
        {
            recentPins.DropDownItems.Add(new Forms.ToolStripSeparator());
            recentPins.DropDownItems.Add("清空历史记录", null, (_, _) => Enqueue(() =>
            {
                if (MessageBox.Show("清空最近关闭的贴图？此操作无法撤销。", "Capin",
                    MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel) != MessageBoxResult.OK) return;
                window.ClearHistory();
                ClearRecentItems();
            }));
        }
    }

    private void ClearRecentItems()
    {
        foreach (var item in recentPins.DropDownItems.Cast<Forms.ToolStripItem>().ToArray())
        {
            var thumbnail = item.Image;
            item.Image = null;
            item.Dispose();
            thumbnail?.Dispose();
        }
    }

    private System.Drawing.Bitmap Thumbnail(Dodo.Core.PixelImage image)
    {
        int side = Math.Clamp(menu.DeviceDpi / 3, 28, 72);
        var preview = new System.Drawing.Bitmap(side, side);
        double scale = (double)side / Math.Max(image.Width, image.Height);
        int width = Math.Max(1, (int)Math.Round(image.Width * scale));
        int height = Math.Max(1, (int)Math.Round(image.Height * scale));
        for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++)
        {
            int sx = (int)((x + 0.5) * image.Width / width);
            int sy = (int)((y + 0.5) * image.Height / height);
            preview.SetPixel((side - width) / 2 + x, (side - height) / 2 + y,
                System.Drawing.Color.FromArgb(image.GetArgb(sx, sy)));
        }
        return preview;
    }

    private static Dictionary<HotKeyCommand, HotKeyGesture?> EnabledBindings(Dictionary<HotKeyCommand, HotKeyGesture?> all)
    {
        var result = new Dictionary<HotKeyCommand, HotKeyGesture?>(all);
        if (!PluginCatalog.Current.Translation.Enabled) result.Remove(HotKeyCommand.CaptureTranslate);
        return result;
    }

    private void UpdateTranslationBinding()
    {
        var next = settings.Where(pair => pair.Key == HotKeyCommand.CaptureTranslate ||
            pair.Value is HotKeyGesture key && hotKeys.IsActive(pair.Key, key)).ToDictionary();
        hotKeys.Apply(EnabledBindings(next), () => { });
        hotKeyPanel?.Refresh(HotKeyCommand.CaptureTranslate);
        UpdateShortcutHints();
    }

    private void UpdateShortcutHints()
    {
        foreach (var (item, command) in shortcutHints)
        {
            item.ShortcutKeyDisplayString = settings.TryGetValue(command, out var configured) &&
                configured is HotKeyGesture gesture && hotKeys.IsActive(command, gesture)
                ? gesture.ToString()
                : string.Empty;
        }
    }

    internal void NotifyPinClickThrough(int number)
    {
        if (!disposed)
            tray.ShowBalloonTip(4500, $"贴图 {number} 已开启鼠标穿透",
                "图片已穿透。右键贴图边缘取消「鼠标穿透」，或在托盘菜单选「取消所有鼠标穿透」。",
                Forms.ToolTipIcon.Info);
    }

    internal void NotifyWindowPinFailure(string message)
    {
        if (!disposed)
            tray.ShowBalloonTip(4500, "整窗贴图", message, Forms.ToolTipIcon.Warning);
    }

    internal void RevealSettings()
    {
        if (!disposed) commands.ShowSettings();
    }

    internal HotKeySettingsPanel CreateHotKeySettingsPanel() =>
        hotKeyPanel ??= new(settings, hotKeys.IsActive, registrationNotice, ApplySettings);

    internal HotKeyApplyError? ApplySettings(Dictionary<HotKeyCommand, HotKeyGesture?> replacement, HotKeyCommand? edited)
    {
        try
        {
            // Unavailable legacy bindings remain configured without blocking edits to another row.
            var activeReplacement = edited is null ? replacement : replacement.Where(pair => pair.Key == edited
                    || pair.Value is not HotKeyGesture gesture || gesture != settings[pair.Key]
                    || hotKeys.IsActive(pair.Key, gesture))
                .ToDictionary();
            var error = hotKeys.Apply(EnabledBindings(activeReplacement), () => SaveSettings(replacement));
            if (error is null)
            {
                settings = new(replacement);
                if (activeReplacement.Count == settings.Count)
                {
                    registrationNotice = null;
                    ShouldShowRegistrationNotice(noticePath, null);
                }
            }
            return error;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return new(null, "无法保存快捷键设置，已注册的快捷键仍然有效。");
        }
    }

    internal static Dictionary<HotKeyCommand, HotKeyGesture?> Defaults() => new()
    {
        [HotKeyCommand.CaptureTranslate] = new(ModifierKeys.Control | ModifierKeys.Shift, Key.T),
        [HotKeyCommand.CaptureImage] = null,
        [HotKeyCommand.PinClipboard] = null,
        [HotKeyCommand.PinRegion] = new(ModifierKeys.Control | ModifierKeys.Shift, Key.X),
        [HotKeyCommand.PinWindow] = new(ModifierKeys.Control | ModifierKeys.Shift, Key.W),
        [HotKeyCommand.TogglePins] = null,
        [HotKeyCommand.ReopenLast] = null
    };

    private Dictionary<HotKeyCommand, HotKeyGesture?> LoadSettings()
    {
        try
        {
            return ParseSettings(File.ReadAllBytes(settingsPath));
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return Defaults();
        }
    }

    internal static Dictionary<HotKeyCommand, HotKeyGesture?> ParseSettings(ReadOnlySpan<byte> json)
    {
        var defaults = Defaults();
        try
        {
            using var document = JsonDocument.Parse(json.ToArray());
            if (document.RootElement.ValueKind != JsonValueKind.Object)
                return defaults;

            var saved = new Dictionary<HotKeyCommand, HotKeyGesture?>();
            foreach (var property in document.RootElement.EnumerateObject())
            {
                if (property.Name.Equals("TranslateClipboard", StringComparison.OrdinalIgnoreCase)
                    || (int.TryParse(property.Name, out int legacyId) && legacyId == 1))
                    continue;
                if (property.Name.Contains(',') || !Enum.TryParse(property.Name, true, out HotKeyCommand command)
                    || !defaults.ContainsKey(command))
                    return defaults;
                saved[command] = property.Value.Deserialize<HotKeyGesture?>();
            }
            if (!saved.ContainsKey(HotKeyCommand.CaptureTranslate)
                || !saved.ContainsKey(HotKeyCommand.CaptureImage)
                || !saved.ContainsKey(HotKeyCommand.PinClipboard))
                return defaults;

            var configuredGestures = saved.Values.OfType<HotKeyGesture>();
            var active = configuredGestures.ToHashSet();
            if (active.Any(gesture => !gesture.IsValid) || active.Count != configuredGestures.Count())
                return defaults;

            foreach (var (command, configured) in defaults)
            {
                if (!saved.ContainsKey(command))
                    saved.Add(command, configured is HotKeyGesture gesture && active.Add(gesture) ? gesture : null);
            }
            // Keep both custom bindings if present. Promote a lone legacy screenshot key.
            if (saved[HotKeyCommand.PinRegion] is null)
            {
                saved[HotKeyCommand.PinRegion] = saved[HotKeyCommand.CaptureImage];
                saved[HotKeyCommand.CaptureImage] = null;
            }
            return saved;
        }
        catch (JsonException)
        {
            return defaults;
        }
    }

    private void SaveSettings(IReadOnlyDictionary<HotKeyCommand, HotKeyGesture?> settings)
    {
        string folder = Path.GetDirectoryName(settingsPath)!;
        Directory.CreateDirectory(folder);
        string staging = Path.Combine(folder, $".hotkeys-{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllBytes(staging, JsonSerializer.SerializeToUtf8Bytes(settings));
            File.Move(staging, settingsPath, overwrite: true);
        }
        finally { File.Delete(staging); }
    }

    private void DispatchHotKey(HotKeyCommand command, HotKeyGesture gesture)
    {
        if (disposed || hotKeyPanel?.Record(gesture) == true)
            return;
        Action action = command switch
        {
            HotKeyCommand.CaptureTranslate => commands.CaptureTranslate,
            HotKeyCommand.CaptureImage => commands.PinRegion,
            HotKeyCommand.PinClipboard => commands.PinClipboard,
            HotKeyCommand.PinRegion => commands.PinRegion,
            HotKeyCommand.PinWindow => commands.PinWindow,
            HotKeyCommand.TogglePins => () => (main as MainWindow)?.TogglePins(),
            HotKeyCommand.ReopenLast => () => (main as MainWindow)?.ReopenLast(),
            _ => throw new ArgumentOutOfRangeException(nameof(command))
        };
        action();
    }

    private Forms.ToolStripMenuItem AddMenuItem(string label, Action command, HotKeyCommand? shortcut = null)
    {
        var item = new Forms.ToolStripMenuItem(label, null, (_, _) => Enqueue(command));
        menu.Items.Add(item);
        if (shortcut is HotKeyCommand hotKey)
            shortcutHints.Add((item, hotKey));
        return item;
    }

    private void Enqueue(Action command) => _ = main.Dispatcher.BeginInvoke(new Action(() =>
    {
        if (!disposed)
            command();
    }));

    public void Dispose()
    {
        if (disposed)
            return;
        disposed = true;
        tray.Visible = false;
        tray.Dispose();
        trayIcon.Dispose();
        ClearRecentItems();
        menu.Dispose();
        PluginCatalog.Current.Translation.Changed -= UpdateTranslationBinding;
        hotKeys.Dispose();
    }
}
