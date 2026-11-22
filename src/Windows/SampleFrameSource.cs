using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Windows;

public sealed class SampleFrameSource : IFrameSource
{
    private const string ResourceName = "Dodo.Windows.SampleFrame.png";

    // Half-open pixel bounds measured from the visible glyphs of the embedded image.
    private static readonly (PixelRect Bounds, string Text)[] Lines =
    [
        (new PixelRect(180, 120, 344, 26), "Read the instructions."),
        (new PixelRect(179, 274, 301, 34), "Save your changes.")
    ];

    public SampleFrame Load()
    {
        using Stream stream = typeof(SampleFrameSource).Assembly.GetManifestResourceStream(ResourceName)
            ?? throw new InvalidOperationException($"Missing embedded sample frame '{ResourceName}'.");
        var decoder = new PngBitmapDecoder(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
        var bitmap = new FormatConvertedBitmap(decoder.Frames[0], PixelFormats.Bgra32, null, 0);
        int stride = bitmap.PixelWidth * 4;
        byte[] pixels = new byte[stride * bitmap.PixelHeight];
        bitmap.CopyPixels(pixels, stride, 0);

        return new SampleFrame(new PixelImage(bitmap.PixelWidth, bitmap.PixelHeight, pixels), ReadText);
    }

    private static string ReadText(PixelRect selection)
    {
        var selectedLines = Lines
            .Where(line => selection.X <= line.Bounds.X
                && selection.Y <= line.Bounds.Y
                && selection.Right >= line.Bounds.Right
                && selection.Bottom >= line.Bounds.Bottom)
            .Select(line => line.Text);

        return string.Join("\n", selectedLines);
    }
}
