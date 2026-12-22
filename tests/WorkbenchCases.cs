using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Dodo.Core;

internal static partial class TranslationWindowCases
{
    private static async Task ExerciseWorkbench(bool physicalInput)
    {
        var translator = new ControlledTranslator(new MemorySettings());
        var recognizer = new RetryableOcr();
        int reselectCount = 0;
        var type = typeof(Dodo.Desktop.MainWindow).Assembly.GetType("Dodo.Desktop.Workbench", true)!;
        var bench = (FrameworkElement)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [recognizer, translator, (Action)(() => reselectCount++)], null)!;
        var window = new Window { Content = bench, ShowActivated = false, Width = 640, Height = 620 };
        window.Show();
        try
        {
            var source = Find<TextBox>(window, "WorkbenchSource");
            var target = Find<TextBox>(window, "WorkbenchTranslation");
            bool HasMessage(string text) => Elements(bench).OfType<TextBlock>().Any(block => block.Text.Contains(text));
            var submitButton = Find<Button>(window, "SubmitSource");
            var cancelButton = Find<Button>(window, "CancelWorkbench");
            Require(!submitButton.IsEnabled &&
                !Find<Button>(window, "CopyWorkbenchSource").IsEnabled &&
                !Find<Button>(window, "CopyWorkbenchResult").IsEnabled &&
                cancelButton.Visibility == Visibility.Collapsed, "Blank workbench exposed unavailable actions");

            source.Text = "draft";
            source.Text = "revised";
            if (physicalInput)
            {
                window.Activate();
                source.Focus();
                var handle = new WindowInteropHelper(window).Handle;
                await Until(() => GetForegroundWindow() == handle && source.IsKeyboardFocused,
                    "Isolated workbench editor keyboard focus");
                SendControlEnter(handle);
                await Until(() => translator.Requests.Count == 1, "Workbench Ctrl+Enter submission");
            }
            else
                Click(window, "SubmitSource");
            Require(translator.Requests.Single().Text == "revised", "Workbench submitted an older draft");
            Require(cancelButton.Visibility == Visibility.Visible, "Active translation did not expose cancel");
            translator.Requests[0].Result.SetResult("译文甲");
            await Until(() => target.Text == "译文甲" && HasMessage("翻译完成"), "Edited translation");
            Require(cancelButton.Visibility == Visibility.Collapsed, "Completed translation still exposed cancel");
            Click(window, "ReselectWorkbench");
            Require(reselectCount == 1, "Reselect did not return to region selection");
            Require(Find<Button>(window, "CopyWorkbenchSource").IsEnabled &&
                Find<Button>(window, "CopyWorkbenchResult").IsEnabled, "Copy actions unavailable");

            string pinned = null;
            type.GetProperty("PinTranslation", BindingFlags.NonPublic | BindingFlags.Instance)!
                .SetValue(bench, (Action<string>)(value => pinned = value));
            Click(window, "PinWorkbenchResult");
            Require(pinned == "译文甲" && translator.Notes.Count == 0, "Pinning submitted a notes request");
            var notes = Find<TextBox>(window, "WorkbenchNotes");
            Click(window, "GenerateNotes");
            translator.Notes[0].Result.SetException(new InvalidOperationException("notes error"));
            await Until(() => HasMessage("notes error"), "Notes error");
            Require(target.Text == "译文甲", "Failed notes discarded the translation");
            Click(window, "GenerateNotes");
            Require(translator.Requests.Count == 1 && translator.Notes.Count == 2, "Notes retry translated again");
            translator.Notes[1].Result.SetResult(new("句意甲", "表达甲", "词汇甲"));
            await Until(() => notes.Text.Contains("词汇甲"), "Retried learning notes");

            var learning = Dodo.Desktop.PluginCatalog.Current.Learning;
            Require(learning.SetEnabled(false) && !Find<Button>(window, "GenerateNotes").IsVisible &&
                notes.Text == "" && target.Text == "译文甲", "Disabling notes must preserve the translation");
            Require(learning.SetEnabled(true) && translator.Notes.Count == 2, "Re-enabling must not send a request");

            source.Text = "slow new draft";
            Require(pinned == "译文甲" && notes.Text == "" && notes.Visibility == Visibility.Collapsed,
                "New draft changed the pin or kept stale notes");
            Require(target.Text.Length == 0, "Editing kept the previous translation");
            Click(window, "SubmitSource");
            source.Text = "current draft";
            Click(window, "SubmitSource");
            Require(translator.Requests.Count == 3 && translator.Requests[1].Token.IsCancellationRequested,
                "New draft did not supersede pending translation");
            translator.Requests[2].Result.SetResult("当前译文");
            await Until(() => target.Text == "当前译文", "Current translation");
            translator.Requests[1].Result.SetResult("过期译文");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(target.Text == "当前译文" && HasMessage("翻译完成"), "Late translation mutated current result");

            Click(window, "GenerateNotes");
            source.Text = "changed during notes";
            Require(translator.Notes[2].Token.IsCancellationRequested, "Draft edit did not cancel notes");
            translator.Notes[2].Result.SetResult(new("旧", "旧", "旧"));
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(notes.Text == "", "Stale notes replaced current draft");

            var image = new PixelImage(2, 2, new byte[16]);
            var submit = type.GetMethod("SubmitAsync", BindingFlags.Instance | BindingFlags.NonPublic)!;
            await (Task)submit.Invoke(bench, ["", image, false])!;
            var retry = Find<Button>(window, "RetryWorkbench");
            Require(retry.Visibility == Visibility.Visible && recognizer.Inputs.SequenceEqual([image]),
                "Recognition failure did not expose retry");
            Click(window, "RetryWorkbench");
            await Until(() => translator.Requests.Count == 4, "Retry recognition, then translation");
            Require(recognizer.Inputs.SequenceEqual([image, image]) && translator.Requests[3].Text == "Recovered text",
                "Recognition retry did not reuse the original image");
            translator.Requests[3].Result.SetException(new InvalidOperationException("new failure"));
            await Until(() => retry.Visibility == Visibility.Visible, "Translation failure retry");
            Click(window, "RetryWorkbench");
            await Until(() => translator.Requests.Count == 5, "Retry translation only");
            Require(recognizer.Inputs.Count == 2 && translator.Requests[4].Text == "Recovered text",
                "Translation retry sent the image again or lost the recognized text");
            translator.Requests[4].Result.SetResult("已恢复");
            await Until(() => target.Text == "已恢复" && HasMessage("翻译完成"), "Retried translation result");

            Click(window, "SubmitSource");
            Click(window, "CancelWorkbench");
            Require(cancelButton.Visibility == Visibility.Collapsed, "Cancel remained visible after stopping translation");
            Require(translator.Requests.Count == 6 && translator.Requests[5].Token.IsCancellationRequested,
                "Cancel did not stop the active request");
            translator.Requests[5].Result.SetException(new InvalidOperationException("late failure"));
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(target.Text.Length == 0 && retry.Visibility == Visibility.Collapsed && HasMessage("已取消"),
                "Late failure after cancellation changed the workbench");
            Console.WriteLine("PASS F01: edited workbench, OCR and translation retry, cancellation and stale requests");
        }
        finally
        {
            window.Close();
        }
    }

    private sealed class RetryableOcr : ITextRecognizer
    {
        internal List<PixelImage> Inputs { get; } = [];

        public Task<string> RecognizeAsync(PixelImage image, CancellationToken cancellationToken)
        {
            Inputs.Add(image);
            return Inputs.Count == 1
                ? Task.FromException<string>(new InvalidOperationException("fixture OCR failure"))
                : Task.FromResult("Recovered text");
        }
    }
}
