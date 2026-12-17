# Capin for macOS

原多多翻译已并入 [ScreenPaste](../README.md)。Mac 客户端保留 SwiftUI、AppKit 和 Apple Vision。应用显示名为 Capin，Swift 包及可执行文件仍使用 MacScreenTranslator。Bundle ID、钥匙串服务名和原快捷键的存储键保持不变。

## 快速使用

- 按 `⌃⇧X` 冻结鼠标所在屏幕。拖出一块区域，松手即可钉住。右键选择「本地识别与翻译」，先在本机识别，可修改原文后再翻译。贴图不自动写剪贴板。文字贴图过长时可滚动查看。
- 按 `⌃⇧T` 框选翻译，或点「识别并复制」。松手后用 Enter 接受默认动作，也可改为复制图片、保存 PNG、钉住、识别并复制或翻译。右键重选，Esc 取消。
- 「钉住剪贴板」接受图片和文字。`⌃⇧V` 翻译剪贴板，图片与文字同时存在时优先使用图片。可配合系统截图快捷键 `⌃⌘⇧4` 使用。
- 修改原文后按 `⌘ Enter` 翻译。主窗口、悬浮译文窗和贴图翻译窗都能钉住译文。隐藏主窗口后贴图仍然保留。退出应用会关闭所有贴图。
- 符合学习条件的句子会出现学习笔记入口，点击才请求解释。笔记失败可独立重试。

## 服务与系统权限

打开「设置」选择 OpenAI 或 DeepSeek，配置模型、密钥和目标语言。翻译与学习笔记会发送文字。没有密钥也能贴图和本地识别。不要同时运行旧多多翻译和 Capin，以免争用全局快捷键。

工作台默认使用本地 Apple Vision。选择大模型识图后，框选识别、框选翻译和剪贴板图片翻译会向配置的服务发送图片，可能产生费用。识图使用独立的 Base URL、模型和密钥，切换服务时请同步更换密钥。贴图右键「本地识别与翻译」始终使用本地 OCR。

截图需要在「系统设置 → 隐私与安全性」中允许屏幕录制。应用路径变化可能需要重新授权。日志在 `~/Library/Logs/MacScreenTranslator/translation.log`。

## 构建和测试

以下命令在仓库的 `macos/` 目录运行。需要 macOS 14+、Swift 5.9+ 和本机代码签名证书。

```sh
swift build
swift test
MAC_TRANSLATOR_LIVE_OCR_TEST=1 swift test
CODESIGN_IDENTITY='Apple Development: Your Name (TEAMID)' ./Scripts/build-app.sh
```

带环境变量的测试额外使用两张合成图片验证 Apple Vision。签名后的应用位于 `dist/Capin.app`。如需更新图标，替换 `Packaging/AppIcon.png` 后运行 `./Scripts/build-icon.sh`。历史文档保留了旧版名称、图标和界面。

[整合说明](../docs/Capin整合.md) · [历史测试说明](docs/单元测试说明.md) · [MIT 许可](LICENSE)
