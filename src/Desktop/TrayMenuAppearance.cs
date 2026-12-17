using System.Drawing;
using Forms = System.Windows.Forms;

namespace Dodo.Desktop;

internal static class TrayMenuAppearance
{
    private static readonly TrayRenderer Frost = new(new TrayColors()) { RoundedEdges = false };

    internal static void Apply(Forms.ToolStripDropDownMenu menu, Forms.ToolStripDropDownMenu? submenu)
    {
        var renderer = Forms.SystemInformation.HighContrast ? null : Frost;
        Apply(menu, renderer);
        if (submenu is not null) Apply(submenu, renderer);
    }

    private static void Apply(Forms.ToolStripDropDownMenu menu, TrayRenderer? renderer)
    {
        menu.ShowImageMargin = false;
        if (renderer is null)
            menu.RenderMode = Forms.ToolStripRenderMode.System;
        else
            menu.Renderer = renderer;

        foreach (Forms.ToolStripItem item in menu.Items)
        {
            if (item is Forms.ToolStripMenuItem)
            {
                int space = System.Math.Max(2, menu.DeviceDpi / 32);
                item.Padding = new Forms.Padding(space * 2, space, space * 2, space);
            }
        }
    }

    private sealed class TrayRenderer(TrayColors colors) : Forms.ToolStripProfessionalRenderer(colors)
    {
        protected override void OnRenderMenuItemBackground(Forms.ToolStripItemRenderEventArgs e)
        {
            if (!e.Item.Enabled || (!e.Item.Selected && !e.Item.Pressed))
                return;

            var bounds = new Rectangle(Point.Empty, e.Item.Size);
            bounds.Inflate(-1, -1);
            if (bounds.Width <= 1 || bounds.Height <= 1)
                return;

            using var background = new SolidBrush(colors.Selection);
            using var border = new Pen(colors.SelectionBorder);
            e.Graphics.FillRectangle(background, bounds);
            e.Graphics.DrawRectangle(border, bounds.X, bounds.Y, bounds.Width - 1, bounds.Height - 1);
        }

        protected override void OnRenderItemText(Forms.ToolStripItemTextRenderEventArgs e)
        {
            var color = e.Item.Enabled ? colors.Text : colors.DisabledText;
            Forms.TextRenderer.DrawText(e.Graphics, e.Text, e.TextFont, e.TextRectangle, color, e.TextFormat);
        }

        protected override void OnRenderArrow(Forms.ToolStripArrowRenderEventArgs e)
        {
            e.ArrowColor = e.Item?.Enabled == false ? colors.DisabledText : colors.Text;
            base.OnRenderArrow(e);
        }
    }

    private sealed class TrayColors : Forms.ProfessionalColorTable
    {
        internal Color Text { get; } = Rgb(0x153350);
        internal Color DisabledText { get; } = Rgb(0x708398);
        internal Color Selection { get; } = Rgb(0xD8EAFC);
        internal Color SelectionBorder { get; } = Rgb(0x6B849F);

        public override Color ToolStripDropDownBackground { get; } = Rgb(0xF4FAFF);
        public override Color MenuBorder { get; } = Rgb(0xABC9E5);
        public override Color SeparatorDark { get; } = Rgb(0xD4E4F2);
        public override Color SeparatorLight => ToolStripDropDownBackground;

        private static Color Rgb(int rgb) => Color.FromArgb(0xFF, rgb >> 16, (rgb >> 8) & 0xFF, rgb & 0xFF);
    }
}
