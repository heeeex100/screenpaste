using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using Dodo.Core;

namespace Dodo.Windows;

public sealed class TranslationSettings : ITranslationSettings
{
    private readonly string folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DodoScreenTranslate");
    private string ProfilePath => Path.Combine(folder, "translation.json");

    public TranslationProfile Load()
    {
        try
        {
            var profile = JsonSerializer.Deserialize<TranslationProfile>(File.ReadAllBytes(ProfilePath));
            return Valid(profile) ? profile! : TranslationProfile.Default;
        }
        catch (FileNotFoundException) { return TranslationProfile.Default; }
        catch (DirectoryNotFoundException) { return TranslationProfile.Default; }
        catch (JsonException) { return TranslationProfile.Default; }
    }

    private static bool Valid(TranslationProfile? profile) => profile is not null &&
        profile.Provider is "OpenAI" or "DeepSeek" && !string.IsNullOrWhiteSpace(profile.Model)
        && !string.IsNullOrWhiteSpace(profile.TargetLanguage);

    public bool HasKey(string provider) => ReadCredential(Target(provider), checkOnly: true) is not null;
    public string ReadKey(string provider) => ReadCredential(Target(provider), checkOnly: false)
        ?? throw new InvalidOperationException("请先在翻译设置中保存该服务的 API Key。");

    public void Save(TranslationProfile profile, string newKey)
    {
        if (!Valid(profile)) throw new InvalidOperationException("请选择服务商并填写模型和目标语言。");
        Directory.CreateDirectory(folder);
        string temp = Path.Combine(folder, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(profile));
            if (!string.IsNullOrWhiteSpace(newKey)) StoreKey(Target(profile.Provider), profile.Provider, newKey.Trim());
            File.Move(temp, ProfilePath, overwrite: true);
        }
        finally { File.Delete(temp); }
    }

    private static string Target(string provider) => provider is "OpenAI" or "DeepSeek"
        ? "DodoScreenTranslate/Translation/" + provider
        : throw new InvalidOperationException("未知的翻译服务。");

    internal static string? ReadCredential(string target, bool checkOnly)
    {
        if (!CredRead(target, 1, 0, out var pointer))
        {
            if (Marshal.GetLastWin32Error() == 1168) return null;
            throw new InvalidOperationException("无法读取 Windows 凭据，请检查当前用户的凭据管理器。");
        }
        try
        {
            if (checkOnly) return string.Empty;
            var credential = Marshal.PtrToStructure<Credential>(pointer);
            return Marshal.PtrToStringUni(credential.Blob, checked((int)credential.BlobSize / 2));
        }
        finally { CredFree(pointer); }
    }

    internal static void StoreKey(string target, string userName, string key)
    {
        if (key.Length > 1280 || key.Any(char.IsControl))
            throw new InvalidOperationException("密钥过长或含有控制字符。");
        var credential = new Credential { Type = 1, TargetName = target, Persist = 2,
            BlobSize = checked((uint)key.Length * 2), UserName = userName };
        credential.Blob = Marshal.StringToCoTaskMemUni(key);
        try
        {
            if (!CredWrite(ref credential, 0))
                throw new InvalidOperationException("无法将密钥保存到 Windows 凭据管理器。");
        }
        finally { Marshal.ZeroFreeCoTaskMemUnicode(credential.Blob); }
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Credential
    {
        public uint Flags, Type;
        public string? TargetName, Comment;
        public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
        public uint BlobSize;
        public IntPtr Blob;
        public uint Persist, AttributeCount;
        public IntPtr Attributes;
        public string? TargetAlias, UserName;
    }

    [DllImport("advapi32.dll", EntryPoint = "CredReadW", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredRead(string target, uint type, uint flags, out IntPtr credential);
    [DllImport("advapi32.dll", EntryPoint = "CredWriteW", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredWrite(ref Credential credential, uint flags);
    [DllImport("advapi32.dll")]
    private static extern void CredFree(IntPtr credential);
}
