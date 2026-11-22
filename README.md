# 多多翻译 Windows 版

## 在另一台电脑上使用

打开 Windows「设置 → 系统 → 系统信息」，查看「系统类型」。Intel 和 AMD 的 64 位电脑选择 `dist/Screenpaste-win-x64.zip`，使用 ARM 处理器的 64 位电脑选择 `dist/Screenpaste-win-arm64.zip`。把对应 ZIP 完整解压到本机文件夹，双击其中的 **Dodo.Desktop.exe**。便携包内含 .NET 10 和 WPF 运行时。每台电脑分别保存设置和密钥。

## 第一次截图

1. 点击 **截取桌面**，拖动选择区域。按 Enter 复制，或点 **钉住** 留在桌面。Esc 取消。截图工具栏可画箭头、写字、遮挡、撤销和保存 PNG。
2. 在贴图上滚动可缩放。右键菜单可调透明度、开启鼠标穿透或隐藏。需要重新操作贴图时，右键系统托盘中的「多多翻译」，选择 **恢复全部贴图与鼠标操作**。
3. 点击 **仅识别** 可把选区文字复制出来。默认用本机 Windows OCR；缺少对应语言时，根据程序提示安装 OCR 语言包。要体验离线假翻译，打开 **样例演示**。
4. 使用在线翻译时，先在 **翻译设置** 中配置 OpenAI 或 DeepSeek 的密钥、可用模型和目标语言。点击 **框选翻译**，或输入原文后按 Ctrl+Enter。学习笔记会额外发送原文与译文，可在工作台取消勾选。使用兼容模型识图时，在 **图片识别设置** 中单独指定地址、模型和密钥，所选图片会发往该地址。
5. 默认 Ctrl+Shift+T 框选翻译，Ctrl+Shift+V 翻译剪贴板。可在 **快捷键** 中更换，也可为「截图并复制」和「剪贴板贴图」设置按键。

## 开发、验证和正式签名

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

当前可直接试用 ZIP。MSIX 安装及后续升级需要受目标设备信任的签名，升级包还应保持相同的发布者与包名、提高版本号。运行环境和已知限制见 [验收记录](tests/Acceptance.md)。
