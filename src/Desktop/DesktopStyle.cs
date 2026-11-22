using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Desktop;

internal static class DesktopStyle
{
    private static readonly bool Dark = Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
        "AppsUseLightTheme",1) is 0;
    internal static readonly SolidColorBrush Background = Brush(Dark ? 0x202724u : 0xF4F5F0u);
    internal static readonly SolidColorBrush Surface = Brush(Dark ? 0x29332Eu : 0xFFFFFFu);
    internal static readonly SolidColorBrush Banner = Brush(0x203B34);
    internal static readonly SolidColorBrush Ink = Brush(Dark ? 0xEEF4EFu : 0x203B34u);
    internal static readonly SolidColorBrush Muted = Brush(Dark ? 0xBED0C4u : 0x53675Fu);
    internal static readonly SolidColorBrush Accent = Brush(0x24624D);
    internal static readonly SolidColorBrush Pale = Brush(Dark ? 0x36473Eu : 0xE8F0EBu);
    internal static readonly SolidColorBrush Line = Brush(Dark ? 0x52675Au : 0xD9E3DCu);
    internal static readonly SolidColorBrush White = Brushes.White;
    internal static readonly FontFamily Font = new("Microsoft YaHei UI");
    private static readonly ControlTemplate ActionTemplate = CreateActionTemplate();

    internal static TextBlock Label(string text, double size, Brush color, bool emphasized = false) => new()
    {
        Text = text,
        FontSize = size,
        FontWeight = emphasized ? FontWeights.SemiBold : FontWeights.Normal,
        Foreground = color,
        TextWrapping = TextWrapping.Wrap
    };

    internal static Border Card(UIElement child) => new()
    {
        Child = child,
        Background = Surface,
        BorderBrush = Line,
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(14),
        Padding = new Thickness(16)
    };

    internal static Button Action(string text, string id, bool primary = false)
    {
        var button = new Button
        {
            Content = text,
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            Background = primary ? Accent : Pale,
            Foreground = primary ? White : Ink,
            Padding = new Thickness(14, 0, 14, 0),
            MinHeight = 36,
            Cursor = System.Windows.Input.Cursors.Hand,
            Template = ActionTemplate
        };
        AutomationProperties.SetAutomationId(button, id);
        return button;
    }

    internal static BitmapSource BitmapFor(PixelImage image)
    {
        var bitmap = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Bgra32,
            null, image.CopyPixels(), checked(image.Width * 4));
        bitmap.Freeze();
        return bitmap;
    }

    internal static SolidColorBrush Brush(uint rgb)
    {
        var brush = new SolidColorBrush(Color.FromRgb((byte)(rgb >> 16), (byte)(rgb >> 8), (byte)rgb));
        brush.Freeze();
        return brush;
    }

    private static ControlTemplate CreateActionTemplate()
    {
        var border = new FrameworkElementFactory(typeof(Border));
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));

        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);

        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        template.Triggers.Add(OpacityWhen(UIElement.IsMouseOverProperty, true, 0.83));
        template.Triggers.Add(OpacityWhen(Button.IsPressedProperty, true, 0.71));
        template.Triggers.Add(OpacityWhen(UIElement.IsEnabledProperty, false, 0.48));
        return template;
    }

    private static Trigger OpacityWhen(DependencyProperty property, bool value, double opacity)
    {
        var trigger = new Trigger { Property = property, Value = value };
        trigger.Setters.Add(new Setter(UIElement.OpacityProperty, opacity));
        return trigger;
    }
}
