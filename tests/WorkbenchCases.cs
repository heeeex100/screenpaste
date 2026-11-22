using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Providers;

internal static partial class TranslationWindowCases
{
    private static async Task ExerciseWorkbench()
    {
        var translator = new ControlledTranslator(new MemorySettings());
        var pinned = new List<string>();
        var notes = new List<(string Source, string Translation, CancellationToken Token, TaskCompletionSource<LearningNotes> Response)>();
        Task<LearningNotes> Generate(string source, string translation, CancellationToken token)
        {
            var response = new TaskCompletionSource<LearningNotes>();
            notes.Add((source, translation, token, response));
            return response.Task;
        }
        var type = Assembly.Load("Dodo.Desktop").GetType("Dodo.Desktop.Workbench", true)!;
        var bench = (FrameworkElement)Activator.CreateInstance(type, BindingFlags.NonPublic | BindingFlags.Instance, null,
            [new FixtureOcr(), translator, (Func<string,string,CancellationToken,Task<LearningNotes>>)Generate,
                (Action)(() => { }), (Action<string>)pinned.Add], null)!;
        var window = new Window { Content = bench, ShowActivated = false, Width = 640, Height = 620 };
        window.Show();
        try
        {
            var source = Find<TextBox>(window, "WorkbenchSource");
            var target = Find<TextBox>(window, "WorkbenchTranslation");
            bool HasMessage(string text) => Elements(bench).OfType<TextBlock>().Any(block => block.Text.Contains(text));
            source.Text = "draft";
            source.Text = "revised";
            Click(window, "SubmitSource");
            Require(translator.Requests.Single().Text == "revised", "Workbench submitted an older draft");
            translator.Requests[0].Result.SetResult("译文甲");
            await Until(() => notes.Count == 1 && target.Text == "译文甲", "Translation before notes");
            Click(window, "PinWorkbenchResult");
            Require(pinned.SequenceEqual(["译文甲"]), "Pin must work while notes are pending");
            notes[0].Response.SetException(new InvalidOperationException("fixture failure"));
            await Until(() => HasMessage("笔记生成失败"), "Independent notes failure");
            Require(target.Text == "译文甲", "Notes failure lost translation");
            Click(window, "GenerateNotes");
            await Until(() => notes.Count == 2, "Independent notes retry");
            Require(translator.Requests.Count == 1 && notes[1].Source == "revised" && notes[1].Translation == "译文甲",
                "Notes retry lost original job inputs or retransmitted translation");
            notes[1].Response.SetResult(new LearningNotes("意思甲", "表达甲", "词汇甲"));
            await Until(() => HasMessage("词汇甲"), "Structured notes");
            Click(window, "GenerateNotes");
            await Until(() => notes.Count == 3, "Old pending notes");
            source.Text = "slow new draft";
            Click(window, "SubmitSource");
            source.Text = "current draft";
            Click(window, "SubmitSource");
            Require(translator.Requests.Count == 3 && translator.Requests[1].Token.IsCancellationRequested &&
                notes[2].Token.IsCancellationRequested, "New draft did not supersede pending work");
            translator.Requests[2].Result.SetResult("当前译文");
            await Until(() => notes.Count == 4, "Current notes request");
            notes[3].Response.SetResult(new LearningNotes("新句意", "新表达", "新词汇"));
            await Until(() => HasMessage("新词汇"), "Current notes update");
            notes[2].Response.SetResult(new LearningNotes("旧句意", "旧表达", "旧词汇"));
            translator.Requests[1].Result.SetResult("过期译文");
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            Require(target.Text == "当前译文" && HasMessage("新词汇") && !HasMessage("旧词汇") && notes.Count == 4,
                "Late job mutated current result");
            Console.WriteLine("PASS F01: edited workbench, independent notes failure/retry, late notes and translation discarded");
        }
        finally { window.Close(); }
    }
}
