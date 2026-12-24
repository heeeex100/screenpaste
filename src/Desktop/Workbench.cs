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

internal sealed class Workbench : UserControl
{
    private readonly ITextRecognizer recognizer;
    private readonly ITranslator translator;
    private readonly TextBox source = Editor("WorkbenchSource", false);
    private readonly TextBox target = Editor("WorkbenchTranslation", true);
    private readonly TextBlock status = DesktopStyle.Label("输入原文，或从桌面和剪贴板获取文字。", 13, DesktopStyle.Muted);
    private readonly Button retryButton = DesktopStyle.Action("重试", "RetryWorkbench", quiet: true);
    private readonly Button submit = DesktopStyle.Action("翻译原文", "SubmitSource", primary: true);
    private readonly Button cancel = DesktopStyle.Action("取消", "CancelWorkbench", quiet: true);
    private readonly Button copySource = DesktopStyle.Action("复制原文", "CopyWorkbenchSource", quiet: true);
    private readonly Button copyTarget = DesktopStyle.Action("复制译文", "CopyWorkbenchResult", quiet: true);
    private readonly Button pin = DesktopStyle.Action("钉住译文", "PinWorkbenchResult", quiet: true);
    private readonly Button explain = DesktopStyle.Action("深入理解", "GenerateNotes", quiet: true);
    private readonly TextBox notes = Editor("WorkbenchNotes", true);
    private StudyTranslation? study;
    internal Action<PixelImage>? PreviewClipboardImage { get; set; }
    internal Action<string>? PinTranslation { get; set; }
    private CancellationTokenSource? active;
    private Func<Task>? retry;
    private bool assigning;

    internal Workbench(ITextRecognizer recognizer, ITranslator translator, Action reselect)
    {
        this.recognizer = recognizer;
        this.translator = translator;
        var layout = new Grid();
        layout.RowDefinitions.Add(new RowDefinition());
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Content = layout;
        var form = new StackPanel { Margin = new Thickness(20, 12, 20, 0) };
        layout.Children.Add(new ScrollViewer
        {
            Content = form,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Focusable = false
        });
        var scale = new Slider { Minimum = 0.8, Maximum = 1.5, Value = 1, Width = 100, TickFrequency = .1,
            IsSnapToTickEnabled = true, VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetName(scale, "阅读缩放");
        scale.ValueChanged += (_, _) =>
        {
            source.FontSize = target.FontSize = 15 * scale.Value;
        };
        var zoom = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 0, 0, 8) };
        var zoomLabel = DesktopStyle.Label("阅读缩放", 12, DesktopStyle.Muted);
        zoomLabel.Margin = new Thickness(0, 0, 8, 0);
        zoomLabel.VerticalAlignment = VerticalAlignment.Center;
        zoom.Children.Add(zoomLabel);
        zoom.Children.Add(scale);
        form.Children.Add(zoom);

        var inputCard = EditorCard("原文", source, copySource);
        var outputCard = EditorCard("译文", target, copyTarget);
        copySource.Click += (_, _) => Copy(source.Text);
        copyTarget.Click += (_, _) => Copy(target.Text);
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
            source.Height = target.Height = wide ? 320 : 168;
            inputCard.Margin = wide ? new Thickness(0, 0, 6, 0) : new Thickness(0);
            Grid.SetColumn(outputCard, wide ? 1 : 0);
            outputCard.Margin = wide ? new Thickness(6, 0, 0, 0) : new Thickness(0, 12, 0, 0);
        };
        Grid.SetRow(outputCard, 1);
        form.Children.Add(editors);
        notes.Margin = new Thickness(0, 12, 0, 0);
        notes.Visibility = Visibility.Collapsed;
        AutomationProperties.SetName(notes, "学习笔记");
        form.Children.Add(notes);

        var footer = new StackPanel { Margin = new Thickness(20, 8, 20, 8) };
        Grid.SetRow(footer, 1);
        layout.Children.Add(footer);
        var actions = new WrapPanel();
        submit.Margin = cancel.Margin = retryButton.Margin = new Thickness(0, 4, 8, 0);
        submit.ToolTip = "翻译原文（Ctrl+Enter）";
        submit.Click += async (_, _) => await SubmitAsync(source.Text);
        actions.Children.Add(submit);
        var clipboard = DesktopStyle.Action("翻译剪贴板", "TranslateClipboard", quiet: true);
        clipboard.Margin = submit.Margin;
        clipboard.Click += async (_, _) =>
        {
            (PixelImage? Image, string? Text) value;
            try { value = Dodo.Windows.ClipboardInput.Read(); }
            catch (Exception) { Message("剪贴板暂不可用，请重试。"); return; }
            if (value.Image is null && string.IsNullOrWhiteSpace(value.Text))
            {
                Message("剪贴板中没有可翻译的图片或文字。");
                return;
            }
            if (value.Image is not null)
            {
                try { PreviewClipboardImage?.Invoke(value.Image); }
                catch (Exception error) { Message(Error(error)); }
                return;
            }
            await SubmitAsync(value.Text!);
        };
        actions.Children.Add(clipboard);
        pin.Margin = explain.Margin = submit.Margin;
        pin.Click += (_, _) =>
        {
            if (!string.IsNullOrWhiteSpace(target.Text)) PinTranslation?.Invoke(target.Text);
        };
        explain.Click += async (_, _) => await ExplainAsync();
        actions.Children.Add(pin);
        actions.Children.Add(explain);
        Add(actions, "重新框选", "ReselectWorkbench", reselect, quiet: true);
        cancel.Click += (_, _) => Cancel();
        actions.Children.Add(cancel);
        retryButton.Click += async (_, _) =>
        {
            if (retry is { } run) await run();
        };
        actions.Children.Add(retryButton);
        footer.Children.Add(actions);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var feedback = new ScrollViewer
        {
            Content = status,
            Margin = new Thickness(0, 8, 0, 0),
            MaxHeight = 56,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Focusable = true,
            IsTabStop = false
        };
        AutomationProperties.SetName(feedback, "工作台状态");
        feedback.ScrollChanged += (_, _) => feedback.IsTabStop = feedback.ScrollableHeight > 0;
        footer.Children.Add(feedback);

        source.TextChanged += (_, _) =>
        {
            if (!assigning)
            {
                Cancel();
                ResetResult();
                status.Text = string.IsNullOrWhiteSpace(source.Text) ? "输入原文，或从桌面和剪贴板获取文字。" : "原文已编辑。";
            }
            UpdateCommands();
        };
        Loaded += (_, _) =>
        {
            PluginCatalog.Current.Learning.Changed += UpdateLearning;
            UpdateLearning();
        };
        Unloaded += (_, _) => PluginCatalog.Current.Learning.Changed -= UpdateLearning;
        target.TextChanged += (_, _) => UpdateCommands();
        UpdateCommands();
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.Escape || active is null) return;
            e.Handled = true;
            Cancel();
        };
        source.PreviewKeyDown += async (_,e) => {
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            { e.Handled = true; if (!e.IsRepeat && submit.IsEnabled) await SubmitAsync(source.Text); }
        };
    }

    internal void FocusSource() => source.Focus();

    private static Border EditorCard(string title, TextBox editor, Button copy)
    {
        var header = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
        DockPanel.SetDock(copy, Dock.Right);
        header.Children.Add(copy);
        var heading = DesktopStyle.Heading(title);
        heading.VerticalAlignment = VerticalAlignment.Center;
        header.Children.Add(heading);
        AutomationProperties.SetLabeledBy(editor, heading);

        var panel = new DockPanel();
        DockPanel.SetDock(header, Dock.Top);
        panel.Children.Add(header);
        panel.Children.Add(editor);
        return DesktopStyle.Card(panel);
    }

    private void UpdateLearning()
    {
        if (!PluginCatalog.Current.Learning.Enabled)
        {
            if (study is not null && active is not null) Cancel();
            notes.Clear();
            notes.Visibility = Visibility.Collapsed;
            explain.Content = "深入理解";
        }
        UpdateCommands();
    }

    private void UpdateCommands()
    {
        submit.IsEnabled = copySource.IsEnabled = !string.IsNullOrWhiteSpace(source.Text);
        var canExplain = study is not null && PluginCatalog.Current.Learning.Enabled;
        explain.Visibility = canExplain ? Visibility.Visible : Visibility.Collapsed;
        explain.IsEnabled = active is null && canExplain;
        pin.IsEnabled = copyTarget.IsEnabled = !string.IsNullOrWhiteSpace(target.Text);
        cancel.Visibility = active is not null ? Visibility.Visible : Visibility.Collapsed;
        retryButton.Visibility = retry is not null ? Visibility.Visible : Visibility.Collapsed;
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
            VerticalScrollBarVisibility=ScrollBarVisibility.Auto };
        DesktopStyle.Field(box);
        box.Height = 168;
        box.FontSize = 15;
        AutomationProperties.SetAutomationId(box,id);
        return box;
    }

    internal void Message(string message) => status.Text=message;
    internal void OpenDraft(string text) { Cancel(); ResetResult(); SetSource(text); status.Text="可编辑后翻译。"; }
    internal void Cancel()
    {
        var old = active;
        active = null;
        old?.Cancel();
        retry = null;
        if (old is not null) status.Text = "已取消。";
        UpdateCommands();
    }
    private void ResetResult()
    {
        study = null;
        notes.Clear();
        notes.Visibility = Visibility.Collapsed;
        explain.Content = "深入理解";
        target.Clear();
    }

    private async Task ExplainAsync()
    {
        if (!PluginCatalog.Current.Learning.Enabled || study is not { } result || active is not null) return;
        if (!string.IsNullOrEmpty(notes.Text))
        {
            notes.Visibility = notes.IsVisible ? Visibility.Collapsed : Visibility.Visible;
            explain.Content = notes.Visibility == Visibility.Visible ? "收起笔记" : "深入理解";
            if (notes.Visibility == Visibility.Visible) notes.BringIntoView();
            return;
        }
        using var request = new CancellationTokenSource();
        active = request;
        status.Text = "正在整理学习笔记…";
        UpdateCommands();
        try
        {
            var note = await result.ExplainAsync(request.Token);
            if (active != request) return;
            notes.Text = $"句意\n{note.Meaning}\n\n表达要点\n{note.Expressions}\n\n重点词汇\n{note.Vocabulary}";
            notes.Visibility = Visibility.Visible;
            explain.Content = "收起笔记";
            status.Text = "学习笔记已生成。";
            notes.BringIntoView();
        }
        catch (Exception error)
        {
            if (active != request) return;
            explain.Content = "重试笔记";
            status.Text = Error(error);
        }
        finally
        {
            if (active == request)
            {
                active = null;
                UpdateCommands();
            }
        }
    }
    private void SetSource(string value) { assigning=true; try {source.Text=value;} finally {assigning=false;} }
    private void Copy(string value)
    {
        if (string.IsNullOrEmpty(value))
        {
            status.Text = "没有可复制的文字。";
            return;
        }
        try
        {
            Clipboard.SetText(value);
            status.Text = "已复制。";
        }
        catch (System.Runtime.InteropServices.ExternalException)
        {
            status.Text = "剪贴板被占用，请重新复制。";
        }
    }

    internal Task SubmitAsync(string text, PixelImage? image = null, bool recognizeOnly = false)
        => ProcessAsync(text, image, recognizeOnly, copyRecognition: recognizeOnly);

    internal Task RecognizeSelectionAsync(PixelImage image)
        => ProcessAsync("", image, recognizeOnly: true, copyRecognition: false);

    private async Task ProcessAsync(string text, PixelImage? image, bool recognizeOnly, bool copyRecognition)
    {
        Cancel(); ResetResult(); SetSource(text);
        using var request = new CancellationTokenSource();
        active=request;
        UpdateCommands();
        var pendingImage = image;
        try
        {
            if (image is not null)
            {
                status.Text="正在识别…";
                text=await recognizer.RecognizeAsync(image,request.Token);
                request.Token.ThrowIfCancellationRequested();
                SetSource(text);
                pendingImage = null;
            }
            if (string.IsNullOrWhiteSpace(text)) {status.Text="没有可处理的文字。";return;}
            if (recognizeOnly)
            {
                if (copyRecognition) Copy(text);
                else status.Text = "识别完成，可编辑或复制原文。";
                return;
            }
            status.Text="正在翻译…";
            var lesson = translator is IStudyTranslator tutor
                ? await tutor.TranslateForStudyAsync(text, request.Token) : null;
            var result = lesson?.Text ?? await translator.TranslateAsync(text, request.Token);
            request.Token.ThrowIfCancellationRequested();
            study = lesson;
            target.Text = result;
            status.Text = "翻译完成。";
        }
        catch(OperationCanceledException) when(request.IsCancellationRequested) {}
        catch (Exception error)
        {
            if (active == request)
            {
                status.Text = Error(error);
                retry = () => ProcessAsync(text, pendingImage, recognizeOnly, copyRecognition);
                UpdateCommands();
            }
        }
        finally
        {
            if (active == request)
            {
                active = null;
                UpdateCommands();
            }
        }
    }

    private static string Error(Exception error) => error is InvalidOperationException or TimeoutException
        ? error.Message : "操作失败，请检查设置后重试。";
}
