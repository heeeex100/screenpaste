# 设置左侧导航

从 Windows 托盘冷启动，点「设置」。常规页预先显示，依次点击左侧四项。预期右侧只有对应页的设置，滚动时左导航仍在。重复打开托盘设置保留同一个窗口和当前页。切换页面会将右侧滚动位置重置到顶部；OCR 和翻译页重进时读取已保存的选项。

导航按钮自动化 ID 为 `GeneralSettingsNav`、`HotKeySettingsNav`、`RecognitionSettingsNav` 和 `TranslationSettingsNav`。表单可用 `CloseBehavior`、`ResetHotKeysButton`、`VisionLocalLanguage` 和 `TranslationProviderInput` 定位。OCR 和翻译表单在设置窗内保存后仍可继续操作。工作台和贴图的对话框入口沿用相同表单及原保存、关闭逻辑。

在快捷键页检查正常组合仅显示键帽，空键显示「未设置」。点击键帽，再按 Esc 恢复键帽并隐藏录制状态；点击其他页再返回也可复核。应用内冲突、系统冲突和录制提示仍显示在操作行。建议用短工作区滚动到末行，确认键帽与冲突详情可达。

桌面项目通过 .NET SDK 10.0.404 构建，零警告、零错误。最终便携包的交互和目视结果见独立验收记录。
