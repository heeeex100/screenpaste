# Capin · 截图、贴图和翻译

## 验收预期

1. 两个原 main 都是整合分支的祖先。macOS 保留原 Bundle ID、钥匙串服务名和快捷键。Windows 保留解决方案、打包入口和原设置路径。
2. 不配密钥即可钉图片、钉文字、复制和使用本地 OCR。钉住时不读取剪贴板、不发请求。只有明确选择剪贴板操作才读取剪贴板。
3. 框选钉住松手完成。翻译或仅识别入口可在同一张画面上改选输出。Esc 放弃不提交，不影响已有贴图。
4. 每张贴图保留独立快照。关闭其中一张、修改原文或发起新请求后，迟到的结果不能改写当前译文。隐藏工作台后贴图仍可用。
5. 工作台按需生成学习笔记，笔记失败保留译文，重试只请求笔记。钉住译文得到独立文字贴图。复制、钉住都不重复请求服务。

## 设计取舍

Capin 为统一的产品名，screenpaste 为仓库名。常用操作保持短路径，翻译和学习逐步展开。

| 想做的事 | 入口 | 结果 |
| --- | --- | --- |
| 留住一块画面 | 框选钉住 | 直接得到可拖动的图片，不先打开工作台 |
| 从已钉的图片取字 | 右键打开识别 | 可校对和复制，原图不变。图片翻译另走插件确认 |
| 反复改译文 | 翻译工作台 | 修改原文再提交，旧响应不能覆盖新输入 |
| 边读边对照 | 钉住译文 | 得到独立文字快照，后续编辑不会改变快照 |
| 学习表达 | 已译内容的学习笔记入口 | 按需发送原文与译文，单独重试笔记 |

Windows 原有的长截图、标注、二维码、局部 OCR、贴图历史等功能保留在 WPF 客户端。本次未将这些功能移植到 Mac。macOS 使用 ScreenCaptureKit 冻结鼠标所在屏幕并排除当前进程，保留 Retina 本地坐标换算。跨显示器拼接不在 Mac 当前实现范围内。

[宽窗](design/capin-mac-880.png)与[窄窗](design/capin-mac-560.png)由 SwiftUI 测试用固定文案渲染。宽窗左右对照，窄窗上下排列。学习笔记默认收起，生成后展开。贴图不放常驻工具条，右键进入对应操作。

## 维护边界

- Windows 的 `src/Desktop/Workbench.cs` 管理草稿、译文和笔记。`ConfiguredTranslator` 在翻译时固定配置，在点击笔记时按原服务读取密钥。翻译与笔记使用相同操作 ID。主窗和图片贴图共用创建文字贴图的回调。
- Mac 的 `SelectionOverlay` 基于同一张冻结图裁剪。直接钉住之外的选区允许改变动作。只有确认需要识别或翻译时才向 `TranslationStore` 提交图片。Mac 每张贴图拥有自己的 `PinInspector`，异步任务按尝试 ID 和窗口生命周期检查结果。贴图本地识别不采用工作台的云识图配置。
- SwiftUI 与 WPF 分别负责窗口、截图、识别、热键和系统凭据。不要把 Swift 的 MIT 许可自动扩展到整个仓库。原工程已提交的文档在 `macos/docs/`，本地同名的双核心草稿与根目录 `docs/双核心架构.md` 内容一致，保留一份。
- 合并提交以 ScreenPaste 的 `4666aaf` 和多多翻译的 `3c02b8c` 为父提交。Mac 子目录初始内容与后者的完整文件树相同。导入后另行提交原工作区尚未提交的七个代码和测试文件。保留老仓库作为回溯入口，不用同步维护两份代码。

## 2026-12-17 本地验证

- Mac 的 `MAC_TRANSLATOR_LIVE_OCR_TEST=1 swift test --package-path macos` 共 87 项通过，包含真实 Apple Vision 的英文及中英合成样图。新增用例覆盖独立贴图并发与取消、编辑失效、离线复制、无密钥失败、负坐标屏幕、快捷键冲突、合成框选和两种窗口宽度。剪贴板验证使用临时粘贴板。
- Mac Release 打包、签名和严格签名校验通过。构建产物在 `macos/dist/Capin.app`，不提交应用包。
- Windows 使用临时 .NET 10 SDK 执行 `dotnet build Screenpaste.slnx -c Release -p:EnableWindowsTargeting=true`，0 个错误。`tests/PinPresentationCases.cs` 中有 3 条原有的 CS8632 可空引用注解警告。临时测试使用模拟 HTTP 和设置，验证真实翻译服务适配器的按需笔记、失败重试、原服务选择与取消。没有发送在线请求。
- 实机待验收项目包括 Mac 屏幕录制授权、全局快捷键、跨屏焦点恢复、保存 PNG 对话框和真实云服务。Windows 需在交互桌面运行 `dotnet run --project tests/Offline.csproj`、`dotnet run --project tests/Offline.csproj -- --translation-ui --no-physical-input`，再检查托盘工作台、两种钉译文入口、笔记重试和原有截图操作。旧版验收记录不代表当前版本已通过桌面测试。

## 双端主线合并验证

合并 Windows `239b7d9` 和 Mac `00635b2`。预期两端分别保持最新贴图编辑行为，Windows 本地取字不触发翻译，剪贴板文字进入工作台，剪贴板图片使用插件确认窗口。按需生成和重试笔记不重新翻译，关闭插件后清除笔记、保留译文。保留 Windows 的右键编辑、Ctrl+E 和编辑副本，Mac 的原地工具栏和样式设置不变。

[双端验证记录](https://github.com/heeeex100/screenpaste/actions/runs/51004106891)使用临时验证分支。合并前对照两端源码和测试，验证分支的工作流不进入主线。

- Windows 运行 .NET 10 Release 构建，0 错误，原有 PinPresentationCases.cs 有 4 条 CS8632 警告。Offline 默认用例、`--scroll-qr` 和 `--translation-ui --no-physical-input` 通过，覆盖插件安装和停用、图片发送确认、本地识别、工作台译文钉住和笔记重试，以及裁剪、标注、遮挡和 PNG 导出。
- macOS 26 的 Swift 测试共 126 项，跳过 2 项需显式启用的真实 Vision 测试，0 失败。Release 构建通过。本机命令行工具缺少 XCTest，另用独立断言程序通过 14 项贴图检查及本机 Release 构建。
- 本次未做真实键鼠、多屏、跨应用光标、正式分发包或在线服务验收。
