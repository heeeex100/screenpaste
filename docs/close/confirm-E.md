# 主窗口关闭确认桌面验收

最终便携包 `dist/Screenpaste-win-x64/Capin.exe` 在 Windows 11 build 26300、175% 缩放、3840 × 2160 单屏完成测试。测试时确认无其他 Capin 实例，先清空测试用旧开关，再暂写历史值 True 验证行为。测试结束恢复 `%LOCALAPPDATA%\DodoScreenTranslate\minimize-on-close.txt` 初态。

1. 从启动页实点标题栏 ×，用 UI Automation 确认「关闭 Capin」提供三项操作。分别实点「取消」、按 Esc、实点确认窗 ×，每次读取原主窗 HWND、前台窗口和确认窗消失状态。
2. 在主窗实际按 Alt+F4，实点「最小化到任务栏」。用原 HWND 的 `IsIconic`、`IsWindowVisible` 和 Explorer 的任务栏按钮共同核对。实点任务栏条目恢复同一 HWND。
3. 分别从确认窗和通知区域的「退出」真实点击，读取进程退出码 0。用旧 True 文件重启后复验确认窗出现、旧复选框消失、历史文件字节保持。

WPF 有所有者的模态窗在此环境的 UIA 树可位于主窗口之下。候选测试首先只从桌面直接子元素查找，虽已弹窗却误报超时。按进程限制范围，在后代查找确认窗，优先匹配 ID `CloseConfirmationWindow` 并兼容宿主以「关闭 Capin」作为标题呈现的情况。按钮使用 `CloseMinimizeToTaskbar`、`CloseExit`、`CloseCancel`，同时断言中文名称，再实点控件的屏幕边界。

最终包复测的各项均通过。此用例覆盖关闭交互，无测试贴图或系统剪贴板写入。其他 Windows 版本、缩放、多屏和 ARM64 未实测。见 [完整验收记录](../../tests/Acceptance.md#主窗口关闭确认验收)。
