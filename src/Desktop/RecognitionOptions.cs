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
    private readonly string path;
    public RecognitionOptions() : this(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DodoScreenTranslate","ocr-language.txt")) { }
    internal RecognitionOptions(string languageFile) => path = languageFile;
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
        var card = DesktopStyle.Card(BuildSettingsForm());
        card.Margin = new Thickness(16);
        dialog.Content = card;
        dialog.ShowDialog();
    }

    internal FrameworkElement BuildSettingsForm()
    {
        var form = new StackPanel();
        var lang = new ComboBox { ItemsSource = new[] { "自动", "中文", "英文", "日文", "韩文" } };
        OcrLanguage[] choices = [OcrLanguage.Automatic, OcrLanguage.Chinese, OcrLanguage.English,
            OcrLanguage.Japanese, OcrLanguage.Korean];
        var hint = DesktopStyle.Description("文字仅在本机识别。多种语言混排时，建议选择「自动」。");
        form.Children.Add(DesktopStyle.Preference("OCR 语言", hint, lang, "VisionLocalLanguage"));
        var status = DesktopStyle.Label("", 13, DesktopStyle.Ink);
        status.Visibility = Visibility.Collapsed;
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(status, "VisionSettingsStatus");
        form.Children.Add(status);
        int saved = -1;
        try { saved = Math.Max(0, Array.IndexOf(choices, Language)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            status.Text = "无法读取 OCR 语言。";
            status.Visibility = Visibility.Visible;
        }
        lang.SelectedIndex = saved;
        lang.SelectionChanged += (_, _) =>
        {
            int index = lang.SelectedIndex;
            if (index < 0 || index == saved) return;
            try
            {
                SaveLanguage(choices[index]);
                saved = index;
                status.Visibility = Visibility.Collapsed;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                lang.SelectedIndex = saved;
                status.Text = "无法保存 OCR 语言，已撤销更改。";
                status.Visibility = Visibility.Visible;
            }
        };
        return form;
    }
}
