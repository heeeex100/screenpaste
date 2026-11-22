using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Dodo.Core;

namespace Dodo.Windows;

public sealed record VisionProfile(bool UseModel, string BaseUrl, string Model)
{
    public static VisionProfile Default { get; } = new(false, "", "");
}

public sealed class VisionSettings
{
    private static readonly string Folder = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DodoScreenTranslate");
    private static string SettingsPath => Path.Combine(Folder, "vision.json");

    public VisionProfile Load()
    {
        try { return JsonSerializer.Deserialize<VisionProfile>(File.ReadAllBytes(SettingsPath)) ?? VisionProfile.Default; }
        catch (FileNotFoundException) { return VisionProfile.Default; }
        catch (DirectoryNotFoundException) { return VisionProfile.Default; }
        catch (JsonException) { return VisionProfile.Default; }
    }

    public void Save(VisionProfile profile, string newKey)
    {
        if (profile.UseModel || !string.IsNullOrWhiteSpace(profile.BaseUrl) || !string.IsNullOrWhiteSpace(newKey))
        {
            Uri address = ValidateBaseUrl(profile.BaseUrl);
            if (profile.UseModel && string.IsNullOrWhiteSpace(profile.Model))
                throw new InvalidOperationException("请填写识图模型。");
            profile = profile with { BaseUrl = address.AbsoluteUri };
        }

        Directory.CreateDirectory(Folder);
        string temp = Path.Combine(Folder, Guid.NewGuid().ToString("N") + ".tmp");
        try
        {
            File.WriteAllBytes(temp, JsonSerializer.SerializeToUtf8Bytes(profile));
            if (!string.IsNullOrWhiteSpace(newKey))
                TranslationSettings.StoreKey(Target(profile.BaseUrl), "Vision", newKey.Trim());
            File.Move(temp, SettingsPath, overwrite: true);
        }
        finally { File.Delete(temp); }
    }

    public bool HasKey(string baseUrl) => TryGetBaseUri(baseUrl, out Uri address) &&
        TranslationSettings.ReadCredential(Target(address), checkOnly: true) is not null;

    public string ReadKey(string baseUrl) => TranslationSettings.ReadCredential(Target(baseUrl), checkOnly: false)
        ?? throw new InvalidOperationException("请先保存当前识图地址的 API Key。");

    public static Uri ValidateBaseUrl(string baseUrl) => TryGetBaseUri(baseUrl, out Uri address)
        ? address
        : throw new InvalidOperationException("请填写 HTTPS 识图地址。本机回环可用 HTTP，地址不能含凭据、查询参数或片段。");

    private static bool TryGetBaseUri(string baseUrl, out Uri address)
    {
        if (Uri.TryCreate(baseUrl?.Trim(), UriKind.Absolute, out Uri? candidate) &&
            (candidate.Scheme == Uri.UriSchemeHttps || candidate.Scheme == Uri.UriSchemeHttp && candidate.IsLoopback) &&
            candidate.Host.Length > 0 &&
            candidate.UserInfo.Length == 0 && candidate.Query.Length == 0 && candidate.Fragment.Length == 0)
        {
            address = new Uri(candidate.AbsoluteUri.TrimEnd('/'));
            return true;
        }
        address = null!;
        return false;
    }

    private static string Target(string baseUrl) => Target(ValidateBaseUrl(baseUrl));
    private static string Target(Uri baseUri)
    {
        string canonical = baseUri.AbsoluteUri.TrimEnd('/');
        return "DodoScreenTranslate/Vision/" + Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical)));
    }

    public static byte[] EncodePng(PixelImage image)
    {
        BitmapSource bitmap = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Bgra32,
            null, image.CopyPixels(), checked(image.Width * 4));
        var encoder = new PngBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(bitmap));
        using var output = new MemoryStream();
        encoder.Save(output);
        return output.ToArray();
    }
}
