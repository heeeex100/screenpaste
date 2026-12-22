using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

namespace Dodo.Desktop;

internal sealed class HotKeySettingsPanel : StackPanel
{
    private sealed record ShortcutRow(string Label, Button Gesture, TextBlock Status, Border Frame, TextBlock Detail);

    private const string Instructions = "点击键帽后按新组合键，Esc 取消，Backspace 清除。";
    private static readonly DataTemplate KeyCaptionTemplate = CreateKeyCaptionTemplate();
    private readonly Func<HotKeyCommand, HotKeyGesture, bool> isActive;
    private readonly Func<Dictionary<HotKeyCommand, HotKeyGesture?>, HotKeyCommand?, HotKeyApplyError?> apply;
    private readonly Dictionary<HotKeyCommand, ShortcutRow> rows = new();
    private readonly TextBlock status = DesktopStyle.Description(string.Empty);
    private Dictionary<HotKeyCommand, HotKeyGesture?> saved;
    private HotKeyCommand? recording;
    private bool awaitingMainKey;

    public HotKeySettingsPanel(
        Dictionary<HotKeyCommand, HotKeyGesture?> settings,
        Func<HotKeyCommand, HotKeyGesture, bool> isActive,
        string? notice,
        Func<Dictionary<HotKeyCommand, HotKeyGesture?>, HotKeyCommand?, HotKeyApplyError?> apply)
    {
        saved = new(settings);
        this.isActive = isActive;
        this.apply = apply;
        AutomationProperties.SetAutomationId(this, "HotKeySettingsPanel");

        var resetButton = DesktopStyle.Action("重置键位", "ResetHotKeysButton");
        resetButton.MinHeight = 32;
        resetButton.Click += (_, _) => Apply(ShellIntegration.Defaults());
        DockPanel.SetDock(resetButton, Dock.Right);
        var header = new DockPanel { Margin = new Thickness(0, 0, 0, 4) };
        header.Children.Add(resetButton);
        var heading = DesktopStyle.Heading("快捷键");
        heading.VerticalAlignment = VerticalAlignment.Center;
        header.Children.Add(heading);
        Children.Add(header);
        status.Text = notice is null ? Instructions : $"{notice} {Instructions}";
        status.Margin = new Thickness(0, 3, 0, 10);
        AutomationProperties.SetAutomationId(status, "HotKeySettingsStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        Children.Add(status);

        AddRow(HotKeyCommand.PinRegion, "截图（松开即钉住）");
        if (saved[HotKeyCommand.CaptureImage] is not null)
            AddRow(HotKeyCommand.CaptureImage, "截图备用键");
        AddRow(HotKeyCommand.PinWindow, "整窗钉住");
        AddRow(HotKeyCommand.PinClipboard, "钉住剪贴板图片");
        AddRow(HotKeyCommand.CaptureTranslate, "截图翻译");
        AddRow(HotKeyCommand.TogglePins, "临时隐藏 / 恢复贴图");
        AddRow(HotKeyCommand.ReopenLast, "恢复上次关闭的贴图");

        PreviewKeyDown += OnPreviewKeyDown;
        PreviewKeyUp += OnPreviewKeyUp;
        Unloaded += (_, _) => CancelRecording();
    }

    private void AddRow(HotKeyCommand command, string label)
    {
        if (rows.Count > 0)
            Children.Add(new Border { Height = 1, Background = DesktopStyle.Line, Opacity = 0.55 });
        var line = new Grid { Margin = new Thickness(0, 8, 0, 8) };
        line.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star), MaxWidth = 172 });
        var title = DesktopStyle.Label(label, 14, DesktopStyle.Ink);
        title.VerticalAlignment = VerticalAlignment.Center;
        line.Children.Add(title);

        var key = DesktopStyle.Action(string.Empty, $"{command}HotKeyGesture");
        key.ContentTemplate = KeyCaptionTemplate;
        key.HorizontalAlignment = HorizontalAlignment.Stretch;
        key.HorizontalContentAlignment = HorizontalAlignment.Stretch;
        key.MinHeight = 32;
        key.Padding = new Thickness(6, 2, 6, 2);
        key.Margin = new Thickness(4, 0, 0, 0);
        AutomationProperties.SetLabeledBy(key, title);
        key.Click += (_, _) =>
        {
            CancelRecording();
            key.Focus();
            recording = command;
            SetKeyCaption(key, "请按下组合键…");
            SetRowStatus(rows[command], "录制中");
            rows[command].Frame.BorderBrush = DesktopStyle.Focus;
        };
        key.LostKeyboardFocus += (_, _) =>
        {
            if (recording == command)
                CancelRecording();
        };

        var rowStatus = DesktopStyle.Label(string.Empty, 11, DesktopStyle.Muted);
        rowStatus.HorizontalAlignment = HorizontalAlignment.Center;
        AutomationProperties.SetAutomationId(rowStatus, $"{command}HotKeyStatus");
        AutomationProperties.SetLiveSetting(rowStatus, AutomationLiveSetting.Polite);
        var binding = new StackPanel();
        binding.Children.Add(key);
        binding.Children.Add(rowStatus);
        Grid.SetColumn(binding, 1);
        line.Children.Add(binding);

        var detail = DesktopStyle.Label(string.Empty, 12, DesktopStyle.ActionInk);
        detail.Margin = new Thickness(6, 1, 6, 5);
        AutomationProperties.SetAutomationId(detail, $"{command}HotKeyDetail");
        AutomationProperties.SetLiveSetting(detail, AutomationLiveSetting.Polite);
        var content = new StackPanel();
        content.Children.Add(line);
        content.Children.Add(detail);
        var frame = new Border
        {
            Child = content,
            CornerRadius = DesktopStyle.ControlRadius,
            BorderThickness = new Thickness(1)
        };
        Children.Add(frame);
        rows.Add(command, new ShortcutRow(label, key, rowStatus, frame, detail));
        Refresh(command);
    }

    private static DataTemplate CreateKeyCaptionTemplate()
    {
        var caption = new FrameworkElementFactory(typeof(TextBlock));
        caption.SetBinding(TextBlock.TextProperty, new Binding());
        caption.SetValue(TextBlock.TextWrappingProperty, TextWrapping.Wrap);
        caption.SetValue(TextBlock.TextAlignmentProperty, TextAlignment.Center);
        return new DataTemplate { VisualTree = caption };
    }

    public bool Record(HotKeyGesture gesture)
    {
        if (recording is not HotKeyCommand command)
            return false;
        awaitingMainKey = false;
        if (!gesture.IsValid)
        {
            SetRowStatus(rows[command], "无效按键", "请用修饰键加字母或数字，或用 F12 以外的功能键。");
            return true;
        }

        foreach (var (other, configured) in saved)
        {
            if (other != command && configured == gesture)
            {
                CancelRecording();
                SetRowStatus(rows[command], "已分配", $"{gesture} 已分配给「{rows[other].Label}」。");
                return true;
            }
        }

        Apply(new(saved) { [command] = gesture }, command);
        return true;
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (recording is not HotKeyCommand command)
            return;

        Key key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key == Key.Tab)
        {
            CancelRecording();
            return;
        }
        e.Handled = true;
        if (e.IsRepeat)
            return;
        if (IsModifier(key))
        {
            awaitingMainKey = true;
            return;
        }
        awaitingMainKey = false;
        if (key == Key.Escape)
            CancelRecording();
        else if (key == Key.Back && Keyboard.Modifiers == ModifierKeys.None)
            Apply(new(saved) { [command] = null }, command);
        else
            Record(new HotKeyGesture(Keyboard.Modifiers, key));
    }

    private void OnPreviewKeyUp(object sender, KeyEventArgs e)
    {
        if (recording is not HotKeyCommand command || !awaitingMainKey
            || !IsModifier(e.Key == Key.System ? e.SystemKey : e.Key) || Keyboard.Modifiers != ModifierKeys.None)
            return;

        awaitingMainKey = false;
        SetRowStatus(rows[command], "录制中", "未收到组合键，可能已被其他程序占用，请换一组或按 Esc 取消。");
    }

    private static bool IsModifier(Key key) => key is Key.LeftCtrl or Key.RightCtrl or Key.LeftShift
        or Key.RightShift or Key.LeftAlt or Key.RightAlt or Key.LWin or Key.RWin;

    internal void CancelRecording()
    {
        if (recording is not HotKeyCommand command)
            return;
        recording = null;
        awaitingMainKey = false;
        Refresh(command);
    }

    private void Apply(Dictionary<HotKeyCommand, HotKeyGesture?> replacement, HotKeyCommand? edited = null)
    {
        CancelRecording();
        var error = apply(replacement, edited);
        if (error is null)
            saved = replacement;
        foreach (var command in rows.Keys)
            Refresh(command);

        var unavailable = new List<string>();
        foreach (var (command, gesture) in saved)
            if (gesture is HotKeyGesture configured && !isActive(command, configured))
                unavailable.Add(configured.ToString());
        status.Text = unavailable.Count == 0
            ? Instructions
            : $"无法注册：{string.Join("、", unavailable)}。{Instructions}";
        if (error is null)
            return;
        if ((error.Command ?? edited) is HotKeyCommand failed)
            SetRowStatus(rows[failed], error.NativeError == 1409 ? "已被占用" : "无法保存", error.Message);
        else
            status.Text = error.Message;
    }

    internal void Refresh(HotKeyCommand command)
    {
        var row = rows[command];
        var gesture = saved[command];
        SetKeyCaption(row.Gesture, gesture?.ToString() ?? "未设置");
        if (command == HotKeyCommand.CaptureTranslate)
        {
            var visibility = PluginCatalog.Current.Translation.Enabled ? Visibility.Visible : Visibility.Collapsed;
            row.Frame.Visibility = visibility;
            Children[Children.IndexOf(row.Frame) - 1].Visibility = visibility;
        }
        SetRowStatus(row, gesture is HotKeyGesture configured && !isActive(command, configured)
            ? "注册失败" : string.Empty);
    }

    private static void SetKeyCaption(Button key, string caption)
    {
        key.Content = caption;
        bool empty = caption == "未设置";
        key.Background = empty ? Brushes.Transparent : DesktopStyle.Surface;
        key.Foreground = empty ? DesktopStyle.Muted : DesktopStyle.ActionInk;
        key.FontWeight = empty ? FontWeights.Normal : FontWeights.SemiBold;
        AutomationProperties.SetName(key, caption);
    }

    private void SetRowStatus(ShortcutRow row, string message, string? detail = null)
    {
        row.Status.Text = message;
        row.Status.Visibility = message.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        row.Status.Foreground = detail is null ? DesktopStyle.Muted : DesktopStyle.ActionInk;
        row.Detail.Text = detail ?? string.Empty;
        row.Detail.Visibility = detail is null ? Visibility.Collapsed : Visibility.Visible;
        row.Frame.BorderBrush = detail is null ? Brushes.Transparent : DesktopStyle.Focus;
        row.Frame.Background = detail is null ? Brushes.Transparent : DesktopStyle.Caption;
        if (detail is not null)
            _ = Dispatcher.InvokeAsync(() =>
            {
                if (row.Detail.IsVisible && row.Detail.Text == detail)
                    row.Frame.BringIntoView();
            }, DispatcherPriority.Loaded);
    }
}
