using System;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Core;
using Dodo.Windows;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class RecognitionOptions : ITextLayoutRecognizer
{
    private readonly WindowsOcr local=new();
    private readonly string path=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DodoScreenTranslate","ocr-language.txt");
    internal OcrLanguage Language => File.Exists(path) && Enum.TryParse<OcrLanguage>(File.ReadAllText(path),out var value)
        ? value : OcrLanguage.Automatic;
    internal void SaveLanguage(OcrLanguage lang)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp=path+"."+Guid.NewGuid().ToString("N")+".tmp";
        try {File.WriteAllText(temp,lang.ToString()); File.Move(temp,path,true);} finally {File.Delete(temp);}
    }
    public Task<string> RecognizeAsync(PixelImage image,CancellationToken token) =>
        RecordRecognitionAsync(() => local.RecognizeAsync(image, Language, token));

    public Task<RecognizedTextLayout> RecognizeLayoutAsync(PixelImage image, CancellationToken token) =>
        RecordRecognitionAsync(() => local.RecognizeLayoutAsync(image, Language, token));

    private static async Task<T> RecordRecognitionAsync<T>(Func<Task<T>> recognize)
    {
        var watch = Stopwatch.StartNew();
        var outcome = DiagnosticOutcome.Failed;
        try
        {
            var result = await recognize();
            outcome = DiagnosticOutcome.Success;
            return result;
        }
        catch (OperationCanceledException)
        {
            outcome = DiagnosticOutcome.Cancelled;
            throw;
        }
        finally
        {
            DiagnosticLog.Record(Guid.NewGuid(), DiagnosticStage.Ocr, watch.ElapsedMilliseconds, 0, outcome);
        }
    }
    internal void Configure(Window owner)
    {
        var workArea = SystemParameters.WorkArea;
        var dialog = new Window
        {
            Title = "图片识别设置",
            Owner = owner,
            Width = Math.Min(480, workArea.Width),
            MaxHeight = Math.Max(240, workArea.Height - 36),
            SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize,
            ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner
        };
        DesktopStyle.Dialog(dialog);
        var card = DesktopStyle.Card(BuildSettingsForm(dialog));
        card.Margin = new Thickness(16);
        dialog.Content = card;
        dialog.ShowDialog();
    }

    internal FrameworkElement BuildSettingsForm(Window? dialog = null)
    {
        var form = new StackPanel();
        form.Children.Add(DesktopStyle.Heading("OCR 语言"));
        form.Children.Add(DesktopStyle.Description("文字识别在本机完成。混合语言的截图建议选用「自动」。"));

        var lang = new ComboBox { ItemsSource = new[] { "自动", "中文", "英文", "日文", "韩文" } };
        OcrLanguage[] choices = [OcrLanguage.Automatic, OcrLanguage.Chinese, OcrLanguage.English,
            OcrLanguage.Japanese, OcrLanguage.Korean];
        AddField(lang, "本地 OCR 语言", "VisionLocalLanguage");

        var status = DesktopStyle.Label("", 13, DesktopStyle.Ink);
        status.Margin = new Thickness(0, 8, 0, 0);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(status, "VisionSettingsStatus");
        form.Children.Add(status);
        LoadLanguage();
        var commands = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 12, 0, 0)
        };
        var cancel = DesktopStyle.Action("取消", "CancelVision");
        cancel.IsCancel = dialog is not null;
        if (dialog is null) cancel.Click += (_, _) => LoadLanguage();
        var save = DesktopStyle.Action("保存", "SaveVision", primary: true);
        save.IsDefault = true;
        save.Margin = new Thickness(8, 0, 0, 0);
        commands.Children.Add(cancel);
        commands.Children.Add(save);
        var divider = new Border { BorderThickness = new Thickness(0, 1, 0, 0), BorderBrush = DesktopStyle.Line,
            Margin = new Thickness(0, 16, 4, 0), Child = commands };
        DockPanel.SetDock(divider, Dock.Bottom);
        var panel = new DockPanel();
        panel.Children.Add(divider);
        panel.Children.Add(dialog is null ? form : new ScrollViewer
        {
            Content = form,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto
        });

        save.Click += (_, _) =>
        {
            try
            {
                if (lang.SelectedIndex < 0) return;
                SaveLanguage(choices[lang.SelectedIndex]);
                if (dialog is null) status.Text = "已保存。";
                else dialog.DialogResult = true;
            }
            catch (Exception)
            {
                status.Text = "无法保存 OCR 语言，请重试。";
            }
        };
        return panel;

        void LoadLanguage()
        {
            lang.SelectedIndex = -1;
            try
            {
                lang.SelectedIndex = Math.Max(0, Array.IndexOf(choices, Language));
                status.Text = string.Empty;
            }
            catch (Exception)
            {
                status.Text = "无法读取 OCR 语言。";
            }
        }

        void AddField(Control control, string title, string id)
        {
            var label = DesktopStyle.Label(title, 14, DesktopStyle.Ink);
            label.Width = 96;
            label.VerticalAlignment = VerticalAlignment.Center;
            var row = new DockPanel { Margin = new Thickness(0, 13, 4, 0) };
            row.Children.Add(label);
            form.Children.Add(row);
            DesktopStyle.Field(control);
            AutomationProperties.SetName(control, title);
            AutomationProperties.SetAutomationId(control, id);
            row.Children.Add(control);
        }

    }
}
