using System;
using System.IO;
using System.Threading;
using System.Windows;
using Dodo.Core;
using Dodo.Providers;
using System.Collections.Generic;

namespace Dodo.Desktop;

// Installation and the saved switch are independent.
internal abstract class PluginEntry
{
    private readonly string flag;
    private readonly bool defaultEnabled;
    internal string Id { get; }
    internal string Name { get; }
    internal string Description { get; }
    internal PluginEntry? Requires { get; }
    internal bool Requested { get; private set; }
    internal PluginPackage Package { get; }
    internal bool Installed => Package.Installed;
    internal bool Available => Installed && (Requires?.Enabled ?? true);
    internal void Install(string? file = null)
    {
        if (Requires is { Installed: false }) throw new InvalidOperationException("请先安装图片翻译。");
        Package.Install(file);
        Changed?.Invoke();
    }
    internal void Uninstall()
    {
        Package.Uninstall();
        Changed?.Invoke();
    }
    protected T Load<T>() where T : class => Enabled ? Package.Load<T>()
        : throw new InvalidOperationException($"{Name}未启用。");
    internal bool Enabled => Available && Requested;
    internal event Action? Changed;

    protected PluginEntry(string directory, string id, string name, string description,
        PluginEntry? requires = null, bool defaultEnabled = true)
    {
        Package = new PluginPackage(directory, id);
        Id = id;
        Name = name;
        Description = description;
        Requires = requires;
        this.defaultEnabled = defaultEnabled;
        flag = Path.Combine(directory, (defaultEnabled ? "disable-" : "enable-") + id);
        Requested = defaultEnabled != File.Exists(flag);
        if (requires != null) requires.Changed += Notify;
    }

    private void Notify()
    {
        if (!Enabled) Package.Release();
        Changed?.Invoke();
    }

    internal bool SetEnabled(bool value)
    {
        if (Requested == value) return true;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(flag)!);
            if (value == defaultEnabled) File.Delete(flag);
            else File.WriteAllText(flag, value ? "enabled" : "disabled");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { return false; }
        Requested = value;
        Notify();
        return true;
    }
}

internal sealed class ImageTranslationPlugin(string directory)
    : PluginEntry(directory, "image-translation", "图片翻译", "从贴图右键或快捷键打开，确认后才发送图片。")
{
    internal IImageModule Module => Load<IImageModule>();
    internal ImageTranslationWindow CreatePreview(PixelImage image, ITranslationSettings settings,
        ConfiguredTranslator translator, Window? owner = null)
    {
        if (!Enabled) throw new InvalidOperationException("图片翻译已关闭。");
        return new ImageTranslationWindow(image, settings, translator.TranslateImageAsync)
        {
            Owner = owner, ShowInTaskbar = owner == null, NotesProvider = translator
        };
    }
}

internal sealed class LearningPlugin(string directory, ImageTranslationPlugin translation)
    : PluginEntry(directory, "learning-notes", "深入理解", "在译文旁按需生成句意、表达和重点词汇。", translation)
{
    internal INotesModule Module => Load<INotesModule>();
    internal LearningPanel CreatePanel(ILearningNotesProvider provider, CancellationToken lifetime)
    {
        if (!Enabled) throw new InvalidOperationException("深入理解已关闭。");
        return new LearningPanel(provider, lifetime);
    }
}

internal sealed class ScenePlugin(string directory, ImageTranslationPlugin translation)
    : PluginEntry(directory, "scene", "智能场景识别", "翻译时区分论文、代码、聊天和软件界面，无需额外请求。",
        translation, defaultEnabled: false)
{
    internal ISceneModule Module => Load<ISceneModule>();
}

internal sealed class PluginCatalog
{
    internal static PluginCatalog Current { get; set; } = new(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DodoScreenTranslate"));
    internal ImageTranslationPlugin Translation { get; }
    internal ScenePlugin Scene { get; }
    internal LearningPlugin Learning { get; }
    internal IReadOnlyList<PluginEntry> All { get; }

    internal PluginCatalog(string directory)
    {
        Translation = new(directory);
        Learning = new(directory, Translation);
        Scene = new(directory, Translation);
        All = [Translation, Scene, Learning];
    }
}
