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
        var form = new StackPanel { Margin = new Thickness(20, 12, 20, 20) };
        Content = form;
        var scale = new Slider { Minimum = 0.8, Maximum = 1.5, Value = 1, Width = 100, TickFrequency = .1,
            IsSnapToTickEnabled = true, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(scale, "阅读缩放");
        scale.ValueChanged += (_, _) =>
        {
            source.FontSize = target.FontSize = 15 * scale.Value;
            notes.FontSize = 14 * scale.Value;
        };
        var zoom = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 0, 0, 8) };
        var zoomLabel = DesktopStyle.Label("阅读缩放", 12, DesktopStyle.Muted);
        zoomLabel.Margin = new Thickness(0, 0, 8, 0);
        zoomLabel.VerticalAlignment = VerticalAlignment.Center;
        zoom.Children.Add(zoomLabel);
        zoom.Children.Add(scale);
        form.Children.Add(zoom);

        var input = new StackPanel();
        input.Children.Add(FieldHeading("原文"));
        input.Children.Add(source);
        var actions = new WrapPanel { Margin = new Thickness(0, 8, 0, 0) };
        input.Children.Add(actions);
        Add(actions,"翻译原文","SubmitSource",async () => await SubmitAsync(source.Text), primary: true);
        Add(actions,"复制原文","CopyWorkbenchSource",() => Copy(source.Text));
        Add(actions,"取消并重选","ReselectWorkbench",reselect, quiet: true);
        Add(actions,"取消","CancelWorkbench",Cancel, quiet: true);
        status.Margin = new Thickness(0, 8, 0, 0);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        input.Children.Add(status);

        var output = new StackPanel();
        output.Children.Add(FieldHeading("译文"));
        output.Children.Add(target);
        var outputs = new WrapPanel { Margin = new Thickness(0, 8, 0, 0) };
        output.Children.Add(outputs);
        Add(outputs,"复制译文","CopyWorkbenchResult",() => Copy(target.Text));
        Add(outputs,"悬浮译窗","FloatWorkbenchResult",ShowFloat);
        Add(outputs,"钉住译文","PinWorkbenchResult",() => { if(target.Text.Length > 0) pin(target.Text); });
        var inputCard = DesktopStyle.Card(input);
        var outputCard = DesktopStyle.Card(output);
        var editors = new Grid();
        editors.ColumnDefinitions.Add(new ColumnDefinition());
        editors.ColumnDefinitions.Add(new ColumnDefinition());
        editors.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        editors.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        editors.Children.Add(inputCard);
        editors.Children.Add(outputCard);
        editors.SizeChanged += (_, change) =>
        {
            bool wide = change.NewSize.Width >= 720;
            editors.ColumnDefinitions[1].Width = wide ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            Grid.SetRow(outputCard, wide ? 0 : 1);
            Grid.SetColumn(outputCard, wide ? 1 : 0);
            outputCard.Margin = wide ? new Thickness(12, 0, 0, 0) : new Thickness(0, 12, 0, 0);
        };
        Grid.SetRow(outputCard, 1);
        form.Children.Add(editors);

        var study = new StackPanel();
        study.Children.Add(FieldHeading("学习笔记"));
        automatic.Foreground = DesktopStyle.Ink;
        study.Children.Add(automatic);
        var studyActions = new WrapPanel { Margin = new Thickness(0, 8, 0, 0) };
        Add(studyActions,"生成 / 重试笔记","GenerateNotes",async () => await NotesOnlyAsync());
        study.Children.Add(studyActions);
        study.Children.Add(notes);
        var studyCard = DesktopStyle.Card(study);
        studyCard.Margin = new Thickness(0, 12, 0, 0);
        form.Children.Add(studyCard);
        source.TextChanged += (_,_) => { if (!assigning) { Cancel(); ResetResult(); status.Text="原文已编辑。"; } };
        source.PreviewKeyDown += async (_,e) => {
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            { e.Handled = true; if (!e.IsRepeat) await SubmitAsync(source.Text); }
        };
    }

    private static TextBlock FieldHeading(string title)
    {
        var heading = DesktopStyle.Heading(title);
        heading.Margin = new Thickness(0, 0, 0, 8);
        return heading;
    }

    internal static void Add(Panel panel,string title,string id,Action action, bool primary = false, bool quiet = false)
    {
        var button = DesktopStyle.Action(title, id, primary, quiet);
        button.Margin = new Thickness(0, 4, 8, 0);
        button.Click += (_,_) => action();
        panel.Children.Add(button);
    }
    private static TextBox Editor(string id,bool readOnly)
    {
        var box = new TextBox { AcceptsReturn=true, IsReadOnly=readOnly, TextWrapping=TextWrapping.Wrap,
            MaxHeight=220, VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        DesktopStyle.Field(box);
        box.MinHeight = 100;
        box.FontSize = 15;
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
            Owner=Window.GetWindow(this), Content=DesktopStyle.Card(view) };
        DesktopStyle.Dialog(floating);
        void Update(string value) => view.Text=value;
        TranslationChanged+=Update;
        floating.Closed+=(_,_)=>{TranslationChanged-=Update;floating=null;};
        floating.Show();
    }
}
