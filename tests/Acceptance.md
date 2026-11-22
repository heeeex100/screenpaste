# 第一轮验收｜固定图框选、确认、贴图与假译文

依据《Windows版设计与架构》第 2 节 M01、第 3 节「贴图」与第 4 节 PixelRect / ImageDocument 约定。以下六项用例在集成前编写，均已在本轮集成程序集上通过。

## 离线样例

几何样例使用一张 8×6 的不透明图，每个像素的 RGB 值为 (x, y, 0)，原点在左上。每次独立启动流程。桌面样例使用应用自带的固定外文图，选取两个肉眼可区分的区域 A、B；记录各自包含的文字、图案或标尺刻度。使用随应用提供的本地假服务，预期原文及译文从该固定样例的契约读取。

| 编号 | 路径 | 步骤 | 预期结果 |
| --- | --- | --- | --- |
| G01 | 可自动，裁剪 | 选择端点 (2,1)、(6,4)，以相反方向再做一次。 | 两次都得到宽 4、高 3 的图。遍历输出的 12 个像素，位置 (i,j) 的 RGB 等于 (i+2,j+1,0)。 |
| G02 | 可自动，边界 | 选 (7,5) 到 (8,6)，再新建会话原地点按 (3,2)。 | 第一幅正好有一个像素 (7,5,0)。第二次无有效面积，不能生成贴图或发起翻译。 |
| W01 | 可自动，替身计数 | 框 A、松开，重选 B、松开，再确认。记录假服务调用和输入快照。 | 确认前调用数为 0；确认后仅处理一次 B。完成时显示契约中的假译文。 |
| W02 | 可自动，快照 | 选 A 后直接钉住，释放原帧；新建会话选 B。 | A 的贴图像素在释放、重选前后相同。仅钉住时翻译调用数为 0。 |
| U01 | 需 Windows 桌面，确认与取消 | 从正常入口框 A、松开，再框 B；按 Enter。另开一轮，选 A 后点击确认。第三轮框选后按 Esc。 | 松开后选区仍可操作。两种确认均显示对应假译文。Esc 结束当前选区，未创建贴图，也未显示本次翻译结果。 |
| U02 | 需 Windows 桌面，直接钉住 | 框 A、松开，点击钉住。重开选区框 B 并确认显示假译文。 | 第一次操作产生独立贴图，其图案及四边对应 A。第二次操作后旧贴图仍显示 A；结果区域能读到完整的固定假译文。 |

## 复测记录

2026-11-20，Windows 11 build 26300，窗口 DPI 168（175%）。执行对象为 .NET SDK 10.0.404 构建的 Debug 产物，离线回归直接运行 Offline.dll，桌面测试启动 Dodo.Desktop.exe。Desktop DLL 的 SHA-256 为 `278F70DDBA59EA298EB8263C5D315241EDA21698BF5EF7205725E507D9940F8F`。

| 层级 | 编号 | 实测 |
| --- | --- | --- |
| 像素 | G01、G02 | 双向拖框的全部 12 个像素匹配。右下角单像素匹配，零面积框选拒绝提交，翻译调用为零。 |
| 工作流 | W01、W02 | 重选后确认只提交 B 一次；钉住 A 未调用翻译。逐行验证 A 裁剪的 610×125 像素，更换选区及清空状态后，快照仍可独立读取得到原文及正确假译文。另通过文字边界含/不含及双行顺序检查。 |
| 真实桌面自动化 | U01 | 正向拖框后重选、Enter 和确认按钮分别读回期望的 B、A 译文。Esc 清空当前选择，确认按钮禁用。 |
| 真实桌面自动化 | U02 | 通过按钮创建独立贴图，主窗随后确认 B，仍能从原贴图返回 A 的译文。关闭贴图成功。 |
| 真实桌面自动化及窗口截图 | 确认后再钉住 | 框选 B 后点击确认，主窗返回「请保存更改。」。保持选区点击钉住，再点击「翻译贴图」，独立贴图返回同一译文。截图中可见整行英文及完整译文。关闭贴图和本轮测试实例。[确认后钉住的 B](evidence/confirmed-pin-b.png) |
| 窗口取证目视复核 | U01、U02 | 主窗 B 选框包含完整英文卡片，状态栏显示 610×125 像素，右侧译文完整。独立 A 贴图保留书本图标和整行英文，下方可见 A 译文。[主窗 A](evidence/main-a.png) · [主窗 B](evidence/main-b.png) · [原贴图 A](evidence/pin-a.png) |

最终取证命令为 `powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1 -EvidenceDirectory tests/evidence`。本轮验证覆盖固定样图、175% 窗口缩放与离线假服务。

### 重跑

在仓库根目录运行以下命令。桌面脚本会启动本次构建的新窗口并使用鼠标、键盘和 UI Automation。运行时保持 Windows 桌面已解锁，并让脚本独占输入直至结束。脚本退出时关闭自己启动的进程。若 SDK 装在自定义目录，请用其中的 dotnet.exe 执行前两行，并将 DOTNET_ROOT 指向该目录后再启动桌面脚本。

```powershell
dotnet run --project tests/Offline.csproj
dotnet build src/Desktop/Desktop.csproj
powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1
```

内置样图为 720×420。A 卡从 (55,71) 拖到 (665,196)，预期「请阅读说明。」；B 卡从 (55,225) 拖到 (665,350)，预期「请保存更改。」。桌面脚本另在主窗显示 B 译文后触发旧贴图翻译，检查贴图仍返回 A 译文。人工目视时另检查边缘、清晰度和文字遮挡。

## 2026-11-21 贴图复验

集成前预期如下。桌面测试启动独立进程，以其 PID 定位主窗和贴图，截图只取该进程的窗口，结束后关闭该实例。

| 用例 | 操作与预期 |
| --- | --- |
| P01 | 框住完整 A 卡后直接钉住。主窗改选 B 并确认，显示「请保存更改。」；原贴图仍显示 A，翻译贴图得到「请阅读说明。」。 |
| P02 | 框住完整 B 卡后先确认，再钉住并翻译贴图。主窗和贴图均显示「请保存更改。」。取新版贴图截图检查 B 卡四边、整行英文与译文的可读性，以及实际操作入口。 |
| P03 | 松开框选、重选、按 Enter、点击确认和按 Esc 均保留第一轮行为。关闭测试贴图后，本次测试主窗可继续工作。 |
| P04 | 检查贴图截图和窗口样式。图片占主体，四周边框紧凑，系统标题栏隐藏，显示操作入口时仍能读出整行英文。 |
| P05 | 在贴图图片上拖动一段已知距离。窗口位置随鼠标变化，图文和原选区保持不变。使用本版标示的键盘快捷操作翻译、关闭测试贴图。 |

### 实测结果

Windows 11 x64 build 26300，175% 缩放。新版 Debug EXE 和解压后的自包含 x64 发布 EXE 分别在新进程内通过 P01–P05。发布版的 EXE SHA-256 为 `4AF0D9166C81234952F643FBDC6DB016AD478EEE684BBF1317A89BDC056003DE`。本机未执行 ARM64 程序。

- P01–P03 通过。主窗 B 与原贴图 A 分别返回预期译文。同一 B 选区先确认再钉住，贴图也能独立产生「请保存更改。」。松开重选、Enter、Esc 和按钮确认均通过。[主窗 B](evidence/compact-pin/main-b.png) · [原贴图 A](evidence/compact-pin/pin-a.png)
- P04 通过。发布版截图目视可见图片四边、完整的英文句子与图标。无系统标题栏，底部工具条保留拖动手柄、翻译和关闭按钮。译文出现后在工具条下方占单独一行。[钉住后](evidence/compact-pin/pin-before-translation.png) · [翻译后](evidence/compact-pin/confirmed-pin-b.png)
- P05 通过。在图片和手柄上分别向左拖动 64 个物理像素，两次窗口位移均在 3 像素容差内。连续按三次 Tab 检查焦点依次循环经过翻译、关闭按钮。聚焦翻译时按 Enter 得到 B 译文，Esc 关闭独立贴图。

从已解压的 x64 目录复跑时，使用 `powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1 -Executable '<解压目录>/Dodo.Desktop.exe' -EvidenceDirectory tests/evidence/compact-pin`。无标题栏窗口不提供原测试脚本依赖的 UI Automation Transform.Move，脚本已改为按测试窗口句柄移动以避开主窗。拖拽验收单独使用真实鼠标输入。

## 真实桌面捕获验收

| 编号 | 输入和操作 | 集成前预期 |
| --- | --- | --- |
| R01 | 左屏原点 (-64,-7)，右屏原点 (0,-7)，两屏各 64×40，背景像素编码本地 x、y 和屏号。裁剪 (-13,-4) 起的 30×23 区域。 | 输出精确为 30×23。前 13 列来自左屏，后 17 列来自右屏。按原屏位置逐个对比全部 690 个像素和四个通道。 |
| R02 | 在真实 Windows 桌面显示一个只含四色图案的受控窗口，从主窗发起真实截图。在冻结画面内框住四色交点周围的矩形并钉住。 | 贴图保留四种颜色和交点，相对位置与靶窗一致。只在颜色核对后保存测试贴图窗口局部证据。 |
| R03 | 关闭该测试贴图，再次从同一主窗发起真实截图，框住靶窗一部分后按 Esc。 | 遮罩关闭，主窗重新可操作，没有新贴图。测试结束仅关闭新启动的测试进程及靶窗。 |

### 集成实测

2026-11-21，Windows 11 build 26300，屏幕缩放 175%。Debug 版 Dodo.Desktop.dll 的 SHA-256 为 `F7E3EA10A976DB01B0AC9B39E5B511B2B517E8047FF4212BF13DE81E60092D75`。

| 编号 | 结果 |
| --- | --- |
| R01 | 通过。两块合成屏幕接缝的 690 个像素及 alpha 通道全部匹配。物理双屏混合 DPI 仍待实机验证。 |
| R02 | 通过。在真实桌面打开四色靶窗，从主窗发起截图。遮罩出现后隐藏靶窗，圈定 160×120 物理像素，点击钉住。贴图区域在 175% 窗口缩放下渲染为 280×210。检查四周边缘及色块交界插值带以外的 53,531 个像素，RGB 每通道误差均在 2 以内。目视确认交点、颜色方向及选区完整。[仅含靶窗选区的实测图](evidence/desktop-capture/captured-target.png) |
| R03 | 通过。重新截图并框选后按 Esc，全部遮罩关闭，恢复的主窗可再次截图，未创建贴图。 |
| 原流程 | G01、G02、W01、W02、样图行边界与顺序检查通过。桌面 U01、U02、贴图图片及手柄拖移、键盘确认后钉住并翻译 B 均通过。 |

**x64 发行版独立复测。** 从桌面项目的 `dist/Screenpaste-win-x64/Dodo.Desktop.exe` 新开测试实例。R02 再次匹配 280×210 贴图内的 53,531 个颜色采样，R03 取消后恢复主窗，未创建贴图。已核实测试目录中的 Dodo.Desktop.dll 与工作区发行 ZIP 内同名文件的 SHA-256 均为 `4C4054E6786EBB3CD2A3E6656E621578173382900E72DEA304AFABC4F1DE3BBB`。对应 x64 ZIP 的 SHA-256 为 `F66FA4887A7516137E1A539DA83017711ABED884F54EB870D54E8C931D875C76`。[发行版四色选区](evidence/desktop-capture/release-x64/captured-target.png)

已分别核对桌面项目与工作区的同架构 ZIP 完整文件哈希。x64 和 ARM64 两组均一致，ARM64 ZIP 的 SHA-256 为 `58A1BE0F838C33DFFCFAA490B4ED64C108DD29BFA6FBFB38D253F161179199F7`。ARM64 实机运行仍待验证。

从仓库根目录复跑：

```powershell
dotnet run --project tests/Offline.csproj
powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1 -RealCapture -EvidenceDirectory tests/evidence/desktop-capture
powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1
```

## 本地 OCR 验收

| 编号 | 输入与操作 | 集成前预期 |
| --- | --- | --- |
| O01 | 真实桌面显示白底黑字的两行英文靶窗，分别为 `Read this page`、`Save your work`。截取、钉住，再点击「识别文字」。 | 本机识别两行并按原顺序显示，自动复制的原文与显示原文一致。替换剪贴板为测试标记后点击「复制原文」，得到相同原文。 |
| O02 | 换纯白靶窗，确认剪贴板含测试标记后截图、钉住并识别。 | 显示空结果提示，支持重试。无可复制的原文，测试标记仍在剪贴板。 |
| O03 | 重跑真实四色捕获、取消、固定样图、贴图键鼠操作与离线像素夹具。 | 第一轮样图翻译、真实桌面贴图和接缝像素检查均通过。 |

2026-11-21，在 Windows 11 x64 build 26300、175% 缩放下运行解压的 x64 便携版。Dodo.Desktop.dll 的 SHA-256 为 `969A56173FB7F49E6C7DEE871830F8391DAB3313ECC553C5EBDCBA0FC138E9F0`。微软将 Windows.Media.Ocr 的桌面应用支持范围列为具有包身份的应用。本次结果来自这台机器上运行的 ZIP 解压版。[Microsoft Learn](https://learn.microsoft.com/en-us/uwp/api/windows.media.ocr?view=winrt-26100)

| 编号 | 实测 |
| --- | --- |
| O01 | 部分通过。26 像素 Segoe UI 粗体靶窗的两行结果为 `Read this page` 和 `Save your worl(`，保留行序。末尾的 `k` 被转录为 `l(`，逐字准确性检查失败。自动复制及点击按钮手动复制的内容均与贴图原文字段逐字一致。 |
| O02 | 通过。纯白靶窗显示「未识别到文字。」，原文字段为空，重试可用，原有测试标记保持不变。 |
| O03 | 通过。对本次 x64 发行 EXE 的真实桌面回归验证 53,531 个像素及 Esc 返回。样图 A/B、贴图拖动和键盘操作通过。配套离线测试通过 G01、G02、W01、W02、样图行边界及 R01 跨屏接缝全部 690 像素。 |

**测试期间的剪贴板事件。** 改用 32 像素 Arial 复跑时，旧脚本遇到剪贴板占用，未能将内存备份写回，进程随后退出。只读核查确认当时的剪贴板保留了人工靶窗识别文本，Windows 剪贴板历史已关闭，原有内容未能恢复。此轮未完成全部断言。

**复跑条件。** 在单独的 Windows 测试账户中使用空剪贴板运行 `powershell -NoProfile -ExecutionPolicy Bypass -File tests/DesktopSmoke.ps1 -Executable '<发行目录>/Dodo.Desktop.exe' -Ocr`。新脚本在剪贴板非空时直接退出。在本机已验证该保护路径在首次写入前退出。新脚本使用 32 像素 Arial 靶窗，空剪贴板环境下的完整复跑仍待执行。

## 编辑 OCR 原文与翻译

| 编号 | 集成前输入与操作 | 预期 |
| --- | --- | --- |
| T01 | 将含双引号、换行及中文的编辑稿传给 OpenAI 与 DeepSeek 适配器，用本地 HTTP 替身读出请求。 | 各自官方端点、模型、认证与目标语言正确，JSON 中的用户消息逐字等于提交稿，正常响应产出译文。 |
| T02 | 本地替身分别返回 401、429、无效 JSON、超时；在请求已开始后取消。 | 出错可区分，异常消息不泄露远端正文、输入或密钥。取消能终止在途请求。 |
| T03 | 独立 WPF 进程注入假 OCR、假翻译、内存设置和内存剪贴板。识别后修改原文再点击翻译，随后复制译文。 | 请求只包含修改稿，显示译文与复制值一致，原文保留。 |
| T04 | 发送慢请求，编辑后提交新稿，先返回新译文，再让忽略取消的旧任务返回。 | 当前 UI 及内存剪贴板保持新稿对应的状态。 |
| T05 | 注入无密钥配置，再模拟请求错误和成功重试。 | 缺少密钥时有可理解的操作提示，失败不清空原文，重试使用当前编辑稿并能成功。 |

以上验证均在本地完成，HTTP 替身截获全部请求，测试只使用编造的密钥。系统剪贴板和真实凭据不参与本轮验收。

### 2026-11-22 独立复测

SDK 10.0.404 从当前源码构建测试项目及全部项目依赖，0 警告、0 错误。实测 Debug 版 Dodo.Desktop.dll 的 SHA-256 为 `D55E0B1449881FCA5DC9FFFC3A6D95E0FA792AF75C40D3807006DFF9DA8943E8`。

| 编号 | 结果 |
| --- | --- |
| T01 | 两家适配器均通过。内存 HTTP 处理器核对端点、Bearer、模型、目标语言与编辑稿的首尾空格、引号和换行，响应译文解析正确。 |
| T02 | 401、429、畸形 JSON、空译文、在途取消和超时均得到预期错误类型或提示。受测 HTTP 错误未回显模拟密钥、原文或远端正文。 |
| T03 | 假 OCR 完成时提示「已复制原文。」；仅保留空格时提示「原文为空。」并禁用复制；输入修改稿后显示「原文已编辑。」且没有复制；点击复制后才写入修改稿并重新提示「已复制原文。」。按钮和实际 Ctrl+Enter 输入均提交当前编辑稿，复制译文内容匹配。 |
| T04 | 修改后旧请求收到取消信号。新译文先到并显示，旧请求忽略取消、随后完成，界面与内存剪贴板仍保持新状态。 |
| T05 | 缺密钥提示后可进入真实 WPF 设置窗，使用虚构密钥和内存设置保存 DeepSeek 配置。模拟服务错误后原文仍在，重试提交同一修改稿并显示成功译文。 |

原有 G01、G02、W01、W02、样图文字边界及行序、R01 跨屏接缝全部通过。本轮不包含真实服务端鉴权或计费请求。

```powershell
dotnet run --project tests/Offline.csproj
dotnet run --project tests/Offline.csproj -- --translation-ui
```

## 工作台、识图与标注

| 编号 | 集成验收预期 |
| --- | --- |
| F01 | 工作台提交修改稿。笔记未完成或失败时，译文仍可阅读和钉住。重试笔记只调用笔记服务。旧笔记、旧译文忽略取消后返回也不能覆盖新任务。 |
| F02 | 取含已知像素的标注合成图。视觉识图替身收到配置的端点、视觉模型及保持分行的转录指令，解码随请求发送的 PNG 后全部像素与导出图一致。遮挡块不透明且区域之外不受影响；撤销、重做分别恢复底图和合成图。 |
| F03 | 独立笔记请求包含原文、译文，正确解析句意、表达、词汇；缺少字段时显示可恢复的错误。 |
| F04 | 初始进入工作台，原固定样图在 DemoTab 可用。受控靶窗截图、取消及旧贴图流程回归。热键冲突和本地 OCR 语言包按实际测试设备记录。 |

### 本轮实测

Windows 11 x64 build 26300，窗口缩放 175%。.NET 10.0.404 构建 0 警告、0 错误。

| 编号 | 结果及覆盖范围 |
| --- | --- |
| F01 | 通过。实际 WPF 工作台提交编辑稿。笔记延迟时可钉住译文；笔记报错后单独重试，翻译请求数仍为 1。新稿完成后让旧翻译和旧笔记返回，当前原文、译文与笔记未被覆盖。 |
| F02 | 通过。矩形、箭头、画笔、文字、马赛克均改变合成图，撤销逐像素恢复底图。遮挡后遍历 48×36 全部 1,728 像素，选定矩形内为不透明黑色，其余像素保持不变。重做后使用产品导出编码器写入内存 PNG，解码结果与本地识别输入、模型请求携带的 PNG 逐像素相同。本地模式的模型请求及密钥读取次数均为 0。切换模型后仅用注入的假密钥，模型、端点、分行转录与返回内容均符合预期。 |
| F03 | 通过。使用 HTTP 替身验证输入原文及译文，成功解析三项笔记，缺少字段时拒绝结果。 |
| F04 | 独立 Debug 进程中，通过 DemoTab 完成固定样图框选及贴图交互；真实桌面截图/钉住验证 53,531 个色块像素，Esc 正常返回。原 G01/G02、W01/W02、R01、T01–T05 全部通过。 |

**最终 x64 发行回归（2026-11-22）。** 从 `obj/final-x64/Dodo.Desktop.exe` 独立启动两次。常规路径验证默认工作台、切换样图、框选、确认/取消、钉住、拖动及键盘。真实桌面路径再次匹配全部 53,531 个采样像素，Esc 正常返回。另将最终四个产品程序集装入独立测试宿主，运行 `Offline.dll` 和 `Offline.dll --translation-ui`，G01/G02、W01/W02、R01、T01–T05、F01–F03 全部通过。检查发行 ZIP 内 EXE 和四个产品 DLL 的 SHA-256，均与本次测试文件一致。

| 最终文件 | SHA-256 |
| --- | --- |
| Screenpaste-win-x64.zip | `BE638AA0FA042648A999CF6FADA15415136BE79C52EC48ECD1C60E3E811F807A` |
| Dodo.Desktop.exe | `4AF0D9166C81234952F643FBDC6DB016AD478EEE684BBF1317A89BDC056003DE` |
| Dodo.Desktop.dll | `9FF4DCFB63E4179F9368480DFA6DD804076BDB897B04515311C7A9C2FDB481D0` |

**平台组实测。** A 转交的 B 组结果显示，F19–F22 测试组合覆盖注册、冲突后保留旧绑定、模拟保存失败回滚和退出释放。设备已安装中英文 OCR，英文样例在手选和自动模式均逐字匹配，缺少日文、韩文包时均显示相应提示。以上为平台组记录。

**服务与桌面组复核。** D 组通过假服务验证 401 脱敏及 EventSource 的同操作编号关联，日志文件物理轮换、凭据持久化及真实服务暂未实测。C 组的独立样例精确遮挡 90 像素并验证 PNG 全字节对应。另在已显示的红色贴图和绿色底窗间观察到 40% 透明度混色；启用穿透后 Windows 命中底窗，调用托盘所用恢复方法后重新命中贴图，透明度保留，隐藏贴图也能找回。这项记录涵盖恢复方法，未直接操作系统通知区菜单。

**待实机验证的发行条件。** 物理双屏混合 DPI、ARM64 设备、四语各 20 张及困难样张、长图 OCR、真实服务鉴权/用量、完整桌面剪贴板竞争、签名安装与升级、50 次性能统计和资源稳定性循环仍需单独验证。F02 验证实际合成及 PNG 编码器，未操作系统文件保存对话框。真实桌面截图只使用自建靶窗，本轮未向系统剪贴板写入内容，也未读写用户凭据。

运行 `dotnet run --project tests/Offline.csproj` 与 `dotnet run --project tests/Offline.csproj -- --translation-ui` 可复跑离线与注入测试。两个独立桌面流程分别使用 `tests/DesktopSmoke.ps1` 和 `tests/DesktopSmoke.ps1 -RealCapture`，可附 `-Executable` 指定发行 EXE。

### 固定 Mac 基线的行为映射

已核对设计文档指定提交 `090de3227ba5f600f70d9349240a5570b5ee4644` 的 9 份 Swift 测试源码，共 63 个 test 函数。本表按行为映射到 Windows 已运行的用例；Swift 测试本身未在本机执行。

| 上游测试组 | Windows 证据 | 差距与平台差异 |
| --- | --- | --- |
| [ScreenshotGeometry](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/ScreenshotGeometryTests.swift) | G01/G02、R01 验证反向拖框、零面积、负坐标接缝；R02 验证 175% 缩放。 | Mac 用 Retina 坐标并反转纵轴，拒绝单像素；Windows 用物理像素并允许 1×1。分数边界、完全越界与物理混合 DPI 尚未逐例对齐。 |
| [ImageInput](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/ImageInputTests.swift) | O01/O02 验证真实图和空图；T05 验证缺 Key 保留原文。 | PNG/TIFF 混合剪贴板、图文优先、纯文本跳过 OCR、空剪贴板零请求及迟到 OCR 的完整序列未逐例复测。 |
| [OCRTextFormatter](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/OCRTextFormatterTests.swift) | O01 检查两行顺序；F02 检查模型转录保留换行。 | 水平/错列双栏、分栏标题、段间距与同一行碎片拼接尚无 Windows 等价实测。 |
| [TranslationRequest](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/TranslationRequestTests.swift) | T01、T03–T05、F01 验证编辑稿、重试及迟到成功。 | 开始新截图时旧请求迟到失败、缺模型零网络调用的专项测试尚缺。 |
| [LearningNoteTask](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/LearningNoteTaskTests.swift) | F01 验证旧笔记忽略取消后迟到成功、当前笔记失败、独立重试和输入绑定。 | 迟到失败与新任务加载状态同时出现的次序未单独复现。 |
| [LearningNoteParser](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/LearningNoteParserTests.swift) | F03 验证三字段与 Unicode 值；缺字段触发可重试错误。 | Mac 可接受 Markdown 围栏、JSON 前后说明及缺字段补空；当前 Windows 采用严格 JSON，行为有差异。 |
| [VisionModel](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/VisionModelTests.swift) | F02 验证本地/模型路由、独立模型与地址、图像消息和分行返回。 | 视觉模型专属的无效地址、超大图片、缺 Key/模型、错误响应还未逐项复测。 |
| [HotKeyRegistry](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/HotKeyRegistryTests.swift) | B 组实测 Win32 占用冲突、保存失败回滚和释放。 | 启动时单一快捷键注册失败、编辑设置期间的状态和恢复本身失败尚未逐例对齐。 |
| [ShortcutFormatter](https://github.com/heeeex100/mac-screen-translator/blob/090de3227ba5f600f70d9349240a5570b5ee4644/Tests/MacScreenTranslatorTests/ShortcutFormatterTests.swift) | Windows 使用 Ctrl/Shift/Alt/Win 组合，B 组运行注册测试。 | 上游采用 macOS 修饰键符号；Windows 的显示顺序、裸数字和未知按键回退尚无专项测试。 |
## 统一界面设计验收

使用应用随附样图、离线翻译和受控四色靶窗。操作设置窗口时用 Esc 或取消退出，保留本机配置。

| 编号 | 入口与步骤 | 预期 |
|---|---|---|
| UI01 | 启动主窗，检查翻译工作台、样例演示与窄窗口。 | 标题、正文、提示和操作优先级一眼可辨。主操作突出，次要操作对齐。窗口缩窄后按钮可以换行，仍可通过滚动找到操作。 |
| UI02 | 打开实际截图遮罩，拖出选区，查看工具栏，依次查看放大镜、工具选中态和输出区。取消后重新截图，并通过工具栏钉住。 | 工具栏按用途分组，尺寸和提示可读。贴图保留截图内容，边框与操作区风格与工具栏一致。受控图像的裁剪像素与原有用例一致。 |
| UI03 | 从工作台分别打开翻译、图片识别和快捷键设置，再取消。 | 三处沿用主窗的标题、说明、表单标签、输入框和主次按钮。取消后焦点返回原流程，保存入口与现有设置行为一致。 |
| UI04 | 用 Tab / Shift+Tab 遍历主窗和设置窗口，按 Enter 或空格操作可执行的普通按钮，按 Esc 退出截图。 | 焦点有清晰可见的轮廓，禁用控件与普通控件可区分。屏幕阅读工具可收到现有可访问名称和自动化 ID。 |
| UI05 | 在 100% 和高 DPI 环境分别复核；检查系统浅色、深色与高对比度显示。 | 标签、边框与焦点可区分，按钮没有字形裁切；图片像素及鼠标选区不受界面配色影响。分别记录实际验证的缩放和配色。 |

### 独立复测

在 Windows 11 build 26300、200% 缩放和系统深色下，启动最终自包含 x64 候选包里的 `Dodo.Desktop.exe`。

- UI01 通过。目视确认宽窗原文／译文并列，590 DIP 宽时改为上下排列。实测窄窗下框选翻译、截取桌面和图片识别设置仍可操作。
- UI02 通过。目视确认工具栏将标注与输出分为上下两组，区分选中工具、主操作与禁用重做。贴图图像与控制条分开，关闭键可见。四色靶图在 320 × 240 贴图中匹配 70,761 个目标像素，第二次框选可按 Esc 取消。样图贴图仍可从图像或控制条拖动，且能独立显示对应译文。
- UI03 通过。逐一打开翻译、图片识别和全局快捷键设置，三张实测窗体沿用工作台色板、标题、间距和主次按钮。三处按 Esc 均返回工作台。
- UI04 通过。Tab 实测移到主窗翻译设置，截图可见明亮的轮廓。样图贴图通过 Tab、Enter、Esc 流程。工具栏禁用按钮可见且与启用项有区别。
- UI05 部分通过。本轮实际覆盖 200% 与深色。100% 实机、浅色、高对比度、实体混合 DPI 多屏与屏幕阅读器全量操作仍待验证。

复跑使用 `tests/DesktopSmoke.ps1 -Design`、`tests/DesktopSmoke.ps1 -Design -RealCapture` 和 `tests/DesktopSmoke.ps1`，用 `-Executable` 指向便携版。桌面四色靶窗用 Windows PowerShell 运行，工作台和设置回归使用 PowerShell 7。测试使用受控图与离线样例，未写入系统剪贴板或保存设置。
