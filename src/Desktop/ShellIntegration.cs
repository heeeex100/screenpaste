using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Windows;
using System.Windows.Input;
using Forms = System.Windows.Forms;

namespace Dodo.Desktop;

internal sealed record ShellCommands(
    Action ShowMain, Action CaptureTranslate, Action TranslateClipboard, Action CaptureText,
    Action CaptureImage, Action PinClipboard, Action RestorePins, Action Exit);

internal sealed class ShellIntegration : IDisposable
{
    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DodoScreenTranslate", "hotkeys.json");
    private readonly Window main;
    private readonly ShellCommands commands;
    private readonly HotKeyRegistration hotKeys;
    private readonly Forms.ContextMenuStrip menu = new();
    private readonly Forms.NotifyIcon tray;
    private Dictionary<HotKeyCommand, HotKeyGesture?> settings;
    private HotKeySettingsWindow? editor;
    private string? registrationNotice;
    private bool disposed;

    public ShellIntegration(Window main, ShellCommands commands)
    {
        this.main = main;
        this.commands = commands;
        settings = LoadSettings();
        hotKeys = new(DispatchHotKey);
        registrationNotice = hotKeys.Load(settings);

        AddMenuItem("显示主界面", commands.ShowMain);
        AddMenuItem("框选翻译", commands.CaptureTranslate);
        AddMenuItem("翻译剪贴板", commands.TranslateClipboard);
        AddMenuItem("仅识别并复制", commands.CaptureText);
        AddMenuItem("截图并复制", commands.CaptureImage);
        AddMenuItem("钉住剪贴板图片", commands.PinClipboard);
        menu.Items.Add(new Forms.ToolStripSeparator());
        AddMenuItem("恢复全部贴图与鼠标操作", commands.RestorePins);
        AddMenuItem("快捷键设置", ShowHotKeySettings);
        AddMenuItem("退出", () => { Dispose(); commands.Exit(); });

        tray = new Forms.NotifyIcon
        {
            Text = "多多翻译",
            Icon = System.Drawing.SystemIcons.Application,
            ContextMenuStrip = menu,
            Visible = true
        };
        tray.DoubleClick += (_, _) => Enqueue(commands.ShowMain);
        if (registrationNotice is not null)
            tray.ShowBalloonTip(5000, "快捷键", registrationNotice, Forms.ToolTipIcon.Warning);
    }

    public void ShowHotKeySettings()
    {
        if (disposed)
            return;
        if (editor is not null)
        {
            editor.Activate();
            return;
        }

        var window = new HotKeySettingsWindow(settings, registrationNotice, ApplySettings);
        if (main.IsVisible && main.WindowState != WindowState.Minimized)
            window.Owner = main;
        editor = window;
        try { window.ShowDialog(); }
        finally { editor = null; }
    }

    private string? ApplySettings(Dictionary<HotKeyCommand, HotKeyGesture?> replacement)
    {
        try
        {
            string? error = hotKeys.Apply(replacement, () => SaveSettings(replacement));
            if (error is null)
            {
                settings = new(replacement);
                registrationNotice = null;
            }
            return error;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return "无法保存快捷键设置，原快捷键仍然有效。";
        }
    }

    private static Dictionary<HotKeyCommand, HotKeyGesture?> Defaults() => new()
    {
        [HotKeyCommand.CaptureTranslate] = new(ModifierKeys.Control | ModifierKeys.Shift, Key.T),
        [HotKeyCommand.TranslateClipboard] = new(ModifierKeys.Control | ModifierKeys.Shift, Key.V),
        [HotKeyCommand.CaptureImage] = null,
        [HotKeyCommand.PinClipboard] = null
    };

    private static Dictionary<HotKeyCommand, HotKeyGesture?> LoadSettings()
    {
        var defaults = Defaults();
        try
        {
            var saved = JsonSerializer.Deserialize<Dictionary<HotKeyCommand, HotKeyGesture?>>(File.ReadAllBytes(SettingsPath));
            if (saved is null || saved.Count != defaults.Count || !defaults.Keys.All(saved.ContainsKey))
                return defaults;
            var active = saved.Values.OfType<HotKeyGesture>().ToArray();
            return active.All(gesture => gesture.IsValid) && active.Distinct().Count() == active.Length ? saved : defaults;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException or JsonException)
        {
            return defaults;
        }
    }

    private static void SaveSettings(IReadOnlyDictionary<HotKeyCommand, HotKeyGesture?> settings)
    {
        string folder = Path.GetDirectoryName(SettingsPath)!;
        Directory.CreateDirectory(folder);
        string staging = Path.Combine(folder, $".hotkeys-{Guid.NewGuid():N}.tmp");
        try
        {
            File.WriteAllBytes(staging, JsonSerializer.SerializeToUtf8Bytes(settings));
            File.Move(staging, SettingsPath, overwrite: true);
        }
        finally { File.Delete(staging); }
    }

    private void DispatchHotKey(HotKeyCommand command, HotKeyGesture gesture)
    {
        if (editor is not null)
        {
            editor.Record(gesture);
            return;
        }
        Action action = command switch
        {
            HotKeyCommand.CaptureTranslate => commands.CaptureTranslate,
            HotKeyCommand.TranslateClipboard => commands.TranslateClipboard,
            HotKeyCommand.CaptureImage => commands.CaptureImage,
            HotKeyCommand.PinClipboard => commands.PinClipboard,
            _ => throw new ArgumentOutOfRangeException(nameof(command))
        };
        action();
    }

    private void AddMenuItem(string label, Action command) =>
        menu.Items.Add(label, null, (_, _) => Enqueue(command));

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
        menu.Dispose();
        hotKeys.Dispose();
    }
}
