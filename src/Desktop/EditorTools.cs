using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;

namespace Dodo.Desktop;

internal sealed class EditorTools
{
    private static readonly (EditorTool Tool, string Label, string Icon)[] Definitions =
    [
        (EditorTool.Crop, "裁剪", "M5 1V17Q5 19 7 19H23 M1 5H17Q19 5 19 7V23"),
        (EditorTool.Rectangle, "矩形", "M2 4H22V20H2Z"),
        (EditorTool.Arrow, "箭头", "M3 21L21 3M8 3H21V16"),
        (EditorTool.Pen, "画笔", "M2 22L4 15L17 2Q18 1 19 2L22 5Q23 6 22 7L9 20Z M14 5L19 10"),
        (EditorTool.Text, "文字", "M3 7V3H21V7 M12 3V21 M7 21H17"),
        (EditorTool.Mosaic, "马赛克", "M2 2H10V10H2Z M14 2H22V10H14Z M2 14H10V22H2Z M14 14H22V22H14Z"),
        (EditorTool.Redact, "遮挡", "M12 2L21 6V12Q21 18 12 22Q3 18 3 12V6Z M8 12H16")
    ];
    private static readonly (string Label, Color Value)[] Palette =
    [
        ("红色", Color.FromRgb(228,53,70)), ("橙色", Color.FromRgb(249,139,23)),
        ("蓝色", Color.FromRgb(24,111,232)), ("绿色", Color.FromRgb(0,148,116)),
        ("黑色", Colors.Black), ("白色", Colors.White)
    ];
    private readonly Dictionary<EditorTool, Button> tools = new();
    private readonly List<TextBlock> labels = new();
    private readonly StackPanel swatches = Horizontal();
    private readonly StackPanel strokes = Horizontal();
    private readonly List<Button> colorButtons = new(), widthButtons = new();
    private readonly Border divider = Separator();
    private readonly TextBlock hint = DesktopStyle.Label("", 12, DesktopStyle.Muted);
    private readonly StackPanel options = Horizontal();
    private int colorIndex;
    internal int Stroke { get; private set; } = 4;
    internal Color Ink => Selected == EditorTool.Redact ? Colors.Black : Palette[colorIndex].Value;
    internal EditorTool Selected { get; private set; }
    internal TextBox Caption { get; } = new() { MaxLength = 256, Width = 206, MinWidth = 100 };
    internal StackPanel Bar { get; } = Horizontal();
    internal DockPanel Properties { get; } = new() { MinHeight = 38, Margin = new Thickness(16, 0, 16, 7) };
    internal event Action? StyleChanged;

    private static StackPanel Horizontal() => new() { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
    private static Border Separator() => new() { Background = DesktopStyle.Line, Width = 1, Height = 21, Margin = new Thickness(7,0,7,0) };

    internal static Button MakeButton(string label, string id, Action action, string? icon = null, bool primary = false)
    {
        var button = DesktopStyle.Action(label, "Edit" + id, primary, quiet: !primary);
        button.Padding = new Thickness(9, 0, 9, 0);
        button.MinHeight = 34;
        button.Margin = new Thickness(1, 0, 1, 0);
        AutomationProperties.SetName(button, label);
        if (icon != null)
        {
            var line = Horizontal();
            var path = DesktopStyle.ActionIcon(icon, button.Foreground);
            path.SetBinding(System.Windows.Shapes.Shape.StrokeProperty, new Binding(nameof(Control.Foreground)) { Source = button });
            path.Margin = new Thickness(0);
            line.Children.Add(path);
            line.Children.Add(new TextBlock { Text = label, Margin = new Thickness(6,0,0,0), VerticalAlignment = VerticalAlignment.Center });
            button.Content = line;
            button.ToolTip = label;
        }
        button.Click += (_, _) => action();
        return button;
    }

    internal EditorTools(Action<EditorTool> select)
    {
        foreach (var (tool, label, icon) in Definitions)
        {
            if (tool is EditorTool.Rectangle or EditorTool.Mosaic) Bar.Children.Add(Separator());
            var button = MakeButton(label, tool.ToString(), () => select(tool), icon);
            tools.Add(tool, button);
            labels.Add((TextBlock)((StackPanel)button.Content).Children[1]);
            Bar.Children.Add(button);
        }
        for (int i = 0; i < Palette.Length; i++)
        {
            int index = i;
            var (label, color) = Palette[i];
            var button = MakeButton(label, "Color" + i, () => { colorIndex = index; UpdateStyle(); });
            button.ToolTip = label;
            button.Width = 28;
            button.MinHeight = 28;
            button.Padding = new Thickness(0);
            button.Content = new System.Windows.Shapes.Ellipse
            {
                Width = 16, Height = 16, Fill = new SolidColorBrush(color),
                Stroke = color == Colors.White ? DesktopStyle.Line : Brushes.Transparent
            };
            colorButtons.Add(button);
            swatches.Children.Add(button);
        }
        foreach (var (label, width) in new[] { ("细", 2), ("中", 4), ("粗", 7) })
        {
            var button = MakeButton(label, "Width" + width, () => { Stroke = width; UpdateStyle(); });
            button.ToolTip = label;
            button.MinHeight = 28;
            button.Padding = new Thickness(7, 0, 7, 0);
            button.Tag = width;
            button.Content = new Border { Width = 19, Height = width, Background = DesktopStyle.Ink, CornerRadius = new CornerRadius(4) };
            widthButtons.Add(button);
            strokes.Children.Add(button);
        }
        DesktopStyle.Field(Caption);
        Caption.Margin = new Thickness(10, 0, 0, 0);
        Caption.MinHeight = 32;
        Caption.Padding = new Thickness(8,3,8,3);
        AutomationProperties.SetAutomationId(Caption, "EditCaption");
        AutomationProperties.SetName(Caption, "标注文字");
        options.Children.Add(swatches);
        options.Children.Add(divider);
        options.Children.Add(strokes);
        options.Children.Add(Caption);
        Properties.Children.Add(options);
        hint.VerticalAlignment = VerticalAlignment.Center;
        hint.TextWrapping = TextWrapping.NoWrap;
        hint.TextTrimming = TextTrimming.CharacterEllipsis;
        Properties.Children.Add(hint);
        UpdateStyle();
    }

    internal void SetCompact(bool compact)
    {
        foreach (var label in labels) label.Visibility = compact ? Visibility.Collapsed : Visibility.Visible;
        Caption.Width = compact ? 138 : 206;
        hint.Visibility = compact && Selected != EditorTool.Redact && Selected != EditorTool.Crop ? Visibility.Collapsed : Visibility.Visible;
    }

    private static void Choose(Button button, bool selected)
    {
        DesktopStyle.SetNavigationSelection(button, selected);
        if (selected) button.BorderBrush = DesktopStyle.Accent;
        AutomationProperties.SetItemStatus(button, selected ? "已选择" : "");
    }

    private void UpdateStyle()
    {
        for (int i = 0; i < colorButtons.Count; i++) Choose(colorButtons[i], i == colorIndex);
        foreach (var button in widthButtons) Choose(button, (int)button.Tag == Stroke);
        StyleChanged?.Invoke();
    }

    internal void Select(EditorTool tool)
    {
        Selected = tool;
        foreach (var pair in tools) Choose(pair.Value, pair.Key == tool);
        swatches.Visibility = divider.Visibility = tool is EditorTool.Redact or EditorTool.Mosaic or EditorTool.Crop ? Visibility.Collapsed : Visibility.Visible;
        strokes.Visibility = tool is EditorTool.Redact or EditorTool.Crop ? Visibility.Collapsed : Visibility.Visible;
        Caption.Visibility = tool == EditorTool.Text ? Visibility.Visible : Visibility.Collapsed;
        hint.Margin = new Thickness(strokes.Visibility == Visibility.Visible ? 14 : 0, 0, 0, 0);
        hint.Text = tool switch
        {
            EditorTool.Text => "点击定位，输入后按 Enter 确认",
            EditorTool.Crop => "拖出保留区域，松开裁剪。按住 Shift 裁正方形。",
            EditorTool.Mosaic => "敏感信息请使用纯黑遮挡。",
            EditorTool.Redact => "拖动覆盖敏感区域，导出时写入纯黑像素。",
            EditorTool.Arrow => "按住 Shift 锁定水平、垂直或 45° 方向",
            EditorTool.Rectangle => "按住 Shift 绘制正方形",
            _ => "按住鼠标绘制，Esc 取消当前笔画"
        };
    }
}
