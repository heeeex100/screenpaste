using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Desktop;

internal static class DesktopStyle
{
    private static readonly bool Dark = Microsoft.Win32.Registry.GetValue(
        @"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize",
        "AppsUseLightTheme",1) is 0;
    internal static readonly SolidColorBrush Background = Tone(Dark ? 0x191F1Cu : 0xF2F5F1u, SystemColors.WindowBrush);
    internal static readonly SolidColorBrush Surface = Tone(Dark ? 0x242D28u : 0xFFFFFFu, SystemColors.WindowBrush);
    internal static readonly SolidColorBrush Banner = Tone(0x203B34, SystemColors.HighlightBrush);
    internal static readonly SolidColorBrush Ink = Tone(Dark ? 0xEEF4EFu : 0x203B34u, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush Muted = Tone(Dark ? 0xBED0C4u : 0x53675Fu, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush Accent = Tone(0x24624D, SystemColors.HighlightBrush);
    internal static readonly SolidColorBrush Pale = Tone(Dark ? 0x34463Cu : 0xE8F0EBu, SystemColors.ControlBrush);
    internal static readonly SolidColorBrush Line = Tone(Dark ? 0x52675Au : 0xD9E3DCu, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush White = Tone(0xFFFFFF, SystemColors.HighlightTextBrush);
    internal static readonly SolidColorBrush Focus = Tone(Dark ? 0xA5E7C2u : 0x24624Du, SystemColors.WindowTextBrush);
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

    internal static TextBlock Heading(string text) => Label(text, 17, Ink, emphasized: true);

    internal static void Dialog(Window window)
    {
        window.FontFamily = Font;
        window.Background = Background;
        window.Foreground = Ink;
        window.UseLayoutRounding = true;
    }

    internal static void Field(Control field)
    {
        field.FontFamily = Font;
        field.FontSize = 14;
        field.Foreground = Ink;
        field.Background = Background;
        field.BorderBrush = Line;
        field.BorderThickness = new Thickness(1);
        field.Padding = new Thickness(8, 6, 8, 6);
        field.MinHeight = 34;
    }

    internal static Border Card(UIElement child) => new()
    {
        Child = child,
        Background = Surface,
        BorderBrush = Line,
        BorderThickness = new Thickness(1),
        CornerRadius = new CornerRadius(14),
        Padding = new Thickness(16)
    };

    internal static Button Action(string text, string id, bool primary = false, bool quiet = false)
    {
        var button = new Button
        {
            Content = text,
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            Background = primary ? Accent : quiet ? Brushes.Transparent : Pale,
            Foreground = primary ? White : Ink,
            Padding = new Thickness(14, 0, 14, 0),
            MinHeight = 36,
            Cursor = Cursors.Hand,
            FocusVisualStyle = null,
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

    private static SolidColorBrush Tone(uint rgb, SolidColorBrush highContrast)
        => SystemParameters.HighContrast ? highContrast : Brush(rgb);

    private static ControlTemplate CreateActionTemplate()
    {
        var border = new FrameworkElementFactory(typeof(Border), "ActionBorder");
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(8));
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        border.SetValue(Border.BorderThicknessProperty, new Thickness(2));
        border.SetValue(Border.BorderBrushProperty, Brushes.Transparent);

        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, HorizontalAlignment.Center);
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);

        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        template.Triggers.Add(OpacityWhen(UIElement.IsMouseOverProperty, true, 0.83));
        template.Triggers.Add(OpacityWhen(Button.IsPressedProperty, true, 0.71));
        template.Triggers.Add(OpacityWhen(UIElement.IsEnabledProperty, false, 0.48));
        var focus = new Trigger { Property = UIElement.IsKeyboardFocusedProperty, Value = true };
        focus.Setters.Add(new Setter(Border.BorderBrushProperty, Focus, "ActionBorder"));
        template.Triggers.Add(focus);
        var primaryFocus = new MultiTrigger();
        primaryFocus.Conditions.Add(new System.Windows.Condition(UIElement.IsKeyboardFocusedProperty, true));
        primaryFocus.Conditions.Add(new System.Windows.Condition(Control.BackgroundProperty, Accent));
        primaryFocus.Setters.Add(new Setter(Border.BorderBrushProperty, White, "ActionBorder"));
        template.Triggers.Add(primaryFocus);
        return template;
    }

    private static Trigger OpacityWhen(DependencyProperty property, bool value, double opacity)
    {
        var trigger = new Trigger { Property = property, Value = value };
        trigger.Setters.Add(new Setter(UIElement.OpacityProperty, opacity));
        return trigger;
    }
}
