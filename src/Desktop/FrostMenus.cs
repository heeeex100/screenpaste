using System;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

namespace Dodo.Desktop;

internal static partial class DesktopStyle
{
    private static readonly ResourceDictionary Frost = new()
    {
        Source = new Uri("/Capin;component/FrostControls.xaml", UriKind.Relative)
    };

    internal static ContextMenu Menu()
    {
        var menu = new ContextMenu { FontFamily = Font, Foreground = Ink, Background = Glass };
        if (!SystemParameters.HighContrast)
        {
            menu.Style = (Style)Frost["Menu"];
            menu.MaxHeight = Math.Max(120, SystemParameters.WorkArea.Height - 16);
        }
        return menu;
    }

    internal static Separator Divider()
    {
        var separator = new Separator();
        if (!SystemParameters.HighContrast) separator.Style = (Style)Frost["Divider"];
        return separator;
    }

    internal static MenuItem Command(string label, string id, string hint = "")
    {
        var item = new MenuItem { Header = label, InputGestureText = hint };
        AutomationProperties.SetAutomationId(item, id);
        if (SystemParameters.HighContrast) return item;
        item.Style = (Style)Frost["Command"];
        var color = ActionInk;
        if (id == "PinClose")
        {
            item.Tag = "Close";
            item.Foreground = color = Brush(0xAE3345);
        }
        if (id == "PinTranslateImage") item.Foreground = color = PrimaryInk;
        string shape = id switch
        {
            "PinCopy" or "PinCopySelection" => "M7 6H16Q18 6 18 8V17Q18 19 16 19H7Q5 19 5 17V8Q5 6 7 6Z M13 3V2H2V14H3",
            "PinSave" => "M10 1V13 M5 8L10 13 15 8 M2 13V17Q2 19 4 19H16Q18 19 18 17V13",
            "PinViewRecognizedText" or "PinOpenClipboardTextInWorkbench" => "M3 1H13L18 6V19H3Z M12 1V7H18 M6 11H14 M6 15H12",
            "PinTranslateFullText" or "PinTranslateSelection" or "TranslatePinButton" =>
                "M1 4H13 M7 1V4 M11 4Q10 12 2 16 M4 8Q6 11 9 13 M11 19L15 9L19 19 M13 16H17",
            "PinTranslateImage" => "M10 3H3Q1 3 1 5V17Q1 19 3 19H17Q19 19 19 17V10 M1 16L7 10L12 15L15 12L19 16 M15 0Q15 5 10 5Q15 5 15 10Q15 5 20 5Q15 5 15 0Z",
            "PinRetryRecognition" => "M1 7V2H7 M13 2H19V7 M19 13V18H13 M7 18H1V13 M5 10H15",
            "PinTranslationSettingsButton" => "M1 5H5 M11 5H21 M5 5A3 3 0 1 0 11 5A3 3 0 1 0 5 5 M1 17H11 M17 17H21 M11 17A3 3 0 1 0 17 17A3 3 0 1 0 11 17",
            "PinTopmost" => "M7 1H13L12 9L16 13H4L8 9Z M10 13V19",
            "PinClickThrough" => "M2 1L18 9L11 11L9 18Z M11 11L18 18",
            "PinOpacityDecrease" => "M10 1A9 9 0 1 0 10 19A9 9 0 1 0 10 1 M6 10H14",
            "PinOpacityIncrease" => "M10 1A9 9 0 1 0 10 19A9 9 0 1 0 10 1 M6 10H14 M10 6V14",
            "PinOpacityReset" => "M2 2V8H8 M2 8A8 8 0 1 1 3 15",
            "PinHide" or "HideToTray" => "M2 3Q10 -2 19 9Q17 12 15 13 M12 16Q5 18 1 9L3 6 M1 0L19 18 M7 7A4 4 0 0 0 12 12",
            "PinClose" => "M3 3L17 17 M17 3L3 17",
            "OpenLogs" => "M1 3H8L10 6H19V17H1Z M1 9H19",
            _ => ""
        };
        if (shape.Length != 0)
        {
            var icon = ActionIcon(shape, color);
            icon.Margin = new Thickness(0);
            icon.Width = icon.Height = id == "PinClose" ? 12 : 15;
            item.Icon = icon;
        }
        return item;
    }
}
