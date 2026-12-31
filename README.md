<p align="center">
  <img src="docs/design/capin-frost.svg" width="88" alt="Capin 冰蓝取景框">
</p>

<h1 align="center">Capin</h1>

<p align="center"><strong>框选即钉住，截图里的字也能直接选。</strong></p>
<p align="center">Windows 与 macOS 桌面贴图工具 · 原尺寸贴图 · 本地文字识别 · 滚动长截图 · 按需翻译</p>

---

读文档时，把参数表钉在编辑器旁边。需要某个数值，就在图上选中它，按 <kbd>Ctrl</kbd> + <kbd>C</kbd>。**选了字就复制文字，没选字就复制原图。** 拖选和双击都不会改动剪贴板。

[双端进度与待同步项](docs/双端同步.md) · [仓库结构](docs/Capin整合.md)

## 数据留存

Capin 用于即时截图、贴图和翻译。我们不会设计需要长期保管重要资料的功能。需要长期使用的截图和译文，请另存为文件或复制到自己的文档中。

贴图和翻译历史默认只在本次运行中保留。Mac 可选择保留新文字翻译，Windows 可选择保留最近关闭的贴图。这些记录有容量限制，只用于方便回看。

## 从一张图开始

1. 在 Mac 上按 `⇧⌘X`，在 Windows 上按 `Ctrl + Shift + X` 框选，松手钉住。Mac 上拖动时有像素放大镜，按住 Shift 再松手可[调整选区](macos/README.md#快速选区与查找)。右键贴图可复制、识别或关闭。两端都能直接钉住剪贴板里的图片或文字。
2. 图片翻译需要先安装并启用「图片翻译」插件。右键贴图选择「图片翻译」，默认确认后发送原图。Mac 也可按 `Ctrl + Shift + T`。快捷键以本机设置为准。
3. 点「钉住译文」把译文单独留下。原图和文字可以各自移动、关闭。要深入理解一句话，在翻译工作台按需生成学习笔记。

[v0.5 稳定性里程碑与验收](docs/v0.5.md)

工作台点「深入理解」时会检查翻译所用的服务商、模型、目标语言和密钥。更换配置后请先重新翻译。取消会忽略迟到的结果，已经发出的请求无法撤回。

贴图和本地 OCR 可以离线使用。翻译和学习笔记会把相关文字提交给选定的服务。Windows 工作台的剪贴板图片也会先打开图片翻译预览。Mac 默认通过纯文字弹窗确认。关闭「设置 → 模型服务 → 发送图片前确认」后，主动翻译图片会直接发送整张图片。单独取字始终使用本地 Apple Vision。

服务超时或限流时按提示手动重试。重试笔记只发送原文和译文。图片翻译失败后，重新确认才会上传图片。

| 操作 | Windows | macOS |
| --- | --- | --- |
| 工作台 | 托盘 → 翻译工作台 | 点击菜单栏图标 → 翻译工作台 |
| 翻译剪贴板 | 工作台 → 翻译剪贴板 | 工作台、菜单栏或 `⌃⇧V` |
| 翻译编辑后的原文 | `Ctrl + Enter` | `⌘ Enter` |
| 取消工作台翻译 | Esc | Esc |
| 识别引擎 | Windows OCR | Apple Vision 取字，视觉模型翻译图片 |
| 滚动长截图 | 框选时按 F3，向下滚动自动接图 | ⇧⌘X 后按 S → 框选 → 可选自动接图，支持滚动引导、接缝预览、撤回及[部分收起式顶栏和悬浮滚动条](macos/README.md) |
| 二维码 | 右键图片 → 识别二维码 | 右键图片 → 识别二维码 |
| 平台特有功能 | 整窗钉住、标注、局部 OCR | 冻结选区多种输出、独立悬浮译文窗、钥匙串 |

## macOS

启动 Capin 或点击 Dock 图标打开设置。单击菜单栏图标展开菜单，选择「截图钉住」或按 `⇧⌘X` 开始截图。拖动框选，松手即在原位钉住。Esc 取消。按住图片非文字区域或边缘拖动贴图，双击非文字区域复制图片。右键可保存 PNG、本地识别或翻译。

鼠标移入图片贴图，在底部选择画笔等工具即可[直接编辑](docs/design/capin-mac-inline.png)。点对勾应用到贴图。点「详细编辑」、按 `⌘E` 或右键选「编辑图片…」打开[独立编辑器](docs/design/capin-mac-editor-day.png)，可调颜色和粗细、缩放或钉住副本。

Mac 拖动贴图可自动对齐附近贴图的边缘、中心线或屏幕工作区边缘。按住 `⌘` 可自由移动。

Mac 按 `⌃⇧P` 打开[贴图总览](docs/v0.9.md)，可搜索、收藏或定位隐藏和贴边的贴图。按住 `⌘` 点选多张后可横排、竖排或排成网格，再次打开总览可还原上次排列。按 Esc 原样返回。选中多张后还可[编组](macos/README.md#贴图分组)，一起移动、贴边和隐藏。

点击菜单栏图标 →「贴图管理」可以找回单张贴图、显隐全部贴图、恢复鼠标点击或重新打开最近关闭的贴图。右键贴图可以开启鼠标穿透。历史只保留在内存，最多 10 张，单张不超过 160 MiB，合计不超过 512 MiB。退出后清空。

图片翻译完成后可在工作台对照原图校对，点「钉住原图」独立显示，点 × 移除预览。在[图片编辑设置](docs/design/capin-mac-settings-edit-day.png)中可预览新贴图的默认样式，调整悬浮工具栏。新配置默认不安装插件。安装「图片翻译」后可按需安装「智能场景识别」与「深入理解」。[插件页预览](docs/design/capin-mac-plugins.png) · [默认模型服务](docs/design/capin-mac-settings.png) · [启用图片翻译后](docs/design/capin-mac-settings-image.png)

需要 macOS 14 或更高版本、Swift 5.9 或更高版本。使用 Xcode 26 或更新版本构建并在 macOS 26 及以上运行时，操作区和设置侧栏使用 Liquid Glass。本机安装版从 `~/Applications/Capin.app` 启动。首次截图需要系统的屏幕录制权限。原多多翻译与 Capin 共用应用标识，请先退出旧版，以免快捷键冲突。

在仓库根目录运行 `swift test --package-path macos` 验证 Mac 客户端。首次安装和后续更新参见 [Mac 本机安装与去重](macos/README.md#本机安装与去重)，签名需要本机可用的证书。

[Mac 使用与配置](macos/README.md) · [工作台宽窗预览](docs/design/capin-mac-880.png) · [窄窗预览](docs/design/capin-mac-560.png)

## Windows 下载与运行

**[下载 Capin v1.0.0 · Windows x64（ZIP，约 80 MB）](https://github.com/heeeex100/screenpaste/releases/download/v1.0.0/Capin-v1.0.0-win-x64.zip)** · [发布说明](https://github.com/heeeex100/screenpaste/releases/tag/v1.0.0)

1. 完整解压 ZIP，双击文件夹中的 `Capin.exe`。程序自带 .NET 运行环境，请保留同目录的文件。
2. 按 `Ctrl + Shift + X` 框选第一张贴图。已有自定义快捷键时，以设置为准。
3. 右键 Windows 系统托盘中的 Capin 图标，可以打开设置、恢复贴图或退出。

本版未进行代码签名。GitHub 的 **Download ZIP** 和 **Source code** 提供源码，直接使用请选择上方的便携版。

<details>
<summary>从源码运行或构建便携版</summary>

在 Windows 上安装 [.NET 10 SDK](https://dotnet.microsoft.com/download/dotnet/10.0)，[下载源码](https://github.com/heeeex100/screenpaste/archive/refs/heads/main.zip)并解压。在包含 `Screenpaste.slnx` 的目录打开 PowerShell，运行以下命令。

```powershell
dotnet run --project src/Desktop/Desktop.csproj -c Release
```

启动后，在 Windows 任务栏的系统托盘里找到 Capin。右键图标可以进入设置、恢复贴图或退出。截图、选字和二维码识别都不需要 API 密钥。

想以后直接双击启动？在同一目录生成 x64 便携版。

```powershell
.\scripts\Publish-Portable.ps1 -Architecture x64
```

打开 [Capin.cmd](Capin.cmd) 或双击 `dist\Screenpaste-win-x64\Capin.exe`。移动程序时请保留整个输出目录。

</details>

## Windows 第一次贴图

1. **框选**　按 <kbd>Ctrl</kbd> + <kbd>Shift</kbd> + <kbd>X</kbd>，把鼠标移到窗口、工具栏或侧边栏上。预览框合适就单击，也可以自己拖出一个区域，松手直接钉住。
2. **选字**　等本地识别完成，在贴图上拖选文字，或双击选词。按 <kbd>Ctrl</kbd> + <kbd>C</kbd> 复制。想检查整段识别结果，右键选择「查看全文」。
3. **摆放**　拖动边缘或空白处移动贴图。靠近另一张贴图或屏幕工作区边缘时会自动对齐，按住 <kbd>Ctrl</kbd> 可暂时跳过吸附。
4. **收起**　鼠标移到贴图右上角会出现关闭按钮。误关了可以右键托盘图标，从「最近关闭」中找回最近 10 张贴图。

### 常用快捷键

以下是新配置的默认键位。已有配置会保留，可以在「设置 → 快捷键」查看和修改全局快捷键。

| 使用时机 | 按键 | 操作 |
| --- | --- | --- |
| 桌面 | `Ctrl + Shift + X` | 进入框选 |
| 桌面 | `Ctrl + Shift + W` | 钉住指针下的整扇窗口 |
| 桌面 | `Ctrl + Shift + T` | 框选并翻译 |
| 框选时 | `Tab` / `Shift + Tab` | 在可识别的区域之间扩大或缩小范围 |
| 框选时 | `R` | 重新截取上次框选位置的当前画面 |
| 框选时 | `F2` | 标注截图 |
| 框选时 | `F3` | 进入滚动长截图 |
| 框选时 | `Esc` | 取消截图 |
| 贴图上 | `Shift + 拖动` | 只对框内区域重新识别文字 |
| 贴图上 | `Ctrl + C` | 复制选中文字，无选区时复制原图 |
| 贴图上 | `Ctrl + E` | 打开图片编辑器，裁剪、标注或遮挡 |
| 贴图上 | `Ctrl + S` | 保存图片 |

## 实用技巧

**文件夹名太短，选不中？** 按住 `Shift`，只框住文件夹名称，尽量避开旁边的图标和日期列。Capin 会在本地放大这块区域重新识别，贴图本身的位置和尺寸保持不变。仍有漏字时，可以在「设置 → OCR 语言」检查识别语言。

**想把一整页文档截成一张图？** 进入框选后按 `F3`，框住正文，避开固定标题栏、滚动条和动态广告。逐段向下滚动，每次保留至少 20% 的重叠内容，稍停片刻让画面拼接。最后点击「完成钉住」。如果滚得太快，往回滚一点，让上段末尾重新出现在画面中。

**想先看二维码指向哪里？** 右键贴图选择「识别二维码」。Capin 在本地解码，显示结果后由你决定是否复制，不会自动打开链接。

## Windows 翻译与隐私

在「设置 → 插件」安装并启用图片翻译，然后配置模型服务。发送前先确认截图里是否含有敏感信息。

| 选择的操作 | 发送给翻译服务的内容 |
| --- | --- |
| 本地 OCR、局部重识别、二维码识别 | 不发送图片或文字 |
| 工作台翻译文字 | 你提交的原文或剪贴板文字 |
| 深入理解 | 按需发送原文和译文 |
| 大模型翻译图片 | 预览并确认后发送整张贴图，需支持图片输入的模型 |

图片翻译可以对照查看原图和译文。模型返回可用的位置时，还能切换到原位显示。切换视图不会再次发送图片，也不会改写原图。

「最近关闭」默认只保存在内存中，退出后清空。在「设置 → 常规」开启「退出后保留最近关闭的贴图」，正常退出时会用当前 Windows 账户加密保存图片和位置。

## 👋 欢迎一起 Vibe Coding！

用 Capin 时，有没有哪个瞬间让你觉得「这里要是能少点一下就好了」？欢迎带着这个想法来，和我们一起把它做出来。

- **有个点子？** [开个 Issue](https://github.com/heeeex100/screenpaste/issues/new)，聊聊你在做什么、哪一步不顺手、希望它怎么变。不会写代码也欢迎参与。
- **想动手试试？** Fork 仓库，挑一个小改动，和你喜欢的 AI 编程助手一起试。比如让长截图拼接失败时的提示更好懂，或改善多屏之间拖动贴图的体验。
- **做出来了？** 在自己的电脑上跑一遍，再[发起 Pull Request](https://github.com/heeeex100/screenpaste/compare)。说说改了什么、怎么验证的。界面有变化的话，附上前后对比图就更好了。

## 开发与验证

Windows 客户端使用 C#、WPF 和 .NET 10。仓库及解决方案沿用 Screenpaste 名称。

```powershell
dotnet build Screenpaste.slnx -c Release
dotnet run --project tests/Offline.csproj -c Release
dotnet run --project tests/Offline.csproj -c Release -- --scroll-qr
dotnet run --project tests/Offline.csproj -c Release -- --translation-ui --no-physical-input
```

- [桌面交互](src/Desktop) · [截图与 Windows OCR](src/Windows) · [选区与长图拼接](src/Core) · [翻译服务](src/Providers)
- [验收记录](tests/Acceptance.md) · [开发进度](TASKS.md) · [打包脚本](scripts) · [ZXing.Net 声明](src/Desktop/ZXing.NOTICE.txt)

当前实测以 Windows x64 单屏、175% 缩放为主。多屏和混合缩放仍需验证。遇到问题时，欢迎[提交 Issue](https://github.com/heeeex100/screenpaste/issues)，附上 Windows 版本、显示缩放和复现步骤。请先遮挡截图中的个人信息和密钥。

### Windows 打包

```powershell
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
