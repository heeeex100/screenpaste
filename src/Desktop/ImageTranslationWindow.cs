using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using Dodo.Core;
using Dodo.Providers;

namespace Dodo.Desktop;

internal sealed class ImageTranslationWindow : Window
{
    private enum View { Preview, Compare, Overlay, Original }
    internal Action<string> CopyText { get; set; } = Clipboard.SetText;

    internal ImageTranslationWindow(PixelImage image, ITranslationSettings settings,
        Func<PixelImage, TranslationProfile, CancellationToken, Task<ImageTranslation>> translate)
    {
        Title = "图片翻译";
        DesktopStyle.Dialog(this);
        AutomationProperties.SetAutomationId(this, "ImageTranslationWindow");
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ShowInTaskbar = false;
        Topmost = true;
        Width = Math.Min(image.Width > image.Height * 1.5 ? 720 : 850, SystemParameters.WorkArea.Width);
        Height = Math.Min(640, SystemParameters.WorkArea.Height);
        MinWidth = Math.Min(398, Width);
        MinHeight = Math.Min(420, Height);

        var root = new DockPanel { Margin = new Thickness(18) };
        Content = root;
        void DockAt(UIElement child, Dock dock)
        {
            DockPanel.SetDock(child, dock);
            root.Children.Add(child);
        }

        var destination = DesktopStyle.Label("", 14, DesktopStyle.Ink, emphasized: true);
        destination.TextWrapping = TextWrapping.NoWrap;
        destination.TextTrimming = TextTrimming.CharacterEllipsis;
        destination.Margin = new Thickness(0, 0, 0, 12);
        DockAt(destination, Dock.Top);
        var tabs = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 12) };
        DockAt(tabs, Dock.Top);
        Button Tab(string label, View mode)
        {
            var button = DesktopStyle.Action(label, "ImageTranslation" + mode);
            button.Margin = new Thickness(0, 0, 6, 0);
            button.MinHeight = 32;
            tabs.Children.Add(button);
            return button;
        }

        var actions = new DockPanel { LastChildFill = false, Margin = new Thickness(0, 12, 0, 0) };
        DockAt(actions, Dock.Bottom);
        var configure = DesktopStyle.Action("翻译设置", "ImageTranslationSettings", quiet: true);
        var submit = DesktopStyle.Action("发送图片并翻译", "ImageTranslationSubmit", primary: true);
        var copy = DesktopStyle.Action("复制译文", "ImageTranslationCopy", primary: true);
        var back = DesktopStyle.Action("返回译文", "ImageTranslationBack");
        foreach (var button in new[] { copy, submit, back })
        {
            DockPanel.SetDock(button, Dock.Right);
            actions.Children.Add(button);
        }
        actions.Children.Add(configure);
        var fit = DesktopStyle.Action("展开查看", "ImageTranslationFit", quiet: true);
        actions.Children.Add(fit);
        var status = DesktopStyle.Label("", 13, DesktopStyle.Muted);
        status.TextWrapping = TextWrapping.Wrap;
        status.Margin = new Thickness(0, 10, 0, 0);
        AutomationProperties.SetAutomationId(status, "ImageTranslationStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        DockAt(status, Dock.Bottom);

        var source = DesktopStyle.BitmapFor(image);
        var preview = new Image { Source = source, Stretch = Stretch.Uniform, StretchDirection = StretchDirection.DownOnly };
        AutomationProperties.SetAutomationId(preview, "ImageTranslationPreview");
        AutomationProperties.SetName(preview, "原图");
        // Original and translated layers share one coordinate space and scroll offset.
        var detail = new Grid { Width = image.Width, Height = image.Height, ClipToBounds = true };
        detail.Children.Add(new Image { Source = source, Stretch = Stretch.Fill });
        var layer = new Canvas { ClipToBounds = true };
        AutomationProperties.SetAutomationId(layer, "ImageTranslationLayer");
        detail.Children.Add(layer);
        var fitted = new Viewbox { Child = detail, StretchDirection = StretchDirection.DownOnly };
        var scroll = new ScrollViewer
        {
            Content = fitted, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center
        };
        void SetExpanded(bool expanded)
        {
            scroll.HorizontalScrollBarVisibility = scroll.VerticalScrollBarVisibility =
                expanded ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled;
            fit.Content = expanded ? "适应窗口" : "展开查看";
        }
        fit.Click += (_, _) => SetExpanded(scroll.HorizontalScrollBarVisibility == ScrollBarVisibility.Disabled);
        var imageFrame = new Border
        {
            BorderThickness = new Thickness(1), BorderBrush = DesktopStyle.Line,
            Background = DesktopStyle.Surface, CornerRadius = DesktopStyle.ControlRadius,
            Padding = new Thickness(8), Child = preview
        };
        var output = new TextBox { IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, AcceptsReturn = true };
        DesktopStyle.Field(output);
        output.Padding = new Thickness(14, 12, 14, 12);
        output.FontSize = 15;
        AutomationProperties.SetAutomationId(output, "ImageTranslationResult");
        AutomationProperties.SetName(output, "图片译文");
        var body = new Grid();
        body.ColumnDefinitions.Add(new ColumnDefinition());
        body.ColumnDefinitions.Add(new ColumnDefinition());
        body.RowDefinitions.Add(new RowDefinition());
        body.RowDefinitions.Add(new RowDefinition());
        body.Children.Add(imageFrame);
        body.Children.Add(output);
        root.Children.Add(body);

        TranslationProfile? profile = null;
        CancellationTokenSource? running = null;
        ImageTranslation? result = null;
        bool closed = false;
        View current = View.Preview;
        var compare = Tab("对照", View.Compare);
        var overlay = Tab("原位译文", View.Overlay);
        var original = Tab("原图", View.Original);
        compare.Click += (_, _) => ShowView(View.Compare);
        overlay.Click += (_, _) => ShowView(View.Overlay);
        original.Click += (_, _) => ShowView(View.Original);

        void ArrangeComparison()
        {
            bool comparing = current == View.Compare;
            bool side = comparing && body.ActualWidth >= 700 && image.Width <= image.Height * 1.5;
            body.ColumnDefinitions[1].Width = side ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            body.RowDefinitions[1].Height = comparing && !side ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
            Grid.SetColumn(output, side ? 1 : 0);
            Grid.SetRow(output, side ? 0 : 1);
            output.Margin = side ? new Thickness(12, 0, 0, 0) : new Thickness(0, 12, 0, 0);
        }
        body.SizeChanged += (_, _) => ArrangeComparison();

        void ShowView(View mode)
        {
            if (mode == View.Overlay && layer.Children.Count == 0) mode = View.Compare;
            current = mode;
            bool confirming = mode == View.Preview;
            tabs.Visibility = copy.Visibility = confirming ? Visibility.Collapsed : Visibility.Visible;
            back.Visibility = confirming && result != null && running == null ? Visibility.Visible : Visibility.Collapsed;
            overlay.IsEnabled = layer.Children.Count > 0;
            overlay.ToolTip = overlay.IsEnabled ? "在原图上查看译文" : "模型没有返回可用的位置";
            ToolTipService.SetShowOnDisabled(overlay, true);
            DesktopStyle.SetNavigationSelection(compare, mode == View.Compare);
            DesktopStyle.SetNavigationSelection(original, mode == View.Original);
            DesktopStyle.SetNavigationSelection(overlay, mode == View.Overlay);
            output.Visibility = mode == View.Compare ? Visibility.Visible : Visibility.Collapsed;
            imageFrame.Child = mode is View.Preview or View.Compare ? preview : scroll;
            layer.Visibility = mode == View.Overlay ? Visibility.Visible : Visibility.Collapsed;
            configure.Visibility = confirming ? Visibility.Visible : Visibility.Collapsed;
            fit.Visibility = mode is View.Overlay or View.Original ? Visibility.Visible : Visibility.Collapsed;
            submit.Content = confirming ? "发送图片并翻译" : "重新翻译";
            submit.Margin = confirming ? new Thickness(8, 0, 0, 0) : new Thickness(0, 0, 8, 0);
            DesktopStyle.SetActionMode(submit, confirming);
            ArrangeComparison();
            if (!confirming)
            {
                submit.IsEnabled = true;
                status.Text = mode switch
                {
                    View.Overlay => "位置由模型估计。悬停查看完整译文，切换「原图」核对。",
                    View.Original => $"原图  ·  {image.Width} × {image.Height}",
                    _ => overlay.IsEnabled ? "可直接选取部分译文，或复制全部译文。" : "未获得可靠的文字位置，已保留原图和完整译文。"
                };
            }
        }

        void Refresh()
        {
            try
            {
                var updated = settings.Load();
                if (updated != profile)
                {
                    result = null;
                    layer.Children.Clear();
                    output.Clear();
                }
                profile = updated;
                ShowView(View.Preview);
                destination.Text = $"{profile.Provider}  ·  {profile.Model}  →  {profile.TargetLanguage}";
                destination.ToolTip = destination.Text;
                submit.IsEnabled = settings.HasKey(profile.Provider);
                status.Text = submit.IsEnabled
                    ? $"确认后将整张贴图（{image.Width} × {image.Height}）发送至 {profile.Provider}。请使用支持图片输入的模型。"
                    : $"请在翻译设置中保存 {profile.Provider} 的密钥，并选择支持图片输入的模型。";
            }
            catch (Exception)
            {
                ShowView(View.Preview);
                submit.IsEnabled = false;
                status.Text = "读取翻译配置失败，请检查翻译设置。";
            }
        }
        Refresh();
        back.Click += (_, _) => ShowView(View.Compare);
        configure.Click += (_, _) =>
        {
            new TranslationSettingsWindow(settings) { Owner = this }.ShowDialog();
            Refresh();
        };
        copy.Click += (_, _) =>
        {
            try { CopyText(output.Text); status.Text = "已复制译文。"; }
            catch (System.Runtime.InteropServices.ExternalException) { status.Text = "剪贴板暂不可用，请重试。"; }
        };
        Closed += (_, _) => { closed = true; running?.Cancel(); };
        submit.Click += async (_, _) =>
        {
            if (running is not null) { running.Cancel(); return; }
            if (current != View.Preview) { Refresh(); return; }
            if (profile is null || closed || !submit.IsEnabled) return;
            using var request = new CancellationTokenSource();
            running = request;
            back.Visibility = Visibility.Collapsed;
            configure.IsEnabled = false;
            submit.Content = "取消";
            status.Text = $"正在用 {profile.Provider} 翻译图片…";
            try
            {
                var translated = await translate(image, profile, request.Token);
                request.Token.ThrowIfCancellationRequested();
                if (closed) return;
                result = translated;
                output.Text = translated.Text;
                output.ScrollToHome();
                layer.Children.Clear();
                if (translated.Blocks.Count > 0 && System.Linq.Enumerable.All(translated.Blocks,
                    block => block.Width * image.Width >= 14 && block.Height * image.Height >= 12))
                    foreach (var block in translated.Blocks) AddBlock(layer, image, block);
                SetExpanded(false);
                scroll.ScrollToHome();
                ShowView(View.Compare);
            }
            catch (OperationCanceledException) { if (!closed) status.Text = "已取消。"; }
            catch (TimeoutException) { if (!closed) status.Text = "请求超时，请重试。"; }
            catch (InvalidOperationException error)
            {
                if (!closed) status.Text = error.Message + " 请确认模型支持图片输入。";
            }
            catch (Exception) { if (!closed) status.Text = "图片翻译失败，请检查网络和模型设置。"; }
            finally
            {
                running = null;
                if (!closed)
                {
                    configure.IsEnabled = true;
                    if (current == View.Preview) ShowView(View.Preview);
                }
            }
        };
    }

    private static void AddBlock(Canvas layer, PixelImage image, ImageTextBlock block)
    {
        double width = block.Width * image.Width, height = block.Height * image.Height;
        var text = DesktopStyle.Label(block.Text, Math.Clamp(height * 0.65, 12, 20), DesktopStyle.Ink);
        text.TextWrapping = TextWrapping.Wrap;
        text.TextTrimming = TextTrimming.CharacterEllipsis;
        text.TextAlignment = TextAlignment.Center;
        text.VerticalAlignment = VerticalAlignment.Center;
        while (text.FontSize > 11)
        {
            text.Measure(new Size(Math.Max(1, width - 4), double.PositiveInfinity));
            if (text.DesiredSize.Height <= height) break;
            text.FontSize -= 1;
        }
        var panel = new Border
        {
            Width = width, Height = height, Padding = new Thickness(2, 0, 2, 0),
            Background = DesktopStyle.Surface, Child = text, ClipToBounds = true,
            ToolTip = new TextBlock { Text = block.Text, MaxWidth = 380, TextWrapping = TextWrapping.Wrap }
        };
        Canvas.SetLeft(panel, image.Width * block.Left);
        Canvas.SetTop(panel, image.Height * block.Top);
        layer.Children.Add(panel);
    }
}
