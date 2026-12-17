using System;

namespace Dodo.Core;

public readonly record struct PixelRect(int X, int Y, int Width, int Height)
{
    public int Right => checked(X + Width);
    public int Bottom => checked(Y + Height);
}

public sealed class PixelImage
{
    private readonly byte[] pixels;
    public int Width { get; }
    public int Height { get; }

    public PixelImage(int width, int height, byte[] bgra)
    {
        if (width <= 0 || height <= 0 || checked(width * height * 4) != bgra.Length)
            throw new ArgumentException("Expected a nonempty BGRA32 image.");
        Width = width;
        Height = height;
        pixels = (byte[])bgra.Clone();
    }

    internal ReadOnlySpan<byte> Pixels => pixels;

    public int GetArgb(int x, int y)
    {
        if ((uint)x >= Width || (uint)y >= Height) throw new ArgumentOutOfRangeException();
        return System.Buffers.Binary.BinaryPrimitives.ReadInt32LittleEndian(pixels.AsSpan((y * Width + x) * 4));
    }

    public bool SamePixels(PixelImage other) => Width == other.Width && Height == other.Height &&
        pixels.AsSpan().SequenceEqual(other.pixels);

    public byte[] CopyPixels() => (byte[])pixels.Clone();

    internal void CopyRow(int x, int y, byte[] destination, int offset, int count)
        => Buffer.BlockCopy(pixels, (y * Width + x) * 4, destination, offset, count * 4);

    public PixelImage Crop(PixelRect area)
    {
        if (area.X < 0 || area.Y < 0 || area.Width <= 0 || area.Height <= 0 ||
            area.Right > Width || area.Bottom > Height)
            throw new ArgumentOutOfRangeException(nameof(area));
        int stride = area.Width * 4;
        var copy = new byte[stride * area.Height];
        for (int row = 0; row < area.Height; row++)
            Buffer.BlockCopy(pixels, ((area.Y + row) * Width + area.X) * 4, copy, row * stride, stride);
        return new PixelImage(area.Width, area.Height, copy);
    }
}

public sealed record SampleFrame(PixelImage Image, Func<PixelRect, string> ReadText);
public sealed record SelectionSnapshot(PixelImage Image, string Text);
public interface IFrameSource
{
    SampleFrame Load();
}
