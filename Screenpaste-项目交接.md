# Screenpaste 项目交接

## 2026-12-17 Capin 续接入口

先读 [TASKS.md](TASKS.md) 和 [验收记录](tests/Acceptance.md)。五轮主功能已实现，2026-12-17 已更新并打开第五轮 Capin.exe。当前 Ctrl+Alt+X 框选、Ctrl+Shift+W 整窗。截图时 Tab / Shift+Tab 切换层级，R 重截，F3 长截图，F2 标注。贴图 Shift 拖框局部 OCR，右键可识别二维码或确认后发送图片翻译。临时隐藏和历史恢复支持自定义快捷键。默认退出会清空历史。DeepSeek 合成样图实测通过，复杂页面定位精度、多屏和混合 DPI 仍待验证。

当前贴图已去掉常驻底栏。旧记录里的松手自动复制已取消。 Ctrl+C 有选区复制文字、无选区复制图片。开发仓库为 `%USERPROFILE%\Desktop\dev\screenpaste`。以下旧工单、快捷键和分工说明仅作历史参考，以用户最新约定、当前配置和 [开发协定](AGENTS.md) 为准。

## 2026-12-02 历史状态

以 [README](README.md) 中的用法和当前约定为交互基准。新配置默认 Ctrl+Shift+X 框选钉住、Ctrl+Shift+W 整窗钉住、Ctrl+Shift+T 框选翻译，保留用户已保存的按键。拖动图面空白可移动贴图，文字识别后拖选松手即复制，双击一个词也会复制。框选识别和翻译保留图片，原文显示在图面下方，译文显示在原文下方。启用图片穿透后，底栏可「恢复点击」。

当前本机启动入口为 `dist/Screenpaste-win-x64/Capin.exe`，也可双击项目根目录的 `Capin.cmd`。同一 Windows 登录中再次启动会唤回已运行的窗口。

本轮 C 负责桌面交互实现，B 已完成独立代码审查。E 在 Windows 11 build 26300、单屏 175% 缩放下复测了上述路径的最终 EXE，区域钉住、整窗钉住、跨进程图面穿透和底栏恢复点击通过。内存夹具验证了选字松手和双击均能精确复制。最终 EXE 的系统剪贴板与记事本粘贴、真实在线翻译和其他设备仍未验证。[验收记录](tests/Acceptance.md#capin-readme-主路径与贴图交互验收)

## 2026-11-29 历史交接

以下内容记录当时的设计和验证，操作说明与程序路径以本页顶部的续接状态为准。

更新于 2026-11-29。把 `%USERPROFILE%\Desktop\dev\screenpaste` 作为新 Codex 项目的工作目录。这是唯一开发仓库，包含原 Git 历史、`origin` 和未提交改动。旧的 `Documents\ChatGPT\screenpaste` 是指向它的目录联接，改动直接写入桌面仓库。旧桌面副本留在 `%USERPROFILE%\Documents\ChatGPT\screenpaste.desktop-before-migration` 供恢复。

## 已确认的产品方向

- Screenpaste（多多翻译 Windows 版）以截图、贴图和本地 OCR 为核心。Snipaste 是核心操作路径的参考。学习笔记、视觉模型识图、独立译文窗口和译文钉住暂缓。Mac 版是基础翻译的参考，Windows 版继续独立开发和发布。[原 Mac 项目](https://github.com/heeeex100/mac-screen-translator)
- 启动页「框选钉住」或默认 `Ctrl+Alt+X` 进入玻璃蓝框选。拖出区域并松开鼠标左键后直接钉住，松手前可按 Esc 取消。`Ctrl+Alt+W` 钉住鼠标下应用窗口的可见画面。截图编辑和贴图工具条使用直角。通过托盘「截图并复制」可进入带标注工具的选区编辑。
- 截图进入冻结画面时应保持选区原色，避免重影。默认贴图按原始物理像素一比一显示、完全不透明，大图可以滚动查看。框角和玻璃边线位于图像外。启用鼠标穿透后，从托盘「关闭贴图」选择编号，或用「恢复全部贴图与鼠标操作」恢复。
- 框选工具条和启动页的 OCR 打开可编辑原文，用户明确点击后才复制或翻译。托盘保留「仅识别并复制」。翻译只提交当前编辑后的文字。本地 OCR 由 Windows 提供，在线文字翻译可配置 OpenAI 或 DeepSeek，密钥按服务存入 Windows 凭据管理器。
- 设计稿先确认再实现。采用类似 macOS 的玻璃质感，统一控件的半透明底、沿圆弧的柔和高光和细边线，图标底也使用玻璃。外卡片约 22 DIP，工具条和内卡片约 14–16 DIP，按钮和图标底约 8–11 DIP。当前版用 WPF 渐变和高光。原生 Acrylic 背景作为独立试验，先从普通设置窗验证。

## 五人 AI 工作流

使用 Sol。五个岗位按可用并发名额分批跑，最多 A 加三位协作者同时工作。每张工单只指定一个写入负责人，再从未参与实现的 A–D 中指定独立审查人。E 在开发前写验收样例，集成后从正常入口用最终便携包独立复测。代码审查、单元或离线测试、桌面自动化和目视验收分别记录。

| 岗位 | 职责 |
| --- | --- |
| A 技术负责人 | `src/Core`、公共接口、启动装配、跨模块集成、质量与发布决定 |
| B Windows 平台 | `src/Windows`、截图帧与像素布局、Windows OCR 和系统适配 |
| C 桌面交互 | `src/Desktop`、选区工具条、贴图、键盘及 UI |
| D 翻译服务 | `src/Providers`、服务适配、输入输出、错误和取消 |
| E 独立测试 | `tests`、验收预期、缺陷复现、最终包复测以及设备矩阵 |

开始工单前先读 [开发协定](AGENTS.md)、[开发工单](TASKS.md) 和[设计与架构（含四张效果图）](Windows版设计与架构.md)。E 用同一用例确认修复，旧版也通过的测试只算回归通过，原缺陷仍待确认。提交前跑构建、离线回归和 `git diff --check`。发布记录注明实测的系统版本、显示器及 DPI。自己试用时记下程序路径即可，不要计算或核对 SHA-256。只有准备发给别人的安装包才记录哈希。

## 当前状态与验证

- C#、.NET 10、Windows WPF。「框选钉住」松手后按原尺寸钉住，直接拖选识别出的文字，松手保留高亮，按 Ctrl+C 复制。右键「查看全文」打开可编辑原文。拖动外框或六点手柄可移动。Capin 在同一次 Windows 登录中运行一个实例，重复启动唤回原窗口。启动 `dist/capin-folder-icon/Screenpaste-win-x64/Capin.exe`，跨设备复制 `dist/capin-folder-icon/Screenpaste-win-x64.zip` 并完整解压。此前确认的分发策略是便携版加待签名 MSIX，继续保留正式签名脚本。 [实际文件夹截图验收](tests/Acceptance.md#capin-实际文件夹截图-ocr-验收)
- 搬迁后在桌面真实路径重跑构建，0 警告、0 错误。离线回归和 Git 连通性检查通过。已有未提交变更是项目当前工作内容，新任务应先看 `git status --short` 再继续。
- E 用最终便携包在 Windows x64 10.0.26300、单屏 175% 缩放下实测选区原色、取消重进、连续截图、与旧贴图重叠和选区边角调整。160 × 120 贴图的 19,200 个 RGB 像素逐点一致，覆盖四边和四角。
- 截图工具条实屏 OCR 识别两行固定文字并显示可编辑原文，剪贴板序列未变。翻译的编辑、成功、失败、取消、重试和过期结果用模拟服务验证。真实账户联调仍待完成。
- v12 的提升权限测试中，`Ctrl+Alt+W` 注册成功，当时的默认键 `Ctrl+Alt+P` 报告占用。其他主题、实物混合 DPI 双屏、ARM64、其他 Windows 版本和签名安装需要各自验收。 [v12 独立验收](tests/Acceptance.md#玻璃界面与基础翻译验收)

在装有 .NET 10 SDK 的 Windows 开发机，从项目根目录运行：

```powershell
dotnet build Screenpaste.slnx
dotnet run --project src/Desktop/Desktop.csproj
dotnet run --project tests/Offline.csproj
git diff --check
```

## 建议的续接顺序

1. 从桌面新项目接手现有仓库。先复核热键注册与冲突提示，在交互桌面实测区域和整窗钉住、取消后的焦点恢复、穿透后的托盘关闭。
2. 让 E 补测真实 OCR 的启动页和贴图入口，以及不同缩放与混合 DPI 双屏。保留冻结画面与原图像素回归用例。
3. 在普通设置窗试验原生 Acrylic，比较深浅色、高对比度和材质回退。再根据截图速度与清晰度决定截图层和贴图窗是否使用该材质。

## 历史开场指令（已过期）

> 你担任 Screenpaste Windows 版的技术负责人 A。工作目录已有完整 Git 仓库和未提交改动。先读 `Screenpaste-项目交接.md`、`AGENTS.md`、`TASKS.md`、`Windows版设计与架构.md` 和 `tests/Acceptance.md`，从当前版本继续。使用 Sol 子代理按并发名额分批，E 先写验收，指定独立代码审查人，E 用最终便携包复测。优先复现并实测 Ctrl+Alt+X 框选钉住和 Ctrl+Alt+W 整窗钉住，记录通过、失败和未验证的环境。设计方向保持截图、原尺寸贴图和本地 OCR 优先，翻译作为轻量扩展。
