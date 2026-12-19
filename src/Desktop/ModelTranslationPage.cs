using System;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class ModelTranslationPage : StackPanel
{
    private static readonly string FileName = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData), "DodoScreenTranslate", "translation-style.txt");

    internal static TranslationStyle Current { get; private set; } = LoadStyle();

    private static TranslationStyle LoadStyle()
    {
        try
        {
            if (Enum.TryParse<TranslationStyle>(File.ReadAllText(FileName), out var style) &&
                Enum.IsDefined(style)) return style;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
        return TranslationStyle.Natural;
    }

    internal ModelTranslationPage(Action openService)
    {
        var status = DesktopStyle.Description("");
        void Divider() => Children.Add(new Border { Height = 1, Background = DesktopStyle.Line,
            Margin = new Thickness(0, 14, 0, 12) });
        Divider();
        Children.Add(DesktopStyle.Label("翻译风格", 15, DesktopStyle.Ink, true));
        var options = new System.Windows.Controls.Primitives.UniformGrid
        {
            Rows = 1, Margin = new Thickness(0, 12, 0, 12)
        };
        Children.Add(options);
        var sample = new StackPanel();
        var caption = DesktopStyle.Label("本地示例   ·   不调用模型", 12, DesktopStyle.Muted);
        sample.Children.Add(caption);
        var input = DesktopStyle.Label("You're all set. Hit Apply to save your changes.", 15, DesktopStyle.Ink);
        input.Margin = new Thickness(0, 10, 0, 6);
        sample.Children.Add(input);
        var output = DesktopStyle.Label("", 16, DesktopStyle.Accent, true);
        AutomationProperties.SetAutomationId(output, "TranslationStyleExample");
        sample.Children.Add(output);
        Children.Add(new Border { BorderBrush = DesktopStyle.Line, BorderThickness = new Thickness(1),
            Background = DesktopStyle.Surface, CornerRadius = new CornerRadius(8),
            Padding = new Thickness(17, 10, 17, 10), Child = sample });
        var styles = new[]
        {
            (TranslationStyle.Natural, "自然流畅", "一切就绪。点击“应用”即可保存更改。"),
            (TranslationStyle.Faithful, "忠实原文", "你已准备就绪。按下“应用”以保存所做的更改。"),
            (TranslationStyle.Software, "软件界面", "设置完成。点击 Apply（应用）保存更改。")
        };
        void ShowStyle()
        {
            for (int i = 0; i < styles.Length; i++)
            {
                bool selected = styles[i].Item1 == Current;
                var button = (Button)options.Children[i];
                DesktopStyle.SetActionMode(button,selected);
                AutomationProperties.SetItemStatus(button,selected ? "已选" : "");
                if(selected) output.Text = styles[i].Item3;
            }
        }
        foreach (var (style, label, _) in styles)
        {
            var button = DesktopStyle.Action(label, "Style" + style);
            if(options.Children.Count != 0) button.Margin = new Thickness(8,0,0,0);
            button.Click += (_,_) =>
            {
                if(Current == style)return;
                try
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(FileName)!);
                    File.WriteAllText(FileName,style.ToString());
                    Current = style;
                    ShowStyle();
                    status.Visibility = Visibility.Collapsed;
                }
                catch(Exception ex) when(ex is IOException or UnauthorizedAccessException)
                { status.Text = "保存失败，请检查目录权限。"; status.Visibility = Visibility.Visible; }
            };
            options.Children.Add(button);
        }
        ShowStyle();
        Divider();
        var services = new DockPanel();
        var go = DesktopStyle.Action("配置模型服务  →", "OpenModelService");
        DockPanel.SetDock(go, Dock.Right);
        services.Children.Add(go);
        services.Children.Add(DesktopStyle.Description("在模型服务中设置支持图片的模型、目标语言和密钥。"));
        go.Click += (_,_) => openService();
        Children.Add(services);
        Children.Add(status);
        status.Visibility = Visibility.Collapsed;
    }
}
