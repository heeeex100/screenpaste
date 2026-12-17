using System;
using System.Net.Http;
using System.Windows;
using Dodo.Providers;
using Dodo.Windows;

namespace Dodo.Desktop;

internal static class App
{
    [STAThread]
    private static void Main()
    {
        using var instance = new SingleInstance();
        if (!instance.TryStart()) return;

        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
#pragma warning disable WPF0001
        app.ThemeMode = SystemParameters.HighContrast ? ThemeMode.System : ThemeMode.Light;
#pragma warning restore WPF0001
        var settings = new TranslationSettings();
        using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        var main=new MainWindow(() =>
        {
            DesktopCapture.FlushComposition();
            return DesktopCapture.Capture();
        }, DesktopCapture.PlaceWindow, new RecognitionOptions(), settings, new ConfiguredTranslator(client, settings),
            DesktopCapture.WindowBoundsAtCursor, DesktopCapture.WindowTargetAtCursor);
        app.MainWindow = main;
        main.AttachHistory(new PinHistoryStore(System.IO.Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "DodoScreenTranslate", "recent-pins.dat")));
        using var shell=new ShellIntegration(main,new ShellCommands(main.ShowSettings,main.StartTranslate,
            main.PinClipboard,main.RestorePins,main.GetTrayPins,() => app.Shutdown(),
            main.StartCapture,main.PinWindowAtCursor));
        main.AttachHotKeySettings(shell.CreateHotKeySettingsPanel());
        main.NotifyPinClickThrough = shell.NotifyPinClickThrough;
        main.NotifyWindowPinFailure = shell.NotifyWindowPinFailure;
        instance.Listen(app.Dispatcher, shell.RevealSettings);
        app.Run();
    }
}
