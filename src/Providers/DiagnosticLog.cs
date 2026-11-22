using System.Diagnostics.Tracing;
using System.Globalization;

namespace Dodo.Providers;

public enum DiagnosticStage { Ocr, Vision, Translation, Notes }
public enum DiagnosticOutcome { Success, Cancelled, Timeout, HttpError, NetworkError, InvalidResponse, Failed }

public static class DiagnosticLog
{
    private const long FileLimit = 256 * 1024;
    private static readonly object FileGate = new();
    public static string DirectoryPath { get; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DodoScreenTranslate", "Logs");

    public static void Record(Guid operationId, DiagnosticStage stage, long elapsedMs, int httpStatus, DiagnosticOutcome outcome)
    {
        string stageName = stage.ToString();
        string outcomeName = outcome.ToString();
        string operation = operationId.ToString("D");
        DiagnosticEvents.Instance.Operation(operation, stageName, elapsedMs, httpStatus, outcomeName);

        string line = string.Create(CultureInfo.InvariantCulture,
            $"{DateTimeOffset.UtcNow:O}\t{operation}\t{stageName}\t{elapsedMs}\t{httpStatus}\t{outcomeName}{Environment.NewLine}");
        try
        {
            lock (FileGate)
            {
                Directory.CreateDirectory(DirectoryPath);
                string current = Path.Combine(DirectoryPath, "operation.log");
                if (File.Exists(current) && new FileInfo(current).Length >= FileLimit)
                {
                    string previous = Path.Combine(DirectoryPath, "operation.1.log");
                    if (File.Exists(previous))
                        File.Move(previous, Path.Combine(DirectoryPath, "operation.2.log"), overwrite: true);
                    File.Move(current, previous, overwrite: true);
                }
                File.AppendAllText(current, line);
            }
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    [EventSource(Name = "Dodo-ScreenTranslate")]
    private sealed class DiagnosticEvents : EventSource
    {
        internal static readonly DiagnosticEvents Instance = new();

        [Event(1, Level = EventLevel.Informational)]
        public void Operation(string operationId, string stage, long elapsedMs, int httpStatus, string outcome)
        {
            if (IsEnabled())
                WriteEvent(1, operationId, stage, elapsedMs, httpStatus, outcome);
        }
    }
}
