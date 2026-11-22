using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Dodo.Core;

namespace Dodo.Desktop;

internal sealed class PinWindow : Window
{
    private static long clipboardVersion;
    private readonly CancellationTokenSource lifetime = new();
    private bool clickThrough;
    private int opacityPercent = 100;
    private bool closed;

    internal event Action<string>? OpenTextInWorkbench;

    internal PinWindow(SelectionSnapshot snapshot, ITranslator translator, int number)
        : this(snapshot.Image, number, token => translator.TranslateAsync(snapshot.Text, token), null)
    {
    }

    internal PinWindow(PixelImage image, ITextRecognizer recognizer, ITranslator liveTranslator,
        ITranslationSettings settings, int number, Action<string>? setClipboard = null)
        : this(image, number, null, token => recognizer.RecognizeAsync(image, token), liveTranslator, settings, setClipboard)
    {
    }

    internal PinWindow(string text, int number) : this(null, number, null, null, clipboardText: text)
    {
    }

    internal static PinWindow? FromClipboard(ITextRecognizer recognizer, ITranslator liveTranslator,
        ITranslationSettings settings, int number)
    {
        var image = Clipboard.GetImage();
        if (image is not null)
        {
            var converted = new FormatConvertedBitmap(image, PixelFormats.Bgra32, null, 0);
            var pixels = new byte[checked(converted.PixelWidth * converted.PixelHeight * 4)];
            converted.CopyPixels(pixels, converted.PixelWidth * 4, 0);
            return new PinWindow(new PixelImage(converted.PixelWidth, converted.PixelHeight, pixels), recognizer,
                liveTranslator, settings, number);
        }

        var text = Clipboard.GetText();
        return string.IsNullOrWhiteSpace(text) ? null : new PinWindow(text, number);
    }

    internal static int RestoreAllInteraction()
    {
        var windows = Application.Current?.Windows.OfType<PinWindow>().ToArray() ?? Array.Empty<PinWindow>();
        var restored = 0;
        foreach (var window in windows)
        {
            if (window.IsVisible && !window.clickThrough) continue;
            window.RestoreInteraction();
            restored++;
        }
        return restored;
    }

    internal void RestoreInteraction()
    {
        if (closed) return;
        clickThrough = false;
        ApplyPresentation();
        if (!IsVisible) Show();
    }

    private PinWindow(PixelImage? snapshot, int number, Func<CancellationToken, Task<string>>? translateSnapshot,
        Func<CancellationToken, Task<string>>? recognizeSnapshot, ITranslator? liveTranslator = null,
        ITranslationSettings? settings = null, Action<string>? setClipboard = null, string? clipboardText = null)
    {
        Title = $"多多翻译 · 贴图 {number}";
        FontFamily = DesktopStyle.Font;
        WindowStyle = WindowStyle.None;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        UseLayoutRounding = true;

        var workArea = SystemParameters.WorkArea;
        var maxWidth = Math.Max(1, Math.Min(560, workArea.Width - 32));
        var resultHeight = Math.Clamp(workArea.Height * 0.16, 38, 95);
        var recognitionAreaHeight = Math.Clamp(workArea.Height * 0.47, 100, 400);
        var resultSpace = 90 + (recognizeSnapshot is null ? resultHeight : recognitionAreaHeight);
        var maxImageHeight = Math.Max(1, Math.Min(370, workArea.Height - resultSpace));
        var imageScale = snapshot is null ? 1 : Math.Min(1, Math.Min(Math.Max(1, maxWidth - 2) / snapshot.Width,
            maxImageHeight / snapshot.Height));
        var imageWidth = snapshot is null ? Math.Min(340, maxWidth - 2) : Math.Max(1, snapshot.Width * imageScale);
        var imageHeight = snapshot is null ? 0 : Math.Max(1, snapshot.Height * imageScale);
        var minWidth = recognizeSnapshot is null ? 156 : 220;
        Width = Math.Min(maxWidth, Math.Max(minWidth, imageWidth + 2));
        MaxHeight = workArea.Height;
        AutomationProperties.SetAutomationId(this, "PinWindow");

        var content = new StackPanel();
        KeyboardNavigation.SetTabNavigation(content, KeyboardNavigationMode.Cycle);
        var imageArea = new Border
        {
            Background = DesktopStyle.Pale
        };
        var bitmap = snapshot is null ? null : DesktopStyle.BitmapFor(snapshot);
        if (bitmap is not null)
        {
            var image = new Image
            {
                Source = bitmap, Stretch = Stretch.Uniform, Width = imageWidth, Height = imageHeight,
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
            };
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.HighQuality);
            AutomationProperties.SetAutomationId(image, "PinnedImage");
            AutomationProperties.SetName(image, $"贴图 {number} 原图");
            imageArea.Child = image;
            imageArea.Cursor = Cursors.SizeAll;
            imageArea.MouseLeftButtonDown += DragPin;
            var zoom = 1d;
            var zoomLimit = Math.Max(1, Math.Min(12, Math.Min((workArea.Width - 36) / imageWidth,
                Math.Max(maxImageHeight, workArea.Height - resultSpace) / imageHeight)));
            imageArea.PreviewMouseWheel += (_, e) =>
            {
                zoom = Math.Clamp(zoom * Math.Pow(1.15, e.Delta / 120d), 0.15, zoomLimit);
                image.Width = Math.Max(1, imageWidth * zoom);
                image.Height = Math.Max(1, imageHeight * zoom);
                Width = Math.Max(minWidth, image.Width + 2);
                e.Handled = true;
            };
        }
        else
        {
            var text = new TextBox
            {
                Text = clipboardText, IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, BorderThickness = new Thickness(0),
                Background = DesktopStyle.Pale, Foreground = DesktopStyle.Ink, FontSize = 16,
                MaxHeight = Math.Max(60, Math.Min(420, workArea.Height - 100)), Padding = new Thickness(12)
            };
            AutomationProperties.SetAutomationId(text, "PinnedClipboardText");
            AutomationProperties.SetName(text, "剪贴板文字");
            text.PreviewMouseWheel += (_, e) =>
            {
                if (!Keyboard.Modifiers.HasFlag(ModifierKeys.Control)) return;
                text.FontSize = Math.Clamp(text.FontSize * Math.Pow(1.15, e.Delta / 120d), 9, 48);
                e.Handled = true;
            };
            imageArea.Child = text;
        }
        content.Children.Add(imageArea);

        var close = DesktopStyle.Action("×", "ClosePinButton");
        AutomationProperties.SetName(close, "关闭贴图");
        close.ToolTip = "关闭贴图（Esc）";
        close.Click += (_, _) => Close();
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        var resultArea = recognizeSnapshot is not null
            ? CreateRecognitionArea(actions, recognizeSnapshot, liveTranslator!, resultHeight, recognitionAreaHeight,
                setClipboard ?? Clipboard.SetText)
            : translateSnapshot is null ? null : CreateTranslationArea(actions, translateSnapshot, resultHeight);
        if (settings is not null)
        {
            var configure = DesktopStyle.Action("设置", "PinTranslationSettingsButton");
            AutomationProperties.SetName(configure, "翻译设置");
            configure.ToolTip = "翻译设置";
            configure.Margin = new Thickness(0, 0, 4, 0);
            configure.Click += (_, _) => new TranslationSettingsWindow(settings) { Owner = this }.ShowDialog();
            actions.Children.Add(configure);
        }
        var options = DesktopStyle.Action("⋯", "PinOptionsButton");
        options.Focusable = false;
        options.IsTabStop = false;
        options.Margin = new Thickness(0, 0, 4, 0);
        options.ToolTip = "贴图选项（Shift+F10）";
        AutomationProperties.SetName(options, "贴图选项");
        var menu = CreateOptions(bitmap, clipboardText, setClipboard ?? Clipboard.SetText);
        options.Click += (_, _) => OpenOptions(menu, options);
        actions.Children.Add(options);
        actions.Children.Add(close);
        foreach (Button button in actions.Children)
        {
            button.FontSize = 12;
            button.MinHeight = 28;
            button.Padding = new Thickness(8, 0, 8, 0);
        }
        foreach (var iconButton in new[] { options, close })
        {
            iconButton.Background = Brushes.Transparent;
            iconButton.Width = 28;
            iconButton.Padding = new Thickness(0);
            iconButton.FontSize = 16;
        }
        DockPanel.SetDock(actions, Dock.Right);

        var toolbar = new DockPanel
        {
            Margin = new Thickness(8, 4, 8, 4),
            LastChildFill = true
        };
        toolbar.Children.Add(actions);
        toolbar.Children.Add(CreateDragHandle());
        content.Children.Add(new Border
        {
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 1, 0, 0),
            Child = toolbar
        });
        if (resultArea is not null) content.Children.Add(resultArea);
        Content = new Border
        {
            Background = DesktopStyle.Surface,
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(1),
            Child = content
        };
        content.ContextMenu = menu;

        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape)
            {
                e.Handled = true;
                Close();
            }
            else if (e.Key == Key.Apps || (e.Key == Key.F10 && Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)))
            {
                e.Handled = true;
                OpenOptions(menu, options);
            }
        };
    }

    private ContextMenu CreateOptions(BitmapSource? bitmap, string? clipboardText, Action<string> setClipboard)
    {
        var menu = new ContextMenu { FontFamily = DesktopStyle.Font };
        var topmost = MenuAction(menu, "置顶", "PinTopmost", () => Topmost = !Topmost);
        topmost.IsCheckable = true;
        var through = MenuAction(menu, "鼠标穿透（从托盘恢复）", "PinClickThrough", () =>
        {
            clickThrough = !clickThrough;
            ApplyPresentation();
        });
        through.IsCheckable = true;
        var lower = MenuAction(menu, "降低不透明度", "PinOpacityDecrease", () => ChangeOpacity(-10));
        var higher = MenuAction(menu, "提高不透明度", "PinOpacityIncrease", () => ChangeOpacity(10));
        menu.Items.Add(new Separator());
        MenuAction(menu, "复制", "PinCopy", () =>
        {
            try
            {
                if (bitmap is not null) Clipboard.SetImage(bitmap);
                else if (clipboardText is not null) setClipboard(clipboardText);
            }
            catch (ExternalException)
            {
                MessageBox.Show(this, "剪贴板暂不可用，请重试。", "复制贴图", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        });
        if (clipboardText is not null)
        {
            MenuAction(menu, "在主窗打开", "PinOpenClipboardTextInWorkbench", () => OpenTextInWorkbench?.Invoke(clipboardText));
        }
        MenuAction(menu, "隐藏（从托盘恢复）", "PinHide", Hide);
        menu.Opened += (_, _) =>
        {
            topmost.IsChecked = Topmost;
            through.IsChecked = clickThrough;
            lower.IsEnabled = opacityPercent > 30;
            higher.IsEnabled = opacityPercent < 100;
            lower.Header = $"降低不透明度（当前 {opacityPercent}%）";
        };
        return menu;
    }

    private static MenuItem MenuAction(ContextMenu menu, string label, string id, Action command)
    {
        var item = new MenuItem { Header = label };
        AutomationProperties.SetAutomationId(item, id);
        item.Click += (_, _) => command();
        menu.Items.Add(item);
        return item;
    }

    private static void OpenOptions(ContextMenu menu, FrameworkElement anchor)
    {
        menu.PlacementTarget = anchor;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private void ChangeOpacity(int step)
    {
        opacityPercent = Math.Clamp(opacityPercent + step, 30, 100);
        ApplyPresentation();
    }

    private void ApplyPresentation()
    {
        Opacity = opacityPercent / 100d;
        PinPresentation.Apply(new WindowInteropHelper(this).Handle, clickThrough);
    }

    private Border CreateRecognitionArea(Panel actions, Func<CancellationToken, Task<string>> recognizeSnapshot,
        ITranslator liveTranslator, double resultHeight, double areaHeight, Action<string> setClipboard)
    {
        var recognize = DesktopStyle.Action("识别文字", "RecognizePinButton", primary: true);
        recognize.Margin = new Thickness(0, 0, 4, 0);
        actions.Children.Add(recognize);

        var status = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
        status.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(status, "PinnedRecognitionStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);

        var copy = DesktopStyle.Action("复制原文", "CopyRecognizedTextButton");
        copy.Visibility = Visibility.Collapsed;
        copy.Margin = new Thickness(7, 0, 0, 0);
        copy.FontSize = 12;
        copy.MinHeight = 26;
        copy.Padding = new Thickness(8, 0, 8, 0);

        var header = new DockPanel();
        DockPanel.SetDock(copy, Dock.Right);
        header.Children.Add(copy);
        header.Children.Add(status);

        var text = new TextBox
        {
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Foreground = DesktopStyle.Ink,
            Background = DesktopStyle.Background,
            BorderBrush = DesktopStyle.Line,
            FontSize = 14,
            MaxHeight = resultHeight,
            Margin = new Thickness(0, 5, 0, 0),
            Padding = new Thickness(5),
            Visibility = Visibility.Collapsed
        };
        AutomationProperties.SetAutomationId(text, "PinnedRecognitionText");
        AutomationProperties.SetName(text, "识别原文");

        var panel = new StackPanel();
        panel.Children.Add(header);
        panel.Children.Add(text);
        var open = CompactAction("在主窗打开", "PinOpenTextInWorkbenchButton");
        open.Visibility = Visibility.Collapsed;
        open.Margin = new Thickness(0, 6, 0, 0);
        open.HorizontalAlignment = HorizontalAlignment.Left;
        open.Click += (_, _) =>
        {
            if (!string.IsNullOrWhiteSpace(text.Text)) OpenTextInWorkbench?.Invoke(text.Text);
        };
        panel.Children.Add(open);
        panel.Children.Add(CreateLiveTranslationArea(text, liveTranslator, resultHeight, setClipboard));
        var area = new Border
        {
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 1, 0, 0),
            Padding = new Thickness(9, 6, 9, 7),
            Visibility = Visibility.Collapsed,
            Child = new ScrollViewer
            {
                Content = panel,
                MaxHeight = areaHeight,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto
            }
        };

        text.TextChanged += (_, _) =>
        {
            copy.IsEnabled = !string.IsNullOrWhiteSpace(text.Text);
            open.IsEnabled = copy.IsEnabled;
            if (text.Visibility == Visibility.Visible)
            {
                status.Text = copy.IsEnabled ? "原文已编辑。" : "原文为空。";
            }
        };
        copy.Click += (_, _) =>
        {
            if (!closed && !string.IsNullOrWhiteSpace(text.Text))
            {
                clipboardVersion++;
                status.Text = CopyText(text.Text, "已复制原文。", setClipboard);
            }
        };
        recognize.Click += async (_, _) =>
        {
            if (closed || !recognize.IsEnabled)
            {
                return;
            }

            var request = ++clipboardVersion;
            recognize.IsEnabled = false;
            recognize.Content = "重试识别";
            area.Visibility = Visibility.Visible;
            text.Visibility = Visibility.Collapsed;
            text.Clear();
            copy.Visibility = Visibility.Collapsed;
            open.Visibility = Visibility.Collapsed;
            status.Text = "正在识别…";

            try
            {
                var recognized = await recognizeSnapshot(lifetime.Token);
                if (closed)
                {
                    return;
                }

                if (string.IsNullOrWhiteSpace(recognized))
                {
                    status.Text = "未识别到文字。";
                    return;
                }

                text.Text = recognized;
                text.Visibility = Visibility.Visible;
                copy.Visibility = Visibility.Visible;
                open.Visibility = Visibility.Visible;
                recognize.Content = "重新识别";
                status.Text = request == clipboardVersion
                    ? CopyText(recognized, "已复制原文。", setClipboard)
                    : "识别完成，可复制原文。";
            }
            catch (OperationCanceledException)
            {
                if (!closed)
                {
                    status.Text = "识别已取消。";
                }
            }
            catch (InvalidOperationException error)
            {
                if (!closed)
                {
                    status.Text = error.Message;
                }
            }
            catch (Exception)
            {
                if (!closed)
                {
                    status.Text = "识别失败，请重试。";
                }
            }
            finally
            {
                if (!closed)
                {
                    recognize.IsEnabled = true;
                }
            }
        };
        return area;
    }

    private StackPanel CreateLiveTranslationArea(TextBox source, ITranslator translator, double resultHeight,
        Action<string> setClipboard)
    {
        var panel = new StackPanel { Margin = new Thickness(0, 7, 0, 0), Visibility = Visibility.Collapsed };
        var actions = new WrapPanel();
        var translate = CompactAction("翻译原文", "TranslateRecognitionButton", primary: true);
        translate.ToolTip = "翻译原文（Ctrl+Enter）";
        var cancel = CompactAction("取消翻译", "CancelLiveTranslationButton");
        cancel.Margin = new Thickness(5, 0, 0, 0);
        cancel.Visibility = Visibility.Collapsed;
        actions.Children.Add(translate);
        actions.Children.Add(cancel);
        panel.Children.Add(actions);

        var note = DesktopStyle.Label("仅向所选服务发送原文文本。", 12, DesktopStyle.Muted);
        note.Margin = new Thickness(0, 4, 0, 0);
        panel.Children.Add(note);
        var status = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
        status.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(status, "PinnedLiveTranslationStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var copy = CompactAction("复制译文", "CopyLiveTranslationButton");
        copy.Visibility = Visibility.Collapsed;
        copy.Margin = new Thickness(5, 0, 0, 0);
        var header = new DockPanel { Margin = new Thickness(0, 5, 0, 0), Visibility = Visibility.Collapsed };
        DockPanel.SetDock(copy, Dock.Right);
        header.Children.Add(copy);
        header.Children.Add(status);
        panel.Children.Add(header);

        var result = new TextBox
        {
            IsReadOnly = true,
            TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            Foreground = DesktopStyle.Ink,
            Background = DesktopStyle.Pale,
            BorderBrush = DesktopStyle.Line,
            FontSize = 14,
            MaxHeight = resultHeight,
            Margin = new Thickness(0, 5, 0, 0),
            Padding = new Thickness(5),
            Visibility = Visibility.Collapsed
        };
        AutomationProperties.SetAutomationId(result, "PinnedLiveTranslationText");
        AutomationProperties.SetName(result, "译文");
        panel.Children.Add(result);

        CancellationTokenSource? active = null;

        void SetStatus(string message)
        {
            status.Text = message;
            header.Visibility = message.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
        }

        void ClearResult(string message)
        {
            result.Clear();
            result.Visibility = Visibility.Collapsed;
            copy.Visibility = Visibility.Collapsed;
            SetStatus(message);
        }

        void UpdateControls()
        {
            var hasSource = !string.IsNullOrWhiteSpace(source.Text);
            panel.Visibility = hasSource ? Visibility.Visible : Visibility.Collapsed;
            translate.IsEnabled = hasSource && active is null;
            cancel.Visibility = active is null ? Visibility.Collapsed : Visibility.Visible;
        }

        void InvalidateTranslation(string message)
        {
            var request = active;
            active = null;
            request?.Cancel();
            translate.Content = "翻译原文";
            ClearResult(message);
            UpdateControls();
        }

        async Task TranslateAsync()
        {
            var text = source.Text;
            if (closed || active is not null || string.IsNullOrWhiteSpace(text))
            {
                return;
            }

            using var request = CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            active = request;
            UpdateControls();
            ClearResult("正在翻译…");
            try
            {
                var translated = await translator.TranslateAsync(text, request.Token);
                if (closed || active != request)
                {
                    return;
                }

                if (string.IsNullOrWhiteSpace(translated))
                {
                    SetStatus("未收到译文，请重试。");
                    translate.Content = "重试翻译";
                    return;
                }

                result.Text = translated;
                result.Visibility = Visibility.Visible;
                copy.Visibility = Visibility.Visible;
                SetStatus("译文");
                translate.Content = "重新翻译";
            }
            catch (Exception error)
            {
                if (!closed && active == request)
                {
                    SetStatus(error switch
                    {
                        OperationCanceledException => "翻译已取消。",
                        InvalidOperationException or TimeoutException => error.Message,
                        _ => "翻译失败，请重试。"
                    });
                    translate.Content = "重试翻译";
                }
            }
            finally
            {
                if (active == request)
                {
                    active = null;
                    if (!closed)
                    {
                        UpdateControls();
                    }
                }
            }
        }

        source.TextChanged += (_, _) => InvalidateTranslation(string.Empty);
        translate.Click += async (_, _) => await TranslateAsync();
        cancel.Click += (_, _) => InvalidateTranslation("翻译已取消。");
        copy.Click += (_, _) =>
        {
            if (!closed && !string.IsNullOrWhiteSpace(result.Text))
            {
                clipboardVersion++;
                SetStatus(CopyText(result.Text, "已复制译文。", setClipboard));
            }
        };
        PreviewKeyDown += async (_, e) =>
        {
            if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            {
                e.Handled = true;
                if (!e.IsRepeat)
                {
                    await TranslateAsync();
                }
            }
        };
        UpdateControls();
        return panel;
    }

    private static Button CompactAction(string label, string id, bool primary = false)
    {
        var button = DesktopStyle.Action(label, id, primary);
        button.FontSize = 12;
        button.MinHeight = 26;
        button.Padding = new Thickness(8, 0, 8, 0);
        return button;
    }

    private static string CopyText(string text, string success, Action<string> setClipboard)
    {
        try
        {
            setClipboard(text);
            return success;
        }
        catch (ExternalException)
        {
            return "剪贴板暂不可用，请重试复制。";
        }
    }

    private Border CreateTranslationArea(Panel actions, Func<CancellationToken, Task<string>> translateSnapshot,
        double resultHeight)
    {
        var translate = DesktopStyle.Action("翻译", "TranslatePinButton", primary: true);
        AutomationProperties.SetName(translate, "翻译贴图");
        translate.ToolTip = "翻译贴图";
        translate.Margin = new Thickness(0, 0, 4, 0);
        actions.Children.Add(translate);
        var result = DesktopStyle.Label(string.Empty, 15, DesktopStyle.Ink);
        AutomationProperties.SetAutomationId(result, "PinnedTranslationResult");
        AutomationProperties.SetLiveSetting(result, AutomationLiveSetting.Polite);
        var resultArea = new Border
        {
            BorderBrush = DesktopStyle.Line,
            BorderThickness = new Thickness(0, 1, 0, 0),
            Padding = new Thickness(9, 6, 9, 7),
            Visibility = Visibility.Collapsed,
            Child = new ScrollViewer
            {
                Content = result,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                MaxHeight = resultHeight
            }
        };

        translate.Click += async (_, _) =>
        {
            translate.IsEnabled = false;
            resultArea.Visibility = Visibility.Visible;
            result.Text = "正在翻译…";
            try
            {
                var translation = await translateSnapshot(lifetime.Token);
                if (!closed)
                {
                    result.Text = translation;
                }
            }
            catch (OperationCanceledException)
            {
                if (!closed)
                {
                    result.Text = "翻译已取消。";
                }
            }
            catch (Exception)
            {
                if (!closed)
                {
                    result.Text = "翻译失败，请重试。";
                }
            }
            finally
            {
                if (!closed)
                {
                    translate.IsEnabled = true;
                }
            }
        };
        return resultArea;
    }

    private Border CreateDragHandle()
    {
        var grip = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Left,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(4, 0, 4, 0)
        };
        for (var dot = 0; dot < 3; dot++)
        {
            grip.Children.Add(new Ellipse
            {
                Width = 3, Height = 3, Margin = new Thickness(0, 0, 2, 0), Fill = DesktopStyle.Muted
            });
        }

        var handle = new Border
        {
            Child = grip,
            Background = Brushes.Transparent,
            Cursor = Cursors.SizeAll,
            ToolTip = "拖动贴图"
        };
        handle.MouseLeftButtonDown += DragPin;
        return handle;
    }

    private void DragPin(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            e.Handled = true;
            DragMove();
        }
    }

    protected override void OnClosed(EventArgs e)
    {
        closed = true;
        lifetime.Cancel();
        lifetime.Dispose();
        base.OnClosed(e);
    }
}
