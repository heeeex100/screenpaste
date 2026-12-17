# D 启动页关闭选项审查

适用于使用 WPF 标准标题栏的主窗，以及从任务栏、托盘或重复启动恢复的路径。

- 在 `MainWindow.OnSourceInitialized` 安装 HWND 消息钩子。勾选后，标题栏关闭和 Alt+F4 产生的 `SC_CLOSE` 经 `WM_SYSCOMMAND` 将主窗设为最小化。托盘退出调用 `Window.Close()`，该方法经 `WM_CLOSE` 进入原有关闭清理。系统会话结束消息也可继续处理。 [WPF Window 源码](https://source.dot.net/PresentationFramework/System/Windows/Window.cs.html)
- 启动页底部由 `SizeToContent.Height` 随内容计算高度。核对贴图计数、截图状态与选项同时出现时的布局，并在任务栏恢复后检查窗口大小。重复启动应恢复当前页面及草稿，托盘打开主页应恢复启动页。
- 独立的 `minimize-on-close.txt` 缺失、损坏或无法读取时使用默认关闭行为。用同名目录阻止暂存文件替换，点击选项应恢复此前勾选状态并提示失败。移走同名目录并重试，确认本项错误消失，再重启验证选项延续，并比对自定义快捷键文件。首轮审查发现重试成功后错误仍显示。修订后源码复核通过，文件替换成功后按常量精确匹配清除本项错误，截图等其他状态继续显示。

源码审查已核对进入点与状态流转。`git diff --check -- src/Desktop/MainWindow.cs` 通过。任务栏外壳、系统注销、实际窗口尺寸和配置故障注入交由桌面验收。
