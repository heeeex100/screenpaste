using System;
using System.IO;
using System.Linq;
using System.Reflection;
using System.Runtime.Loader;
using System.Security.Cryptography;

namespace Dodo.Desktop;

// Each package is a single managed assembly. Only exact builds approved by the host may run.
internal sealed class PluginPackage
{
    private readonly string digest;
    private readonly string source;
    internal string PathOnDisk { get; }
    internal bool Installed { get; private set; }
    internal bool NeedsRepair => !Installed && File.Exists(PathOnDisk);
    internal bool HasSource => File.Exists(source);
    private AssemblyLoadContext? context;
    private object? module;

    internal PluginPackage(string directory, string id)
    {
        source = Path.Combine(AppContext.BaseDirectory, "Packages", id + ".capinplugin");
        PathOnDisk = Path.Combine(directory, "Plugins", id + ".dll");
        digest = typeof(PluginPackage).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .Single(a => a.Key == "Capin." + id).Value!;
        if (!File.Exists(PathOnDisk)) return;
        try { ReadVerified(PathOnDisk); Installed = true; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException) { }
    }

    private byte[] ReadVerified(string file)
    {
        using var input = File.OpenRead(file);
        if (input.Length is <= 0 or > 4194304) throw new InvalidDataException();
        var bytes = new byte[input.Length];
        input.ReadExactly(bytes);
        if (!String.Equals(Convert.ToHexString(SHA256.HashData(bytes)), digest, StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("安装包与当前插件或 Capin 版本不匹配。");
        return bytes;
    }

    internal void Install(string? file)
    {
        var bytes = ReadVerified(file ?? source);
        Directory.CreateDirectory(Path.GetDirectoryName(PathOnDisk)!);
        string temp = PathOnDisk + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllBytes(temp, bytes);
            File.Move(temp, PathOnDisk, true);
        }
        finally { File.Delete(temp); }
        Release();
        Installed = true;
    }

    internal T Load<T>() where T : class
    {
        if (module is T existing) return existing;
        if (!Installed) throw new InvalidOperationException("请先安装插件。");
        using var stream = new MemoryStream(ReadVerified(PathOnDisk), writable: false);
        var loader = new AssemblyLoadContext(null, isCollectible: true);
        try
        {
            var assembly = loader.LoadFromStream(stream);
            var implementation = assembly.GetType("Capin.Extensions.Module", throwOnError: true)!;
            var loaded = (T)Activator.CreateInstance(implementation)!;
            context = loader;
            module = loaded;
            return loaded;
        }
        catch { loader.Unload(); throw; }
    }

    internal void Uninstall()
    {
        if (File.Exists(PathOnDisk)) File.Delete(PathOnDisk);
        Installed = false;
        Release();
    }

    internal void Release()
    {
        module = null;
        context?.Unload();
        context = null;
    }
}
