using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;

namespace Dodo.Desktop;

internal sealed class HotKeySettingsWindow : Window
{
    private readonly Dictionary<HotKeyCommand, HotKeyGesture?> draft;
    private readonly Dictionary<HotKeyCommand, Button> recordButtons = new();
    private readonly TextBlock status = DesktopStyle.Label(string.Empty, 13, DesktopStyle.Muted);
    private HotKeyCommand? recording;

    public HotKeySettingsWindow(
        Dictionary<HotKeyCommand, HotKeyGesture?> settings,
        string? notice,
        Func<Dictionary<HotKeyCommand, HotKeyGesture?>, string?> apply)
    {
        draft = new(settings);
        Title = "全局快捷键";
        DesktopStyle.Dialog(this);
        var workArea = SystemParameters.WorkArea;
        Width = Math.Min(480, workArea.Width);
        MaxHeight = Math.Max(240, workArea.Height - 36);
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        var layout = new StackPanel();
        layout.Children.Add(DesktopStyle.Heading("全局快捷键"));
        var description = DesktopStyle.Label("点击按键，再按下要录制的组合键。", 13, DesktopStyle.Muted);
        description.Margin = new Thickness(0, 0, 0, 12);
        layout.Children.Add(description);
        AddRow(layout, HotKeyCommand.CaptureTranslate, "框选翻译");
        AddRow(layout, HotKeyCommand.TranslateClipboard, "翻译剪贴板");
        AddRow(layout, HotKeyCommand.CaptureImage, "截图并复制（可设 F1）");
        AddRow(layout, HotKeyCommand.PinClipboard, "钉住剪贴板图片（可设 F3）");
        layout.Children.Add(status);
        status.Text = notice ?? string.Empty;
        status.MinHeight = 40;
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);

        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 12, 0, 0)
        };
        var cancel = DesktopStyle.Action("取消", "CancelHotKeySettingsButton");
        cancel.IsCancel = true;
        var save = DesktopStyle.Action("保存", "SaveHotKeySettingsButton", primary: true);
        save.IsDefault = true;
        save.Margin = new Thickness(8, 0, 0, 0);
        save.Click += (_, _) =>
        {
            if (recording is not null)
            {
                status.Text = "请按下快捷键，或按 Esc 停止录制。";
                return;
            }
            string? error = apply(draft);
            if (error is null) DialogResult = true;
            else status.Text = error;
        };
        actions.Children.Add(cancel);
        actions.Children.Add(save);
        DockPanel.SetDock(actions, Dock.Bottom);
        var panel = new DockPanel();
        panel.Children.Add(actions);
        panel.Children.Add(new ScrollViewer { Content = layout, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        var card = DesktopStyle.Card(panel);
        card.Margin = new Thickness(16);
        Content = card;
        PreviewKeyDown += OnPreviewKeyDown;
    }

    private void AddRow(StackPanel layout, HotKeyCommand command, string label)
    {
        var row = new DockPanel { Margin = new Thickness(0, 0, 0, 8), LastChildFill = true };
        var clear = DesktopStyle.Action("禁用", $"Disable{command}HotKeyButton");
        clear.Margin = new Thickness(8, 0, 0, 0);
        AutomationProperties.SetName(clear, $"禁用{label}快捷键");
        clear.Click += (_, _) =>
        {
            StopRecording();
            draft[command] = null;
            Refresh(command);
        };
        DockPanel.SetDock(clear, Dock.Right);
        row.Children.Add(clear);
        var key = DesktopStyle.Action("未设置", $"Record{command}HotKeyButton");
        key.MinWidth = 128;
        key.Margin = new Thickness(8, 0, 0, 0);
        AutomationProperties.SetHelpText(key, $"录制{label}快捷键");
        key.Click += (_, _) =>
        {
            StopRecording();
            recording = command;
            key.Content = "请按快捷键…";
            status.Text = $"正在录制「{label}」。按 Esc 结束录制。";
        };
        DockPanel.SetDock(key, Dock.Right);
        row.Children.Add(key);
        var caption = DesktopStyle.Label(label, 13, DesktopStyle.Ink, emphasized: true);
        caption.VerticalAlignment = VerticalAlignment.Center;
        row.Children.Add(caption);
        layout.Children.Add(row);
        recordButtons.Add(command, key);
        Refresh(command);
    }

    public void Record(HotKeyGesture gesture)
    {
        if (recording is not HotKeyCommand command)
            return;
        if (!gesture.IsValid)
        {
            status.Text = "请选择修饰键加字母或数字，或单独使用功能键（F12 由系统保留）。";
            return;
        }
        draft[command] = gesture;
        StopRecording();
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (recording is null)
            return;
        e.Handled = true;
        Key key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key == Key.Escape)
        {
            StopRecording();
            return;
        }
        if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftShift or Key.RightShift
            or Key.LeftAlt or Key.RightAlt or Key.LWin or Key.RWin || e.IsRepeat)
            return;
        Record(new HotKeyGesture(Keyboard.Modifiers, key));
    }

    private void StopRecording()
    {
        if (recording is HotKeyCommand command)
            Refresh(command);
        recording = null;
        status.Text = string.Empty;
    }

    private void Refresh(HotKeyCommand command) =>
        recordButtons[command].Content = draft[command]?.ToString() ?? "未设置";
}
