using System;
using System.IO;

namespace Dodo.Desktop;

internal enum CloseBehavior { Minimize, Ask, Exit }

internal static class CloseBehaviorStore
{
    private static readonly string SettingsPath = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "DodoScreenTranslate", "close-behavior.txt");

    internal static CloseBehavior Load()
    {
        try
        {
            return File.ReadAllText(SettingsPath).Trim() switch
            {
                nameof(CloseBehavior.Ask) => CloseBehavior.Ask,
                nameof(CloseBehavior.Exit) => CloseBehavior.Exit,
                _ => CloseBehavior.Minimize
            };
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            return CloseBehavior.Minimize;
        }
    }

    internal static bool TrySave(CloseBehavior behavior)
    {
        string directory = Path.GetDirectoryName(SettingsPath)!;
        string staging = Path.Combine(directory, $".close-behavior-{Guid.NewGuid():N}.tmp");
        try
        {
            Directory.CreateDirectory(directory);
            File.WriteAllText(staging, behavior.ToString());
            File.Move(staging, SettingsPath, overwrite: true);
            return true;
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            try { File.Delete(staging); }
            catch (Exception cleanup) when (cleanup is IOException or UnauthorizedAccessException) { }
            return false;
        }
    }
}
