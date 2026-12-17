# 窗口内部自动框选验收经验

在解锁的 Windows 交互桌面上运行以下命令。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/TrayDesktopSmoke.ps1 -WindowRegions
```

测试使用独立 WPF 工具栏、树形侧栏和带英文文字的普通区域。先确认 UI Automation 真实报告 ToolBar 和 Tree，再在各自的子控件位置悬停。自动框选按区域亮起，对照样点所在的其他区域继续变暗。单击后先检查贴图显示尺寸，再用原屏幕图和贴图的全部 RGB 像素逐点比对。鼠标从工具栏起拖过阈值时也做像素比对。

部分 WinForms ToolStrip 在本机经 MSAA 桥接没有按预期暴露命名对象。用明确提供 UI Automation 的 WPF 测试窗可把夹具问题与 Capin 识别失败分开。若屏幕中心存在其他顶层窗口，优先用无遮挡的可控区域。

原版 EXE 的文字测试只移动鼠标到 OCR 识别结果上，观察 I 形指针及底栏状态，保持系统剪贴板不变。复制行为用最终包的 Capin、Core、Windows 和 Providers 四个程序集加载到独立 Offline 夹具，执行 `Offline.dll --pin-text`。该夹具使用合成键鼠和内存剪贴板。

[最终包验收](../../tests/Acceptance.md#窗口内部自动框选验收)
