# 控件级框选与贴图边缘

从托盘进入截图，指向工具栏按钮、卡片和表格第一格。保留外层候选并向下查找 UI Automation 控件，优先按钮和支持 GridItem 的单元格。单元格本身可能已经带有文字名称，取父节点会把 88 × 52 的目标误报为 182 × 52 的行。工具栏空白仍应选中整栏。

没有语义区域时，VisualRegion.FindCard(frame, window, x, y) 只在光标所在屏幕和目标窗口的交集中寻找连续四边。使用冻结的 BGRA 原图，避免遮罩和 DPI 影响。没有闭合边界的自绘表格可能回退到整窗。不要把 OCR 字框当作单元格。

用 tests/TrayDesktopSmoke.ps1 -WindowRegions -SkipDefaultHotkeys 比对原图与贴图像素。用 --pin-text --move-grip --bottom-drag 验证拖动。设置 SCREENPASTE_PIN_EDGE_EVIDENCE 后运行 --pin-first-fixture --square-controls 查看亮暗底。外沿只在拖动留白中绘制，系统高对比度下保留实线。

## 2026-12-13 无底栏贴图 · 单屏 175%

取消常驻底栏和最小工具栏宽度。右键图面或边缘操作，穿透时可用边缘菜单或托盘恢复。测试菜单重新打开前等待弹层释放焦点。
