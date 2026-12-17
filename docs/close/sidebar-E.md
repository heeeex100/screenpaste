# 设置固定左导航栏验收

从 Windows 托盘打开最终 x64 便携包的设置。在同一个窗口切换常规、快捷键、OCR 语言和翻译设置，确认左栏底色连续、四个入口同宽、当前页清楚可辨。

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/TrayDesktopSmoke.ps1 -SettingsSidebar -SidebarEvidence "$PWD/obj/settings-sidebar.png"
```

这项定向测试在同一窗口选择四页并核对当前项的 UI Automation 状态。随后把窗口缩短至 310 DIP，令右侧翻译页可滚动。脚本向下滚动至保存按钮，核对四个导航项的物理矩形保持原位且等宽，再点「常规」。截图只取测试窗口，测试不点击保存或改变用户键位。环境、实测及未覆盖项见 [验收记录](../../tests/Acceptance.md#设置固定左导航栏验收)。

最终包在 Windows 11 build 26300、175% 单屏通过。脚本恢复初始尺寸，使用 `-LeaveSettingsOpen` 保留该实例。E 目视确认左栏连续、选中项占满栏内可用宽度、分隔清楚。[正常尺寸截图](../../obj/settings-sidebar.png)
