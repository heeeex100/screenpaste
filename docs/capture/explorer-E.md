# 资源管理器区域框选验收经验

在解锁的 Windows 交互桌面进行真实资源管理器测试。脚本仅打开自己的空测试目录窗口，保留其他资源管理器窗口和 Capin 工作。验收不改快捷键或剪贴板。若已修改默认快捷键，需按实际配置调整脚本。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/ExplorerRegionSmoke.ps1 -InspectOnly
powershell -NoProfile -ExecutionPolicy Bypass -File tests/ExplorerRegionSmoke.ps1 -ExpectPrecise -StartApp
```

在 Windows 11 build 26300、175% 缩放单屏上，资源管理器顶层为 `CabinetWClass`，导航树为 `ProperTreeHost` / `SysTreeView32` Pane。左栏在较早便携版已经精确命中 269 × 606。命令栏和地址栏中直接对屏幕点调用 UI Automation 时，只返回共同的原生 `Microsoft.UI.Content.DesktopChildSiteBridge`。对应位置在较早便携版均回退整窗。

继续查询同一原生桥下的 Control View 后代，可以定位 `FileExplorerCommandBar` 和 `FileExplorerSecondaryCommandBar`。两组都是无原生 HWND 的 `ApplicationBar`，不能仅用控件类型 ToolBar 查找。测试窗口的主组为 1090 × 78，次组为 200 × 78，两者横向相隔 116 像素。上方地址栏 `PART_AutoSuggestBox` 包含 `PART_BreadcrumbBar`，与右侧 `FileExplorerSearchBox` 及左侧 `NavigationCommands` 分开。

逐区检查冻结遮罩中的对照点和选框尺寸。命令栏、导航栏和手动裁切比较全部 RGB 像素，整窗回退还用可见边界与内容样点核对。窗口标题栏或边缘可能因焦点切换重绘，不能仅用整窗截图的像素变化判断是否命中选区。测试图像只在内存使用。

[资源管理器验收结果](../../tests/Acceptance.md#资源管理器内部区域实际验收)
