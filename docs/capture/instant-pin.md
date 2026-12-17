# 截图即钉住

托盘「截图」和 Ctrl+Shift+X 共用框选流程，松手或点选自动框立即钉住。Ctrl+Shift+W 以鼠标所在窗口为目标。普通截图完成后激活新贴图，不主动写入剪贴板。Ctrl+C 优先复制当前图面文字选区，没选字时提供原图的 PNG 和位图，不截取贴图边框；文本编辑框沿用系统复制。Esc 清选后可再按 Ctrl+C 复制整图。Ctrl+S 或贴图菜单可保存 PNG。要先标注，在框选界面按 F2 再拖动。旧截图与框选快捷键若均已配置，保留备用键。

## 如何复查

Shell 启动的测试窗口本身可能拿不到前台。用受控窗口模拟框选前台，然后显示新贴图，直到第一次 Ctrl+C 都不点击贴图。使用 Offline.dll --pin-text --move-grip --bottom-drag 比较原始像素和文字，并验证编辑框。最终 EXE 另用 TrayDesktopSmoke.ps1 的 -PinCloseMenu、-AutoWindow 和 -SettingsSidebar -RefinedLayout 验证真实入口。测试回调验证复制的内容，不能代替实际目标应用粘贴。

托盘只保留「截图」作为框选入口。移除「识别」「翻译」后，通过 --hotkey-notice 以截图快捷键验证托盘提示更新；-SettingsSidebar -RefinedLayout 还应断言两个旧入口均不存在，分隔线、关闭贴图和设置正常。OCR 随贴图自动运行，不依赖托盘命令。
