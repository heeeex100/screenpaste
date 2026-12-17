<p align="center">
  <img src="docs/design/capin-frost.svg" width="88" alt="Capin 冰蓝取景框">
</p>

<h1 align="center">Capin</h1>

<p align="center"><strong>框选即钉住，截图里的字也能直接选。</strong></p>
<p align="center">Windows 桌面贴图工具 · 原尺寸贴图 · 本地文字识别 · 滚动长截图 · 按需翻译</p>

---

读文档时，把参数表钉在编辑器旁边。需要某个数值，就在图上选中它，按 <kbd>Ctrl</kbd> + <kbd>C</kbd>。**选了字就复制文字，没选字就复制原图。** 拖选和双击都不会改动剪贴板。

## 下载与运行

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

## 第一次贴图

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
| 框选时 | `F3` | 进入滚动长截图 |
| 框选时 | `Esc` | 取消截图 |
| 贴图上 | `Shift + 拖动` | 只对框内区域重新识别文字 |
| 贴图上 | `Ctrl + C` | 复制选中文字，无选区时复制原图 |
| 贴图上 | `Ctrl + S` | 保存图片 |

## 实用技巧

**文件夹名太短，选不中？** 按住 `Shift`，只框住文件夹名称，尽量避开旁边的图标和日期列。Capin 会在本地放大这块区域重新识别，贴图本身的位置和尺寸保持不变。仍有漏字时，可以在「设置 → OCR 语言」检查识别语言。

**想把一整页文档截成一张图？** 进入框选后按 `F3`，框住正文，避开固定标题栏、滚动条和动态广告。逐段向下滚动，每次保留至少 20% 的重叠内容，稍停片刻让画面拼接。最后点击「完成钉住」。如果滚得太快，往回滚一点，让上段末尾重新出现在画面中。

**想先看二维码指向哪里？** 右键贴图选择「识别二维码」。Capin 在本地解码，显示结果后由你决定是否复制，不会自动打开链接。

## 翻译与隐私

在「设置 → 翻译设置」中配置服务、模型、目标语言和密钥。发送前先确认截图里是否含有敏感信息。

| 选择的操作 | 发送给翻译服务的内容 |
| --- | --- |
| 本地 OCR、局部重识别、二维码识别 | 不发送图片或文字 |
| 翻译选中文字 | 仅选中的文字 |
| 翻译全文 | 识别出的全文或你编辑后的原文 |
| 大模型翻译图片 | 预览并确认后发送整张贴图，需支持图片输入的模型 |

图片翻译可以对照查看原图和译文。模型返回可用的位置时，还能切换到原位显示。切换视图不会再次发送图片，也不会改写原图。

「最近关闭」默认只保存在内存中，退出后清空。在「设置 → 常规」开启「退出后保留最近关闭的贴图」，正常退出时会用当前 Windows 账户加密保存图片和位置。

## 👋 欢迎一起 Vibe Coding！

用 Capin 时，有没有哪个瞬间让你觉得「这里要是能少点一下就好了」？欢迎带着这个想法来，和我们一起把它做出来。

- **有个点子？** [开个 Issue](https://github.com/heeeex100/screenpaste/issues/new)，聊聊你在做什么、哪一步不顺手、希望它怎么变。不会写代码也欢迎参与。
- **想动手试试？** Fork 仓库，挑一个小改动，和你喜欢的 AI 编程助手一起试。比如让长截图拼接失败时的提示更好懂，或改善多屏之间拖动贴图的体验。
- **做出来了？** 在自己的电脑上跑一遍，再[发起 Pull Request](https://github.com/heeeex100/screenpaste/compare)。说说改了什么、怎么验证的。界面有变化的话，附上前后对比图就更好了。

## 开发与验证

Capin 使用 C#、WPF 和 .NET 10。仓库及解决方案沿用 Screenpaste 名称。

```powershell
dotnet build Screenpaste.slnx -c Release
dotnet run --project tests/Offline.csproj -c Release
dotnet run --project tests/Offline.csproj -c Release -- --scroll-qr
```

- [桌面交互](src/Desktop) · [截图与 Windows OCR](src/Windows) · [选区与长图拼接](src/Core) · [翻译服务](src/Providers)
- [验收记录](tests/Acceptance.md) · [开发进度](TASKS.md) · [打包脚本](scripts) · [ZXing.Net 声明](src/Desktop/ZXing.NOTICE.txt)

当前实测以 Windows x64 单屏、175% 缩放为主。多屏和混合缩放仍需验证。遇到问题时，欢迎[提交 Issue](https://github.com/heeeex100/screenpaste/issues)，附上 Windows 版本、显示缩放和复现步骤。请先遮挡截图中的个人信息和密钥。
