using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace Dodo.Desktop;

internal sealed class CloseConfirmationWindow : Window
{
    internal bool ExitRequested { get; private set; }

    internal CloseConfirmationWindow(Window owner)
    {
        Title = "关闭 Capin";
        Owner = owner;
        Width = Math.Min(400, SystemParameters.WorkArea.Width);
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        AutomationProperties.SetAutomationId(this, "CloseConfirmationWindow");
        DesktopStyle.Dialog(this);

        var minimize = DesktopStyle.Action("最小化到任务栏", "CloseMinimizeToTaskbar");
        var exit = DesktopStyle.Action("退出", "CloseExit");
        var cancel = DesktopStyle.Action("取消", "CloseCancel", primary: true);
        exit.Margin = new Thickness(8, 0, 0, 0);
        cancel.Margin = new Thickness(8, 0, 0, 0);
        cancel.IsCancel = true;
        cancel.IsDefault = true;
        Loaded += (_, _) => cancel.Focus();

        minimize.Click += (_, _) => DialogResult = true;
        exit.Click += (_, _) =>
        {
            ExitRequested = true;
            DialogResult = true;
        };

        var commands = new WrapPanel
        {
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 16, 0, 0)
        };
        commands.Children.Add(minimize);
        commands.Children.Add(exit);
        commands.Children.Add(cancel);

        var panel = new StackPanel { Margin = new Thickness(20) };
        panel.Children.Add(DesktopStyle.Heading("要退出 Capin 吗？"));
        var prompt = DesktopStyle.Description("最小化后仍可使用快捷键。退出将关闭所有贴图，并清空最近关闭的记录。");
        prompt.TextWrapping = TextWrapping.Wrap;
        panel.Children.Add(prompt);
        panel.Children.Add(commands);
        Content = panel;
    }
}
