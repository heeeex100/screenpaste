using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Windows;

internal static class ClipboardCases
{
    internal static void Run()
    {
        var png = Bitmap(17);
        var tiff = Bitmap(29);
        var bitmap = Bitmap(43);
        var snapshot = new DataObject();
        snapshot.SetData(DataFormats.UnicodeText, "保留剪贴板原文");
        snapshot.SetData(DataFormats.Bitmap, bitmap);
        snapshot.SetData(DataFormats.Tiff, Encode(new TiffBitmapEncoder(), tiff).ToArray());
        using var pngStream = Encode(new PngBitmapEncoder(), png);
        snapshot.SetData("PNG", pngStream);
        CheckImage(snapshot, 17, "PNG stream takes priority over TIFF, bitmap and text");

        snapshot.SetData("PNG", new byte[] { 1, 2, 3 });
        CheckImage(snapshot, 29, "Valid TIFF bytes take priority after malformed PNG");

        snapshot.SetData(DataFormats.Tiff, new byte[] { 1, 2, 3 });
        CheckImage(snapshot, 43, "Native bitmap takes priority after malformed encoded formats");

        snapshot.SetData(DataFormats.Bitmap, "bad bitmap");
        Check(ClipboardInput.Read(snapshot) == (null, "保留剪贴板原文"),
            "Text must survive invalid image formats");
        Check(ClipboardInput.Read(new DataObject(DataFormats.Text, "Plain text")) == (null, "Plain text"),
            "Plain text must be accepted without an image");
        Check(ClipboardInput.Read(new DataObject(DataFormats.UnicodeText, " \t\n")) == default &&
            ClipboardInput.Read(new DataObject()) == default && ClipboardInput.Read(null) == default,
            "Whitespace-only, empty and absent snapshots must produce no input");
        Console.WriteLine("PASS clipboard PNG/TIFF/bitmap/text priority and fallback");
    }

    private static BitmapSource Bitmap(byte blue) =>
        BitmapSource.Create(1, 1, 96, 96, PixelFormats.Bgra32, null, new byte[] { blue, 0, 0, 255 }, 4);

    private static MemoryStream Encode(BitmapEncoder encoder, BitmapSource bitmap)
    {
        var stream = new MemoryStream();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        encoder.Save(stream);
        return stream;
    }

    private static void CheckImage(DataObject snapshot, byte blue, string expected)
    {
        var (image, text) = ClipboardInput.Read(snapshot);
        Check(text is null && image is not null && image.Width == 1 && image.Height == 1 &&
            image.CopyPixels().SequenceEqual(new byte[] { blue, 0, 0, 255 }), expected);
    }

    private static void Check(bool ok, string expected)
    {
        if (!ok) throw new Exception(expected);
    }
}
