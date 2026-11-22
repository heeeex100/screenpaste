using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Providers;
using System.Threading;
using System.Windows.Media.Imaging;

namespace Dodo.Desktop;

public sealed class MainWindow : Window
{
    private readonly Workbench work;
    private readonly TabControl tabs = new();
    private readonly SemaphoreSlim captureGate = new(1,1);
    private long operation;
    private enum CaptureGoal { Pin, Translate, Text }
    internal Action? ConfigureHotKeys {get;set;}
    private const string SelectionPrompt = "拖动画框，选择要处理的区域";
    private const string ResultPrompt = "按 Enter 或点击确认翻译。";
    private readonly ITranslator translator;
    private readonly Func<IReadOnlyList<MonitorFrame>> capture;
    private readonly Action<IntPtr, MonitorFrame> placeWindow;
    private readonly ITextRecognizer recognizer;
    private readonly ITranslationSettings settings;
    private readonly ITranslator liveTranslator;
    private readonly SelectionSession session;
    private readonly SelectionSurface surface;
    private readonly Button confirm = DesktopStyle.Action("确认翻译", "ConfirmButton", primary: true);
    private readonly Button pin = DesktopStyle.Action("钉住", "PinButton");
    private readonly Button clear = DesktopStyle.Action("取消选区", "ClearSelectionButton");
    private readonly Button captureDesktop = DesktopStyle.Action("截取桌面", "CaptureDesktopButton");
    private readonly Button translationSettings = DesktopStyle.Action("翻译设置", "TranslationSettingsButton");
    private readonly TextBlock selectionStatus = DesktopStyle.Label(SelectionPrompt, 13, DesktopStyle.Muted);
    private readonly TextBlock pinCount = DesktopStyle.Label("贴图 0 张", 13, DesktopStyle.Muted);
    private readonly TextBlock result = DesktopStyle.Label(ResultPrompt, 16, DesktopStyle.Muted);
    private readonly HashSet<PinWindow> pins = new();
    private long selectionVersion;
    private bool translationPending;
    private int nextPinNumber;
    private DesktopSelection? desktopSelection;
    private bool closed;

    public MainWindow(SampleFrame frame, ITranslator translator, Func<IReadOnlyList<MonitorFrame>> capture,
        Action<IntPtr, MonitorFrame> placeWindow, ITextRecognizer recognizer, ITranslationSettings settings,
        ITranslator liveTranslator, Func<string,string,CancellationToken,Task<LearningNotes>>? generateNotes=null)
    {
        this.translator = translator;
        this.capture = capture;
        this.placeWindow = placeWindow;
        this.recognizer = recognizer;
        this.settings = settings;
        this.liveTranslator = liveTranslator;
        session = new SelectionSession(frame, translator);
        surface = new SelectionSurface(frame.Image);

        Title = "多多翻译";
        FontFamily = DesktopStyle.Font;
        Background = DesktopStyle.Background;
        var workArea = SystemParameters.WorkArea;
        MinWidth = Math.Min(560, workArea.Width);
        MinHeight = Math.Min(536, workArea.Height);
        Width = Math.Clamp(workArea.Width - 40, MinWidth, 1020);
        Height = Math.Clamp(workArea.Height - 40, MinHeight, 700);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        UseLayoutRounding = true;
        AutomationProperties.SetAutomationId(this, "MainWindow");
        AutomationProperties.SetAutomationId(selectionStatus, "SelectionStatus");
        AutomationProperties.SetAutomationId(pinCount, "PinCount");
        AutomationProperties.SetAutomationId(result, "TranslationResult");
        AutomationProperties.SetLiveSetting(result, AutomationLiveSetting.Polite);

        work = new Workbench(recognizer,liveTranslator,generateNotes,StartTranslate,
            text => ShowPin(new PinWindow(text,++nextPinNumber)));
        Content = CreateLayout(frame.Image.Width, frame.Image.Height);
        surface.SelectionStarted += () => ResetSession("正在框选…");
        surface.SelectionCompleted += CommitSelection;
        confirm.Click += async (_, _) => await ConfirmAsync();
        pin.Click += (_, _) => PinSelection();
        clear.Click += (_, _) => ClearSelection();
        captureDesktop.Click += (_, _) => StartCapture();
        translationSettings.Click += (_, _) => new TranslationSettingsWindow(settings) { Owner = this }.ShowDialog();
        PreviewKeyDown += HandleKeyDown;
        Loaded += (_, _) => surface.Focus();
        UpdateActions();
    }

    protected override void OnClosed(EventArgs e)
    {
        closed = true;
        operation++;
        work.Cancel();
        desktopSelection?.Cancel();
        selectionVersion++;
        session.Clear();
        foreach (var pinWindow in new List<PinWindow>(pins))
        {
            pinWindow.Close();
        }
        base.OnClosed(e);
    }

    private Grid CreateLayout(int imageWidth, int imageHeight)
    {
        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var heading = DesktopStyle.Label(Title, 24, DesktopStyle.Ink, emphasized: true);
        heading.VerticalAlignment = VerticalAlignment.Center;
        var header = new DockPanel();
        translationSettings.VerticalAlignment = VerticalAlignment.Center;
        translationSettings.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(translationSettings, Dock.Right);
        header.Children.Add(translationSettings);
        captureDesktop.VerticalAlignment = VerticalAlignment.Center;
        captureDesktop.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(captureDesktop, Dock.Right);
        header.Children.Add(captureDesktop);
        header.Children.Add(heading);
        root.Children.Add(new Border
        {
            Child = header,
            Padding = new Thickness(20, 12, 20, 12),
            Background = DesktopStyle.Surface,
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 0, 0, 1)
        });

        var content = new Grid { Margin = new Thickness(20, 18, 20, 0) };
        content.ColumnDefinitions.Add(new ColumnDefinition());
        content.ColumnDefinitions.Add(new ColumnDefinition());
        content.RowDefinitions.Add(new RowDefinition());
        content.RowDefinitions.Add(new RowDefinition());

        var captureCard = DesktopStyle.Card(CreateCapturePanel(imageWidth, imageHeight));
        var resultCard = DesktopStyle.Card(CreateResultPanel());
        content.Children.Add(captureCard);
        content.Children.Add(resultCard);
        content.SizeChanged += (_, e) => ArrangeCards(content, resultCard, e.NewSize);
        ArrangeCards(content, resultCard, new Size(Width, Height));

        var live = new DockPanel { Background = DesktopStyle.Background };
        var controls = new StackPanel { Margin = new Thickness(20, 12, 20, 0) };
        var commands = new WrapPanel();
        var preferences = new WrapPanel { Margin = new Thickness(0, 4, 0, 0) };
        controls.Children.Add(commands);
        controls.Children.Add(preferences);
        DockPanel.SetDock(controls, Dock.Top);
        live.Children.Add(controls);
        Workbench.Add(commands,"框选翻译","CaptureTranslate",StartTranslate, primary: true);
        Workbench.Add(commands,"翻译剪贴板","TranslateClipboard",TranslateClipboard);
        Workbench.Add(commands,"仅识别","CaptureText",StartText);
        Workbench.Add(commands,"剪贴板贴图","PinClipboard",PinClipboard);
        Workbench.Add(preferences,"图片识别设置","RecognitionSettings",()=> {
            try { (recognizer as RecognitionOptions)?.Configure(this); } catch(Exception){work.Message("无法读取识别设置。");}
        }, quiet: true);
        Workbench.Add(preferences,"快捷键","HotKeySettings",()=>ConfigureHotKeys?.Invoke(), quiet: true);
        Workbench.Add(preferences,"打开日志","OpenLogs",()=> {
            try {
                System.IO.Directory.CreateDirectory(DiagnosticLog.DirectoryPath);
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(DiagnosticLog.DirectoryPath) { UseShellExecute=true });
            } catch(Exception) {work.Message("无法打开日志目录。");}
        }, quiet: true);
        Workbench.Add(preferences,"隐藏到托盘","HideToTray",Hide, quiet: true);
        live.Children.Add(work);
        tabs.Items.Add(new TabItem {Header="翻译",Content=live});
        var demo=new TabItem {Header="样例演示", Content=content};
        AutomationProperties.SetAutomationId(demo,"DemoTab");
        tabs.Items.Add(demo);
        tabs.SelectedIndex=0;
        Grid.SetRow(tabs, 1);
        root.Children.Add(tabs);

        var footer = new DockPanel { Margin = new Thickness(20, 8, 20, 12), LastChildFill = true };
        pinCount.Margin = new Thickness(12, 0, 0, 0);
        DockPanel.SetDock(pinCount, Dock.Right);
        footer.Children.Add(pinCount);
        var statusStyle = new Style(typeof(TextBlock));
        statusStyle.Setters.Add(new Setter(VisibilityProperty, Visibility.Collapsed));
        var demoSelected = new DataTrigger
        {
            Binding = new System.Windows.Data.Binding(nameof(TabItem.IsSelected)) { Source = demo }, Value = true
        };
        demoSelected.Setters.Add(new Setter(VisibilityProperty, Visibility.Visible));
        statusStyle.Triggers.Add(demoSelected);
        selectionStatus.Style = statusStyle;
        footer.Children.Add(selectionStatus);
        Grid.SetRow(footer, 2);
        root.Children.Add(footer);
        return root;
    }

    private static void ArrangeCards(Grid grid, Border resultCard, Size available)
    {
        var stacked = available.Width < 480 || (available.Width < 715 && available.Height >= 455);
        var sidebarWidth = Math.Clamp(available.Width * 0.31, 154, 267);
        grid.ColumnDefinitions[0].Width = new GridLength(1, GridUnitType.Star);
        grid.ColumnDefinitions[1].Width = new GridLength(stacked ? 0 : sidebarWidth);
        grid.RowDefinitions[0].Height = new GridLength(1, GridUnitType.Star);
        grid.RowDefinitions[1].Height = new GridLength(stacked ? 124 : 0);
        Grid.SetColumn(resultCard, stacked ? 0 : 1);
        Grid.SetRow(resultCard, stacked ? 1 : 0);
        resultCard.Margin = stacked ? new Thickness(0, 10, 0, 0) : new Thickness(12, 0, 0, 0);
    }

    private Grid CreateCapturePanel(int imageWidth, int imageHeight)
    {
        var panel = new Grid();
        panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        panel.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var heading = new DockPanel { Margin = new Thickness(0, 0, 0, 12), LastChildFill = true };
        var imageSize = DesktopStyle.Label($"{imageWidth} × {imageHeight} 像素", 12, DesktopStyle.Muted);
        imageSize.VerticalAlignment = VerticalAlignment.Center;
        DockPanel.SetDock(imageSize, Dock.Right);
        heading.Children.Add(imageSize);
        heading.Children.Add(DesktopStyle.Label("样例截图", 17, DesktopStyle.Ink, emphasized: true));
        panel.Children.Add(heading);

        var viewport = new Border
        {
            Background = DesktopStyle.Pale,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(8),
            ClipToBounds = true,
            Child = new Viewbox
            {
                Child = surface,
                Stretch = Stretch.Uniform
            }
        };
        Grid.SetRow(viewport, 1);
        panel.Children.Add(viewport);

        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Margin = new Thickness(0, 12, 0, 0)
        };
        confirm.Margin = new Thickness(0, 0, 8, 0);
        pin.Margin = new Thickness(0, 0, 8, 0);
        actions.Children.Add(confirm);
        actions.Children.Add(pin);
        actions.Children.Add(clear);
        Grid.SetRow(actions, 2);
        panel.Children.Add(actions);
        return panel;
    }

    private Grid CreateResultPanel()
    {
        var panel = new Grid();
        panel.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        panel.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        panel.Children.Add(DesktopStyle.Label("翻译结果", 17, DesktopStyle.Ink, emphasized: true));
        var scroll = new ScrollViewer
        {
            Content = result,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Margin = new Thickness(0, 10, 0, 0)
        };
        Grid.SetRow(scroll, 1);
        panel.Children.Add(scroll);
        return panel;
    }

    private void CommitSelection(Int32Rect area)
    {
        if (area.HasArea)
        {
            session.SetSelection(area.X, area.Y, area.X + area.Width, area.Y + area.Height);
        }
        selectionStatus.Text = session.HasSelection
            ? $"已框选 {area.Width} × {area.Height} 像素"
            : "请拖动框出有面积的选区";
        UpdateActions();
    }

    private void ClearSelection()
    {
        surface.Clear();
        ResetSession(SelectionPrompt);
        surface.Focus();
    }

    private void ResetSession(string status)
    {
        selectionVersion++;
        session.Clear();
        translationPending = false;
        result.Text = ResultPrompt;
        result.Foreground = DesktopStyle.Muted;
        selectionStatus.Text = status;
        UpdateActions();
    }

    private void UpdateActions()
    {
        confirm.IsEnabled = session.HasSelection && !translationPending;
        pin.IsEnabled = session.HasSelection;
        clear.IsEnabled = session.HasSelection || surface.IsSelecting;
    }

    private async void HandleKeyDown(object sender, KeyEventArgs e)
    {
        if (tabs.SelectedIndex != 1) return;
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            ClearSelection();
        }
        else if (e.Key == Key.Enter && session.HasSelection)
        {
            e.Handled = true;
            if (!e.IsRepeat)
            {
                await ConfirmAsync();
            }
        }
    }

    private async Task ConfirmAsync()
    {
        if (!session.HasSelection || translationPending)
        {
            return;
        }

        var version = selectionVersion;
        translationPending = true;
        UpdateActions();
        result.Text = "正在翻译…";
        result.Foreground = DesktopStyle.Muted;

        try
        {
            var translation = await session.ConfirmAsync();
            SetResult(version, translation, DesktopStyle.Ink);
        }
        catch (OperationCanceledException)
        {
            SetResult(version, "翻译已取消。", DesktopStyle.Muted);
        }
        catch (Exception)
        {
            SetResult(version, "翻译失败，请重试。", DesktopStyle.Muted);
        }
        finally
        {
            if (version == selectionVersion)
            {
                translationPending = false;
                UpdateActions();
            }
        }
    }

    private void SetResult(long version, string text, Brush color)
    {
        if (version == selectionVersion)
        {
            result.Text = text;
            result.Foreground = color;
        }
    }

    private void PinSelection()
    {
        if (!session.HasSelection)
        {
            return;
        }

        ShowPin(new PinWindow(session.Pin(), translator, ++nextPinNumber));
        ClearSelection();
    }

    internal void ShowWorkbench() { Show(); if(WindowState==WindowState.Minimized) WindowState=WindowState.Normal; Activate(); tabs.SelectedIndex=0; }
    internal void StartTranslate() => BeginCapture(CaptureGoal.Translate);
    internal void StartText() => BeginCapture(CaptureGoal.Text);
    internal void StartCapture() => BeginCapture(CaptureGoal.Pin);
    internal void RestorePins()
    {
        if (captureGate.CurrentCount != 0) PinWindow.RestoreAllInteraction();
    }
    private async void BeginCapture(CaptureGoal goal)
    {
        var version=++operation;
        desktopSelection?.Cancel();
        work.Cancel();
        PixelImage? snapshot;
        await captureGate.WaitAsync();
        try {
            if(closed || operation!=version) return;
            snapshot=await CaptureDesktopAsync(goal,version);
        } finally {captureGate.Release();}
        if(snapshot is null || closed || operation!=version) return;
        if(goal==CaptureGoal.Pin) {
            ShowPin(new PinWindow(snapshot,recognizer,liveTranslator,settings,++nextPinNumber));
            selectionStatus.Text=$"已钉住 {snapshot.Width} × {snapshot.Height} 像素的桌面截图";
            work.Message(selectionStatus.Text);
        } else {ShowWorkbench(); await work.SubmitAsync("",snapshot,goal==CaptureGoal.Text);}
    }
    internal async void TranslateClipboard()
    {
        operation++; desktopSelection?.Cancel(); work.Cancel(); ShowWorkbench();
        try {
            var image=Clipboard.ContainsImage()? Clipboard.GetImage():null;
            if(image is not null) {
                var bgra=new FormatConvertedBitmap(image,PixelFormats.Bgra32,null,0);
                int stride=checked(bgra.PixelWidth*4);
                byte[] pixels=new byte[checked(stride*bgra.PixelHeight)];
                bgra.CopyPixels(pixels,stride,0);
                await work.SubmitAsync("",new PixelImage(bgra.PixelWidth,bgra.PixelHeight,pixels));
            } else if(Clipboard.ContainsText()) await work.SubmitAsync(Clipboard.GetText());
            else work.Message("剪贴板中没有图片或文字。");
        } catch(Exception){work.Message("读取剪贴板失败，请重试。");}
    }
    internal void PinClipboard()
    {
        try {
            var p=PinWindow.FromClipboard(recognizer,liveTranslator,settings,++nextPinNumber);
            if(p is not null) ShowPin(p); else {ShowWorkbench();work.Message("剪贴板中没有可钉住的图片或文字。");}
        } catch(Exception) {ShowWorkbench();work.Message("剪贴板暂不可用。");}
    }
    private async Task<PixelImage?> CaptureDesktopAsync(CaptureGoal goal,long version)
    {
        var foreground = GetForegroundWindow();
        bool wasVisible = IsVisible;
        captureDesktop.IsEnabled = false;
        var hiddenPins = new List<PinWindow>();
        PixelImage? snapshot = null;
        try
        {
            foreach (var existingPin in pins)
            {
                if (existingPin.IsVisible)
                {
                    hiddenPins.Add(existingPin);
                    existingPin.Hide();
                }
            }
            Hide();
            await Dispatcher.Yield(DispatcherPriority.ApplicationIdle);
            if (closed || operation!=version)
            {
                return null;
            }

            var frames = capture();
            if (frames.Count == 0)
            {
                throw new InvalidOperationException("没有可截取的显示器。");
            }
            desktopSelection = new DesktopSelection(frames, placeWindow, goal switch {
                CaptureGoal.Translate=>"翻译", CaptureGoal.Text=>"识别", _=>"截图"});
            snapshot = await desktopSelection.SelectAsync();
        }
        catch (Exception)
        {
            selectionStatus.Text = "截取桌面已中断，请重试。";
            work.Message(selectionStatus.Text);
        }
        finally
        {
            desktopSelection?.Cancel();
            desktopSelection = null;
            captureDesktop.IsEnabled = true;
            if (!closed)
            {
                foreach (var existingPin in hiddenPins)
                {
                    if (pins.Contains(existingPin))
                    {
                        existingPin.Show();
                    }
                }
                if (wasVisible) Show();
                if (operation == version && foreground != IntPtr.Zero)
                    SetForegroundWindow(foreground);
            }
        }

        return snapshot;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr handle);

    private void ShowPin(PinWindow pinWindow)
    {
        pinWindow.OpenTextInWorkbench+=text=>{ShowWorkbench();work.OpenDraft(text);};
        pinWindow.WindowStartupLocation = WindowStartupLocation.Manual;
        pinWindow.ShowActivated = false;
        var workArea = SystemParameters.WorkArea;
        var offset = (pins.Count % 5) * 24;
        var besideMainWindow = Left + ActualWidth + 12;
        pinWindow.Left = besideMainWindow + pinWindow.Width + offset <= workArea.Right
            ? besideMainWindow + offset
            : Math.Max(workArea.Left, workArea.Right - pinWindow.Width - 16 - offset);
        pinWindow.Top = workArea.Top + 14 + offset;
        pinWindow.Closed += (_, _) =>
        {
            pins.Remove(pinWindow);
            UpdatePinCount();
        };

        pinWindow.Show();
        pins.Add(pinWindow);
        UpdatePinCount();
    }

    private void UpdatePinCount() => pinCount.Text = $"贴图 {pins.Count} 张";
}
