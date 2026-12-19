using System.IO;
using Dodo.Desktop;

internal sealed class PluginFixture : IDisposable
{
    private readonly PluginCatalog previous = PluginCatalog.Current;
    private readonly string directory = Directory.CreateTempSubdirectory("Capin-plugins-").FullName;
    internal PluginFixture()
    {
        var marker = Path.Combine(directory, "disable-image-translation");
        File.WriteAllText(marker, "disabled");
        var catalog = new PluginCatalog(directory);
        if (catalog.All.Any(p => p.Installed || p.Enabled)) throw new Exception("Fresh profile must be empty");
        foreach (var plugin in catalog.All) plugin.Install();
        if (catalog.Translation.Enabled || catalog.Learning.Enabled || !catalog.Learning.Requested ||
            new PluginCatalog(marker).Translation.SetEnabled(false) ||
            !catalog.Translation.SetEnabled(true) || catalog.Scene.Enabled || !catalog.Scene.SetEnabled(true) || !catalog.Learning.SetEnabled(false))
            throw new Exception("Legacy flag, storage failure or dependency error");
        PluginCatalog.Current = new PluginCatalog(directory);
        if (!PluginCatalog.Current.Scene.Enabled || !PluginCatalog.Current.Scene.SetEnabled(false) ||
            PluginCatalog.Current.Learning.Enabled || !PluginCatalog.Current.Translation.Enabled ||
            !PluginCatalog.Current.Learning.SetEnabled(true))
            throw new Exception("Plugin choices did not survive reload");
        var current = PluginCatalog.Current;
        var item = current.Translation;
        _ = item.Module;
        item.Uninstall();
        if (File.Exists(item.Package.PathOnDisk) || current.Learning.Enabled ||
            new PluginCatalog(directory).Translation.Installed) throw new Exception("Uninstall survived restart incorrectly");
        var fake = Path.Combine(directory, "bad.capinplugin");
        File.WriteAllText(fake, "invalid");
        try { item.Install(fake); throw new Exception("Accepted invalid package"); }
        catch (InvalidDataException) { }
        item.Install();
        if (!current.Learning.Enabled || item.Module.GetType().Assembly == typeof(PluginCatalog).Assembly)
            throw new Exception("Module not restored from package");
        File.WriteAllText(current.Scene.Package.PathOnDisk, "corrupted");
        var damaged = new PluginCatalog(directory);
        if (!damaged.Scene.Package.NeedsRepair || damaged.Scene.Enabled) throw new Exception("Invalid file accepted");
        damaged.Scene.Install();
        Console.WriteLine("PASS independent packages, disk removal, restart, tampering, repair and reinstall");
        Console.WriteLine("PASS plugin storage, legacy settings and restart");
    }

    public void Dispose()
    {
        foreach (var item in PluginCatalog.Current.All) item.Package.Release();
        PluginCatalog.Current = previous;
        Directory.Delete(directory, true);
    }
}
