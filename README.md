# Capin

在屏幕上钉一张图，随时识别和翻译里面的文字。Capin 的 Windows 与 macOS 客户端共用这个仓库。原「多多翻译」的原文编辑、译文悬浮窗和学习笔记都保留在 Mac 版中。

[双端进度与待同步项](docs/双端同步.md)

## 从一张图开始

1. 在 Mac 上按 `⇧⌘X`，在 Windows 上按 `Ctrl + Shift + X` 框选，松手钉住。右键贴图可复制、识别或关闭。两端都能直接钉住剪贴板里的图片或文字。
2. 图片翻译需要先安装并启用「图片翻译」插件。右键贴图选择「图片翻译」，预览并确认后发送原图。Mac 也可按 `Ctrl + Shift + T`。快捷键以本机设置为准。
3. 点「钉住译文」把译文单独留下。原图和文字可以各自移动、关闭。要深入理解一句话，在翻译工作台按需生成学习笔记。

贴图和本地 OCR 可以离线使用。翻译和学习笔记会把相关文字提交给选定的服务。Windows 的大模型图片翻译需要确认上传。Mac 图片翻译先预览、确认后发送，单独识别始终使用本地 Apple Vision。

| 操作 | Windows | macOS |
| --- | --- | --- |
| 工作台 | 托盘 → 翻译工作台 | 点击菜单栏图标 → 翻译工作台 |
| 翻译剪贴板 | 工作台 → 翻译剪贴板 | 工作台、菜单栏或 `⌃⇧V` |
| 翻译编辑后的原文 | `Ctrl + Enter` | `⌘ Enter` |
| 识别引擎 | Windows OCR | Apple Vision 取字，视觉模型翻译图片 |
| 平台特有功能 | 整窗钉住、标注、滚动截图、二维码、局部 OCR | 冻结选区多种输出、独立悬浮译文窗、钥匙串 |

## macOS

启动 Capin 或点击 Dock 图标打开设置。单击菜单栏图标展开菜单，选择「截图钉住」或按 `⇧⌘X` 开始截图。拖动框选，松手即在原位钉住。Esc 取消。按住图片非文字区域或边缘拖动贴图，双击非文字区域复制图片。右键可保存 PNG、本地识别或翻译。

鼠标移入图片贴图，在底部选择画笔等工具即可[直接编辑](docs/design/capin-mac-inline.png)。点对勾应用到贴图。点「详细编辑」、按 `⌘E` 或右键选「编辑图片…」打开[独立编辑器](docs/design/capin-mac-editor-day.png)，可调颜色和粗细、缩放或钉住副本。

点击菜单栏图标 →「贴图管理」可以显隐全部贴图、恢复鼠标点击或重新打开最近关闭的贴图。右键贴图可以开启鼠标穿透。历史只保留在内存，最多 10 张，单张不超过 160 MiB，合计不超过 512 MiB。退出后清空。

图片翻译完成后可在工作台对照原图校对，点「钉住原图」独立显示，点 × 移除预览。设置分为常规、快捷键、插件和模型服务。新配置默认不安装插件。安装「图片翻译」后可按需安装「智能场景识别」与「深入理解」。[插件页预览](docs/design/capin-mac-plugins.png) · [默认模型服务](docs/design/capin-mac-settings.png) · [启用图片翻译后](docs/design/capin-mac-settings-image.png)

需要 macOS 14 或更高版本、Swift 5.9 或更高版本。使用 Xcode 26 或更新版本构建并在 macOS 26 及以上运行时，操作区和设置侧栏使用 Liquid Glass。已有本地签名版时直接打开 `macos/dist/Capin.app`。首次截图需要系统的屏幕录制权限。原多多翻译与 Capin 共用应用标识，请先退出旧版，以免快捷键冲突。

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
