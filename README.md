# Capin

在屏幕上钉一张图，随时识别和翻译里面的文字。Capin 的 Windows 与 macOS 客户端共用这个仓库。原「多多翻译」的原文编辑、译文悬浮窗和学习笔记都保留在 Mac 版中。

## 从一张图开始

1. 按 `Ctrl + Shift + X` 框选，松手钉住。右键贴图可复制、识别或关闭。两端都能直接钉住剪贴板里的图片或文字。
2. 需要翻译时，先校对识别结果，再点「翻译原文」。要直接框选翻译，按 `Ctrl + Shift + T`。快捷键以本机设置为准。
3. 点「钉住译文」把译文单独留下。原图和文字可以各自移动、关闭。要深入理解一句话，在翻译工作台按需生成学习笔记。

贴图和本地 OCR 可以离线使用。翻译和学习笔记会把相关文字提交给选定的服务。Windows 的大模型图片翻译需要确认上传。Mac 工作台选择大模型识图后，识别图片会发送到配置的识图服务，贴图右键识别始终在本机完成。

| 操作 | Windows | macOS |
| --- | --- | --- |
| 工作台 | 托盘 → 翻译工作台 | 主窗口或菜单栏 → 显示主窗口 |
| 翻译剪贴板 | 工作台 → 翻译剪贴板 | 工作台、菜单栏或 `⌃⇧V` |
| 翻译编辑后的原文 | `Ctrl + Enter` | `⌘ Enter` |
| 识别引擎 | Windows OCR | Apple Vision，工作台可选大模型识图 |
| 平台特有功能 | 整窗钉住、标注、滚动截图、二维码、局部 OCR、近期贴图 | 冻结选区多种输出、独立悬浮译文窗、钥匙串 |

## macOS

需要 macOS 14 或更高版本、Swift 5.9 或更高版本。已有本地签名版时直接打开 `macos/dist/Capin.app`。首次截图需要系统的屏幕录制权限。原多多翻译与 Capin 共用应用标识，请先退出旧版，以免快捷键冲突。

在仓库根目录运行以下命令进行开发和打包。签名需要本机可用的证书。

```sh
swift test --package-path macos
CODESIGN_IDENTITY='Apple Development: Your Name (TEAMID)' ./macos/Scripts/build-app.sh
```

[Mac 使用与配置](macos/README.md) · [工作台宽窗预览](docs/design/capin-mac-880.png) · [窄窗预览](docs/design/capin-mac-560.png)

## Windows

在 Windows 上双击根目录的 `Capin.cmd`，或启动已发布的 `dist\Screenpaste-win-x64\Capin.exe`。运行后常驻托盘。贴图上拖动选中文字，按 `Ctrl + C` 复制，未选文字时复制图片。按住 Shift 拖框进行局部识别。截图时按 F2 标注、F3 长截图、R 重截。按 Esc 取消。

项目采用 C#、.NET 10 和 Windows WPF。在装有 .NET 10 SDK 的 Windows 开发机上，从项目根目录运行：

```powershell
dotnet build Screenpaste.slnx
dotnet run --project src/Desktop/Desktop.csproj
dotnet run --project tests/Offline.csproj
dotnet run --project tests/Offline.csproj -- --translation-ui
./scripts/Publish-Portable.ps1
./scripts/Build-Msix.ps1
```

最后一条命令使用 Windows SDK 的 MakeAppx 生成两个待签名 MSIX。正式发布时，将 Publisher 填为代码签名证书的完整 Subject，用当前用户证书库中的证书签名并验证：

```powershell
./scripts/Build-Msix.ps1 -Publisher 'CN=你的发布者' -Version 1.0.0.0 -CertificateThumbprint '你的证书指纹'
```

MSIX 安装及后续升级需要受目标设备信任的签名，升级包还应保持相同的发布者与包名、提高版本号。运行环境和已知限制见 [验收记录](tests/Acceptance.md)。


## 仓库导览

- `src/`、`tests/`、`scripts/`、`Screenpaste.slnx` 保留 Windows 原有布局。
- `macos/` 包含 Swift 包、测试、签名脚本、资源和原 [MIT 许可](macos/LICENSE)。该许可适用于原 Mac 工程。
- [整合设计和验证记录](docs/Capin整合.md) 说明两端的共同行为、差异和验证边界。
