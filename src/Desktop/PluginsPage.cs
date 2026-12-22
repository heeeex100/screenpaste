using System;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class PluginsPage : StackPanel
{
    internal Func<string, bool> ConfirmRemoval { get; set; }

    internal PluginsPage(Action openService)
    {
        ConfirmRemoval = message => MessageBox.Show(Window.GetWindow(this), message, "Capin",
            MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel) == MessageBoxResult.OK;
        var catalog = PluginCatalog.Current;
        var heading = new DockPanel();
        var count = DesktopStyle.Label("", 13, DesktopStyle.Accent, true);
        count.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(count, Dock.Right);
        heading.Children.Add(count);
        heading.Children.Add(DesktopStyle.Heading("插件"));
        Children.Add(heading);
        var status = DesktopStyle.Description("");
        status.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var rows = new StackPanel();
        Children.Add(new Border { Background = DesktopStyle.Surface, BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10),
            Padding = new Thickness(18, 0, 18, 0), Margin = new Thickness(0, 14, 0, 0), Child = rows });
        Children.Add(status);
        var options = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch };
        Children.Add(options);
        foreach (var plugin in catalog.All)
        {
            if (rows.Children.Count > 0) rows.Children.Add(new Border { Height = 1, Background = DesktopStyle.Line });
            var row = new DockPanel { Margin = new Thickness(0, 13, 0, 13) };
            var manage = DesktopStyle.Action("", "Manage-" + plugin.Id);
            manage.MinWidth = 64;
            manage.Margin = new Thickness(14, 0, 0, 0);
            manage.VerticalAlignment = VerticalAlignment.Center;
            DockPanel.SetDock(manage, Dock.Right);
            row.Children.Add(manage);
            var toggle = Switch(plugin);
            DockPanel.SetDock(toggle, Dock.Right);
            row.Children.Add(toggle);
            var info = new StackPanel { Margin = new Thickness(0, 0, 12, 0) };
            info.Children.Add(DesktopStyle.Label(plugin.Name, 15, DesktopStyle.Ink, true));
            var hint = DesktopStyle.Description(plugin.Description);
            hint.Margin = new Thickness(0, 3, 0, 0);
            info.Children.Add(hint);
            row.Children.Add(info);
            rows.Children.Add(row);
            void Sync()
            {
                toggle.Visibility = plugin.Installed ? Visibility.Visible : Visibility.Collapsed;
                toggle.IsEnabled = plugin.Available;
                manage.Content = plugin.Installed ? "卸载" : plugin.Package.NeedsRepair ? "修复" : "安装";
                manage.IsEnabled = plugin.Installed || plugin.Requires?.Installed != false;
                AutomationProperties.SetName(manage, $"{manage.Content}{plugin.Name}");
                manage.ToolTip = plugin.Installed ? "删除已安装的插件文件，保留设置" :
                    plugin.Package.HasSource ? "从本机安装包安装" : "选择本地 .capinplugin 文件";
                DesktopStyle.SetActionMode(manage, !plugin.Installed);
                toggle.IsChecked = plugin.Enabled;
                hint.Text = plugin.Package.NeedsRepair ? "文件已损坏或版本不匹配，请修复。" :
                    plugin.Requires is { Installed: false } ? "需先安装图片翻译。" :
                    plugin.Installed && !plugin.Available ? "需先开启图片翻译，已保留你的选择。" : plugin.Description;
                int active = 0;
                foreach (var item in catalog.All) if (item.Enabled) active++;
                int installed = 0;
                foreach (var item in catalog.All) if (item.Installed) installed++;
                count.Text = $"已安装 {installed}   ·   已启用 {active}";
                if (!catalog.Translation.Enabled) options.Content = null;
                else options.Content ??= new ModelTranslationPage(openService);
            }
            Sync();
            row.Loaded += (_, _) => { Sync(); plugin.Changed += Sync; };
            row.Unloaded += (_, _) => plugin.Changed -= Sync;
            manage.Click += (_, _) =>
            {
                status.Visibility = Visibility.Collapsed;
                try
                {
                    if (plugin.Installed)
                    {
                        string consequence = plugin == catalog.Translation
                            ? "会关闭翻译窗口，依赖它的插件将暂停。"
                            : plugin == catalog.Learning ? "会关闭阅读笔记并取消生成。" : "";
                        if (!ConfirmRemoval($"卸载「{plugin.Name}」？\n{consequence}保留偏好和密钥，稍后可重新安装。")) return;
                        plugin.Uninstall();
                    }
                    else if (plugin.Package.HasSource) plugin.Install();
                    else
                    {
                        var picker = new Microsoft.Win32.OpenFileDialog
                        {
                            Title = "安装" + plugin.Name, Filter = "Capin 插件包|*.capinplugin",
                            FileName = plugin.Id + ".capinplugin"
                        };
                        if (picker.ShowDialog(Window.GetWindow(this)) == true) plugin.Install(picker.FileName);
                    }
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException or InvalidOperationException)
                {
                    status.Text = ex is InvalidDataException ? "安装包不匹配或已损坏，请使用当前版本对应的插件包。" :
                        "插件操作失败，请检查目录权限和文件占用。";
                    status.Visibility = Visibility.Visible;
                }
                Sync();
            };
            toggle.Click += (_, _) =>
            {
                bool saved = plugin.SetEnabled(toggle.IsChecked == true);
                Sync();
                status.Text = saved ? "" : "未能保存开关，请检查本地目录权限。";
                status.Visibility = saved ? Visibility.Collapsed : Visibility.Visible;
            };
        }
    }

    private static CheckBox Switch(PluginEntry plugin)
    {
        var enabled = new CheckBox { Content = plugin.Name };
        AutomationProperties.SetAutomationId(enabled, "Enable" + string.Concat(
            System.Array.ConvertAll(plugin.Id.Split('-'), part => char.ToUpperInvariant(part[0]) + part.Substring(1))));
        AutomationProperties.SetName(enabled, "启用" + plugin.Name);
        enabled.HorizontalAlignment = HorizontalAlignment.Right;
        enabled.Cursor = System.Windows.Input.Cursors.Hand;
        enabled.Width = 42;
        enabled.Height = 23;
        enabled.Margin = new Thickness(6, 0, 0, 0);
        var rail = new FrameworkElementFactory(typeof(Border));
        rail.SetValue(Border.CornerRadiusProperty, new CornerRadius(12));
        rail.SetValue(Border.BackgroundProperty, DesktopStyle.Muted);
        var knob = new FrameworkElementFactory(typeof(Border), "Thumb");
        knob.SetValue(WidthProperty, 17d);
        knob.SetValue(HeightProperty, 17d);
        knob.SetValue(MarginProperty, new Thickness(3));
        knob.SetValue(HorizontalAlignmentProperty, HorizontalAlignment.Left);
        knob.SetValue(Border.CornerRadiusProperty, new CornerRadius(9));
        knob.SetValue(Border.BackgroundProperty, DesktopStyle.White);
        rail.AppendChild(knob);
        var template = new ControlTemplate(typeof(CheckBox)) { VisualTree = rail };
        var active = new Trigger { Property = CheckBox.IsCheckedProperty, Value = true };
        active.Setters.Add(new Setter(Border.BackgroundProperty, DesktopStyle.Accent, "Rail"));
        active.Setters.Add(new Setter(HorizontalAlignmentProperty, HorizontalAlignment.Right, "Thumb"));
        rail.Name = "Rail";
        template.Triggers.Add(active);
        enabled.Template = template;
        enabled.IsEnabledChanged += (_, _) => enabled.Opacity = enabled.IsEnabled ? 1 : .38;
        return enabled;
    }
}
