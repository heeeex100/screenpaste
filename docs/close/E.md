# 主窗口关闭选项桌面验收

输入为最终 x64 便携包，启动页复选框 UIA ID 为 `MinimizeOnClose`。本机 Windows 11 build 26300，DPI 168（175%），3840 × 2160 单屏。先核对已有实例的启动路径及 UIA 顶层窗口；如有贴图或编辑窗口，保留该实例。测试前确认没有现存 Capin 实例及 `%LOCALAPPDATA%\DodoScreenTranslate\minimize-on-close.txt` 开关文件，测试结束后恢复无文件状态。

1. 通过 UIA TogglePattern 读取复选框状态。首次启动应为 Off。实点原生标题栏关闭按钮，检查进程退出码为 0。重启后实际点击复选框，确认 On。
2. 实点标题栏关闭按钮，检查原 HWND 同时满足 `IsIconic` 和 `IsWindowVisible`，进程仍在。再通过 Explorer 的 `Shell_TrayWnd` 查询「Capin - 1 个运行窗口」。实际左键点 Explorer 的任务栏项，原 HWND 应退出最小化，复选框应仍为 On。Explorer 中的可操作条目可以区别留在任务栏与仅留后台进程。
3. 打开任务栏「显示隐藏的图标」，实际右键点 Capin 通知图标，再实际点「退出」。检查进程退出码为 0，重启后复选框为 On。实际取消勾选后，点标题栏关闭并检查退出码，再重启检查状态为 Off。

部分受限 PowerShell 可以读到顶层窗体，却只能看到 Explorer 任务栏宿主窗格。用实际交互会话的 UIA 检查可见按钮边界，不凭托盘图标坐标猜测。将脚本线程设为逐显示器 DPI 感知，确保 UIA 的物理边界和鼠标坐标对应。

最终便携包通过上述各项。没有创建测试贴图、操作系统剪贴板或访问在线服务。以上结果覆盖本机 x64 和单屏，其他 Windows 版本、缩放、多屏与 ARM64 未验收。测试结果见 [Acceptance.md](../../tests/Acceptance.md#主窗口关闭选项验收)。
