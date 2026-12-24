using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Dodo.Core;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class ImageTranslationWindow : Window, ILearningNotesProvider
{
    internal Action<string> CopyText { get; set; } = Clipboard.SetText;
    internal ILearningNotesProvider? NotesProvider { get; set; }
    private readonly ITranslationSettings settings;
    private TranslationProfile? translatedWith;
    private string? translatedKey;

    private bool Matches(TranslationProfile? profile, string? key) =>
        profile != null && key != null && profile == settings.Load() && key == settings.ReadKey(profile.Provider);

    public Task<LearningNotes> GenerateAsync(string source, string translation, CancellationToken token)
    {
        if (!PluginCatalog.Current.Learning.Enabled || !Matches(translatedWith, translatedKey) || NotesProvider == null)
            throw new InvalidOperationException("翻译设置已更改，请重新翻译。");
        return NotesProvider.GenerateAsync(source, translation, token);
    }

    internal ImageTranslationWindow(PixelImage image, ITranslationSettings settings,
        Func<PixelImage, TranslationProfile, CancellationToken, Task<ImageTranslation>> translate)
    {
        this.settings = settings;
        Title = "Capin   |   图片翻译";
        DesktopStyle.Dialog(this);
        AutomationProperties.SetAutomationId(this, "ImageTranslationWindow");
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ShowInTaskbar = false;
        Topmost = true;
        var work = SystemParameters.WorkArea;
        Width = Math.Min(1100, work.Width);
        Height = Math.Min(590, work.Height);
        MinWidth = Math.Min(820, Width);
        MinHeight = Math.Min(440, Height);
        ResizeMode = ResizeMode.CanResize;

        var life = new CancellationTokenSource();
        CancellationTokenSource? active = null;
        var root = new Grid { Background = DesktopStyle.Glass };
        Content = root;
        var left = new ColumnDefinition { MinWidth = Math.Min(220, MinWidth * .28) };
        var middle = new ColumnDefinition { MinWidth = Math.Min(305, MinWidth * .41) };
        var side = new ColumnDefinition { Width = new GridLength(0) };
        root.ColumnDefinitions.Add(left);
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        root.ColumnDefinitions.Add(middle);
        root.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        root.ColumnDefinitions.Add(side);
        void Add(UIElement item, int col)
        {
            Grid.SetColumn(item, col);
            root.Children.Add(item);
        }
        GridSplitter Split(int col)
        {
            var split = new GridSplitter { Width = 5, Background = DesktopStyle.GlassEdge,
                HorizontalAlignment = HorizontalAlignment.Stretch, ResizeDirection = GridResizeDirection.Columns,
                ResizeBehavior = GridResizeBehavior.PreviousAndNext, KeyboardIncrement = 12,
                Template = SplitTemplate() };
            Add(split,col);
            return split;
        }
        Split(1);
        var divider = Split(3);
        Button ActionButton(string title, string id, bool primary = false)
        {
            var b = DesktopStyle.Action(title, id, primary, quiet: !primary);
            b.Padding = new Thickness(7, 0, 7, 0);
            b.MinHeight = 30;
            b.FontSize = 13;
            return b;
        }
        DockPanel Pane(int col, Brush background, UIElement heading, params Button[] buttons)
        {
            var pane = new DockPanel { Background = background };
            var bar = new DockPanel { LastChildFill = true };
            for(int i=buttons.Length-1;i>=0;i--)
            {
                DockPanel.SetDock(buttons[i], Dock.Right);
                bar.Children.Add(buttons[i]);
            }
            bar.Children.Add(heading);
            var line = new Border { Child = bar, Padding = new Thickness(14,7,8,7),
                BorderBrush = DesktopStyle.Line, BorderThickness = new Thickness(0,0,0,1),
                Background = DesktopStyle.Caption };
            DockPanel.SetDock(line,Dock.Top);
            pane.Children.Add(line);
            Add(pane,col);
            return pane;
        }
        TextBlock Label(string text)
        {
            var l = DesktopStyle.Label(text,14,DesktopStyle.Ink,true);
            l.VerticalAlignment = VerticalAlignment.Center;
            l.TextWrapping = TextWrapping.NoWrap;
            l.TextTrimming = TextTrimming.CharacterEllipsis;
            return l;
        }
        var minus = ActionButton("−","ImageMinus");
        var plus = ActionButton("＋","ImagePlus");
        var fit = ActionButton("适应","ImageTranslationFit");
        var original = ActionButton("100%","ImageOriginalSize");
        original.ToolTip = "按原始像素显示";
        var picture = Pane(0, Brushes.Transparent, Label("原图"), minus,original,plus,fit);
        var preview = new Image { Source = DesktopStyle.BitmapFor(image), Stretch = Stretch.Fill };
        AutomationProperties.SetAutomationId(preview, "ImageTranslationPreview");
        var scroll = new ScrollViewer { Content = preview, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(12),
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center };
        picture.Children.Add(scroll);
        double zoom = 1;
        bool auto = true;
        void Scale(double? value = null)
        {
            auto = value == null;
            var dpi = VisualTreeHelper.GetDpi(this);
            zoom = value ?? Math.Min(1, Math.Min(Math.Max(1,scroll.ActualWidth-4)*dpi.DpiScaleX/image.Width,
                Math.Max(1,scroll.ActualHeight-4)*dpi.DpiScaleY/image.Height));
            preview.Width = image.Width * zoom / dpi.DpiScaleX;
            preview.Height = image.Height * zoom / dpi.DpiScaleY;
            original.Content = $"{zoom:P0}";
        }
        scroll.SizeChanged += (_,_) => { if(auto) Scale(); };
        DpiChanged += (_,_) => Dispatcher.InvokeAsync(() => Scale(auto ? null : zoom));
        minus.Click += (_,_) => Scale(Math.Max(.001,zoom/1.25));
        plus.Click += (_,_) => Scale(Math.Min(4,zoom*1.25));
        fit.Click += (_,_) => Scale();
        original.Click += (_,_) => Scale(1);

        var heading = Label("发送预览");
        var submit = ActionButton("发送图片并翻译","ImageTranslationSubmit",true);
        var back = ActionButton("返回译文","ImageTranslationBack");
        var config = ActionButton("模型服务","ImageTranslationSettings");
        var copy = ActionButton("复制","ImageTranslationCopy");
        var font = ActionButton("Aa","TranslationFont");
        font.ToolTip = "切换译文字号";
        var learn = ActionButton("✧ 深入理解","ToggleLearningNotes",true);
        learn.ToolTip = "首次展开将模型读出的原文、译文发给同一服务，不重复上传图片。";
        var center = Pane(2,DesktopStyle.Surface,heading,font,copy,learn);
        var tools = (DockPanel)font.Parent;
        var output = new TextBox { IsReadOnly = true, BorderThickness = new Thickness(0),
            Background = Brushes.Transparent, Foreground = DesktopStyle.Ink, TextWrapping = TextWrapping.Wrap,
            FontSize = 17, Padding = new Thickness(18), VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        TextBlock.SetLineHeight(output,28);
        AutomationProperties.SetAutomationId(output,"ImageTranslationResult");
        font.Click += (_,_) => { output.FontSize = output.FontSize >= 21 ? 15 : output.FontSize+2; TextBlock.SetLineHeight(output,output.FontSize * 1.65); };
        var foot = new StackPanel();
        var status = DesktopStyle.Description("");
        status.Margin = new Thickness(12,4,12,8);
        AutomationProperties.SetAutomationId(status,"ImageTranslationStatus");
        foot.Children.Add(status);
        var commands = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(8) };
        foreach(var b in new[]{config,back,submit}) commands.Children.Add(b);
        foot.Children.Add(commands);
        DockPanel.SetDock(foot,Dock.Bottom);
        center.Children.Add(foot);
        var destination = DesktopStyle.Label("",15,DesktopStyle.Ink);
        var prompt = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(24) };
        prompt.Children.Add(DesktopStyle.Heading("翻译这张图片？"));
        prompt.Children.Add(DesktopStyle.Description($"确认后将发送整张图片（{image.Width} × {image.Height}），请先检查敏感信息。"));
        prompt.Children.Add(new Border { Height = 1, Background = DesktopStyle.Line, Margin = new Thickness(0,18,0,14) });
        prompt.Children.Add(destination);
        var confirm = new ScrollViewer { Content = prompt, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var body = new Grid();
        body.Children.Add(confirm);
        body.Children.Add(output);
        center.Children.Add(body);

        var closeSide = ActionButton("×","CloseLearningNotes");
        closeSide.ToolTip = "收起阅读笔记";
        var learning = PluginCatalog.Current.Learning;
        LearningPanel? notes = null;
        string sourceText = "";
        var notesScroll = new ScrollViewer { VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        var reading = Pane(4,DesktopStyle.Caption,Label("阅读笔记"),closeSide);
        reading.Children.Add(notesScroll);
        bool expanded = false;
        double previousWidth=0, previousLeft=0, previousMin=MinWidth;
        void Expand(bool show)
        {
            if(show && !expanded)
            {
                previousWidth=Width;
                previousLeft=Left;
                if(WindowState==WindowState.Normal)
                {
                    var monitor = System.Windows.Forms.Screen.FromHandle(new System.Windows.Interop.WindowInteropHelper(this).Handle).WorkingArea;
                    var dpi = VisualTreeHelper.GetDpi(this).DpiScaleX;
                    Width = Math.Min(Width+310, monitor.Width/dpi);
                    Left = Math.Max(monitor.Left/dpi, Math.Min(Left,monitor.Right/dpi-Width));
                }
                MinWidth = Math.Min(Width,860);
                side.MinWidth = Math.Min(215, Width*.26);
                side.Width = new GridLength(Math.Min(325,Width*.26));
            }
            if(!show)
            {
                side.MinWidth=0;
                side.Width = new GridLength(0);
                if(expanded)
                {
                    MinWidth=previousMin;
                    if(WindowState==WindowState.Normal){Width=previousWidth;Left=previousLeft;}
                }
            }
            expanded=show;
            reading.Visibility=divider.Visibility=show?Visibility.Visible:Visibility.Collapsed;
            learn.Background = show ? DesktopStyle.Accent : DesktopStyle.Pale;
            learn.Foreground = show ? DesktopStyle.White : DesktopStyle.ActionInk;
        }
        Expand(false);
        closeSide.Click += (_,_)=>Expand(false);
        learn.Click += async (_,_) =>
        {
            if (!learning.Enabled || !learn.IsEnabled || life.IsCancellationRequested) return;
            if (notes == null)
            {
                notes = learning.CreatePanel(this, life.Token);
                notes.SetContent(sourceText, output.Text);
                notesScroll.Content = notes;
            }
            Expand(!expanded);
            if(expanded) await notes.Generate();
        };
        copy.Click += (_,_) =>
        {
            try { CopyText(output.Text); status.Text="已复制译文。"; }
            catch(Exception) {status.Text="复制失败，请稍后重试。";}
        };

        TranslationProfile? profile=null;
        string? previewKey=null;
        bool confirming=true;
        void Display(bool ask)
        {
            confirming=ask;
            if(ask) Expand(false);
            confirm.Visibility=ask?Visibility.Visible:Visibility.Collapsed;
            output.Visibility=font.Visibility=copy.Visibility=ask?Visibility.Collapsed:Visibility.Visible;
            SyncLearning();
            heading.Text=ask?"发送预览":"译文 · "+translatedWith?.TargetLanguage;
            commands.Visibility=ask?Visibility.Visible:Visibility.Collapsed;
            if (ask && submit.Parent == tools)
            {
                tools.Children.Remove(submit);
                commands.Children.Add(submit);
            }
            if (!ask && submit.Parent == commands)
            {
                commands.Children.Remove(submit);
                DockPanel.SetDock(submit,Dock.Right);
                tools.Children.Insert(tools.Children.IndexOf(font)+1,submit);
            }
            submit.Content=ask?"发送图片并翻译":"↻";
            submit.ToolTip=ask?"确认后发送整张图片":"重新翻译（返回发送预览）";
            AutomationProperties.SetName(submit,ask?"发送图片并翻译":"重新翻译");
            submit.FontSize=ask?13:18;
            submit.Padding=ask?new Thickness(9,0,9,0):new Thickness(5,0,5,0);
            submit.Background=ask?DesktopStyle.Pale:Brushes.Transparent;
            submit.BorderBrush=ask?DesktopStyle.GlassEdge:Brushes.Transparent;
            submit.IsEnabled=true;
            config.IsEnabled=true;
            back.Visibility=ask && translatedWith!=null?Visibility.Visible:Visibility.Collapsed;
            status.Text="";
            if(!ask)return;
            try
            {
                profile=settings.Load();
                destination.Text=$"服务　{profile.Provider}\n模型　{profile.Model}\n译为　{profile.TargetLanguage}";
                previewKey=settings.HasKey(profile.Provider) ? settings.ReadKey(profile.Provider) : null;
                submit.IsEnabled=previewKey!=null;
                if(!submit.IsEnabled) status.Text="请在翻译设置中保存密钥并选择支持图片的模型。";
            }
            catch(Exception){submit.IsEnabled=false;status.Text="读取翻译设置失败。";}
        }
        back.Click += (_,_)=>Display(false);
        config.Click += (_,_) =>
        {
            new TranslationSettingsWindow(settings) { Owner=this }.ShowDialog();
            if(!life.IsCancellationRequested) Display(true);
        };
        submit.Click += async (_,_) =>
        {
            if(active!=null){active.Cancel();return;}
            if(!confirming){Display(true);return;}
            if(profile==null || !PluginCatalog.Current.Translation.Enabled)return;
            using var request=CancellationTokenSource.CreateLinkedTokenSource(life.Token);
            active=request;
            AutomationProperties.SetName(submit,"取消翻译");
            submit.ToolTip="取消翻译";
            config.IsEnabled=false;
            back.Visibility=Visibility.Collapsed;
            submit.Content="取消翻译";
            status.Text="正在翻译…";
            try
            {
                if (!Matches(profile, previewKey))
                {
                    Display(true);
                    status.Text="服务已更改，请核对后重新确认。";
                    return;
                }
                var result=await translate(image,profile,request.Token);
                request.Token.ThrowIfCancellationRequested();
                if (!Matches(profile, previewKey))
                    throw new InvalidOperationException("目标语言或模型服务已修改，请重新翻译。");
                if(string.IsNullOrWhiteSpace(result.Text))throw new InvalidOperationException("没有收到译文。");
                translatedWith=profile;
                translatedKey=previewKey;
                output.Text=result.Text;
                output.ScrollToHome();
                sourceText = result.Source;
                notes?.SetContent(sourceText, result.Text);
                learn.IsEnabled=!string.IsNullOrWhiteSpace(result.Source) && NotesProvider!=null;
                Display(false);
                if(learning.Enabled && !learn.IsEnabled)status.Text="模型未返回原文，无法生成阅读笔记。";
            }
            catch(Exception e)
            {
                if(life.IsCancellationRequested)return;
                Display(true);
                status.Text=e switch
                {
                    OperationCanceledException=>"已取消翻译。",
                    InvalidOperationException=>e.Message,
                    TimeoutException=>"翻译超时，请重试。",
                    _=>"翻译失败，请检查网络和模型设置。"
                };
            }
            finally{active=null;}
        };
        PreviewKeyDown += (_,e) =>
        {
            if(e.Key!=Key.Escape)return;
            e.Handled=true;
            if(e.IsRepeat)return;
            if(active!=null)active.Cancel();
            else if(expanded)Expand(false);
            else if(confirming && translatedWith!=null)Display(false);
            else Close();
        };
        void SyncLearning()
        {
            learn.Visibility = !confirming && learning.Enabled ? Visibility.Visible : Visibility.Collapsed;
            if (learning.Enabled) return;
            Expand(false);
            notes?.SetContent("", "");
            notesScroll.Content = null;
            notes = null;
        }
        void Gate()
        {
            if(PluginCatalog.Current.Translation.Enabled)return;
            life.Cancel();
            Dispatcher.InvokeAsync(()=>{ if(IsVisible) Close(); });
        }
        Loaded += (_,_)=>{PluginCatalog.Current.Translation.Changed+=Gate; learning.Changed += SyncLearning; Gate(); SyncLearning();};
        Closed += (_,_)=>{PluginCatalog.Current.Translation.Changed-=Gate; learning.Changed -= SyncLearning; life.Cancel();life.Dispose();};
        Display(true);
    }

    private static ControlTemplate SplitTemplate()
    {
        var panel = new FrameworkElementFactory(typeof(Grid));
        panel.SetValue(Panel.BackgroundProperty,Brushes.Transparent);
        var line = new FrameworkElementFactory(typeof(Border));
        line.SetValue(WidthProperty,1d);
        line.SetValue(Border.BackgroundProperty,DesktopStyle.GlassEdge);
        panel.AppendChild(line);
        return new ControlTemplate(typeof(GridSplitter)){VisualTree=panel};
    }
}
