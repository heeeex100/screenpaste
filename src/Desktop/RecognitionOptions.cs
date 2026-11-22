using System;
using System.IO;
using System.Diagnostics;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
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
        var profile=Settings.Load();
        var dialog=new Window {Title="图片识别设置", Owner=owner, Width=430, SizeToContent=SizeToContent.Height,
            WindowStartupLocation=WindowStartupLocation.CenterOwner, MaxHeight=SystemParameters.WorkArea.Height };
        var panel=new StackPanel {Margin=new Thickness(18)};
        dialog.Content=new ScrollViewer { Content=panel, VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        var mode=new CheckBox { Content="使用大模型转录（将选区图片发送到下列服务）", IsChecked=profile.UseModel };
        panel.Children.Add(mode);
        void Label(string s) => panel.Children.Add(DesktopStyle.Label(s,13,DesktopStyle.Ink,true));
        Label("本地 OCR 语言");
        var lang=new ComboBox {ItemsSource=new[]{"自动","中文","英文","日文","韩文"}};
        OcrLanguage[] choices=[OcrLanguage.Automatic,OcrLanguage.Chinese,OcrLanguage.English,OcrLanguage.Japanese,OcrLanguage.Korean];
        lang.SelectedIndex=Math.Max(0,Array.IndexOf(choices,Language)); panel.Children.Add(lang);
        Label("识别服务 Base URL"); var url=new TextBox {Text=string.IsNullOrEmpty(profile.BaseUrl)?"https://api.openai.com/v1":profile.BaseUrl}; panel.Children.Add(url);
        Label("视觉模型");var model=new TextBox {Text=profile.Model};panel.Children.Add(model);
        Label("识别专用 API Key（留空保留此地址的凭据）");var key=new PasswordBox();panel.Children.Add(key);
        url.TextChanged+=(_,_)=>key.Clear();
        var status=DesktopStyle.Label("",13,DesktopStyle.Muted);panel.Children.Add(status);
        var actions=new WrapPanel();panel.Children.Add(actions);
        Workbench.Add(actions,"保存","SaveVision",()=>{
            try {Settings.Save(new VisionProfile(mode.IsChecked==true,url.Text.Trim(),model.Text.Trim()),key.Password);
                SaveLanguage(choices[lang.SelectedIndex]);dialog.DialogResult=true;}
            catch(Exception e){status.Text=e is InvalidOperationException or ArgumentException ? e.Message : "保存失败，请检查服务地址与模型。";}
        });
        dialog.ShowDialog();
    }
}
