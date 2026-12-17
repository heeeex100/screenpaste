using System;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Core;
using ZXing;

namespace Dodo.Desktop;

internal sealed class QrWindow : Window
{
    internal static string[] Decode(PixelImage image)
    {
        var reader = new BarcodeReaderGeneric
        {
            AutoRotate = true,
            Options = new ZXing.Common.DecodingOptions
            {
                PossibleFormats = [BarcodeFormat.QR_CODE],
                TryHarder = true, TryInverted = true
            }
        };
        var source = new RGBLuminanceSource(image.CopyPixels(), image.Width, image.Height,
            RGBLuminanceSource.BitmapFormat.BGRA32);
        var values = reader.DecodeMultiple(source);
        if (values is not { Length: > 0 } && reader.Decode(source) is { } single) values = [single];
        return (values ?? []).Select(v => v.Text).Where(t => !string.IsNullOrWhiteSpace(t)).Distinct().ToArray();
    }

    internal QrWindow(PixelImage image)
    {
        Title = "识别二维码";
        DesktopStyle.Dialog(this);
        AutomationProperties.SetAutomationId(this, "QrWindow");
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ShowInTaskbar = false;
        Topmost = true;
        Width = Math.Min(460, SystemParameters.WorkArea.Width);
        Height = Math.Min(320, SystemParameters.WorkArea.Height);
        MinWidth = Math.Min(310, Width);
        MinHeight = Math.Min(240, Height);
        var root = new DockPanel { Margin = new Thickness(18) };
        Content = root;
        var status = DesktopStyle.Label("正在本地识别…", 14, DesktopStyle.Ink);
        AutomationProperties.SetAutomationId(status, "QrStatus");
        DockPanel.SetDock(status, Dock.Top);
        root.Children.Add(status);
        var list = new ComboBox { Visibility = Visibility.Collapsed, Margin = new Thickness(0, 8, 0, 0) };
        DesktopStyle.Field(list);
        DockPanel.SetDock(list, Dock.Top);
        root.Children.Add(list);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        DockPanel.SetDock(actions, Dock.Bottom);
        root.Children.Add(actions);
        var close = DesktopStyle.Action("关闭", "QrClose", quiet: true);
        var copy = DesktopStyle.Action("复制内容", "QrCopy", primary: true);
        copy.IsEnabled = false;
        actions.Children.Add(close);
        actions.Children.Add(copy);
        var text = new TextBox { IsReadOnly = true, TextWrapping = TextWrapping.Wrap,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Margin = new Thickness(0, 12, 0, 12) };
        DesktopStyle.Field(text);
        AutomationProperties.SetAutomationId(text, "QrContent");
        root.Children.Add(text);
        close.Click += (_, _) => Close();
        copy.Click += (_, _) =>
        {
            try { Clipboard.SetText(text.Text); status.Text = "已复制内容"; }
            catch (System.Runtime.InteropServices.ExternalException) { status.Text = "剪贴板忙，请重试。"; }
        };
        PreviewKeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Escape) Close(); };
        Loaded += async (_, _) =>
        {
            try
            {
                var values = await Task.Run(() => Decode(image));
                if (!IsVisible) return;
                if (values.Length == 0) { status.Text = "未找到二维码，请框选完整码和周围白边后重试。"; return; }
                list.SelectionChanged += (_, _) =>
                {
                    if (list.SelectedIndex < 0) return;
                    text.Text = values[list.SelectedIndex];
                    text.ScrollToHome();
                    status.Text = "已在本地识别，请核对内容后再使用。";
                };
                if (values.Length > 1) list.Visibility = Visibility.Visible;
                for (int i = 1; i <= values.Length; i++) list.Items.Add($"二维码 {i} / {values.Length}");
                list.SelectedIndex = 0;
                copy.IsEnabled = true;
            }
            catch (Exception) { status.Text = "识别失败，请缩小选区后重试。"; }
        };
    }
}
