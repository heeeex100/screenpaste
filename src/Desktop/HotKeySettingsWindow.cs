using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace Dodo.Desktop;

internal sealed class HotKeySettingsWindow : Window
{
    private readonly Dictionary<HotKeyCommand, HotKeyGesture?> draft;
    private readonly Dictionary<HotKeyCommand, Button> recordButtons = new();
    private readonly TextBlock status = new() { TextWrapping = TextWrapping.Wrap, MinHeight = 44 };
    private HotKeyCommand? recording;

    public HotKeySettingsWindow(
        Dictionary<HotKeyCommand, HotKeyGesture?> settings,
        string? notice,
        Func<Dictionary<HotKeyCommand, HotKeyGesture?>, string?> apply)
    {
        draft = new(settings);
        Title = "全局快捷键";
        Width = 480;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        var layout = new StackPanel { Margin = new Thickness(22) };
        layout.Children.Add(new TextBlock
        {
            Text = "点击一项的快捷键按钮，再按下组合键。可用修饰键加字母或数字，也可用功能键。",
            TextWrapping = TextWrapping.Wrap,
            Margin = new Thickness(0, 0, 0, 12)
        });
        AddRow(layout, HotKeyCommand.CaptureTranslate, "框选翻译");
        AddRow(layout, HotKeyCommand.TranslateClipboard, "翻译剪贴板");
        AddRow(layout, HotKeyCommand.CaptureImage, "截图并复制（可设 F1）");
        AddRow(layout, HotKeyCommand.PinClipboard, "钉住剪贴板图片（可设 F3）");
        layout.Children.Add(status);
        status.Text = notice ?? string.Empty;

        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        var cancel = new Button { Content = "取消", IsCancel = true, MinWidth = 72 };
        var save = new Button { Content = "保存", MinWidth = 72, Margin = new Thickness(8, 0, 0, 0) };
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
        layout.Children.Add(actions);
        Content = layout;
        PreviewKeyDown += OnPreviewKeyDown;
    }

    private void AddRow(StackPanel layout, HotKeyCommand command, string label)
    {
        var row = new DockPanel { Margin = new Thickness(0, 0, 0, 9), LastChildFill = true };
        var clear = new Button { Content = "禁用", MinWidth = 54, Margin = new Thickness(6, 0, 0, 0) };
        clear.Click += (_, _) =>
        {
            StopRecording();
            draft[command] = null;
            Refresh(command);
        };
        DockPanel.SetDock(clear, Dock.Right);
        row.Children.Add(clear);
        var key = new Button { MinWidth = 136 };
        key.Click += (_, _) =>
        {
            StopRecording();
            recording = command;
            key.Content = "请按快捷键…";
            status.Text = $"正在录制「{label}」。按 Esc 结束录制。";
        };
        DockPanel.SetDock(key, Dock.Right);
        row.Children.Add(key);
        row.Children.Add(new TextBlock { Text = label, VerticalAlignment = VerticalAlignment.Center });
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
