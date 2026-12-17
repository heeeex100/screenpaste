using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Automation.Peers;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Dodo.Core;
using Dodo.Windows;

namespace Dodo.Desktop;

internal sealed class PinWindow : Window
{
    private const double ImageOutlineWidth = 5;
    private readonly CancellationTokenSource lifetime = new();
    private bool clickThrough;
    private int opacityPercent = 100;
    private bool closed;
    private readonly int imagePixelWidth;
    private readonly int imagePixelHeight;
    private Border? pinImageArea;
    private PinPresentation? clickThroughPresentation;
    private Action<bool>? showRecognitionPanel;
    private Action? translateRecognizedText;
    private Action<string>? translateSelection;
    private bool copyRecognizedText;
    private bool translateAfterRecognition;

    internal event Action<string>? OpenTextInWorkbench;
    internal event Action<string>? PinTranslation;
    internal event Action<int>? ClickThroughEnabled;
    internal int Number { get; }
    internal PixelImage? Snapshot { get; }
    private Button? hoverClose;
    internal Action<PixelImage> ImageClipboard { get; set; } = DesktopSelection.CopyImage;
    internal string TrayLabel
    {
        get
        {
            var size = imagePixelWidth > 0 ? $" · {imagePixelWidth}×{imagePixelHeight}" : string.Empty;
            var state = !IsVisible ? " · 已隐藏" : clickThrough ? " · 鼠标穿透" : string.Empty;
            var opacity = opacityPercent < 100 ? $" · {opacityPercent}%" : string.Empty;
            return $"贴图 {Number}{size}{state}{opacity}";
        }
    }

    internal PinWindow(SelectionSnapshot snapshot, ITranslator translator, int number)
        : this(snapshot.Image, number, token => translator.TranslateAsync(snapshot.Text, token), null)
    {
    }

    internal PinWindow(PixelImage image, ITextRecognizer recognizer, ITranslator liveTranslator,
        ITranslationSettings settings, int number, Action<string>? setClipboard = null)
        : this(image, number, null, token => recognizer.RecognizeAsync(image, token), liveTranslator, settings,
            setClipboard, layoutRecognizer: recognizer as ITextLayoutRecognizer,
            recognitionLanguage: recognizer is RecognitionOptions options ? () => options.Language : null)
    {
    }

    internal PinWindow(string text, int number) : this(null, number, null, null, clipboardText: text)
    {
    }

    internal static PinWindow? FromClipboard(ITextRecognizer recognizer, ITranslator liveTranslator,
        ITranslationSettings settings, int number)
    {
        var (image, text) = ClipboardInput.Read();
        if (image is not null)
        {
            return new PinWindow(image, recognizer, liveTranslator, settings, number);
        }

        return text is null ? null : new PinWindow(text, number);
    }

    internal bool IsClickThrough => clickThrough;
    internal void CancelClickThrough() => SetClickThrough(false);

    internal void ShowWithoutActivation()
    {
        if (closed || IsVisible) return;
        bool activate = ShowActivated;
        try { ShowActivated = false; Show(); }
        finally { ShowActivated = activate; }
        SynchronizeClickThrough();
    }

    internal void OpenRecognition(bool translate, bool copyText)
    {
        copyRecognizedText = copyText;
        translateAfterRecognition = translate;
        showRecognitionPanel?.Invoke(false);
    }

    private PinWindow(PixelImage? snapshot, int number, Func<CancellationToken, Task<string>>? translateSnapshot,
        Func<CancellationToken, Task<string>>? recognizeSnapshot, ITranslator? liveTranslator = null,
        ITranslationSettings? settings = null, Action<string>? setClipboard = null, string? clipboardText = null,
        ITextLayoutRecognizer? layoutRecognizer = null, Func<OcrLanguage>? recognitionLanguage = null)
    {
        Number = number;
        Snapshot = snapshot;
        imagePixelWidth = snapshot?.Width ?? 0;
        imagePixelHeight = snapshot?.Height ?? 0;
        Title = $"{CapinBrand.Name} · 贴图 {number}";
        IsVisibleChanged += (_, _) => SynchronizeClickThrough();
        LocationChanged += (_, _) => SynchronizeClickThrough();
        CapinBrand.SetWindowIcon(this);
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
        Width = Math.Min(maxWidth, 342);
        MaxHeight = workArea.Height;
        AutomationProperties.SetAutomationId(this, "PinWindow");

        const double frameWidth = 1;
        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        KeyboardNavigation.SetTabNavigation(content, KeyboardNavigationMode.Cycle);
        var imageArea = new Border
        {
            Background = DesktopStyle.Surface
        };
        pinImageArea = imageArea;
        var bitmap = snapshot is null ? null : DesktopStyle.BitmapFor(snapshot);
        Border? resultArea = null;
        Action? sizeImage = null;
        PinImageTextSelection? imageText = null;
        if (bitmap is not null)
        {
            var image = new Image
            {
                Source = bitmap, Stretch = Stretch.Fill, SnapsToDevicePixels = true,
                HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center
            };
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.NearestNeighbor);
            AutomationProperties.SetAutomationId(image, "PinnedImage");
            AutomationProperties.SetName(image, $"贴图 {number} 原图");
            FrameworkElement imageContent = image;
            if (snapshot is not null && layoutRecognizer is not null)
            {
                var selection = new PinImageTextSelection(image, bitmap.PixelWidth, bitmap.PixelHeight, DragPin);
                imageText = selection;
                var imageLayer = new Grid
                {
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                };
                imageLayer.Children.Add(image);
                imageLayer.Children.Add(selection);
                imageContent = imageLayer;

                recognizeSnapshot = async token =>
                {
                    selection.BeginRecognition();
                    var layout = await layoutRecognizer.RecognizeLayoutAsync(snapshot, token);
                    token.ThrowIfCancellationRequested();
                    if (!closed) selection.SetLayout(layout);
                    return layout.Text;
                };
            }
            var viewport = new ScrollViewer
            {
                Content = imageContent,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalContentAlignment = HorizontalAlignment.Center,
                VerticalContentAlignment = VerticalAlignment.Center,
                Focusable = false
            };
            viewport.HorizontalAlignment = HorizontalAlignment.Stretch;
            imageText?.EnableViewportSelection(viewport);
            imageArea.Child = viewport;
            image.Cursor = Cursors.Arrow;
            void SizeImage(DpiScale dpi)
            {
                var handle = new WindowInteropHelper(this).Handle;
                double screenWidth = workArea.Width;
                double screenHeight = workArea.Height;
                if (handle != IntPtr.Zero)
                {
                    var screen = System.Windows.Forms.Screen.FromHandle(handle).WorkingArea;
                    screenWidth = screen.Width / dpi.DpiScaleX;
                    screenHeight = screen.Height / dpi.DpiScaleY;
                }

                image.Width = bitmap.PixelWidth / dpi.DpiScaleX;
                image.Height = bitmap.PixelHeight / dpi.DpiScaleY;
                double windowLimit = Math.Max(1, screenWidth - 32);
                double horizontalFrame = 2 * (RoundBorder(frameWidth, dpi.DpiScaleX)
                    + RoundBorder(ImageOutlineWidth, dpi.DpiScaleX));
                double verticalFrame = 2 * (RoundBorder(frameWidth, dpi.DpiScaleY)
                    + RoundBorder(ImageOutlineWidth, dpi.DpiScaleY));
                double resultPanelHeight = resultArea?.Visibility == Visibility.Visible ? resultArea.ActualHeight : 0;
                double heightLimit = Math.Max(1, screenHeight - verticalFrame - resultPanelHeight);
                double horizontalBarHeight = SystemParameters.HorizontalScrollBarHeight;
                bool needsHorizontalBar = image.Width + horizontalFrame > windowLimit;
                bool needsVerticalBar = image.Height + (needsHorizontalBar ? horizontalBarHeight : 0) > heightLimit;
                double verticalBarWidth = needsVerticalBar ? SystemParameters.VerticalScrollBarWidth : 0;
                double width = image.Width + verticalBarWidth + horizontalFrame;
                needsHorizontalBar = width > windowLimit;
                // Only the expanded reading panel needs room for text and actions.
                Width = Math.Min(windowLimit, resultArea?.Visibility == Visibility.Visible
                    ? Math.Max(342, width) : width);
                viewport.Height = Math.Min(heightLimit, image.Height + (needsHorizontalBar ? horizontalBarHeight : 0));
                MaxHeight = screenHeight;
            }

            sizeImage = () => SizeImage(VisualTreeHelper.GetDpi(this));
            sizeImage();
            SourceInitialized += (_, _) => sizeImage();
            DpiChanged += (_, e) => SizeImage(e.NewDpi);
            LocationChanged += (_, _) => sizeImage();
            Loaded += (_, _) => KeepWithinMonitor();
            SizeChanged += (_, _) => Dispatcher.BeginInvoke(new Action(KeepWithinMonitor));
        }
        else
        {
            var text = new TextBox
            {
                Text = clipboardText, IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                MaxHeight = Math.Max(60, Math.Min(420, workArea.Height - 100))
            };
            DesktopStyle.Field(text);
            text.FontSize = 16;
            text.Padding = new Thickness(12);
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

        Action<bool>? openRecognition = null;
        TextBlock? backgroundStatus = null;
        string? transientStatus = null;
        var copyStatusTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        copyStatusTimer.Tick += (_, _) =>
        {
            copyStatusTimer.Stop();
            if (backgroundStatus is not null && backgroundStatus.Text == transientStatus)
            {
                backgroundStatus.Text = string.Empty;
                backgroundStatus.Visibility = Visibility.Collapsed;
            }
        };
        Closed += (_, _) => copyStatusTimer.Stop();
        void ShowCopyStatus(string message)
        {
            if (backgroundStatus is null || closed) return;
            backgroundStatus.Opacity = 1;
            backgroundStatus.Height = double.NaN;
            backgroundStatus.Text = transientStatus = message;
            backgroundStatus.Visibility = Visibility.Visible;
            copyStatusTimer.Stop();
            copyStatusTimer.Start();
        }
        void CopySelection(string selected)
        {
            try
            {
                (setClipboard ?? Clipboard.SetText)(selected);
                ShowCopyStatus("已复制");
            }
            catch (ExternalException) { ShowCopyStatus("复制失败"); }
        }
        if (imageText is not null && layoutRecognizer is not null && snapshot is not null)
        {
            imageText.Notify = ShowCopyStatus;
            imageText.ReadRegion = (area, token) => Task.Run(async () =>
            {
                var crop = snapshot.Crop(area);
                return await layoutRecognizer.RecognizeLayoutAsync(crop, token);
            }, token);
        }
        if (recognizeSnapshot is not null)
        {
            backgroundStatus = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
            backgroundStatus.VerticalAlignment = VerticalAlignment.Center;
            backgroundStatus.TextWrapping = TextWrapping.NoWrap;
            backgroundStatus.IsHitTestVisible = false;
            backgroundStatus.Visibility = Visibility.Collapsed;
            AutomationProperties.SetAutomationId(backgroundStatus, "PinnedBackgroundRecognitionStatus");
            AutomationProperties.SetLiveSetting(backgroundStatus, AutomationLiveSetting.Polite);

            var open = CreateRecognitionCommand(recognizeSnapshot, recognitionLanguage, backgroundStatus);
            resultArea = CreateRecognitionArea(open, liveTranslator!, resultHeight, recognitionAreaHeight,
                setClipboard ?? Clipboard.SetText, out openRecognition);
        }
        void CopyImage() => CopyPinContent(() =>
        {
            ImageClipboard(snapshot!);
            ShowCopyStatus("已复制图片");
        });
        void SaveImage()
        {
            try
            {
                if (DesktopSelection.SaveImage(this, snapshot!)) ShowCopyStatus("已保存");
            }
            catch (Exception error) when (error is System.IO.IOException or UnauthorizedAccessException or ExternalException)
            {
                MessageBox.Show(this, "无法保存图片，请换一个位置重试。", "保存图片", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
        }
        Action? translateImage = null;
        if (snapshot is not null && liveTranslator is ConfiguredTranslator vision && settings is not null)
        {
            ImageTranslationWindow? dialog = null;
            translateImage = () =>
            {
                if (dialog is null)
                {
                    dialog = new ImageTranslationWindow(snapshot, settings, vision.TranslateImageAsync) { Owner = this };
                    dialog.Closed += (_, _) => dialog = null;
                    dialog.Show();
                }
                else dialog.Activate();
            };
        }
        var menu = CreateOptions(snapshot is null ? null : CopyImage, SaveImage, clipboardText,
            setClipboard ?? Clipboard.SetText, settings, openRecognition, translateImage);
        if (snapshot is not null)
        {
            QrWindow? qr = null;
            var item = MenuAction(menu, "识别二维码", "PinQr", () =>
            {
                if (qr != null) { qr.Activate(); return; }
                qr = new QrWindow(snapshot) { Owner = this };
                qr.Closed += (_, _) => qr = null;
                qr.Show();
            });
            menu.Items.Remove(item);
            menu.Items.Insert(2, item);
        }
        if (translateSnapshot is not null)
            resultArea = CreateTranslationArea(menu, translateSnapshot, resultHeight);
        var copyEntry = snapshot is null ? null : menu.Items.OfType<MenuItem>()
            .First(item => AutomationProperties.GetAutomationId(item) == "PinCopy");
        MenuItem? selectionItem = null;
        MenuItem? translateItem = null;
        void PrepareMenu(string? selected)
        {
            if (selectionItem is not null) menu.Items.Remove(selectionItem);
            if (translateItem is not null) menu.Items.Remove(translateItem);
            selectionItem = null;
            translateItem = null;
            if (copyEntry is not null)
                copyEntry.InputGestureText = string.IsNullOrEmpty(selected) ? "Ctrl+C" : "";
            if (string.IsNullOrEmpty(selected)) return;
            selectionItem = DesktopStyle.Command("复制选中文字", "PinCopySelection", "Ctrl+C");
            selectionItem.Click += (_, _) => CopySelection(selected);
            menu.Items.Insert(0, selectionItem);
            if (translateSelection is null) return;
            translateItem = DesktopStyle.Command("翻译选中文字", "PinTranslateSelection", "Ctrl+Enter");
            translateItem.ToolTip = "只将选中的文字发送给已配置的翻译服务";
            translateItem.Click += (_, _) => translateSelection(selected);
            menu.Items.Insert(1, translateItem);
        }

        if (backgroundStatus is not null)
        {
            // Announce background OCR without covering even a tiny image or reserving a footer.
            backgroundStatus.Opacity = 0;
            backgroundStatus.Height = 0;
            backgroundStatus.Background = DesktopStyle.Glass;
            backgroundStatus.Padding = new Thickness(5, 2, 5, 2);
            backgroundStatus.VerticalAlignment = VerticalAlignment.Bottom;
            backgroundStatus.HorizontalAlignment = HorizontalAlignment.Center;
            var feedback = new Canvas { IsHitTestVisible = false, ClipToBounds = true };
            feedback.SizeChanged += (_, _) => backgroundStatus.MaxWidth = feedback.ActualWidth;
            Canvas.SetBottom(backgroundStatus, 0);
            feedback.Children.Add(backgroundStatus);
            content.Children.Add(feedback);
        }
        if (resultArea is not null)
        {
            if (sizeImage is not null)
            {
                resultArea.SizeChanged += (_, _) => sizeImage();
                resultArea.IsVisibleChanged += (_, _) => sizeImage();
            }
            resultArea.Background = DesktopStyle.Glass;
            resultArea.BorderBrush = DesktopStyle.GlassEdge;
            resultArea.BorderThickness = new Thickness(1);
            resultArea.CornerRadius = new CornerRadius(0);
            Grid.SetRow(resultArea, 1);
            content.Children.Add(resultArea);
        }
        if (snapshot is not null) AddHoverClose(content, imageArea);
        Border frame = new();
        frame.BorderBrush = bitmap is null ? DesktopStyle.GlassFrame :
            SystemParameters.HighContrast ? SystemColors.WindowTextBrush : new SolidColorBrush(Color.FromArgb(105, 101, 184, 249));
        frame.BorderThickness = new Thickness(frameWidth);
        frame.SnapsToDevicePixels = true;
        frame.Child = content;
        EnableFrameDrag(frame);
        if (bitmap is not null)
        {
            var outline = new ImagePinFrame
            {
                BorderBrush = Brushes.Transparent,
                BorderThickness = new Thickness(ImageOutlineWidth),
                SnapsToDevicePixels = true,
                Child = frame
            };
            EnableFrameDrag(outline);
            Content = outline;
        }
        else
        {
            Content = frame;
        }

        // The margin remains interactive even when the image passes clicks through.
        ContextMenu = menu;
        ContextMenuOpening += (_, _) => PrepareMenu(clickThrough ? null : imageText?.GetFocusedSelection());
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape)
            {
                e.Handled = true;
                // A held Escape must not close the pin immediately after clearing a selection.
                if (e.IsRepeat) return;
                if (menu.IsOpen) menu.IsOpen = false;
                else if (imageText?.ClearSelection() != true) Close();
            }
            else if (snapshot is not null && Keyboard.Modifiers == ModifierKeys.Control &&
                e.Key is Key.C or Key.S && Keyboard.FocusedElement is not System.Windows.Controls.Primitives.TextBoxBase)
            {
                e.Handled = true;
                if (e.IsRepeat) return;
                if (e.Key == Key.S) SaveImage();
                else if (imageText?.GetFocusedSelection() is { } selected) CopySelection(selected);
                else if (imageText?.IsSelectingRegion == true) ShowCopyStatus("正在局部识别…");
                else CopyImage();
            }
            else if (e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control &&
                imageText?.GetFocusedSelection() is { } selection)
            {
                e.Handled = true;
                if (!e.IsRepeat) translateSelection?.Invoke(selection);
            }
            else if (e.Key == Key.Apps || (e.Key == Key.F10 && Keyboard.Modifiers.HasFlag(ModifierKeys.Shift)))
            {
                e.Handled = true;
                PrepareMenu(imageText?.GetFocusedSelection());
                OpenOptions(menu, imageArea);
            }
        };
    }

    private void AddHoverClose(Grid content, Border imageArea)
    {
        // Canvas never contributes to the measured dimensions, even for tiny images.
        var overlay = new Canvas { ClipToBounds = true };
        var button = DesktopStyle.IconAction("", "PinHoverClose");
        var cross = DesktopStyle.ActionIcon("M1 1L11 11 M11 1L1 11", DesktopStyle.Ink);
        cross.Margin = new Thickness(0);
        button.Content = cross;
        hoverClose = button;
        button.Visibility = Visibility.Collapsed;
        button.Focusable = false;
        button.MinHeight = 0;
        button.Background = DesktopStyle.Glass;
        button.BorderBrush = DesktopStyle.GlassEdge;
        button.Foreground = DesktopStyle.Ink;
        button.ToolTip = "关闭贴图（可从托盘的最近关闭恢复）";
        AutomationProperties.SetName(button, "关闭贴图");
        button.Click += (_, _) => Close();
        overlay.Children.Add(button);
        content.Children.Add(overlay);
        void HideClose() => button.Visibility = Visibility.Collapsed;
        overlay.SizeChanged += (_, _) => HideClose();
        MouseLeave += (_, _) => HideClose();
        IsVisibleChanged += (_, _) => HideClose();
        PreviewMouseMove += (_, args) =>
        {
            // Activation can deliver a move with the button already down before WPF takes capture.
            if (button.IsMouseCaptured || (button.IsMouseOver && args.LeftButton == MouseButtonState.Pressed)) return;
            if (clickThrough || args.LeftButton != MouseButtonState.Released ||
                args.RightButton != MouseButtonState.Released || Mouse.Captured is not null)
            {
                HideClose();
                return;
            }
            var pos = args.GetPosition(overlay);
            double right = overlay.ActualWidth;
            if (imageArea.Child is ScrollViewer view && view.ComputedVerticalScrollBarVisibility == Visibility.Visible)
                right -= SystemParameters.VerticalScrollBarWidth;
            double shortSide = Math.Min(right, overlay.ActualHeight);
            double size = Math.Min(26, shortSide * (shortSide < 18 ? 0.72 : 0.55));
            double inset = Math.Min(5, size * 0.14);
            if (size < 3 || pos.X < right - size - 2 * inset || pos.X >= right ||
                pos.Y < 0 || pos.Y > size + 2 * inset)
            {
                HideClose();
                return;
            }
            button.Width = button.Height = size;
            cross.Width = cross.Height = size * 0.46;
            Canvas.SetRight(button, overlay.ActualWidth - right + inset);
            Canvas.SetTop(button, inset);
            button.Visibility = Visibility.Visible;
        };
    }

    private static double RoundBorder(double width, double dpiScale) => Math.Round(width * dpiScale) / dpiScale;

    private sealed class ImagePinFrame : Border
    {
        // Render only in the draggable margin. Blur effects on the image itself soften OCR pixels.
        protected override void OnRender(DrawingContext context)
        {
            base.OnRender(context);
            if (SystemParameters.HighContrast) return;
            var dpi = VisualTreeHelper.GetDpi(this);
            int layers = Math.Max(1, (int)Math.Round(BorderThickness.Left * dpi.DpiScaleX));
            for (int i = 0; i < layers; i++)
            {
                double x = (i + 0.5) / dpi.DpiScaleX;
                double y = (i + 0.5) / dpi.DpiScaleY;
                if (ActualWidth <= 2 * x || ActualHeight <= 2 * y) break;
                double t = (i + 1.0) / layers;
                var pen = new Pen(new SolidColorBrush(Color.FromArgb((byte)(2 + 85 * t * t), 56, 158, 248)),
                    1 / dpi.DpiScaleX);
                pen.Freeze();
                context.DrawRectangle(null, pen, new Rect(x, y, ActualWidth - 2 * x, ActualHeight - 2 * y));
            }
        }
    }

    private void KeepWithinMonitor()
    {
        var handle = new WindowInteropHelper(this).Handle;
        if (!IsVisible || handle == IntPtr.Zero || !GetWindowRect(handle, out var bounds)) return;

        var screen = System.Windows.Forms.Screen.FromHandle(handle).WorkingArea;
        int left = Math.Clamp(bounds.Left, screen.Left, Math.Max(screen.Left, screen.Right - (bounds.Right - bounds.Left)));
        int top = Math.Clamp(bounds.Top, screen.Top, Math.Max(screen.Top, screen.Bottom - (bounds.Bottom - bounds.Top)));
        if (left != bounds.Left || top != bounds.Top)
            SetWindowPos(handle, IntPtr.Zero, left, top, 0, 0, 0x0015); // no size, z-order or activation change
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct WindowRect { internal int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool GetWindowRect(IntPtr handle, out WindowRect bounds);

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool SetWindowPos(IntPtr handle, IntPtr after, int x, int y, int width, int height, uint flags);

    private ContextMenu CreateOptions(Action? copyImage, Action saveImage, string? clipboardText, Action<string> setClipboard,
        ITranslationSettings? settings, Action<bool>? openRecognition, Action? translateImage)
    {
        var menu = DesktopStyle.Menu();
        if (copyImage is not null)
        {
            MenuAction(menu, "复制图片", "PinCopy", copyImage).InputGestureText = "Ctrl+C";
            MenuAction(menu, "保存图片", "PinSave", saveImage).InputGestureText = "Ctrl+S";
        }
        else if (clipboardText is not null)
            MenuAction(menu, "复制文字", "PinCopy", () => CopyPinContent(() => setClipboard(clipboardText)));
        if (openRecognition is not null)
        {
            menu.Items.Add(DesktopStyle.Divider());
            MenuAction(menu, "查看全文", "PinViewRecognizedText", () => openRecognition(false));
            MenuAction(menu, "翻译全文", "PinTranslateFullText", () => OpenRecognition(true, false))
                .ToolTip = "将全文发送给已配置的翻译服务";
            if (translateImage is not null)
                MenuAction(menu, "大模型翻译图片…", "PinTranslateImage", translateImage)
                    .ToolTip = "确认后发送整张贴图，直接从图片翻译";
            MenuAction(menu, "重新识别", "PinRetryRecognition", () => openRecognition(true)).ToolTip = "按住 Shift 在贴图上拖框，可单独识别框内文字";
        }
        if (clipboardText is not null)
        {
            MenuAction(menu, "在主窗打开", "PinOpenClipboardTextInWorkbench", () => OpenTextInWorkbench?.Invoke(clipboardText));
        }
        if (settings is not null)
        {
            MenuAction(menu, "翻译设置", "PinTranslationSettingsButton",
                () => new TranslationSettingsWindow(settings) { Owner = this }.ShowDialog());
        }
        menu.Items.Add(DesktopStyle.Divider());
        var topmost = MenuAction(menu, "置顶", "PinTopmost", () => Topmost = !Topmost);
        topmost.IsCheckable = true;
        var through = MenuAction(menu, "鼠标穿透", "PinClickThrough", () =>
        {
            SetClickThrough(!clickThrough);
            if (clickThrough) ClickThroughEnabled?.Invoke(Number);
        });
        through.IsCheckable = true;
        menu.Items.Add(DesktopStyle.Divider());
        var lower = MenuAction(menu, "降低不透明度", "PinOpacityDecrease", () => ChangeOpacity(-10));
        var higher = MenuAction(menu, "提高不透明度", "PinOpacityIncrease", () => ChangeOpacity(10));
        var reset = MenuAction(menu, "重置不透明度", "PinOpacityReset", () =>
        {
            opacityPercent = 100;
            ApplyPresentation();
        });
        menu.Items.Add(DesktopStyle.Divider());
        var hide = MenuAction(menu, "隐藏贴图", "PinHide", Hide);
        hide.InputGestureText = "托盘恢复";
        AutomationProperties.SetName(hide, "隐藏贴图（从托盘恢复）");
        MenuAction(menu, "关闭贴图", "PinClose", Close);
        lower.InputGestureText = $"当前 {opacityPercent}%";
        reset.InputGestureText = "100%";
        menu.Opened += (_, _) =>
        {
            topmost.IsChecked = Topmost;
            through.IsChecked = clickThrough;
            lower.IsEnabled = opacityPercent > 30;
            higher.IsEnabled = opacityPercent < 100;
            reset.IsEnabled = opacityPercent < 100;
            lower.InputGestureText = $"当前 {opacityPercent}%";
        };
        menu.Closed += (_, _) =>
        {
            menu.ClearValue(ContextMenu.PlacementTargetProperty);
            menu.ClearValue(ContextMenu.PlacementProperty);
        };
        return menu;
    }

    private static MenuItem MenuAction(ContextMenu menu, string label, string id, Action command)
    {
        var item = DesktopStyle.Command(label, id);
        item.Click += (_, _) => command();
        menu.Items.Add(item);
        return item;
    }

    private void CopyPinContent(Action copy)
    {
        try
        {
            copy();
        }
        catch (ExternalException)
        {
            MessageBox.Show(this, "剪贴板暂不可用，请重试。", "复制贴图", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private static void OpenOptions(ContextMenu menu, FrameworkElement anchor)
    {
        menu.PlacementTarget = anchor;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Center;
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
        if (hoverClose is not null) hoverClose.Visibility = Visibility.Collapsed;
        if (pinImageArea is not null) pinImageArea.IsHitTestVisible = !clickThrough;
        LayoutUpdated -= SynchronizeClickThrough;
        if (clickThrough) LayoutUpdated += SynchronizeClickThrough;
        SynchronizeClickThrough();
    }

    private void SetClickThrough(bool enabled)
    {
        if (!enabled && clickThroughPresentation?.Reset() == false)
        {
            NoteClickThroughFailure("暂时无法恢复图面点击，请重试。");
            return;
        }
        if (pinImageArea is not null) pinImageArea.ToolTip = null;
        clickThrough = enabled;
        ApplyPresentation();
    }

    private void NoteClickThroughFailure(string message)
    {
        if (pinImageArea is not null) pinImageArea.ToolTip = message;
    }

    private void SynchronizeClickThrough(object? sender, EventArgs e) => SynchronizeClickThrough();

    private void SynchronizeClickThrough()
    {
        if (closed || !clickThrough || !IsVisible)
        {
            if (clickThroughPresentation?.Reset() != false) clickThroughPresentation = null;
            return;
        }

        var handle = new WindowInteropHelper(this).Handle;
        if (handle == IntPtr.Zero || pinImageArea is not { IsVisible: true } image) return;
        clickThroughPresentation ??= new PinPresentation(handle);
        if (clickThroughPresentation.Update(image, Opacity)) return;
        SetClickThrough(false);
        if (!clickThrough) NoteClickThroughFailure("暂时无法启用鼠标穿透，请重试。");
    }

    private Func<bool, Task<string>> CreateRecognitionCommand(Func<CancellationToken, Task<string>> recognize,
        Func<OcrLanguage>? recognitionLanguage, TextBlock backgroundStatus)
    {
        Task<string>? active = null;
        CancellationTokenSource? activeCancellation = null;
        OcrLanguage? activeLanguage = null;
        var token = lifetime.Token;

        void SetStatus(string message)
        {
            backgroundStatus.Opacity = 0;
            backgroundStatus.Text = message;
            backgroundStatus.Visibility = message.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            if (message.Length > 0 && AutomationPeer.ListenerExists(AutomationEvents.LiveRegionChanged))
                UIElementAutomationPeer.CreatePeerForElement(backgroundStatus)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
        }

        async Task<string> RunRecognition(Task<string>? previous, CancellationTokenSource cancellation)
        {
            using var requestCancellation = cancellation;
            if (previous is { IsCompleted: false })
            {
                try { await previous; }
                catch (Exception) { }
            }
            requestCancellation.Token.ThrowIfCancellationRequested();
            return await recognize(requestCancellation.Token);
        }

        async Task WatchBackground(Task<string> request)
        {
            try
            {
                if (await Task.WhenAny(request, Task.Delay(350, token)) != request &&
                    !closed && ReferenceEquals(request, active))
                    SetStatus("识别中");

                var original = await request;
                if (closed || !ReferenceEquals(request, active)) return;
                SetStatus(string.IsNullOrWhiteSpace(original) ? "未识别到文字" : string.Empty);
            }
            catch (OperationCanceledException)
            {
                if (closed || !ReferenceEquals(request, active)) return;
                SetStatus(string.Empty);
            }
            catch (Exception)
            {
                if (closed || !ReferenceEquals(request, active)) return;
                SetStatus("识别失败");
            }

            if (backgroundStatus.Visibility != Visibility.Visible) return;
            try { await Task.Delay(2200, token); }
            catch (OperationCanceledException) { return; }
            if (!closed && ReferenceEquals(request, active)) SetStatus(string.Empty);
        }

        Task<string> GetOriginal(bool retry, bool automatic)
        {
            var language = recognitionLanguage?.Invoke();
            if (active is null || retry || language != activeLanguage)
            {
                if (active is { IsCompleted: false }) activeCancellation?.Cancel();
                activeCancellation = CancellationTokenSource.CreateLinkedTokenSource(token);
                activeLanguage = language;
                active = RunRecognition(active, activeCancellation);
                SetStatus(string.Empty);
                if (automatic) _ = WatchBackground(active);
            }
            return active;
        }

        void StartRecognition(object sender, RoutedEventArgs args)
        {
            Loaded -= StartRecognition;
            if (closed || active is not null) return;
            try { _ = GetOriginal(retry: false, automatic: true); }
            catch (Exception error)
            {
                active = Task.FromException<string>(error);
                _ = WatchBackground(active);
            }
        }

        Loaded += StartRecognition;
        return retry => GetOriginal(retry, automatic: false);
    }

    private Border CreateRecognitionArea(Func<bool, Task<string>> getOriginal, ITranslator liveTranslator,
        double resultHeight, double areaHeight, Action<string> setClipboard, out Action<bool> showOriginal)
    {
        var status = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
        status.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(status, "PinnedRecognitionStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);

        var copy = CompactAction("复制原文", "CopyRecognizedTextButton");
        copy.Visibility = Visibility.Collapsed;
        copy.Margin = new Thickness(7, 0, 0, 0);

        var header = new DockPanel();
        var collapse = CompactAction("收起", "CollapsePinText");
        collapse.Margin = new Thickness(5, 0, 0, 0);
        DockPanel.SetDock(collapse, Dock.Right);
        header.Children.Add(collapse);
        DockPanel.SetDock(copy, Dock.Right);
        header.Children.Add(copy);
        header.Children.Add(status);

        var text = new TextBox
        {
            AcceptsReturn = true,
            TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            MaxHeight = resultHeight,
            Margin = new Thickness(0, 5, 0, 0),
            Visibility = Visibility.Collapsed
        };
        DesktopStyle.Field(text, square: true);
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
        string? ocrSource = null;
        panel.Children.Add(CreateLiveTranslationArea(text, liveTranslator, resultHeight, setClipboard, open,
            () => text.Text == ocrSource));
        var area = new Border
        {
            Padding = new Thickness(9, 6, 9, 7),
            Visibility = Visibility.Collapsed,
            Child = new ScrollViewer
            {
                Content = panel,
                Padding = new Thickness(0, 0, 12, 0),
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
                status.Text = CopyText(text.Text, "已复制原文。", setClipboard);
            }
        };
        Task<string>? displayedOriginal = null;
        var displayVersion = 0;
        string? fullDraft = null;
        string? fullOcrSource = null;
        bool showingSelection = false;
        collapse.Click += (_, _) =>
        {
            displayVersion++;
            area.Visibility = Visibility.Collapsed;
            Focus();
        };
        translateSelection = selected =>
        {
            if (closed || string.IsNullOrWhiteSpace(selected)) return;
            displayVersion++;
            if (!showingSelection && displayedOriginal is not null)
            {
                fullDraft = text.Text;
                fullOcrSource = ocrSource;
            }
            showingSelection = true;
            area.Visibility = Visibility.Visible;
            text.Text = selected;
            ocrSource = text.Text;
            text.Visibility = copy.Visibility = open.Visibility = Visibility.Visible;
            status.Text = "选中文字";
            translateRecognizedText?.Invoke();
        };
        async void ShowOriginal(bool retry)
        {
            if (closed) return;
            bool translate = translateAfterRecognition;
            bool copyAfter = copyRecognizedText;
            translateAfterRecognition = copyRecognizedText = false;
            var request = ++displayVersion;
            area.Visibility = Visibility.Visible;
            try
            {
                var original = getOriginal(retry);
                if (showingSelection)
                {
                    showingSelection = false;
                    if (fullDraft is not null && ReferenceEquals(original, displayedOriginal))
                    {
                        text.Text = fullDraft;
                        ocrSource = fullOcrSource;
                        status.Text = "原文";
                    }
                    else displayedOriginal = null;
                    fullDraft = null;
                    fullOcrSource = null;
                }
                if (ReferenceEquals(original, displayedOriginal))
                {
                    if (translate) translateRecognizedText?.Invoke();
                    if (copyAfter) status.Text = CopyText(text.Text, "已复制", setClipboard);
                    return;
                }
                displayedOriginal = null;
                text.Visibility = Visibility.Collapsed;
                text.Clear();
                copy.Visibility = Visibility.Collapsed;
                open.Visibility = Visibility.Collapsed;
                status.Text = "正在识别…";
                var recognized = await original;
                if (closed || request != displayVersion) return;
                if (string.IsNullOrWhiteSpace(recognized))
                {
                    status.Text = "未识别到文字。";
                    return;
                }

                displayedOriginal = original;
                text.Text = recognized;
                ocrSource = text.Text;
                text.Visibility = Visibility.Visible;
                copy.Visibility = Visibility.Visible;
                open.Visibility = Visibility.Visible;
                status.Text = "原文";
                if (copyAfter)
                {
                    status.Text = CopyText(recognized, "已复制", setClipboard);
                }
                if (translate) translateRecognizedText?.Invoke();
            }
            catch (OperationCanceledException)
            {
                if (!closed && request == displayVersion) status.Text = "识别已取消。";
            }
            catch (InvalidOperationException error)
            {
                if (!closed && request == displayVersion) status.Text = error.Message;
            }
            catch (Exception)
            {
                if (!closed && request == displayVersion) status.Text = "识别失败，请重试。";
            }
        }
        showOriginal = ShowOriginal;
        showRecognitionPanel = ShowOriginal;
        return area;
    }

    private StackPanel CreateLiveTranslationArea(TextBox source, ITranslator translator, double resultHeight,
        Action<string> setClipboard, Button open, Func<bool> isOcrSource)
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
        open.Margin = new Thickness(5, 0, 0, 0);
        actions.Children.Add(open);
        panel.Children.Add(actions);
        var status = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
        status.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(status, "PinnedLiveTranslationStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        var copy = CompactAction("复制译文", "CopyLiveTranslationButton");
        copy.Visibility = Visibility.Collapsed;
        copy.Margin = new Thickness(5, 0, 0, 0);
        var header = new DockPanel { Margin = new Thickness(0, 5, 0, 0), Visibility = Visibility.Collapsed };
        var pin = CompactAction("钉住译文", "PinLiveTranslationButton");
        pin.Visibility = Visibility.Collapsed;
        pin.Margin = new Thickness(5, 0, 0, 0);
        DockPanel.SetDock(pin, Dock.Right);
        header.Children.Add(pin);
        DockPanel.SetDock(copy, Dock.Right);
        header.Children.Add(copy);
        header.Children.Add(status);
        panel.Children.Add(header);

        var result = new TextBox
        {
            IsReadOnly = true,
            TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            MaxHeight = resultHeight,
            Margin = new Thickness(0, 5, 0, 0),
            Visibility = Visibility.Collapsed
        };
        DesktopStyle.Field(result, square: true);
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
            pin.Visibility = copy.Visibility = Visibility.Collapsed;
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
                var translated = isOcrSource()
                    ? await translator.TranslateOcrAsync(text, request.Token)
                    : await translator.TranslateAsync(text, request.Token);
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
                pin.Visibility = copy.Visibility = Visibility.Visible;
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
        pin.Click += (_, _) =>
        {
            if (!closed && !string.IsNullOrWhiteSpace(result.Text)) PinTranslation?.Invoke(result.Text);
        };
        copy.Click += (_, _) =>
        {
            if (!closed && !string.IsNullOrWhiteSpace(result.Text))
            {
                SetStatus(CopyText(result.Text, "已复制译文。", setClipboard));
            }
        };
        PreviewKeyDown += async (_, e) =>
        {
            if (!e.Handled && panel.IsVisible && e.Key == Key.Enter && Keyboard.Modifiers == ModifierKeys.Control)
            {
                e.Handled = true;
                if (!e.IsRepeat)
                {
                    await TranslateAsync();
                }
            }
        };
        UpdateControls();
        translateRecognizedText = () => _ = TranslateAsync();
        return panel;
    }

    private static Button CompactAction(string label, string id, bool primary = false)
    {
        var button = DesktopStyle.Action(label, id, primary);
        DesktopStyle.UseSquareAction(button);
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

    private Border CreateTranslationArea(ContextMenu menu, Func<CancellationToken, Task<string>> translateSnapshot,
        double resultHeight)
    {
        var translate = DesktopStyle.Command("翻译贴图", "TranslatePinButton");
        menu.Items.Insert(2, translate);
        var result = DesktopStyle.Label(string.Empty, 15, DesktopStyle.Ink);
        AutomationProperties.SetAutomationId(result, "PinnedTranslationResult");
        AutomationProperties.SetLiveSetting(result, AutomationLiveSetting.Polite);
        var resultArea = new Border
        {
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

    private void EnableFrameDrag(Border frame)
    {
        frame.MouseLeftButtonDown += (sender, e) =>
        {
            if (ReferenceEquals(e.OriginalSource, frame)) DragPin(sender, e);
        };
        frame.QueryCursor += (_, e) =>
        {
            if (!ReferenceEquals(e.OriginalSource, frame)) return;
            e.Cursor = Cursors.SizeAll;
            e.Handled = true;
        };
    }

    // Use physical window edges, including the draggable margin. Snap only after release.
    private void SnapAfterMove()
    {
        if (Keyboard.Modifiers.HasFlag(ModifierKeys.Control) || !IsVisible) return;
        var handle = new WindowInteropHelper(this).Handle;
        if (!GetWindowRect(handle, out var rect)) return;
        var screen = System.Windows.Forms.Screen.FromHandle(handle).WorkingArea;
        int tolerance = (int)Math.Round(8 * VisualTreeHelper.GetDpi(this).DpiScaleX);
        int dx = tolerance + 1, dy = tolerance + 1;
        static void Consider(ref int offset, int gap)
        {
            if (Math.Abs(gap) < Math.Abs(offset)) offset = gap;
        }
        Consider(ref dx, screen.Left - rect.Left);
        Consider(ref dx, screen.Right - rect.Right);
        Consider(ref dy, screen.Top - rect.Top);
        Consider(ref dy, screen.Bottom - rect.Bottom);
        foreach (var other in Application.Current.Windows.OfType<PinWindow>())
        {
            if (other == this || !other.IsVisible || other.WindowState == WindowState.Minimized ||
                !GetWindowRect(new WindowInteropHelper(other).Handle, out var target)) continue;
            if (target.Top <= rect.Bottom + tolerance && target.Bottom >= rect.Top - tolerance)
            {
                Consider(ref dx, target.Left - rect.Right);
                Consider(ref dx, target.Right - rect.Left);
                Consider(ref dx, target.Left - rect.Left);
                Consider(ref dx, target.Right - rect.Right);
            }
            if (target.Left <= rect.Right + tolerance && target.Right >= rect.Left - tolerance)
            {
                Consider(ref dy, target.Top - rect.Bottom);
                Consider(ref dy, target.Bottom - rect.Top);
                Consider(ref dy, target.Top - rect.Top);
                Consider(ref dy, target.Bottom - rect.Bottom);
            }
        }
        if (Math.Abs(dx) > tolerance) dx = 0;
        if (Math.Abs(dy) > tolerance) dy = 0;
        if (dx != 0 || dy != 0)
            SetWindowPos(handle, IntPtr.Zero, rect.Left + dx, rect.Top + dy, 0, 0, 0x0015);
    }

    private void DragPin(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            e.Handled = true;
            var before = (Left, Top);
            DragMove();
            if ((Left, Top) != before) SnapAfterMove();
            KeepWithinMonitor();
        }
    }

    protected override void OnClosed(EventArgs e)
    {
        closed = true;
        LayoutUpdated -= SynchronizeClickThrough;
        clickThroughPresentation?.Dispose();
        lifetime.Cancel();
        lifetime.Dispose();
        base.OnClosed(e);
    }
}
