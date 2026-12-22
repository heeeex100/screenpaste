using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Providers;

namespace Dodo.Desktop;

// One panel per pin. The completed UI belongs only to the current source/translation pair.
internal sealed class LearningPanel : StackPanel
{
    private readonly ILearningNotesProvider provider;
    private readonly CancellationToken lifetime;
    private readonly TextBlock meaning, expressions, vocabulary, status;
    private readonly Button retry;
    private CancellationTokenSource? active;
    private bool ready;

    internal LearningPanel(ILearningNotesProvider provider, CancellationToken lifetime)
    {
        this.provider = provider;
        this.lifetime = lifetime;
        Margin = new Thickness(18, 0, 18, 10);
        status = DesktopStyle.Label("", 13, DesktopStyle.Muted);
        status.Margin = new Thickness(0, 10, 0, 4);
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        Children.Add(status);
        retry = DesktopStyle.Action("重试", "RetryLearningNotes");
        retry.HorizontalAlignment = HorizontalAlignment.Left;
        retry.MinHeight = 28;
        DesktopStyle.UseSquareAction(retry);
        Children.Add(retry);
        retry.Click += async (_, _) => { ready = false; await Generate(); };
        meaning = Section("句意", "NoteMeaning");
        expressions = Section("表达", "NoteExpressions");
        vocabulary = Section("词汇", "NoteVocabulary");
    }

    private TextBlock Section(string label, string id)
    {
        var group = new StackPanel { Visibility = Visibility.Collapsed };
        var title = DesktopStyle.Label(label, 13, DesktopStyle.Accent, true);
        title.Margin = new Thickness(0, 10, 0, 3);
        if (id != "NoteMeaning") group.Children.Add(new Border { Height = 1, Background = DesktopStyle.Line, Margin = new Thickness(0, 14, 0, 0) });
        group.Children.Add(title);
        var body = DesktopStyle.Label("", 14, DesktopStyle.Ink);
        AutomationProperties.SetAutomationId(body, id);
        group.Children.Add(body);
        Children.Add(group);
        return body;
    }

    private static void Fill(TextBlock block, string value)
    {
        block.Text = value;
        ((StackPanel)block.Parent).Visibility = string.IsNullOrWhiteSpace(value) ? Visibility.Collapsed : Visibility.Visible;
    }

    private string source = "", translation = "";
    internal void SetContent(string original, string result)
    {
        source = original;
        translation = result;
        var previous = active;
        active = null;
        previous?.Cancel();
        ready = false;
        Fill(meaning, "");
        Fill(expressions, "");
        Fill(vocabulary, "");
    }

    internal Task Generate() => LoadAsync(source, translation);

    private async Task LoadAsync(string source, string translation)
    {
        if (ready || active != null || lifetime.IsCancellationRequested || translation.Length == 0) return;
        using var request = CancellationTokenSource.CreateLinkedTokenSource(lifetime);
        active = request;
        status.Text = "正在整理句意、表达和词汇…";
        status.Visibility = Visibility.Visible;
        retry.Visibility = Visibility.Collapsed;
        try
        {
            var notes = await provider.GenerateAsync(source, translation, request.Token);
            if (request.IsCancellationRequested || active != request) return;
            Fill(meaning, notes.Meaning);
            Fill(expressions, notes.Expressions);
            Fill(vocabulary, notes.Vocabulary);
            status.Visibility = Visibility.Collapsed;
            ready = true;
        }
        catch (Exception)
        {
            if (request.IsCancellationRequested || active != request) return;
            status.Text = "暂时无法生成笔记，请检查翻译设置或稍后重试。";
            retry.Visibility = Visibility.Visible;
            ready = true; // Reopening an error should not silently submit another request.
        }
        finally
        {
            if (active == request) active = null;
        }
    }
}
