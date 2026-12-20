using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Desktop;

internal enum EditorTool { Selection, Rectangle, Arrow, Pen, Text, Mosaic, Redact, Crop }

internal sealed record EditorMark(EditorTool Tool, Point[] Points, Color Color, int Width, string Text = "")
{
    internal Rect Bounds => new(Points[0], Points[^1]);
    internal bool HasPixels => Tool is EditorTool.Pen or EditorTool.Text || (Tool == EditorTool.Arrow
        ? Points[0] != Points[^1] : Bounds.Width > 0 && Bounds.Height > 0);

    internal static void DrawStroke(DrawingContext drawing, IReadOnlyList<Point> path, Color color, int width)
    {
        var brush = new SolidColorBrush(color);
        if (path.Count == 1)
        {
            drawing.DrawEllipse(brush, null, path[0], width / 2d, width / 2d);
            return;
        }
        var line = new StreamGeometry();
        using (var context = line.Open())
        {
            context.BeginFigure(path[0], false, false);
            for (int i = 1; i < path.Count; i++) context.LineTo(path[i], true, true);
        }
        line.Freeze();
        drawing.DrawGeometry(null, new Pen(brush, width)
        {
            StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round
        }, line);
    }

    internal void Draw(DrawingContext drawing)
    {
        var brush = new SolidColorBrush(Color);
        var pen = new Pen(brush, Width) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
        var start = Points[0];
        var end = Points[^1];
        switch (Tool)
        {
            case EditorTool.Rectangle:
                drawing.DrawRectangle(null, pen, Bounds);
                break;
            case EditorTool.Arrow:
                var direction = end - start;
                var length = direction.Length;
                if (length == 0) break;
                direction.Normalize();
                var normal = new Vector(-direction.Y, direction.X);
                var head = Math.Min(length * 0.45, 10 + Width * 3);
                var neck = end - direction * head;
                drawing.DrawLine(pen, start, end);
                drawing.DrawLine(pen, end, neck + normal * head * 0.47);
                drawing.DrawLine(pen, end, neck - normal * head * 0.47);
                break;
            case EditorTool.Pen:
                DrawStroke(drawing, Points, Color, Width);
                break;
            case EditorTool.Text:
                var text = new FormattedText(Text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight,
                    new Typeface(DesktopStyle.Font, FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal),
                    11 + Width * 4, brush, 1);
                drawing.DrawText(text, start);
                break;
            case EditorTool.Redact:
                drawing.DrawRectangle(brush, null, Bounds);
                break;
            case EditorTool.Mosaic:
                drawing.DrawRectangle(new SolidColorBrush(System.Windows.Media.Color.FromArgb(95, 20, 32, 26)),
                    new Pen(brush, 1) { DashStyle = DashStyles.Dash }, Bounds);
                break;
        }
    }
}

internal sealed class EditorDocument(PixelImage source)
{
    private readonly List<EditorMark> marks = new();
    private readonly Stack<EditorMark> undone = new();
    private PixelImage? flattened;
    // Cache only the last raster boundary. Subsequent annotations stay vector until export.
    private PixelImage? raster;
    private int rasterCount;
    internal EditorMark? LastMark => marks.Count == 0 ? null : marks[^1];

    internal bool CanUndo => marks.Count > 0;
    internal bool CanRedo => undone.Count > 0;

    internal void Add(EditorMark mark)
    {
        marks.Add(mark);
        undone.Clear();
        flattened = null;
    }

    internal void Undo()
    {
        if (!CanUndo) return;
        undone.Push(marks[^1]);
        marks.RemoveAt(marks.Count - 1);
        if (marks.Count < rasterCount) ResetRaster();
        flattened = null;
    }

    internal void Redo()
    {
        if (!CanRedo) return;
        marks.Add(undone.Pop());
        flattened = null;
    }

    internal void ReplaceSource(PixelImage image, int offsetX, int offsetY)
    {
        source = image;
        ResetRaster();
        flattened = null;
        if (offsetX == 0 && offsetY == 0) return;
        var offset = new Vector(offsetX, offsetY);
        for (var index = 0; index < marks.Count; index++)
        {
            marks[index] = marks[index] with { Points = Array.ConvertAll(marks[index].Points, point => point + offset) };
        }
        var pending = undone.ToArray();
        undone.Clear();
        for (var index = pending.Length - 1; index >= 0; index--)
        {
            var mark = pending[index];
            undone.Push(mark with { Points = Array.ConvertAll(mark.Points, point => point + offset) });
        }
    }

    private void ResetRaster()
    {
        raster = null;
        rasterCount = 0;
    }

    internal PixelImage PreviewBase()
    {
        int boundary = marks.Count;
        while (boundary > rasterCount && marks[boundary - 1].Tool is not (EditorTool.Redact or EditorTool.Mosaic or EditorTool.Crop))
            boundary--;
        if (boundary == rasterCount) return raster ?? source;
        var result = raster ?? source;
        var vectors = new List<EditorMark>();
        for (int i = rasterCount; i < boundary; i++)
        {
            var mark = marks[i];
            if (mark.Tool is EditorTool.Redact or EditorTool.Mosaic or EditorTool.Crop)
            {
                result = DrawVectors(result, vectors);
                vectors.Clear();
                result = DrawPixels(result, mark);
            }
            else
            {
                vectors.Add(mark);
            }
        }
        raster = result;
        rasterCount = boundary;
        return result;
    }

    internal void DrawAnnotations(DrawingContext drawing)
    {
        for (int i = rasterCount; i < marks.Count; i++) marks[i].Draw(drawing);
    }

    internal PixelImage Flatten()
    {
        if (flattened is not null) return flattened;
        var image = PreviewBase();
        return flattened = DrawVectors(image, marks.GetRange(rasterCount, marks.Count - rasterCount));
    }

    internal static void WritePng(PixelImage image, Stream output)
    {
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(DesktopStyle.BitmapFor(image)));
        encoder.Save(output);
    }

    private static PixelImage DrawVectors(PixelImage image, List<EditorMark> vectors)
    {
        if (vectors.Count == 0) return image;
        var visual = new DrawingVisual();
        using (var drawing = visual.RenderOpen())
        {
            drawing.DrawImage(DesktopStyle.BitmapFor(image), new Rect(0, 0, image.Width, image.Height));
            foreach (var mark in vectors) mark.Draw(drawing);
        }
        var rendered = new RenderTargetBitmap(image.Width, image.Height, 96, 96, PixelFormats.Pbgra32);
        rendered.Render(visual);
        var converted = new FormatConvertedBitmap(rendered, PixelFormats.Bgra32, null, 0);
        var bytes = new byte[checked(image.Width * image.Height * 4)];
        converted.CopyPixels(bytes, image.Width * 4, 0);
        return new PixelImage(image.Width, image.Height, bytes);
    }

    private static PixelImage DrawPixels(PixelImage image, EditorMark mark)
    {
        var bounds = mark.Bounds;
        var left = Math.Clamp((int)bounds.Left, 0, image.Width);
        var right = Math.Clamp((int)bounds.Right, 0, image.Width);
        var top = Math.Clamp((int)bounds.Top, 0, image.Height);
        var bottom = Math.Clamp((int)bounds.Bottom, 0, image.Height);
        if (right <= left || bottom <= top) return image;

        if (mark.Tool == EditorTool.Crop) return image.Crop(new PixelRect(left, top, right - left, bottom - top));
        var pixels = image.CopyPixels();
        if (mark.Tool == EditorTool.Redact)
        {
            FillPixels(pixels, image.Width, left, top, right, bottom, mark.Color.B, mark.Color.G, mark.Color.R, 255);
        }
        else
        {
            var block = Math.Max(6, mark.Width * 4);
            for (var y = top; y < bottom; y += block)
            for (var x = left; x < right; x += block)
            {
                var xEnd = Math.Min(right, x + block);
                var yEnd = Math.Min(bottom, y + block);
                var count = (xEnd - x) * (yEnd - y);
                var blue = 0;
                var green = 0;
                var red = 0;
                var alpha = 0;
                for (var sampleY = y; sampleY < yEnd; sampleY++)
                for (var sampleX = x; sampleX < xEnd; sampleX++)
                {
                    var index = (sampleY * image.Width + sampleX) * 4;
                    blue += pixels[index];
                    green += pixels[index + 1];
                    red += pixels[index + 2];
                    alpha += pixels[index + 3];
                }
                FillPixels(pixels, image.Width, x, y, xEnd, yEnd, (byte)(blue / count), (byte)(green / count),
                    (byte)(red / count), (byte)(alpha / count));
            }
        }
        return new PixelImage(image.Width, image.Height, pixels);
    }

    private static void FillPixels(byte[] pixels, int stride, int left, int top, int right, int bottom,
        byte blue, byte green, byte red, byte alpha)
    {
        for (var y = top; y < bottom; y++)
        for (var x = left; x < right; x++)
        {
            var index = (y * stride + x) * 4;
            pixels[index] = blue;
            pixels[index + 1] = green;
            pixels[index + 2] = red;
            pixels[index + 3] = alpha;
        }
    }
}
