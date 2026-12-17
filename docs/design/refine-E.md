# 紧凑设置与托盘验收经验

用最终便携 EXE，确认桌面没有打开用户贴图，再运行以下检查。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/TrayDesktopSmoke.ps1 -SettingsSidebar -RefinedLayout -SidebarEvidence "$PWD/obj/settings-refined.png"
powershell -NoProfile -ExecutionPolicy Bypass -File tests/TrayDesktopSmoke.ps1 -PinCloseMenu
powershell -NoProfile -ExecutionPolicy Bypass -File tests/TrayDesktopSmoke.ps1 -MergedSettings
```

第一条用窗口的物理矩形和 DPI 换算高度，检查五个键帽的宽度与右边界。分别采集常规和快捷键窗口截图。缩到 310 DIP 后独立滚动右侧翻译表单，确认左侧四项的物理矩形不动。检查托盘相邻项间距和快捷键可读性，再进入框选核对新的提示和 Esc 取消。

托盘菜单截图通过 PrintWindow 只取 Capin 所有的原生弹窗。直接复制桌面画面时，外壳工具提示可能压在菜单文字上。主菜单检查无贴图时的禁用项，钉图后悬停打开子菜单并实点关闭。WinForms 快捷提示的视觉显示与 UI Automation 名称分开，可使用 `Offline.dll --hotkey-notice <独立设置文件>` 检查真实注册，以及清除或被占用时提示是否刷新。

第二条在两张受控贴图上分别打开图面右键和底栏省略号。对照原有操作、菜单首末项、关闭行为与保留贴图的像素。

第三条复核快捷键保存、清除和重置。存在用户快捷键配置或非空的提示标记时，脚本会先停止并保留原配置。

[最终 EXE 验收](../../tests/Acceptance.md#设置与托盘紧凑布局验收)
