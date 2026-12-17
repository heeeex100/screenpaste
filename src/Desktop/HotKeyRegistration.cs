using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Input;
using System.Windows.Interop;

namespace Dodo.Desktop;

internal enum HotKeyCommand
{
    CaptureTranslate = 0,
    CaptureImage = 2,
    PinClipboard = 3,
    PinRegion = 4,
    PinWindow = 5,
    TogglePins = 6,
    ReopenLast = 7
}

internal sealed record HotKeyApplyError(HotKeyCommand? Command, string Message, int? NativeError = null);

internal readonly record struct HotKeyGesture(ModifierKeys Modifiers, Key Key)
{
    public bool IsValid =>
        (Modifiers & ~(ModifierKeys.Control | ModifierKeys.Shift | ModifierKeys.Alt | ModifierKeys.Windows)) == 0
        && ((Key >= Key.F1 && Key <= Key.F24 && Key != Key.F12)
            || (Modifiers != ModifierKeys.None && (Key is >= Key.A and <= Key.Z or >= Key.D0 and <= Key.D9)));

    public override string ToString()
    {
        string[] parts = [
            Modifiers.HasFlag(ModifierKeys.Control) ? "Ctrl+" : "",
            Modifiers.HasFlag(ModifierKeys.Shift) ? "Shift+" : "",
            Modifiers.HasFlag(ModifierKeys.Alt) ? "Alt+" : "",
            Modifiers.HasFlag(ModifierKeys.Windows) ? "Win+" : ""
        ];
        return string.Concat(parts) + (Key is >= Key.D0 and <= Key.D9 ? ((int)Key - (int)Key.D0).ToString() : Key.ToString());
    }
}

internal sealed class HotKeyRegistration : IDisposable
{
    private const int HotKeyAlreadyRegistered = 1409;
    private readonly HwndSource source = new(new HwndSourceParameters("DodoHotKeys") { ParentWindow = new IntPtr(-3) });
    private readonly Dictionary<HotKeyGesture, int> registered = new();
    private Dictionary<HotKeyGesture, HotKeyCommand> routes = new();
    private readonly Action<HotKeyCommand, HotKeyGesture> dispatch;
    private int nextId;

    public HotKeyRegistration(Action<HotKeyCommand, HotKeyGesture> dispatch)
    {
        this.dispatch = dispatch;
        source.AddHook(HandleMessage);
    }

    public bool IsActive(HotKeyCommand command, HotKeyGesture gesture) =>
        routes.TryGetValue(gesture, out var active) && active == command;

    public string? Load(IReadOnlyDictionary<HotKeyCommand, HotKeyGesture?> settings, out string? failureSignature)
    {
        var unavailable = new List<string>();
        var failures = new List<string>();
        foreach (var (command, gesture) in Enumerate(settings))
        {
            if (Register(gesture, out int error))
                routes.Add(gesture, command);
            else
            {
                unavailable.Add(error == HotKeyAlreadyRegistered
                    ? $"{gesture} 已被占用（Windows 错误 {error}）"
                    : $"{gesture}（Windows 错误 {error}）");
                failures.Add(FormattableString.Invariant($"{(int)gesture.Modifiers}:{(int)gesture.Key}:{error}"));
            }
        }
        failures.Sort(StringComparer.Ordinal);
        failureSignature = failures.Count == 0 ? null : string.Join(",", failures);
        return unavailable.Count == 0 ? null : $"无法注册以下快捷键：{string.Join("、", unavailable)}。请在快捷键设置中更换。";
    }

    public HotKeyApplyError? Apply(IReadOnlyDictionary<HotKeyCommand, HotKeyGesture?> settings, Action persist)
    {
        var requested = new Dictionary<HotKeyGesture, HotKeyCommand>();
        foreach (var (command, gesture) in Enumerate(settings))
        {
            if (!gesture.IsValid)
                return new(command, $"不支持快捷键 {gesture}。");
            if (!requested.TryAdd(gesture, command))
                return new(command, $"快捷键 {gesture} 已分配给另一项操作。");
        }

        // Retain every prior binding until the new settings have been registered and saved.
        // Reassigning a gesture to another command does not require releasing its system registration.
        var added = new List<HotKeyGesture>();
        bool committed = false;
        try
        {
            foreach (var gesture in requested.Keys.Where(gesture => !registered.ContainsKey(gesture)))
            {
                if (!Register(gesture, out int error))
                {
                    var command = requested[gesture];
                    var previous = routes.Where(route => route.Value == command)
                        .Select(route => (HotKeyGesture?)route.Key).FirstOrDefault();
                    string reason = error == HotKeyAlreadyRegistered
                        ? $"快捷键 {gesture} 已被占用。"
                        : $"无法注册快捷键 {gesture}（Windows 错误 {error}）。";
                    string availability = previous is HotKeyGesture active
                        ? $" {active} 仍可用于此操作。"
                        : " 此操作当前没有可用的全局快捷键。";
                    return new(command, reason + availability, error);
                }
                added.Add(gesture);
            }

            persist();
            foreach (var obsolete in registered.Keys.Where(gesture => !requested.ContainsKey(gesture)).ToArray())
                Release(obsolete);
            routes = requested;
            committed = true;
            return null;
        }
        finally
        {
            if (!committed)
                foreach (var gesture in added)
                    Release(gesture);
        }
    }

    private static IEnumerable<(HotKeyCommand, HotKeyGesture)> Enumerate(
        IReadOnlyDictionary<HotKeyCommand, HotKeyGesture?> settings)
    {
        foreach (var (command, gesture) in settings)
            if (gesture is HotKeyGesture value)
                yield return (command, value);
    }

    private bool Register(HotKeyGesture gesture, out int error)
    {
        nextId = nextId % 0xBFFF + 1;
        while (registered.ContainsValue(nextId))
            nextId = nextId % 0xBFFF + 1;

        const uint noRepeat = 0x4000;
        if (!RegisterHotKey(source.Handle, nextId, (uint)gesture.Modifiers | noRepeat, (uint)KeyInterop.VirtualKeyFromKey(gesture.Key)))
        {
            error = Marshal.GetLastPInvokeError();
            return false;
        }
        registered.Add(gesture, nextId);
        error = 0;
        return true;
    }

    private void Release(HotKeyGesture gesture)
    {
        if (registered.Remove(gesture, out int id))
            UnregisterHotKey(source.Handle, id);
    }

    private IntPtr HandleMessage(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message != 0x0312) // WM_HOTKEY
            return IntPtr.Zero;

        foreach (var (gesture, command) in routes)
        {
            if (registered[gesture] != wParam.ToInt32())
                continue;
            handled = true;
            _ = source.Dispatcher.BeginInvoke(new Action(() =>
            {
                if (!source.IsDisposed && routes.TryGetValue(gesture, out var current) && current == command)
                    dispatch(command, gesture);
            }));
            break;
        }
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        if (source.IsDisposed)
            return;
        foreach (var gesture in registered.Keys.ToArray())
            Release(gesture);
        source.Dispose();
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(IntPtr hwnd, int id, uint modifiers, uint virtualKey);

    [DllImport("user32.dll")]
    private static extern bool UnregisterHotKey(IntPtr hwnd, int id);
}
