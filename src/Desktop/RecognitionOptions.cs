using System;
using System.IO;
using System.Diagnostics;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Core;
using Dodo.Windows;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class RecognitionOptions : ITextRecognizer
{
    private readonly HttpClient client;
    private readonly Func<VisionProfile> readProfile;
    private readonly Func<string,string> readKey;
    private readonly Func<PixelImage,CancellationToken,Task<string>> readLocal;
    internal VisionSettings Settings {get;} = new();
    private readonly WindowsOcr local=new();
    internal RecognitionOptions(HttpClient client)
    {
        this.client=client;
        readProfile=Settings.Load;
        readKey=Settings.ReadKey;
        readLocal=LocalAsync;
    }
    internal RecognitionOptions(HttpClient client,Func<VisionProfile> readProfile,Func<string,string> readKey,
        Func<PixelImage,CancellationToken,Task<string>> readLocal)
    {
        this.client=client;
        this.readProfile=readProfile;
        this.readKey=readKey;
        this.readLocal=readLocal;
    }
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
    public Task<string> RecognizeAsync(PixelImage image,CancellationToken token)
    {
        var profile=readProfile();
        if(!profile.UseModel) return readLocal(image,token);
        var uri=VisionSettings.ValidateBaseUrl(profile.BaseUrl);
        return new ApiVisionRecognizer(client,uri,profile.Model,readKey(profile.BaseUrl),VisionSettings.EncodePng)
            .RecognizeAsync(image,token);
    }
    private async Task<string> LocalAsync(PixelImage image,CancellationToken token)
    {
        var watch=Stopwatch.StartNew();
        var outcome=DiagnosticOutcome.Failed;
        try {var result=await local.RecognizeAsync(image,Language,token); outcome=DiagnosticOutcome.Success;return result;}
        catch(OperationCanceledException){outcome=DiagnosticOutcome.Cancelled;throw;}
        finally{DiagnosticLog.Record(Guid.NewGuid(),DiagnosticStage.Ocr,watch.ElapsedMilliseconds,0,outcome);}
    }
    internal void Configure(Window owner)
    {
        var profile = Settings.Load();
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
        var form = new StackPanel();
        form.Children.Add(DesktopStyle.Heading("图片识别设置"));
        var mode = new CheckBox
        {
            Content = "使用视觉模型转录",
            IsChecked = profile.UseModel,
            Margin = new Thickness(0, 8, 0, 4)
        };
        form.Children.Add(mode);
        var destination = DesktopStyle.Label("", 13, DesktopStyle.Muted);
        AutomationProperties.SetLiveSetting(destination, AutomationLiveSetting.Polite);
        form.Children.Add(destination);

        var lang = new ComboBox { ItemsSource = new[] { "自动", "中文", "英文", "日文", "韩文" } };
        OcrLanguage[] choices = [OcrLanguage.Automatic, OcrLanguage.Chinese, OcrLanguage.English,
            OcrLanguage.Japanese, OcrLanguage.Korean];
        lang.SelectedIndex = Math.Max(0, Array.IndexOf(choices, Language));
        AddField(lang, "本地 OCR 语言", "VisionLocalLanguage");
        var url = new TextBox { Text = string.IsNullOrEmpty(profile.BaseUrl) ? "https://api.openai.com/v1" : profile.BaseUrl };
        AddField(url, "识别服务 Base URL", "VisionServiceUrl");
        var model = new TextBox { Text = profile.Model };
        AddField(model, "视觉模型", "VisionModel");
        var key = new PasswordBox();
        AddField(key, "识别专用 API 密钥", "VisionApiKey");
        var keyHint = DesktopStyle.Label("留空可保留当前地址的已保存密钥。", 12, DesktopStyle.Muted);
        keyHint.Margin = new Thickness(0, 4, 0, 0);
        form.Children.Add(keyHint);

        var status = DesktopStyle.Label("", 13, DesktopStyle.Ink);
        status.Margin = new Thickness(0, 8, 0, 0);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        form.Children.Add(status);
        var commands = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 12, 0, 0)
        };
        var cancel = DesktopStyle.Action("取消", "CancelVision");
        cancel.IsCancel = true;
        var save = DesktopStyle.Action("保存", "SaveVision", primary: true);
        save.IsDefault = true;
        save.Margin = new Thickness(8, 0, 0, 0);
        commands.Children.Add(cancel);
        commands.Children.Add(save);
        DockPanel.SetDock(commands, Dock.Bottom);
        var panel = new DockPanel();
        panel.Children.Add(commands);
        panel.Children.Add(new ScrollViewer { Content = form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        var card = DesktopStyle.Card(panel);
        card.Margin = new Thickness(16);
        dialog.Content = card;

        mode.Checked += (_, _) => UpdateDestination();
        mode.Unchecked += (_, _) => UpdateDestination();
        url.TextChanged += (_, _) => { key.Clear(); UpdateDestination(); };
        save.Click += (_, _) =>
        {
            try
            {
                Settings.Save(new VisionProfile(mode.IsChecked == true, url.Text.Trim(), model.Text.Trim()), key.Password);
                SaveLanguage(choices[lang.SelectedIndex]);
                dialog.DialogResult = true;
            }
            catch (Exception e)
            {
                status.Text = e is InvalidOperationException or ArgumentException
                    ? e.Message : "保存失败，请检查服务地址与模型。";
            }
        };
        dialog.Closed += (_, _) => key.Clear();
        UpdateDestination();
        dialog.ShowDialog();

        void AddField(Control control, string title, string id)
        {
            var label = DesktopStyle.Label(title, 13, DesktopStyle.Ink, emphasized: true);
            label.Margin = new Thickness(0, 12, 0, 4);
            form.Children.Add(label);
            DesktopStyle.Field(control);
            AutomationProperties.SetName(control, title);
            AutomationProperties.SetAutomationId(control, id);
            form.Children.Add(control);
        }

        void UpdateDestination()
        {
            if (mode.IsChecked != true)
            {
                destination.Text = "图片在本机识别。";
                return;
            }
            try
            {
                var address = VisionSettings.ValidateBaseUrl(url.Text);
                destination.Text = $"选区图片将发送至 {address.GetLeftPart(UriPartial.Authority)}。";
            }
            catch (InvalidOperationException)
            {
                destination.Text = "视觉识别需要有效的服务地址才能发送图片。";
            }
        }
    }
}
