import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// 管理应用生命周期，以及 SwiftUI Scene 之外的 AppKit 能力：菜单栏、全局快捷键和系统权限。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = TranslationStore()
    let visibilityController = AppVisibilityController()
    private var hotKeyRegistry: HotKeyRegistry<EventHotKeyRef>?
    private var eventHandler: EventHandlerRef?
    private var selectionOverlay: SelectionOverlay?
    private var freezing = false
    private var pinMenuItem: NSMenuItem?
    private var hotkeyEnabled = true
    private var statusItem: NSStatusItem?
    private var captureMenuItem: NSMenuItem?
    private var clipboardMenuItem: NSMenuItem?
    private var translationObserver: NSObjectProtocol?
    private let translationPanelController = TranslationResultPanelController()
    private let pinBoard = PinBoard()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // `swift run` 启动的是普通可执行文件，不一定会自动采用 GUI 应用的激活策略。
        // 显式设置后，输入框才能稳定接收键盘事件，而不是把输入继续发送给 Terminal。
        // 保留 Dock 图标，关闭或隐藏窗口后仍可从 Dock 重新打开。
        NSApp.setActivationPolicy(.regular)
        pinBoard.services = { [store] in store.pinServices() }
        pinBoard.pinTranslation = { [weak self] in self?.pinText($0) }
        setupStatusItem()
        translationObserver = NotificationCenter.default.addObserver(
            forName: .translationCompleted, object: nil, queue: .main
        ) { [weak self] notification in
            guard let result = notification.object as? TranslationDisplayResult else { return }
            MainActor.assumeIsolated {
                guard let self, self.selectionOverlay == nil, !self.freezing else { return }
                self.translationPanelController.show(result, store: self.store) { [weak self] in self?.pinText($0) }
            }
        }
        configureGlobalHotkey()
        showMainWindow()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 框选中重新激活应用时只前置遮罩，避免主窗口重新出现并被截入图片。
        if let selectionOverlay {
            visibilityController.hideMainWindowForCapture()
            selectionOverlay.makeKeyAndOrderFront(nil)
            return false
        }
        // 无论其他面板是否可见，都恢复应用自己持有的主窗口。
        showMainWindow()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = hotKeyRegistry?.setEnabled(false)
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let translationObserver { NotificationCenter.default.removeObserver(translationObserver) }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    private func setupStatusItem() {
        // NSStatusItem 必须由 AppDelegate 强引用，否则创建后会立即从菜单栏消失。
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.makeStatusIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "Capin"
        }

        let menu = NSMenu()
        menu.addItem(withTitle: "显示主窗口", action: #selector(showMainWindow), keyEquivalent: "")
        menu.addItem(.separator())
        pinMenuItem = menu.addItem(withTitle: "", action: #selector(startPin), keyEquivalent: "")
        menu.addItem(withTitle: "钉住剪贴板", action: #selector(pinClipboard), keyEquivalent: "")
        menu.addItem(.separator())
        let captureItem = menu.addItem(withTitle: "", action: #selector(startCapture), keyEquivalent: "")
        captureMenuItem = captureItem
        updateCaptureMenuTitle()
        menu.addItem(withTitle: "框选识别（自动复制）", action: #selector(startOCR), keyEquivalent: "")
        let clipboardItem = menu.addItem(withTitle: "", action: #selector(translateClipboard), keyEquivalent: "")
        clipboardMenuItem = clipboardItem
        updateClipboardMenuTitle()
        menu.addItem(.separator())
        menu.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Capin", action: #selector(terminate), keyEquivalent: "q")
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
    }

    private static func makeStatusIcon() -> NSImage? {
        NSImage(systemSymbolName: "pin.square", accessibilityDescription: "Capin")
    }

    private func updateCaptureMenuTitle() {
        pinMenuItem?.title = "框选钉住  \(store.pinShortcutTitle)"
        captureMenuItem?.title = "框选翻译  \(store.captureShortcutTitle)"
    }

    private func updateClipboardMenuTitle() {
        clipboardMenuItem?.title = "翻译剪贴板  \(store.clipboardShortcutTitle)"
    }

    @objc private func showMainWindow() {
        visibilityController.showMainWindow(
            store: store,
            capture: { [weak self] in self?.captureRequested() },
            recognize: { [weak self] in self?.captureRequested(mode: .recognizeOnly) },
            pin: { [weak self] in self?.startPin() },
            pinClipboard: { [weak self] in self?.pinClipboard() },
            pinText: { [weak self] in self?.pinText($0) },
            setHotkeyEnabled: { [weak self] enabled in self?.setHotkeyEnabled(enabled) }
        )
    }

    func hideMainWindow() {
        visibilityController.hideToMenuBar()
    }

    @objc private func startCapture() {
        captureRequested()
    }

    @objc private func startOCR() {
        captureRequested(mode: .recognizeOnly)
    }

    @objc private func startPin() {
        captureRequested(mode: .pinImage)
    }

    @objc private func pinClipboard() {
        switch ClipboardInput.read(from: .general) {
        case .image(let image):
            placeClipboardPin(size: pointSize(for: image)) {
                try self.pinBoard.pinImage(image)
            }
        case .text(let text):
            pinText(text)
        case .empty:
            showProblem("剪贴板没有可以钉住的文字或图片。")
        }
    }

    private func pinText(_ text: String) {
        placeClipboardPin(size: NSSize(width: 320, height: 130)) {
            try self.pinBoard.pinText(text)
        }
    }

    private func showProblem(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    private func placeClipboardPin(size: NSSize, make: () throws -> ScreenPin) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: mouse.x, y: mouse.y, width: size.width, height: size.height)
        let frame = PinPlacement.beside(NSRect(origin: mouse, size: .zero), size: size, in: visible)
        do {
            let pin = try make()
            pinBoard.reveal(pin, at: frame)
        } catch {
            showProblem("无法创建贴图，请重试。")
        }
    }

    private func pointSize(for image: CGImage) -> NSSize {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        return NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
    }

    @objc private func translateClipboard() {
        store.translateClipboard()
    }

    @objc private func openSettings() {
        showMainWindow()
        // Let the status-item menu finish dismissing before presenting the sheet.
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .openTranslationSettings, object: nil)
        }
    }

    @objc private func terminate() {
        NSApp.terminate(nil)
    }

    func setHotkeyEnabled(_ enabled: Bool) {
        guard hotkeyEnabled != enabled else { return }
        hotkeyEnabled = enabled
        configureGlobalHotkey()
    }

    private func configureGlobalHotkey() {
        if hotKeyRegistry == nil {
            var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let userData = Unmanaged.passUnretained(self).toOpaque()
            let status = InstallEventHandler(GetApplicationEventTarget(), hotKeyHandler, 1, &eventType, userData, &eventHandler)
            guard status == noErr else {
                store.shortcutError = "快捷键事件处理器安装失败，请重启应用。"
                return
            }
            let capture = store.captureShortcut
            let clipboard = store.clipboardShortcut
            let pin = store.pinShortcut
            hotKeyRegistry = HotKeyRegistry(shortcuts: [
                .capture: HotKeyShortcut(keyCode: capture.keyCode, modifiers: capture.modifiers),
                .pin: HotKeyShortcut(keyCode: pin.keyCode, modifiers: pin.modifiers),
                .clipboard: HotKeyShortcut(keyCode: clipboard.keyCode, modifiers: clipboard.modifiers)
            ], register: { action, shortcut in
                var handle: EventHotKeyRef?
                let id = EventHotKeyID(signature: OSType(0x5354524E), id: action.id)
                let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id,
                                                GetApplicationEventTarget(), 0, &handle)
                return status == noErr ? handle : nil
            }, unregister: { UnregisterEventHotKey($0) })
            store.registerShortcut = { [weak self] action, shortcut in
                guard let self, let registry = self.hotKeyRegistry else { return "快捷键服务尚未就绪。" }
                let error = registry.update(action, to: shortcut)
                if error == nil {
                    // setter 在回调返回后保存配置，下一轮刷新菜单。
                    DispatchQueue.main.async { [weak self] in
                        self?.updateCaptureMenuTitle()
                        self?.updateClipboardMenuTitle()
                    }
                }
                return error
            }
        }
        let errors = hotKeyRegistry?.setEnabled(hotkeyEnabled) ?? []
        if !errors.isEmpty {
            store.shortcutError = errors.joined(separator: "\n")
            store.status = errors.joined(separator: " ")
        }
    }

    private func checkRequiredPermissions() -> Bool {
        // ScreenCaptureKit 受“屏幕录制”权限保护；OCR 本身不需要额外权限。
        let screenRecordingGranted = CGPreflightScreenCaptureAccess()

        guard !screenRecordingGranted else { return true }

        let alert = NSAlert()
        alert.messageText = "需要系统权限"
        alert.informativeText = "要进行截图和文字识别，请在“系统设置 → 隐私与安全性 → 屏幕录制”中允许此应用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后处理")

        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }

    func captureRequested(mode: OutputKind = .translate) {
        guard selectionOverlay == nil, !freezing, checkRequiredPermissions() else { return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        freezing = true
        Task {
            defer { freezing = false }
            do {
                let snapshot = try await ScreenCapture.freeze(screen)
                let wasVisible = visibilityController.hideMainWindowForCapture()
                let overlay = SelectionOverlay(screen: screen, snapshot: snapshot, action: mode,
                                               usesCloudOCR: store.imageRecognitionMode == .model) { [weak self] result, frame in
                    guard let self else { return }
                    self.selectionOverlay = nil
                    self.visibilityController.restoreMainWindowAfterCapture(wasVisible: wasVisible)
                    guard let result else { return }
                    switch result.kind {
                    case .copyImage, .savePNG: break
                    case .pinImage:
                        do {
                            let pin = try self.pinBoard.pinImage(result.image)
                            self.pinBoard.reveal(pin, at: frame)
                        } catch { self.showProblem("无法创建贴图，请重试。") }
                    case .recognizeOnly, .translate:
                        if !wasVisible {
                            self.showMainWindow()
                        }
                        self.translationPanelController.hide()
                        self.store.processCapture(result.image, mode: result.kind == .translate ? .translation : .ocr)
                    }
                }
                selectionOverlay = overlay
                overlay.present()
            } catch {
                showProblem("无法获取屏幕画面，请检查屏幕录制权限和显示器连接。")
            }
        }
    }

}

private func hotKeyHandler(_ nextHandler: EventHandlerCallRef?, _ event: EventRef?, _ userData: UnsafeMutableRawPointer?) -> OSStatus {
    guard let userData else { return noErr }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
    var hotKeyID = EventHotKeyID()
    guard let event,
          GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                            nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID) == noErr else { return noErr }
    DispatchQueue.main.async {
        switch HotKeyAction(rawValue: hotKeyID.id) {
        case .clipboard: delegate.store.translateClipboard()
        case .capture: delegate.captureRequested()
        case .pin: delegate.captureRequested(mode: .pinImage)
        case nil: break
        }
    }
    return noErr
}
