using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Windows;

public static class ClipboardInput
{
    private const int ClipboardCannotOpen = unchecked((int)0x800401D0);
    private static readonly string[] EncodedFormats =
        ["PNG", "image/png", DataFormats.Tiff, "TIFF", "image/tiff"];

    public static (PixelImage? Image, string? Text) Read()
    {
        IDataObject? snapshot;
        try
        {
            snapshot = Clipboard.GetDataObject();
        }
        catch (COMException ex) when (ex.ErrorCode == ClipboardCannotOpen)
        {
            Thread.Sleep(15);
            snapshot = Clipboard.GetDataObject();
        }
        return Read(snapshot);
    }

    public static (PixelImage? Image, string? Text) Read(IDataObject? snapshot)
    {
        if (snapshot is null) return default;

        foreach (var format in EncodedFormats)
        {
            var image = TryReadImage(snapshot, format, autoConvert: false);
            if (image is not null) return (image, null);
        }

        var bitmap = TryReadImage(snapshot, DataFormats.Bitmap, autoConvert: true);
        if (bitmap is not null) return (bitmap, null);

        foreach (var format in new[] { DataFormats.UnicodeText, DataFormats.Text })
        {
            if (ReadFormat(snapshot, format, autoConvert: false) is string text &&
                !string.IsNullOrWhiteSpace(text))
                return (null, text);
        }

        return default;
    }

    private static PixelImage? TryReadImage(IDataObject snapshot, string format, bool autoConvert)
    {
        try
        {
            var bitmap = ReadFormat(snapshot, format, autoConvert) switch
            {
                BitmapSource source => source,
                byte[] bytes => Decode(new MemoryStream(bytes, writable: false)),
                Stream stream => Decode(stream),
                _ => null
            };
            if (bitmap is null) return null;

            var converted = new FormatConvertedBitmap(bitmap, PixelFormats.Bgra32, null, 0);
            int stride = checked(converted.PixelWidth * 4);
            var pixels = new byte[checked(stride * converted.PixelHeight)];
            converted.CopyPixels(pixels, stride, 0);
            return new PixelImage(converted.PixelWidth, converted.PixelHeight, pixels);
        }
        catch (Exception ex) when (ex is IOException or FormatException or NotSupportedException
            or ArgumentException or InvalidOperationException or OverflowException ||
            ex is COMException com && com.ErrorCode != ClipboardCannotOpen)
        {
            return null;
        }
    }

    private static object? ReadFormat(IDataObject snapshot, string format, bool autoConvert)
    {
        try
        {
            return snapshot.GetData(format, autoConvert);
        }
        catch (COMException ex) when (ex.ErrorCode != ClipboardCannotOpen)
        {
            return null;
        }
    }

    private static BitmapSource Decode(Stream stream)
    {
        if (stream.CanSeek) stream.Position = 0;
        return BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
    }
}
