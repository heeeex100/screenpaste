using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using Dodo.Core;
using Dodo.Providers;
using Dodo.Windows;

namespace Dodo.Desktop;

public sealed class MainWindow : Window
{
    private const int WmSysCommand = 0x0112;
    private const int ScClose = 0xF060;
    private const string CloseBehaviorSaveError = "无法保存关闭行为设置。";

    private enum CaptureGoal { Pin, Translate }
    private readonly Workbench work;
    private readonly FrameworkElement settingsView;
    private readonly ContentControl shortcutSection = new()
    {
        Visibility = Visibility.Collapsed,
        HorizontalContentAlignment = HorizontalAlignment.Stretch
    };
    private readonly FrameworkElement workbench;
    private HotKeySettingsPanel? shortcutPanel;
    private readonly SemaphoreSlim captureGate = new(1, 1);
    private readonly Func<IReadOnlyList<MonitorFrame>> capture;
    private readonly Action<IntPtr, MonitorFrame> placeWindow;
    private readonly Func<PixelRect?>? windowBoundsAtCursor;
    private readonly Func<DesktopWindowTarget?>? windowTargetAtCursor;
    private readonly ITextRecognizer recognizer;
    private readonly ITranslationSettings settings;
    private readonly ITranslator liveTranslator;
    private readonly TextBlock status = DesktopStyle.Label("", 13, DesktopStyle.Muted);
    private readonly HashSet<PinWindow> pins = new();
    private readonly HashSet<PinWindow> temporarilyHidden = new();
    internal bool HasTemporaryPins => temporarilyHidden.Count > 0;
    internal bool HasVisiblePins => pins.Any(p => p.IsVisible);
    internal bool HasHiddenPins => pins.Any(p => !p.IsVisible && !temporarilyHidden.Contains(p));
    internal bool HasClickThrough => pins.Any(p => p.IsClickThrough);
    internal sealed record RecentPin(int Number, DateTime Time, PixelImage Image, double Left, double Top);
    private PinHistoryStore? historyStore;
    private readonly CheckBox rememberHistory = new()
    {
        Content = "退出后保留最近关闭的贴图", Foreground = DesktopStyle.Ink,
        FontSize = 14, Margin = new Thickness(0, 12, 0, 6), VerticalContentAlignment = VerticalAlignment.Center
    };
    private readonly List<RecentPin> recentPins = new();
    internal IReadOnlyList<RecentPin> RecentPins => recentPins;
    private long operation;
    private IntPtr captureReturnWindow;
    private int nextPinNumber;
    private DesktopSelection? desktopSelection;
    private ScrollCaptureWindow? scrollSession;
    private (PixelRect Area, PixelRect[] Displays)? lastCapture;
    private bool closed;
    private bool confirmingClose;
    private bool showSettingsAfterCapture;
    private CloseBehavior closeBehavior = CloseBehaviorStore.Load();

    internal Action<int>? NotifyPinClickThrough { get; set; }
    internal Action<string>? NotifyWindowPinFailure { get; set; }

    public MainWindow(Func<IReadOnlyList<MonitorFrame>> capture, Action<IntPtr, MonitorFrame> placeWindow,
        ITextRecognizer recognizer, ITranslationSettings settings, ITranslator liveTranslator,
        Func<PixelRect?>? windowBoundsAtCursor = null, Func<DesktopWindowTarget?>? windowTargetAtCursor = null)
    {
        this.capture = capture;
        this.placeWindow = placeWindow;
        this.recognizer = recognizer;
        this.settings = settings;
        this.liveTranslator = liveTranslator;
        this.windowBoundsAtCursor = windowBoundsAtCursor;
        this.windowTargetAtCursor = windowTargetAtCursor;
        DesktopStyle.Dialog(this);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        AutomationProperties.SetAutomationId(this, "MainWindow");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        CollapseEmpty(status);
        work = new Workbench(recognizer, liveTranslator, StartTranslate);
        settingsView = BuildSettingsView();
        work.PinTranslation = PinTranslation;
        work.PreviewClipboardImage = image =>
        {
            if (PluginCatalog.Current.Translation.Enabled && liveTranslator is ConfiguredTranslator vision)
                PluginCatalog.Current.Translation.CreatePreview(image, settings, vision).Show();
            else
                work.Message("请先在设置中启用图片翻译插件。");
        };
        workbench = BuildWorkbench();
        SelectSettings();
    }

    internal void AttachHotKeySettings(HotKeySettingsPanel panel)
    {
        shortcutPanel = panel;
        shortcutSection.Content = panel;
        shortcutSection.Visibility = Visibility.Visible;
        Deactivated += (_, _) => panel.CancelRecording();
        StateChanged += (_, _) =>
        {
            if (WindowState == WindowState.Minimized)
                panel.CancelRecording();
        };
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        if (PresentationSource.FromVisual(this) is HwndSource source)
            source.AddHook(HandleSystemCommand);
    }

    private IntPtr HandleSystemCommand(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message == WmSysCommand && (wParam.ToInt64() & 0xFFF0) == ScClose)
        {
            if (closeBehavior == CloseBehavior.Exit) return IntPtr.Zero;
            handled = true;
            if (closed) return IntPtr.Zero;
            if (closeBehavior == CloseBehavior.Minimize)
            {
                WindowState = WindowState.Minimized;
            }
            else if (!confirmingClose)
            {
                confirmingClose = true;
                _ = Dispatcher.InvokeAsync(ConfirmClose);
            }
        }

        return IntPtr.Zero;
    }

    private void ConfirmClose()
    {
        try
        {
            if (closed) return;
            var dialog = new CloseConfirmationWindow(this);
            if (dialog.ShowDialog() != true || closed) return;

            if (dialog.ExitRequested) Close();
            else WindowState = WindowState.Minimized;
        }
        finally
        {
            confirmingClose = false;
        }
    }

    protected override void OnClosed(EventArgs e)
    {
        closed = true;
        operation++;
        work.Cancel();
        desktopSelection?.Cancel();
        scrollSession?.Close();
        if (historyStore is { Enabled: true } store && rememberHistory.IsChecked == true)
        {
            try { store.Save(recentPins); }
            catch (Exception error) when (PinHistoryStore.StorageError(error))
            {
                MessageBox.Show("本次贴图历史未能保存。", "Capin", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }
        recentPins.Clear();
        foreach (var window in pins.ToArray()) window.Close();
        base.OnClosed(e);
    }

    private FrameworkElement BuildSettingsView()
    {
        var layout = new Grid();
        layout.ColumnDefinitions.Add(new() { Width = new GridLength(1, GridUnitType.Star), MaxWidth = 180 });
        layout.ColumnDefinitions.Add(new() { Width = new GridLength(3, GridUnitType.Star) });

        var navigation = new StackPanel { Margin = new Thickness(12, 18, 12, 16) };
        var navigationScroll = new ScrollViewer
        {
            Content = navigation,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        layout.Children.Add(new Border
        {
            Background = DesktopStyle.SettingsNavigationBackground,
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 0, 1, 0),
            Child = navigationScroll
        });

        var page = new ScrollViewer
        {
            Margin = new Thickness(24, 20, 20, 16),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled
        };
        AutomationProperties.SetAutomationId(page, "SettingsView");
        Grid.SetColumn(page, 1);
        layout.Children.Add(page);
        var general = BuildGeneralSettings();
        Button? selected = null;
        var generalButton = AddPage("常规", "GeneralSettings", () => general);
        AddPage("快捷键", "HotKeySettings", () => shortcutSection);
        navigation.Children.Add(new Border { Height = 1, Background = DesktopStyle.Line, Margin = new Thickness(8, 10, 8, 12) });
        Button? serviceButton = null;
        FrameworkElement Service() => new TranslationSettingsForm(settings);
        AddPage("插件", "Plugins", () => new PluginsPage(() =>
            SelectPage(serviceButton!, "TranslationSettings", Service)));
        serviceButton = AddPage("模型服务", "TranslationSettings", Service);
        void SyncService() => serviceButton.Visibility = PluginCatalog.Current.Translation.Enabled
            ? Visibility.Visible : Visibility.Collapsed;
        navigation.Loaded += (_, _) => { SyncService(); PluginCatalog.Current.Translation.Changed += SyncService; };
        navigation.Unloaded += (_, _) => PluginCatalog.Current.Translation.Changed -= SyncService;
        SelectPage(generalButton, "GeneralSettings", () => general);
        return layout;

        Button AddPage(string label, string id, Func<FrameworkElement> create)
        {
            var button = DesktopStyle.Action(label, id + "Nav");
            DesktopStyle.SetNavigationSelection(button, selected: false);
            var glyph = id switch
            {
                "GeneralSettings" => "M1 5H5 M11 5H21 M5 5A3 3 0 1 0 11 5A3 3 0 1 0 5 5 M1 17H11 M17 17H21 M11 17A3 3 0 1 0 17 17A3 3 0 1 0 11 17",
                "HotKeySettings" => "M3 4H21Q23 4 23 6V18Q23 20 21 20H3Q1 20 1 18V6Q1 4 3 4Z M5 8H6 M10 8H11 M15 8H16 M19 8H19.5 M5 12H6 M10 12H11 M15 12H16 M19 12H19.5 M8 16H16",
                "Plugins" => "M2 2H10V10H2Z M14 2H22V10H14Z M2 14H10V22H2Z M18 14V22 M14 18H22",
                "TranslationSettings" => "M1 4H14 M7 1V4 M11 4Q10 13 2 17 M4 8Q6 12 10 14 M12 21L17 9L22 21 M14 17H20",
                _ => throw new ArgumentOutOfRangeException(nameof(id))
            };
            var content = new DockPanel();
            var icon = DesktopStyle.ActionIcon(glyph, button.Foreground);
            icon.SetBinding(System.Windows.Shapes.Shape.StrokeProperty,
                new System.Windows.Data.Binding(nameof(Button.Foreground)) { Source = button });
            content.Children.Add(icon);
            content.Children.Add(new TextBlock { Text = label, TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center });
            button.Content = content;
            AutomationProperties.SetName(button, label);
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            button.HorizontalContentAlignment = HorizontalAlignment.Left;
            button.Padding = new Thickness(10, 4, 4, 4);
            button.Margin = new Thickness(0, 0, 0, 4);
            button.Click += (_, _) => SelectPage(button, id, create);
            navigation.Children.Add(button);
            return button;
        }

        void SelectPage(Button button, string id, Func<FrameworkElement> create)
        {
            if (selected == button) return;
            if (selected is not null)
            {
                DesktopStyle.SetNavigationSelection(selected, selected: false);
                AutomationProperties.SetItemStatus(selected, string.Empty);
            }
            selected = button;
            DesktopStyle.SetNavigationSelection(button, selected: true);
            AutomationProperties.SetItemStatus(button, "当前页面");
            var content = new ContentControl
            {
                Content = create(),
                HorizontalContentAlignment = HorizontalAlignment.Stretch
            };
            AutomationProperties.SetAutomationId(content, id + "Page");
            if (page.Content is ContentControl previous)
            {
                if (previous.Content == shortcutSection) shortcutPanel?.CancelRecording();
                previous.Content = null;
            }
            page.Content = content;
            page.ScrollToTop();
        }
    }

    private FrameworkElement BuildGeneralSettings()
    {
        var general = new StackPanel();
        general.Children.Add(DesktopStyle.Heading("常规"));
        var behavior = new ComboBox
        {
            ItemsSource = new[] { "最小化到任务栏", "询问", "退出" },
            SelectedIndex = (int)closeBehavior
        };
        var description = DesktopStyle.Description(DescribeCloseBehavior(closeBehavior));
        AutomationProperties.SetAutomationId(description, "CloseBehaviorDescription");
        behavior.SelectionChanged += (_, _) =>
        {
            if (behavior.SelectedIndex < 0 || behavior.SelectedIndex == (int)closeBehavior) return;
            var selected = (CloseBehavior)behavior.SelectedIndex;
            if (CloseBehaviorStore.TrySave(selected))
            {
                closeBehavior = selected;
                description.Text = DescribeCloseBehavior(closeBehavior);
                if (status.Text == CloseBehaviorSaveError) status.Text = "";
            }
            else
            {
                status.Text = CloseBehaviorSaveError;
                behavior.SelectedIndex = (int)closeBehavior;
            }
        };
        general.Children.Add(DesktopStyle.Preference("关闭窗口时", description, behavior, "CloseBehavior"));
        if (recognizer is RecognitionOptions options) general.Children.Add(options.BuildSettingsForm());
        status.Margin = new Thickness(0, 6, 0, 0);
        general.Children.Add(status);
        general.Children.Add(new Border { Height = 1, Background = DesktopStyle.Line, Margin = new Thickness(0, 22, 0, 18) });
        general.Children.Add(DesktopStyle.Label("最近关闭", 14, DesktopStyle.Ink, emphasized: true));
        general.Children.Add(DesktopStyle.Description("右键托盘图标，可恢复最近关闭的 10 张贴图。默认退出时清空。"));
        AutomationProperties.SetAutomationId(rememberHistory, "RememberPinHistory");
        general.Children.Add(rememberHistory);
        general.Children.Add(DesktopStyle.Description("正常退出时，用当前 Windows 账户加密保存图片和位置。关闭此选项会删除本地记录。"));
        rememberHistory.ToolTip = "按原图像素计算，单张最多 160 MiB，共 512 MiB。优先保存最近关闭的贴图。";
        return general;
    }

    private static string DescribeCloseBehavior(CloseBehavior behavior) => behavior switch
    {
        CloseBehavior.Ask => "关闭时询问是最小化还是退出。",
        CloseBehavior.Exit => "退出 Capin 并关闭所有贴图。",
        _ => "Capin 继续运行，可从任务栏或托盘恢复设置。"
    };

    private void ShowTranslationSettings() =>
        new TranslationSettingsWindow(settings) { Owner = this }.ShowDialog();

    private void ConfigureRecognition(Action<string> report)
    {
        try { (recognizer as RecognitionOptions)?.Configure(this); }
        catch (Exception) { report("无法读取识别设置。"); }
    }

    private static void CollapseEmpty(TextBlock text)
    {
        var style = new Style(typeof(TextBlock));
        var trigger = new Trigger { Property = TextBlock.TextProperty, Value = "" };
        trigger.Setters.Add(new Setter(VisibilityProperty, Visibility.Collapsed));
        style.Triggers.Add(trigger);
        text.Style = style;
    }

    private FrameworkElement BuildWorkbench()
    {
        var layout = new DockPanel();
        var header = new Grid { Margin = new Thickness(20, 8, 20, 4) };
        header.ColumnDefinitions.Add(new ColumnDefinition());
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        DockPanel.SetDock(header, Dock.Top);
        layout.Children.Add(header);
        var actions = new WrapPanel();
        header.Children.Add(actions);
        var settingsActions = new WrapPanel { HorizontalAlignment = HorizontalAlignment.Right };
        Grid.SetColumn(settingsActions, 1);
        header.Children.Add(settingsActions);
        Workbench.Add(actions, "设置", "OpenSettingsButton", SelectSettings, quiet: true);
        Workbench.Add(actions, "翻译", "CaptureTranslate", StartTranslate, quiet: true);
        Workbench.Add(settingsActions, "翻译设置", "TranslationSettingsButton", ShowTranslationSettings, quiet: true);
        Workbench.Add(settingsActions, "OCR 语言", "RecognitionSettings",
            () => ConfigureRecognition(work.Message), quiet: true);
        var more = DesktopStyle.Action("更多", "WorkbenchOptionsButton", quiet: true);
        more.Margin = new Thickness(0, 4, 0, 0);
        var menu = DesktopStyle.Menu();
        more.ContextMenu = menu;
        more.Click += (_, _) =>
        {
            more.Focus();
            menu.PlacementTarget = more;
            menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
            menu.IsOpen = true;
        };
        settingsActions.Children.Add(more);

        AddMenuAction("打开日志", "OpenLogs", () =>
        {
            try
            {
                System.IO.Directory.CreateDirectory(DiagnosticLog.DirectoryPath);
                System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(DiagnosticLog.DirectoryPath)
                    { UseShellExecute = true });
            }
            catch (Exception) { work.Message("无法打开日志目录。"); }
        });
        AddMenuAction("隐藏到托盘", "HideToTray", Hide);
        layout.Children.Add(work);
        return layout;

        void AddMenuAction(string label, string id, Action action)
        {
            var item = DesktopStyle.Command(label, id);
            item.Click += (_, _) => action();
            menu.Items.Add(item);
        }
    }

    private void SelectSettings()
    {
        Title = $"{CapinBrand.Name} 设置";
        var area = SystemParameters.WorkArea;
        MinWidth = Math.Min(720, area.Width);
        MinHeight = Math.Min(480, Math.Max(0, area.Height - 20));
        Width = Math.Min(900, area.Width);
        MaxHeight = Math.Max(0, area.Height - 20);
        SizeToContent = SizeToContent.Manual;
        Height = Math.Min(600, MaxHeight);
        Content = settingsView;
    }

    internal void ShowSettings()
    {
        if (closed) return;
        if (captureGate.CurrentCount == 0)
        {
            showSettingsAfterCapture = true;
            return;
        }

        if (ActivateOwnedWindow()) return;
        if (Content != settingsView) SelectSettings();
        Reveal();
    }

    private bool ActivateOwnedWindow()
    {
        foreach (Window window in OwnedWindows)
        {
            if (!window.IsVisible) continue;
            window.Activate();
            return true;
        }
        return false;
    }

    internal void ShowWorkbench()
    {
        var entering = Content != workbench;
        if (entering)
        {
            Title = CapinBrand.Name;
            MaxHeight = double.PositiveInfinity;
            SizeToContent = SizeToContent.Manual;
            var bounds = SystemParameters.WorkArea;
            MinWidth = Math.Min(480, bounds.Width);
            MinHeight = Math.Min(360, bounds.Height);
            Width = Math.Min(880, bounds.Width);
            Height = Math.Min(640, bounds.Height);
            Left = Math.Clamp(Left, bounds.Left, bounds.Right - Width);
            Top = Math.Clamp(Top, bounds.Top, bounds.Bottom - Height);
            Content = workbench;
        }
        Reveal();
        if (entering) work.FocusSource();
    }

    private void Reveal()
    {
        Show();
        if (WindowState == WindowState.Minimized) WindowState = WindowState.Normal;
        Activate();
    }

    internal void StartTranslate() { if (PluginCatalog.Current.Translation.Enabled) BeginCapture(CaptureGoal.Translate); }
    internal void StartCapture() => BeginCapture(CaptureGoal.Pin);
    internal void PinWindowAtCursor()
    {
        try
        {
            var bounds = windowBoundsAtCursor?.Invoke();
            if (bounds is { } window) BeginCapture(CaptureGoal.Pin, window);
            else NotifyWindowPinFailure?.Invoke("请先把鼠标放到那个窗口上，并让它露出来。");
        }
        catch (Exception)
        {
            NotifyWindowPinFailure?.Invoke("无法读取鼠标下的窗口。");
        }
    }

    internal void AttachHistory(PinHistoryStore store)
    {
        historyStore = store;
        rememberHistory.IsChecked = store.Enabled;
        if (store.Enabled)
        {
            try
            {
                var saved = store.Load();
                // Keep the live set in memory until a normal exit. Reopened images must not return after a crash.
                store.Save([]);
                recentPins.AddRange(saved);
                if (saved.Count > 0) nextPinNumber = saved.Max(p => p.Number);
            }
            catch (Exception error) when (PinHistoryStore.StorageError(error))
            {
                status.Text = "无法读取贴图历史。可关闭保留选项以清除旧记录。";
                historyStore = null;
            }
        }
        rememberHistory.Click += (_, _) =>
        {
            try
            {
                if (rememberHistory.IsChecked == true) store.Save([]);
                else store.Disable();
                historyStore = store;
                status.Text = "";
            }
            catch (Exception error) when (PinHistoryStore.StorageError(error))
            {
                rememberHistory.IsChecked = store.Enabled;
                status.Text = "未能更改贴图历史设置，请检查本地文件权限。";
            }
        };
    }

    internal void ClearHistory() => recentPins.Clear();

    internal void ReopenLast()
    {
        if (recentPins.Count > 0) ReopenPin(recentPins[0].Number);
    }

    internal void TogglePins()
    {
        if (closed || captureGate.CurrentCount == 0) return;
        if (temporarilyHidden.Count > 0)
        {
            foreach (var pin in temporarilyHidden.ToArray()) pin.ShowWithoutActivation();
            temporarilyHidden.Clear();
            return;
        }
        foreach (var pin in pins.Where(p => p.IsVisible).ToArray())
        {
            temporarilyHidden.Add(pin);
            pin.Hide();
        }
    }

    internal void CancelClickThrough()
    {
        if (captureGate.CurrentCount != 0)
            foreach (var pin in pins.Where(p => p.IsClickThrough)) pin.CancelClickThrough();
    }

    internal void RestorePins()
    {
        if (captureGate.CurrentCount != 0)
            foreach (var pin in pins.Where(p => !p.IsVisible && !temporarilyHidden.Contains(p)).ToArray())
                pin.ShowWithoutActivation();
    }

    internal IReadOnlyList<TrayPin> GetTrayPins() => pins.OrderBy(pin => pin.Number)
        .Select(pin => new TrayPin(pin.TrayLabel, () =>
        {
            if (pins.Contains(pin)) pin.Close();
        })).ToArray();
    private async void BeginCapture(CaptureGoal goal, PixelRect? directWindow = null)
    {
        if (captureGate.CurrentCount != 0 && ActivateOwnedWindow()) return;
        // A replacement capture starts while the previous overlay still owns focus.
        if (captureGate.CurrentCount != 0) captureReturnWindow = GetForegroundWindow();
        var foreground = captureReturnWindow;
        var version=++operation;
        desktopSelection?.Cancel();
        scrollSession?.Close();
        work.Cancel();
        DesktopCaptureResult? result;
        await captureGate.WaitAsync();
        try {
            if(closed || operation!=version) return;
            result=await CaptureDesktopAsync(goal,version,directWindow,foreground);
        }
        finally
        {
            captureGate.Release();
            if (showSettingsAfterCapture && operation == version)
            {
                showSettingsAfterCapture = false;
                _ = Dispatcher.InvokeAsync(ShowSettings);
            }
        }
        if(result is null || closed || operation!=version) return;
        var snapshot = result.Image;
        if (goal == CaptureGoal.Translate && !result.RecognizeOnly)
        {
            if (PluginCatalog.Current.Translation.Enabled && liveTranslator is ConfiguredTranslator vision)
                PluginCatalog.Current.Translation.CreatePreview(snapshot, settings, vision).Show();
            return;
        }
        var pin = new PinWindow(snapshot, recognizer, liveTranslator, settings, ++nextPinNumber);
        ShowPin(pin, activate: goal == CaptureGoal.Pin);
        if (result.RecognizeOnly)
            pin.OpenRecognition(copyText: true);
    }
    internal void PinClipboard()
    {
        try {
            var p=PinWindow.FromClipboard(recognizer,liveTranslator,settings,++nextPinNumber);
            if(p is not null) ShowPin(p); else {MessageBox.Show("剪贴板中没有可钉住的图片或文字。", "Capin");}
        } catch(Exception) {MessageBox.Show("剪贴板暂不可用。", "Capin");}
    }
    private async Task<DesktopCaptureResult?> CaptureDesktopAsync(CaptureGoal goal, long version, PixelRect? directWindow,
        IntPtr foreground)
    {
        bool wasVisible = IsVisible;
        var hiddenPins = new List<PinWindow>();
        DesktopCaptureResult? snapshot = null;
        var mainHandle = new WindowInteropHelper(this).Handle;
        if (mainHandle != IntPtr.Zero) DesktopCapture.SetTransitionsDisabled(mainHandle, true);
        try
        {
            foreach (var existingPin in pins)
            {
                if (existingPin.IsVisible)
                {
                    hiddenPins.Add(existingPin);
                    DesktopCapture.SetTransitionsDisabled(new WindowInteropHelper(existingPin).Handle, true);
                    existingPin.Hide();
                }
            }
            if (wasVisible) Hide();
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
            if (directWindow is { } bounds)
                return new DesktopCaptureResult(CropVisibleWindow(frames, bounds));
            // Store geometry only. A repeated capture always uses this session's fresh frames.
            var displays = frames.Select(f => new PixelRect(f.X, f.Y, f.Image.Width, f.Image.Height))
                .OrderBy(f => f.X).ThenBy(f => f.Y).ThenBy(f => f.Width).ThenBy(f => f.Height).ToArray();
            PixelRect? previous = goal == CaptureGoal.Pin && lastCapture is { } last &&
                displays.SequenceEqual(last.Displays) && VisibleWindowBounds(frames, last.Area) == last.Area
                ? last.Area : null;
            desktopSelection = new DesktopSelection(frames, placeWindow, goal switch {
                CaptureGoal.Translate => "预览翻译",
                _ => "钉住"
            }, confirmOnRelease: true, windowBoundsAtCursor: windowBoundsAtCursor,
                windowTargetAtCursor: windowTargetAtCursor) { PreviousArea = previous };
            snapshot = await desktopSelection.SelectAsync();
            if (!closed && operation == version && snapshot is { Scrolling: true, Bounds: { } region })
            {
                desktopSelection = null;
                if (foreground != IntPtr.Zero) SetForegroundWindow(foreground);
                scrollSession = new ScrollCaptureWindow(region, snapshot.Image);
                try
                {
                    scrollSession.Show();
                    var stitched = await scrollSession.Completion;
                    snapshot = stitched is null ? null : new DesktopCaptureResult(stitched) { Bounds = region };
                }
                finally { scrollSession = null; }
            }
            if (!closed && operation == version && goal == CaptureGoal.Pin &&
                snapshot is { RecognizeOnly: false, Bounds: { } completed })
                lastCapture = (completed, displays);
        }
        catch (Exception)
        {
            const string message = "截取桌面已中断，请重试。";
            if (directWindow.HasValue && !closed && operation == version)
                NotifyWindowPinFailure?.Invoke(message);
            work.Message(message);
        }
        finally
        {
            desktopSelection?.Cancel();
            desktopSelection = null;
            if (!closed)
            {
                foreach (var existingPin in hiddenPins)
                {
                    if (pins.Contains(existingPin))
                    {
                        existingPin.Show();
                        DesktopCapture.SetTransitionsDisabled(new WindowInteropHelper(existingPin).Handle, false);
                    }
                }
                if (wasVisible) Show();
                if (mainHandle != IntPtr.Zero) DesktopCapture.SetTransitionsDisabled(mainHandle, false);
                if (operation == version && foreground != IntPtr.Zero)
                    SetForegroundWindow(foreground);
            }
        }

        return snapshot;
    }

    private static PixelImage CropVisibleWindow(IReadOnlyList<MonitorFrame> frames, PixelRect area)
        => DesktopRegion.Crop(frames, VisibleWindowBounds(frames, area) ??
            throw new InvalidOperationException("窗口已离开可见桌面。"));

    internal static PixelRect? VisibleWindowBounds(IReadOnlyList<MonitorFrame> frames, PixelRect area)
    {
        var visible = frames.Select(frame =>
        {
            int left = Math.Max(frame.X, area.X);
            int top = Math.Max(frame.Y, area.Y);
            int right = Math.Min(frame.X + frame.Image.Width, area.Right);
            int bottom = Math.Min(frame.Y + frame.Image.Height, area.Bottom);
            return new PixelRect(left, top, right - left, bottom - top);
        }).Where(rectangle => rectangle.Width > 0 && rectangle.Height > 0).ToArray();
        if (visible.Length == 0) return null;

        int x = visible.Min(rectangle => rectangle.X);
        int y = visible.Min(rectangle => rectangle.Y);
        return new PixelRect(x, y,
            visible.Max(rectangle => rectangle.Right) - x, visible.Max(rectangle => rectangle.Bottom) - y);
    }

    [DllImport("user32.dll")]
    private static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr handle);

    internal void ReopenPin(int number)
    {
        if (closed || captureGate.CurrentCount == 0) return;
        var item = recentPins.FirstOrDefault(entry => entry.Number == number);
        if (item is null) return;
        var pin = new PinWindow(item.Image, recognizer, liveTranslator, settings, ++nextPinNumber);
        ShowPinAt(pin, true, item);
        recentPins.Remove(item);
    }

    private void PinTranslation(string text)
    {
        if (!closed && !string.IsNullOrWhiteSpace(text))
            ShowPin(new PinWindow(text, ++nextPinNumber));
    }

    private void ShowPin(PinWindow pinWindow, bool activate = false) => ShowPinAt(pinWindow, activate, null);

    private void ShowPinAt(PinWindow pinWindow, bool activate, RecentPin? previous)
    {
        pinWindow.PinEditedCopy = image => ShowPin(
            new PinWindow(image, recognizer, liveTranslator, settings, ++nextPinNumber), activate: true);
        pinWindow.ClickThroughEnabled += number => NotifyPinClickThrough?.Invoke(number);
        pinWindow.WindowStartupLocation = WindowStartupLocation.Manual;
        pinWindow.ShowActivated = activate;
        var workArea = SystemParameters.WorkArea;
        var offset = (pins.Count % 5) * 24;
        var besideMainWindow = Left + ActualWidth + 12;
        pinWindow.Left = IsVisible && WindowState != WindowState.Minimized
            && besideMainWindow + pinWindow.Width + offset <= workArea.Right
            ? besideMainWindow + offset
            : Math.Max(workArea.Left, workArea.Right - pinWindow.Width - 16 - offset);
        pinWindow.Top = workArea.Top + 14 + offset;
        if (previous is not null)
        {
            pinWindow.Left = previous.Left;
            pinWindow.Top = previous.Top;
        }
        pinWindow.Closed += (_, _) =>
        {
            temporarilyHidden.Remove(pinWindow);
            if (!pins.Remove(pinWindow) || closed || pinWindow.Snapshot is not { } image) return;
            // Keep only immutable pixels, never the window or its OCR/translation state.
            recentPins.Insert(0, new RecentPin(pinWindow.Number, DateTime.Now, image, pinWindow.Left, pinWindow.Top));
            if (recentPins.Count > 10) recentPins.RemoveAt(10);
        };

        pinWindow.Show();
        pins.Add(pinWindow);
        if (activate) pinWindow.Activate();
    }
}
