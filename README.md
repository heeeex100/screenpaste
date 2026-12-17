# Capin Windows 版

当前版本：在资源管理器里双击 `dist\Screenpaste-win-x64\Capin.exe`，或双击项目根目录的 `Capin.cmd`。不用打开终端。同一 Windows 登录里再双击，会唤回已经打开的窗口。这是 Intel 和 AMD 的 64 位包。ARM 还没有这一版。

自己试用时，说清程序在哪就够了。不要计算、汇报或核对 SHA-256。只有准备发给别人的安装包才需要哈希。

## 用法

1. 点「钉住」，或按 Ctrl+Shift+X。拖出区域，松开就钉住。松开前按 Esc 取消。
2. 抓着图片空白处或底栏拖动。贴图按原始像素显示。大图用滚轮上下滚动，用横向滚动条查看左右内容。
3. 字识别好以后，按住文字拖动，松手就已复制。双击一个词也会复制。要改整段，右键选「查看全文」。
4. 点「识别」，框选后图片留在桌面上，字出现在下面，并已复制。
5. 点「翻译」或按 Ctrl+Shift+T，图片留着，译文出现在原文下面。已有文字可以点「打开翻译」。
6. 要标注或存 PNG，用托盘里的「截图」。图片穿透后，点底栏「恢复点击」。

## 现在的约定

主路径是：拖一块，钉在桌上，字直接抄走。翻译留在贴图下面。

外观沿用原来的玻璃设计：浅色主按钮、启动页的浅底按钮条、截图条和贴图按钮保持直角。不要另换配色，也不要改成另一套圆角。

新配置的快捷键是 Ctrl+Shift。已经保存的按键不要覆盖。已保存的密钥也不要动。

接下来只改现有界面里确实别扭的小地方，并先指出是哪一处。不要为了打磨去重写截图或 OCR。

## 开发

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
