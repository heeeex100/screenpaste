using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Security.Cryptography;
using Dodo.Core;

namespace Dodo.Desktop;

// An empty file of records means opt-in with no history. Absence means no disk storage.
internal sealed class PinHistoryStore(string path)
{
    private const int Format = 1;
    private const int MaxBytes = 160 * 1024 * 1024;
    private const long TotalLimit = 512L * 1024 * 1024;

    internal bool Enabled => File.Exists(path);

    internal List<MainWindow.RecentPin> Load()
    {
        var entries = new List<MainWindow.RecentPin>();
        if (!Enabled) return entries;
        using var reader = new BinaryReader(File.OpenRead(path));
        if (reader.ReadInt32() != Format) throw new InvalidDataException();
        long total = 0;
        while (reader.BaseStream.Position < reader.BaseStream.Length)
        {
            int size = reader.ReadInt32();
            if (entries.Count >= 10 || size <= 0 || size > MaxBytes + 1024 * 1024 ||
                size > reader.BaseStream.Length - reader.BaseStream.Position) throw new InvalidDataException();
            var bytes = ProtectedData.Unprotect(reader.ReadBytes(size), null, DataProtectionScope.CurrentUser);
            using var data = new BinaryReader(new DeflateStream(new MemoryStream(bytes), CompressionMode.Decompress));
            var number = data.ReadInt32();
            var time = DateTime.FromBinary(data.ReadInt64());
            var left = data.ReadDouble();
            var top = data.ReadDouble();
            int width = data.ReadInt32(), height = data.ReadInt32();
            if (width <= 0 || height <= 0 || (long)width * height > MaxBytes / 4 ||
                !double.IsFinite(left) || !double.IsFinite(top)) throw new InvalidDataException();
            int length = width * height * 4;
            if ((total += length) > TotalLimit) throw new InvalidDataException();
            var pixels = new byte[length];
            data.BaseStream.ReadExactly(pixels);
            entries.Add(new(number, time, new PixelImage(width, height, pixels), left, top));
        }
        return entries;
    }

    internal void Disable() => File.Delete(path);

    internal void Save(IReadOnlyList<MainWindow.RecentPin> entries)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var writer = new BinaryWriter(File.Create(temp)))
            {
                writer.Write(Format);
                long total = 0;
                foreach (var entry in entries)
                {
                    var image = entry.Image;
                    long length = (long)image.Width * image.Height * 4;
                    if (length > MaxBytes || total + length > TotalLimit) continue;
                    total += length;
                    using var buffer = new MemoryStream();
                    using (var data = new BinaryWriter(new DeflateStream(buffer, CompressionLevel.Fastest, true)))
                    {
                        data.Write(entry.Number);
                        data.Write(entry.Time.ToBinary());
                        data.Write(entry.Left);
                        data.Write(entry.Top);
                        data.Write(image.Width);
                        data.Write(image.Height);
                        data.Write(image.CopyPixels());
                    }
                    var encrypted = ProtectedData.Protect(buffer.ToArray(), null, DataProtectionScope.CurrentUser);
                    writer.Write(encrypted.Length);
                    writer.Write(encrypted);
                }
            }
            File.Move(temp, path, true);
        }
        finally { File.Delete(temp); }
    }

    internal static bool StorageError(Exception error) => error is IOException or InvalidDataException or
        UnauthorizedAccessException or CryptographicException or ArgumentException;
}
