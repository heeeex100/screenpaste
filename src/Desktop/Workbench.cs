using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using Dodo.Core;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class Workbench : ScrollViewer
{
    private readonly ITextRecognizer recognizer;
    private readonly ITranslator translator;
    private readonly Func<string,string,CancellationToken,Task<LearningNotes>>? generateNotes;
    private readonly TextBox source = Editor("WorkbenchSource", false);
    private readonly TextBox target = Editor("WorkbenchTranslation", true);
    private readonly TextBlock status = DesktopStyle.Label("输入原文，或从桌面和剪贴板获取文字。", 13, DesktopStyle.Muted);
    private readonly TextBlock notes = DesktopStyle.Label("", 14, DesktopStyle.Ink);
    private readonly CheckBox automatic = new() { Content = "用翻译服务生成笔记（发送原文和译文）", IsChecked = true };
    private CancellationTokenSource? active;
    private Func<string,string,CancellationToken,Task<LearningNotes>>? boundNotes;
    private bool assigning;
    internal event Action<string>? TranslationChanged;

    internal Workbench(ITextRecognizer recognizer, ITranslator translator,
        Func<string,string,CancellationToken,Task<LearningNotes>>? generateNotes,
        Action reselect, Action<string> pin)
    {
        this.recognizer = recognizer;
        this.translator = translator;
        this.generateNotes = generateNotes;
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
        var form = new StackPanel { Margin = new Thickness(16) };
        Content = form;
        var scale=new Slider {Minimum=0.8,Maximum=1.5,Value=1,Width=100,TickFrequency=.1,
            IsSnapToTickEnabled=true,VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetName(scale,"阅读缩放");
        scale.ValueChanged+=(_,_)=>form.LayoutTransform=new System.Windows.Media.ScaleTransform(scale.Value,scale.Value);
        var zoom=new StackPanel {Orientation=Orientation.Horizontal, HorizontalAlignment=HorizontalAlignment.Right};
        zoom.Children.Add(DesktopStyle.Label("阅读缩放",12,DesktopStyle.Muted)); zoom.Children.Add(scale); form.Children.Add(zoom);
        form.Children.Add(DesktopStyle.Label("识别原文", 17, DesktopStyle.Ink, true));
        form.Children.Add(source);
        var actions = new WrapPanel();
        form.Children.Add(actions);
        Add(actions,"翻译原文","SubmitSource",async () => await SubmitAsync(source.Text));
        Add(actions,"取消","CancelWorkbench",Cancel);
        Add(actions,"取消并重选","ReselectWorkbench",reselect);
        Add(actions,"复制原文","CopyWorkbenchSource",() => Copy(source.Text));
        form.Children.Add(status);
        form.Children.Add(DesktopStyle.Label("译文", 17, DesktopStyle.Ink, true));
        form.Children.Add(target);
        var outputs = new WrapPanel();
        form.Children.Add(outputs);
        Add(outputs,"复制译文","CopyWorkbenchResult",() => Copy(target.Text));
        Add(outputs,"悬浮译窗","FloatWorkbenchResult",ShowFloat);
        Add(outputs,"钉住译文","PinWorkbenchResult",() => { if(target.Text.Length > 0) pin(target.Text); });
        Add(outputs,"生成 / 重试笔记","GenerateNotes",async () => await NotesOnlyAsync());
        form.Children.Add(automatic);
        form.Children.Add(notes);
        source.TextChanged += (_,_) => { if (!assigning) { Cancel(); ResetResult(); status.Text="原文已编辑。"; } };
        source.PreviewKeyDown += async (_,e) => {
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            { e.Handled = true; if (!e.IsRepeat) await SubmitAsync(source.Text); }
        };
    }

    internal static void Add(Panel panel,string title,string id,Action action)
    {
        var button = DesktopStyle.Action(title,id);
        button.Margin = new Thickness(0,3,5,4);
        button.Click += (_,_) => action();
        panel.Children.Add(button);
    }
    private static TextBox Editor(string id,bool readOnly)
    {
        var box = new TextBox { AcceptsReturn=true, IsReadOnly=readOnly, TextWrapping=TextWrapping.Wrap,
            MinHeight=68, MaxHeight=220, Padding=new Thickness(8), VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        AutomationProperties.SetAutomationId(box,id);
        return box;
    }

    internal void Message(string message) => status.Text=message;
    internal void OpenDraft(string text) { Cancel(); ResetResult(); SetSource(text); status.Text="可编辑后翻译。"; }
    internal void Cancel() { var old=active; active=null; old?.Cancel(); status.Text="已取消。"; }
    private void ResetResult() {target.Clear(); notes.Text=""; boundNotes=null; TranslationChanged?.Invoke("");}
    private void SetSource(string value) { assigning=true; try {source.Text=value;} finally {assigning=false;} }
    private void Copy(string value)
    {
        if (string.IsNullOrEmpty(value)) return;
        try { Clipboard.SetText(value); status.Text="已复制。"; }
        catch (System.Runtime.InteropServices.ExternalException) { status.Text="剪贴板被占用，请重新复制。"; }
    }

    internal async Task SubmitAsync(string text,PixelImage? image=null,bool recognizeOnly=false)
    {
        Cancel(); ResetResult(); SetSource(text);
        using var request = new CancellationTokenSource();
        active=request;
        try
        {
            if (image is not null)
            {
                status.Text="正在识别…";
                text=await recognizer.RecognizeAsync(image,request.Token);
                request.Token.ThrowIfCancellationRequested();
                SetSource(text);
            }
            if (string.IsNullOrWhiteSpace(text)) {status.Text="没有可处理的文字。";return;}
            if (recognizeOnly) { Copy(text); return; }
            status.Text="正在翻译…";
            ITranslator current=translator;
            boundNotes=generateNotes;
            if(translator is ConfiguredTranslator configured) {
                var job=configured.Bind(Guid.NewGuid());
                current=job.Translation;
                boundNotes=job.Notes.GenerateAsync;
            }
            var result=await current.TranslateAsync(text,request.Token);
            request.Token.ThrowIfCancellationRequested();
            target.Text=result; TranslationChanged?.Invoke(result); status.Text="翻译完成。";
            if (automatic.IsChecked == true) await NotesAsync(text,result,request);
        }
        catch(OperationCanceledException) when(request.IsCancellationRequested) {}
        catch(Exception e) { if(active == request) status.Text=Error(e); }
        finally {if(active==request) active=null;}
    }

    private async Task NotesOnlyAsync()
    {
        if (target.Text.Length==0) return;
        Cancel();
        using var request=new CancellationTokenSource(); active=request;
        try {await NotesAsync(source.Text,target.Text,request);}
        finally {if(active==request) active=null;}
    }
    private async Task NotesAsync(string original,string translation,CancellationTokenSource request)
    {
        var generate=boundNotes;
        if(generate is null) return;
        status.Text="译文已就绪，正在生成笔记…";
        try
        {
            var data=await generate(original,translation,request.Token);
            request.Token.ThrowIfCancellationRequested();
            notes.Text=$"句意\n{data.Meaning}\n\n表达要点\n{data.Expressions}\n\n重点词汇\n{data.Vocabulary}";
            status.Text="学习笔记已就绪。";
        }
        catch(Exception e) {if(active==request) status.Text="笔记生成失败，可重试。"+Error(e);}
    }
    private static string Error(Exception error) => error is InvalidOperationException or TimeoutException
        ? error.Message : "操作失败，请检查设置后重试。";

    private Window? floating;
    private void ShowFloat()
    {
        if(floating is not null) { floating.Activate(); return; }
        var view=Editor("FloatingTranslation",true);
        view.Text=target.Text; view.MaxHeight=double.PositiveInfinity;
        floating=new Window { Title="多多翻译 · 悬浮译文", Width=380, Height=190, Topmost=true,
            Owner=Window.GetWindow(this), Content=view };
        void Update(string value) => view.Text=value;
        TranslationChanged+=Update;
        floating.Closed+=(_,_)=>{TranslationChanged-=Update;floating=null;};
        floating.Show();
    }
}
