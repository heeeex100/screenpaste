using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Desktop;

internal static partial class DesktopStyle
{
    internal static readonly SolidColorBrush Caption = Tone(0xEDF7FFu, SystemColors.WindowBrush);
    internal static readonly SolidColorBrush Surface = Tone(0xFBFDFFu, SystemColors.WindowBrush);
    internal static readonly SolidColorBrush Banner = Tone(0x182539, SystemColors.HighlightBrush);
    internal static readonly SolidColorBrush Ink = Tone(0x153350u, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush Muted = Tone(0x47637Fu, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush Accent = Tone(0x2656A8, SystemColors.HighlightBrush);
    internal static readonly SolidColorBrush Pale = Tone(0xE3EBF7u, SystemColors.ControlBrush);
    internal static readonly SolidColorBrush Line = Tone(0xCBD8E9u, SystemColors.WindowTextBrush);
    internal static readonly SolidColorBrush White = Tone(0xFFFFFF, SystemColors.HighlightTextBrush);
    internal static readonly SolidColorBrush Focus = Tone(0x2656A8u, SystemColors.WindowTextBrush);
    internal static readonly Brush Glass = GlassBrush();
    internal static readonly Brush SettingsNavigationBackground = Gradient(
        0xF2F9FFu, 0xE1F1FFu, SystemColors.WindowBrush);
    internal static readonly SolidColorBrush GlassEdge = Tone(0xB1D1EEu, SystemColors.WindowTextBrush);
    internal static readonly Brush GlassFrame = Gradient(0xFFFFFFu,
        0x9DBEDEu, SystemColors.WindowTextBrush);
    internal static readonly CornerRadius PanelRadius = new(14);
    internal static readonly CornerRadius ControlRadius = new(8);
    internal static readonly FontFamily Font = new("Microsoft YaHei UI");
    private static readonly Brush PrimaryAction = Gradient(0xDDF2FF, 0xB9DFFF, SystemColors.HighlightBrush);
    internal static readonly SolidColorBrush PrimaryInk = Tone(0x074E9C, SystemColors.HighlightTextBrush);
    internal static readonly SolidColorBrush ActionInk = Tone(0x174D83u, SystemColors.WindowTextBrush);
    private static readonly Brush ActionEdge = Tone(0xB4CDE3u, SystemColors.WindowTextBrush);
    private static readonly Brush SecondaryAction = Gradient(0xFFFFFFu,
        0xEBF5FFu, SystemColors.ControlBrush);
    private static readonly Brush ReadingGlass = Gradient(0xFFFFFFu,
        0xF7FBFFu, SystemColors.WindowBrush);
    private static readonly ControlTemplate ActionTemplate = CreateActionTemplate(ControlRadius);
    private static readonly ControlTemplate SquareActionTemplate = CreateActionTemplate(new CornerRadius(0));
    private static readonly ControlTemplate PasswordTemplate = CreateTextFieldTemplate(ControlRadius, true);
    private static readonly ControlTemplate TextFieldTemplate = CreateTextFieldTemplate(ControlRadius);
    private static readonly ControlTemplate SquareTextFieldTemplate = CreateTextFieldTemplate(new CornerRadius(0));

    internal static TextBlock Label(string text, double size, Brush color, bool emphasized = false) => new()
    {
        Text = text,
        FontSize = size,
        FontWeight = emphasized ? FontWeights.SemiBold : FontWeights.Normal,
        Foreground = color,
        TextWrapping = TextWrapping.Wrap
    };

    internal static TextBlock Heading(string text) => Label(text, 18, Ink, emphasized: true);

    internal static TextBlock Description(string text)
    {
        var description = Label(text, 13, Muted);
        description.Margin = new Thickness(0, 6, 0, 4);
        description.LineHeight = 20;
        return description;
    }

    internal static void Dialog(Window window)
    {
        window.FontFamily = Font;
        window.Background = Glass;
        window.Foreground = Ink;
        window.UseLayoutRounding = true;
        CapinBrand.SetWindowIcon(window);
        CapinBrand.TintCaption(window);
    }

    internal static Border Preference(string title, TextBlock detail, ComboBox picker, string id)
    {
        var row = new Grid();
        row.ColumnDefinitions.Add(new() { Width = new GridLength(3, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new() { Width = new GridLength(2, GridUnitType.Star), MaxWidth = 196 });
        var info = new StackPanel { Margin = new Thickness(0, 0, 18, 0) };
        var label = Label(title, 15, Ink, true);
        info.Children.Add(label);
        detail.Margin = new Thickness(0, 4, 0, 0);
        info.Children.Add(detail);
        row.Children.Add(info);
        Field(picker);
        picker.VerticalAlignment = VerticalAlignment.Center;
        AutomationProperties.SetLabeledBy(picker, label);
        AutomationProperties.SetAutomationId(picker, id);
        Grid.SetColumn(picker, 1);
        row.Children.Add(picker);
        return new Border
        {
            Background = Surface, BorderBrush = Line, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(10), Padding = new Thickness(18, 15, 18, 15),
            Margin = new Thickness(0, 14, 0, 0), Child = row
        };
    }

    internal static void Field(Control field, bool square = false)
    {
        field.FontFamily = Font;
        field.FontSize = 14;
        field.Foreground = Ink;
        field.Background = ReadingGlass;
        field.BorderBrush = Line;
        field.BorderThickness = new Thickness(1);
        field.Padding = new Thickness(8, 6, 8, 6);
        field.MinHeight = 36;
        if (field is ComboBox { IsEditable: false } picker && !SystemParameters.HighContrast)
        {
            picker.Template = (ControlTemplate)Frost["Picker"];
            picker.ItemContainerStyle = (Style)Frost["Option"];
            picker.FocusVisualStyle = null;
        }
        if (field is PasswordBox password)
        {
            password.Template = PasswordTemplate;
            password.CaretBrush = Ink;
        }
        if (field is TextBox text)
        {
            text.Template = square ? SquareTextFieldTemplate : TextFieldTemplate;
            text.CaretBrush = Ink;
        }
    }

    internal static Border Card(UIElement child) => new()
    {
        Child = child,
        Background = Glass,
        BorderBrush = GlassEdge,
        BorderThickness = new Thickness(1),
        CornerRadius = PanelRadius,
        Padding = new Thickness(16)
    };

    internal static Button Action(string text, string id, bool primary = false, bool quiet = false)
    {
        var button = new Button
        {
            Content = text,
            FontSize = 13,
            FontWeight = FontWeights.SemiBold,
            Padding = new Thickness(14, 0, 14, 0),
            MinHeight = 36,
            BorderThickness = new Thickness(1),
            HorizontalContentAlignment = HorizontalAlignment.Center,
            Cursor = Cursors.Hand,
            FocusVisualStyle = null,
            Template = ActionTemplate
        };
        SetActionMode(button, primary);
        if (quiet && !primary)
        {
            button.Background = Brushes.Transparent;
            button.Foreground = ActionInk;
            button.BorderBrush = Brushes.Transparent;
        }
        AutomationProperties.SetAutomationId(button, id);
        return button;
    }

    internal static FrameworkElement ActionIcon(string geometry, Brush ink) => new System.Windows.Shapes.Path
    {
        Data = Geometry.Parse(geometry),
        Stroke = ink,
        StrokeThickness = 1.4,
        StrokeStartLineCap = PenLineCap.Round,
        StrokeEndLineCap = PenLineCap.Round,
        StrokeLineJoin = PenLineJoin.Round,
        Width = 17,
        Height = 17,
        Stretch = Stretch.Uniform,
        Margin = new Thickness(0, 0, 8, 0),
        VerticalAlignment = VerticalAlignment.Center
    };

    internal static Button IconAction(string text, string id)
    {
        var button = Action(text, id, quiet: true);
        button.Width = 28;
        button.MinHeight = 28;
        button.Padding = new Thickness(0);
        button.FontSize = 16;
        return button;
    }

    internal static void SetActionMode(Button button, bool primary)
    {
        button.Background = primary ? PrimaryAction : SecondaryAction;
        button.Foreground = primary ? PrimaryInk : Ink;
        button.BorderBrush = ActionEdge;
    }

    internal static void SetNavigationSelection(Button button, bool selected)
    {
        button.FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal;
        if (selected)
        {
            SetActionMode(button, primary: true);
            return;
        }

        button.Background = Brushes.Transparent;
        button.Foreground = Muted;
        button.BorderBrush = Brushes.Transparent;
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

    private static Brush Gradient(uint top, uint bottom, SolidColorBrush highContrast)
    {
        if (SystemParameters.HighContrast) return highContrast;
        var brush = new LinearGradientBrush(Brush(top).Color, Brush(bottom).Color, 118);
        brush.Freeze();
        return brush;
    }

    private static Brush GlassBrush()
    {
        if (SystemParameters.HighContrast) return SystemColors.WindowBrush;
        var brush = new LinearGradientBrush { StartPoint = new Point(0, 0), EndPoint = new Point(0.8, 1) };
        brush.GradientStops.Add(new GradientStop(Caption.Color, 0));
        brush.GradientStops.Add(new GradientStop(Brush(0xF4FBFFu).Color, 0.22));
        brush.GradientStops.Add(new GradientStop(Brush(0xE6F3FFu).Color, 1));
        brush.Freeze();
        return brush;
    }

    internal static void UseSquareAction(Button button) => button.Template = SquareActionTemplate;

    private static ControlTemplate CreateActionTemplate(CornerRadius cornerRadius)
    {
        var border = new FrameworkElementFactory(typeof(Border), "ActionBorder");
        border.SetValue(Border.CornerRadiusProperty, cornerRadius);
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.PaddingProperty, new TemplateBindingExtension(Control.PaddingProperty));
        border.SetValue(Border.BorderThicknessProperty, new TemplateBindingExtension(Control.BorderThicknessProperty));
        border.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));

        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(FrameworkElement.HorizontalAlignmentProperty, new TemplateBindingExtension(Control.HorizontalContentAlignmentProperty));
        content.SetValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);

        var template = new ControlTemplate(typeof(Button)) { VisualTree = border };
        var hover = BorderWhen(UIElement.IsMouseOverProperty, Tone(0x75ADE0, SystemColors.WindowTextBrush), "ActionBorder");
        if (!SystemParameters.HighContrast)
            hover.Setters.Add(new Setter(Border.BackgroundProperty, Brush(0xDAEEFF), "ActionBorder"));
        template.Triggers.Add(hover);
        var pressed = BorderWhen(Button.IsPressedProperty, Ink, "ActionBorder");
        pressed.Setters.Add(new Setter(UIElement.OpacityProperty, 0.78, "ActionBorder"));
        template.Triggers.Add(pressed);
        template.Triggers.Add(OpacityWhen(UIElement.IsEnabledProperty, false, 0.48));
        var focus = new Trigger { Property = UIElement.IsKeyboardFocusedProperty, Value = true };
        focus.Setters.Add(new Setter(Border.BorderBrushProperty, Focus, "ActionBorder"));
        focus.Setters.Add(new Setter(Border.BorderThicknessProperty, new Thickness(2), "ActionBorder"));
        template.Triggers.Add(focus);
        var primaryFocus = new MultiTrigger();
        primaryFocus.Conditions.Add(new System.Windows.Condition(UIElement.IsKeyboardFocusedProperty, true));
        primaryFocus.Conditions.Add(new System.Windows.Condition(Control.BackgroundProperty, PrimaryAction));
        primaryFocus.Setters.Add(new Setter(Border.BorderBrushProperty, PrimaryInk, "ActionBorder"));
        template.Triggers.Add(primaryFocus);
        return template;
    }

    private static ControlTemplate CreateTextFieldTemplate(CornerRadius radius, bool password = false)
    {
        var border = new FrameworkElementFactory(typeof(Border), "FieldBorder");
        border.SetValue(Border.CornerRadiusProperty, radius);
        border.SetValue(Border.BackgroundProperty, new TemplateBindingExtension(Control.BackgroundProperty));
        border.SetValue(Border.BorderThicknessProperty, new TemplateBindingExtension(Control.BorderThicknessProperty));
        border.SetValue(Border.BorderBrushProperty, new TemplateBindingExtension(Control.BorderBrushProperty));
        var scroll = new FrameworkElementFactory(typeof(ScrollViewer), "PART_ContentHost");
        scroll.SetValue(FrameworkElement.MarginProperty, new TemplateBindingExtension(Control.PaddingProperty));
        scroll.SetValue(UIElement.FocusableProperty, false);
        border.AppendChild(scroll);
        var template = new ControlTemplate(password ? typeof(PasswordBox) : typeof(TextBox)) { VisualTree = border };
        template.Triggers.Add(BorderWhen(UIElement.IsMouseOverProperty, GlassEdge, "FieldBorder"));
        template.Triggers.Add(BorderWhen(UIElement.IsKeyboardFocusWithinProperty, Focus, "FieldBorder"));
        template.Triggers.Add(OpacityWhen(UIElement.IsEnabledProperty, false, 0.55));
        return template;
    }

    private static Trigger BorderWhen(DependencyProperty property, Brush brush, string target)
    {
        var trigger = new Trigger { Property = property, Value = true };
        trigger.Setters.Add(new Setter(Border.BorderBrushProperty, brush, target));
        return trigger;
    }

    private static Trigger OpacityWhen(DependencyProperty property, bool value, double opacity)
    {
        var trigger = new Trigger { Property = property, Value = value };
        trigger.Setters.Add(new Setter(UIElement.OpacityProperty, opacity));
        return trigger;
    }
}
