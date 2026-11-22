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
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
#pragma warning disable WPF0001
        app.ThemeMode = ThemeMode.System;
#pragma warning restore WPF0001
        var frame = new SampleFrameSource().Load();
        var settings = new TranslationSettings();
        using var client = new HttpClient(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false });
        var main=new MainWindow(frame, new FakeTranslator(), () =>
        {
            DesktopCapture.FlushComposition();
            return DesktopCapture.Capture();
        }, DesktopCapture.PlaceWindow, new RecognitionOptions(client), settings, new ConfiguredTranslator(client, settings));
        using var shell=new ShellIntegration(main,new ShellCommands(main.ShowWorkbench,main.StartTranslate,
            main.TranslateClipboard,main.StartText,main.StartCapture,main.PinClipboard,main.RestorePins,main.Close));
        main.ConfigureHotKeys=shell.ShowHotKeySettings;
        app.Run(main);
    }
}
