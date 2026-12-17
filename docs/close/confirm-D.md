# D 关闭确认窗独立审查

适用于 Capin 主窗从标题栏 ×、Alt+F4 和窗口系统菜单关闭进入确认的路径。

- `MainWindow.cs` 在主窗 HWND 钩子中消费 `WM_SYSCOMMAND / SC_CLOSE`，将模态窗口提交到 dispatcher，并用同一个标志覆盖等待和显示阶段。用连续关闭消息验证只出现一个确认窗，关闭确认窗后再次触发应打开一个新的确认窗。
- `CloseConfirmationWindow.cs` 以主窗为所有者，取消按钮取得默认焦点并使用 WPF 的取消命令。点击取消、按 Esc 或点击确认窗的 × 后主窗可继续使用。选择最小化时，在 `ShowDialog` 返回后才改变主窗状态。可先在翻译页输入草稿并创建一张贴图，再从任务栏恢复主窗核对状态和贴图。 [WPF 按钮源码](https://source.dot.net/PresentationFramework/System/Windows/Controls/Button.cs.html)
- 确认退出及托盘退出都走 `Window.Close()`，由原有 `OnClosed` 路径取消任务和清理贴图，Windows 会话结束消息继续进入 WPF。用保留上轮偏好文件的配置启动仍走三选确认，源码已移除该文件的读取入口。 [WPF 窗口源码](https://source.dot.net/PresentationFramework/System/Windows/Window.cs.html)

源码审查通过，`git diff --check` 通过。桌面焦点、任务栏外壳和 Windows 注销行为待独立桌面验收。
