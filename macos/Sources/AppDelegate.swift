import SwiftUI
import AppKit
import Carbon.HIToolbox
import CoreGraphics

// 直接启动 AppKit，由 AppVisibilityController 独占设置窗口的创建与复用。
@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: TranslationStore

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        delegate.setupMainMenu(app)
        withExtendedLifetime(delegate) { app.run() }
    }

    override convenience init() {
        self.init(store: TranslationStore(archive: .local))
    }

    init(store: TranslationStore) {
        self.store = store
        super.init()
    }

    let visibilityController = AppVisibilityController()
    private var hotKeyRegistry: HotKeyRegistry<EventHotKeyRef>?
    private var eventHandler: EventHandlerRef?
    private var scrollCapture: ScrollCapture?
    private var pinHistory = PinCaptureHistory()
    private var selectionOverlay: SelectionOverlay?
    private var freezing = false
    private var screenshotItem: NSMenuItem?
    private var hotkeyEnabled = true
    private(set) var statusItem: NSStatusItem?
    private var captureMenuItem: NSMenuItem?
    private var clipboardMenuItem: NSMenuItem?
    private var translationObserver: NSObjectProtocol?
    private let translationPanelController = TranslationResultPanelController()
    let pinBoard = PinBoard()
    private var overviewItem: NSMenuItem?
    private(set) var overview: PinOverviewPanel?
    private var historyWindow: NSWindow?
    private let imageWindows = ImageTranslationWindows()

    func applicationDidFinishLaunching(_ notification: Notification) {
        visibilityController.appearance.apply()
        pinBoard.services = { [store] in store.pinServices() }
        pinBoard.pinTranslation = { [weak self] in self?.pinText($0) }
        store.presentImage = { [weak self] image in
            guard let self else { return }
            self.translationPanelController.hide()
            self.imageWindows.open(image, store: self.store, visibility: self.visibilityController,
                                   setHotkeyEnabled: { [weak self] in self?.setHotkeyEnabled($0) })
        }
        pinBoard.makeTranslation = { [weak self] image, panel in
            guard let self else { return nil }
            self.store.refreshPlugins()
            guard self.store.plugins.enabled(.image) else { return nil }
            self.translationPanelController.hide()
            let session = ImageTranslationSession(image, store: self.store)
            session.configure = { [weak self, weak panel] in
                guard let self else { return }
                panel?.level = .normal
                self.visibilityController.showSettings(store: self.store, page: .translation,
                    setHotkeyEnabled: { [weak self] in self?.setHotkeyEnabled($0) }) { [weak panel] in
                        panel?.level = .floating
                    }
            }
            return session
        }
        store.pluginsChanged = { [weak self] in
            guard let self else { return }
            self.imageWindows.syncPlugins()
            self.pinBoard.imageTranslationEnabled = self.store.plugins.enabled(.image)
            for pin in self.pinBoard.pins { pin.panel.translationFace?.session.syncPlugins() }
            self.updateCaptureMenuTitle()
            self.configureGlobalHotkey()
        }
        pinBoard.imageTranslationEnabled = store.plugins.enabled(.image)
        visibilityController.floatResult = { [weak self] in
            guard let self, self.store.hasCurrentTranslation else { return }
            let result = TranslationDisplayResult(source: self.store.source, translation: self.store.translation)
            self.translationPanelController.show(result, store: self.store) { [weak self] in self?.pinText($0) }
        }
        visibilityController.captureOptions = { [weak self] in self?.captureOptions() }
        setupStatusItem()
        translationObserver = NotificationCenter.default.addObserver(
            forName: .translationCompleted, object: nil, queue: .main
        ) { [weak self] notification in
            guard let result = notification.object as? TranslationDisplayResult else { return }
            MainActor.assumeIsolated {
                guard let self, self.selectionOverlay == nil, !self.freezing else { return }
                if self.visibilityController.isReadingInWorkbench {
                    self.translationPanelController.hide()
                    return
                }
                self.translationPanelController.show(result, store: self.store) { [weak self] in self?.pinText($0) }
            }
        }
        configureGlobalHotkey()
        openSettings()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // 框选中点击 Dock 时只恢复框选层的键盘焦点。
        if let selectionOverlay {
            selectionOverlay.present()
            return false
        }
        openSettings()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for pin in pinBoard.pins {
            if let editor = pin.editor, !editor.windowShouldClose(editor) { return .terminateCancel }
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        _ = hotKeyRegistry?.setEnabled(false)
        if let eventHandler { RemoveEventHandler(eventHandler) }
        if let translationObserver { NotificationCenter.default.removeObserver(translationObserver) }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
    }

    func setupMainMenu(_ app: NSApplication) {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }

        let application = submenu("Capin")
        application.addItem(withTitle: "关于 Capin", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "设置…", action: #selector(openSettings), keyEquivalent: ",").target = self
        application.addItem(.separator())
        let services = NSMenu(title: "服务")
        application.addItem(withTitle: "服务", action: nil, keyEquivalent: "").submenu = services
        app.servicesMenu = services
        application.addItem(.separator())
        application.addItem(withTitle: "隐藏 Capin", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)),
                            keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        application.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        application.addItem(.separator())
        application.addItem(withTitle: "退出 Capin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let edit = submenu("编辑")
        edit.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z").keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = submenu("窗口")
        window.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(withTitle: "全部移到前面", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        app.windowsMenu = window
        app.mainMenu = bar
    }

    func setupStatusItem() {
        // NSStatusItem 必须由 AppDelegate 强引用，否则创建后会立即从菜单栏消失。
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Capin")
            button.imagePosition = .imageOnly
            button.toolTip = "Capin 菜单"
        }
        statusItem = item
        let menu = NSMenu()
        item.menu = menu
        screenshotItem = menu.addItem(withTitle: "截图", action: #selector(startScreenshot), keyEquivalent: "")
        menu.addItem(withTitle: "翻译工作台", action: #selector(showMainWindow), keyEquivalent: "")
        menu.addItem(withTitle: "翻译历史…", action: #selector(showTranslationHistory), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "滚动长截图…", action: #selector(startScrollCapture), keyEquivalent: "")
        menu.addItem(withTitle: "截图后选择操作…", action: #selector(captureOptions), keyEquivalent: "")
        menu.addItem(withTitle: "钉住剪贴板", action: #selector(pinClipboard), keyEquivalent: "")
        menu.addItem(.separator())
        pinBoard.showOverview = { [weak self] in self?.toggleOverview() }
        overviewItem = menu.addItem(withTitle: "贴图总览  " + store.overviewShortcutTitle,
                                    action: #selector(toggleOverview), keyEquivalent: "")
        overviewItem?.target = self
        overviewItem?.image = NSImage(systemSymbolName: "rectangle.grid.2x2", accessibilityDescription: nil)
        let management = menu.addItem(withTitle: "贴图管理", action: nil, keyEquivalent: "")
        let pinMenu = NSMenu()
        pinMenu.delegate = pinBoard
        management.submenu = pinMenu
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
        menu.items.forEach { $0.target = self }
        menu.addItem(withTitle: "退出 Capin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    @objc private func startScreenshot() {
        guard hotkeyEnabled, store.preview == nil else { showMainWindow(); return }
        captureRequested()
    }

    private func updateCaptureMenuTitle() {
        screenshotItem?.title = "截图钉住  " + store.screenshotShortcutTitle
        captureMenuItem?.isHidden = !store.plugins.enabled(.image)
        captureMenuItem?.title = "框选翻译  \(store.captureShortcutTitle)"
    }

    private func updateClipboardMenuTitle() {
        clipboardMenuItem?.title = "翻译剪贴板  \(store.clipboardShortcutTitle)"
    }

    @objc func toggleOverview() {
        if let overview { overview.dismiss(); return }
        guard selectionOverlay == nil, !freezing, hotkeyEnabled, scrollCapture == nil,
              NSApp.modalWindow == nil,
              let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        else { return }
        let panel = PinOverviewPanel(board: pinBoard, screen: screen) { [weak self] in
            self?.overview = nil
        }
        overview = panel
        panel.present()
    }

    @objc private func showTranslationHistory() {
        if historyWindow == nil {
            let view = HistoryView(history: store.history) { [weak self] entry in
                guard let self, let image = entry.image else { return }
                self.imageWindows.open(image, store: self.store, visibility: self.visibilityController,
                                       restoring: entry, setHotkeyEnabled: { [weak self] in self?.setHotkeyEnabled($0) })
            }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "翻译历史"
            window.isReleasedWhenClosed = false
            window.contentMinSize = CGSize(width: 620, height: 340)
            window.contentView = NSHostingView(rootView: view)
            window.center()
            historyWindow = window
        }
        NSApp.activate()
        historyWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func showMainWindow() {
        visibilityController.showMainWindow(
            store: store,
            capture: { [weak self] in self?.captureRequested(mode: .translate) },
            recognize: { [weak self] in self?.captureRequested(mode: .recognizeOnly) },
            pin: { [weak self] in self?.startScreenshot() },
            pinClipboard: { [weak self] in self?.pinClipboard() },
            pinImage: { [weak self] in self?.pinImage($0) },
            pinText: { [weak self] in self?.pinText($0) },
            setHotkeyEnabled: { [weak self] enabled in self?.setHotkeyEnabled(enabled) }
        )
    }

    func hideMainWindow() {
        visibilityController.hideToMenuBar()
    }

    @objc private func startCapture() {
        captureRequested(mode: .translate)
    }

    @objc private func startOCR() {
        captureRequested(mode: .recognizeOnly)
    }

    @objc private func startScrollCapture() {
        captureRequested(mode: .scroll)
    }

    @objc private func captureOptions() {
        captureRequested(mode: .copyImage)
    }

    @objc private func pinClipboard() {
        switch ClipboardInput.read(from: .general) {
        case .image(let image):
            pinImage(image)
        case .text(let text), .recognized(let text):
            pinText(text)
        case .empty:
            showProblem("剪贴板没有可以钉住的文字或图片。")
        }
    }

    private func pinImage(_ image: CGImage) {
        placeClipboardPin(size: pointSize(for: image)) {
            try self.pinBoard.pinImage(image)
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

    @objc fileprivate func translateClipboard() {
        let input = ClipboardInput.read(from: .general)
        let task = store.translateClipboard(input)
        if case .image = input, store.plugins.enabled(.image) { return }
        if task == nil { showMainWindow() }
    }

    @objc private func openSettings() {
        guard !freezing, selectionOverlay == nil else { return }
        guard store.preview == nil else { showMainWindow(); return }
        visibilityController.showSettings(store: store, setHotkeyEnabled: { [weak self] in
            self?.setHotkeyEnabled($0)
        })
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
            let screenshot = store.screenshotShortcut
            let capture = store.captureShortcut
            let overview = store.overviewShortcut
            let clipboard = store.clipboardShortcut
            hotKeyRegistry = HotKeyRegistry(shortcuts: [
                .overview: HotKeyShortcut(keyCode: overview.keyCode, modifiers: overview.modifiers),
                .screenshot: HotKeyShortcut(keyCode: screenshot.keyCode, modifiers: screenshot.modifiers),
                .capture: HotKeyShortcut(keyCode: capture.keyCode, modifiers: capture.modifiers),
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
                        if let self { self.overviewItem?.title = "贴图总览  " + self.store.overviewShortcutTitle }
                    }
                }
                return error
            }
        }
        hotKeyRegistry?.setCaptureAvailable(store.plugins.enabled(.image))
        let errors = hotKeyRegistry?.setEnabled(hotkeyEnabled) ?? []
        if !errors.isEmpty {
            store.shortcutError = errors.joined(separator: "\n")
            store.status = errors.joined(separator: " ")
        }
    }

    private func checkRequiredPermissions() -> Bool {
        // ScreenCaptureKit 受“屏幕录制”权限保护；OCR 本身不需要额外权限。
        let screenRecordingGranted = CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess()

        guard !screenRecordingGranted else { return true }

        let alert = NSAlert()
        alert.messageText = "需要屏幕录制权限才能截图"
        alert.informativeText = "要进行截图和文字识别，请在“系统设置 → 隐私与安全性 → 屏幕录制”中允许此应用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "打开翻译工作台")
        alert.addButton(withTitle: "取消")

        let choice = alert.runModal()
        if choice == .alertSecondButtonReturn { showMainWindow() }
        if choice == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
        return false
    }

    func captureRequested(mode: OutputKind = .pinImage) {
        guard mode != .translate || store.plugins.enabled(.image) else { return }
        if let scrollCapture { scrollCapture.show(); return }
        guard selectionOverlay == nil, !freezing, hotkeyEnabled, store.preview == nil else { return }
        overview?.dismiss(immediately: true)
        freezing = true
        guard checkRequiredPermissions() else { freezing = false; return }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { freezing = false; return }
        Task { [self] in
            defer { freezing = false }
            do {
                // freeze 已排除本进程的窗口，保留工作台原有的可见性和层级。
                let snapshot = try await ScreenCapture.freeze(screen)
                let display = PinCaptureHistory.Display.current(screen)
                let origin = screen.frame.origin
                let overlay = SelectionOverlay(screen: screen, snapshot: snapshot, action: mode,
                                               smart: mode == .pinImage ? SmartCapture.snapshot(on: screen) : nil,
                                               previous: display.flatMap { pinHistory.previous(on: $0) },
                                               allowTranslation: store.plugins.enabled(.image),
                                               confirmImageUpload: store.confirmImageUpload) { [weak self] result, frame in
                    guard let self else { return }
                    self.selectionOverlay = nil
                    guard let result else { return }
                    switch result.kind {
                    case .copyImage, .savePNG: break
                    case .scroll:
                        do {
                            self.scrollCapture = try ScrollCapture(first: result.image, screen: screen, frame: frame) { [weak self] image in
                                guard let self else { return }
                                self.scrollCapture = nil
                                guard let image else { return }
                                let scale = screen.backingScaleFactor
                                let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
                                let bounds = screen.visibleFrame
                                let fitted = PinPlacement.beside(.init(origin: frame.origin, size: .zero), size: size, in: bounds)
                                do { self.pinBoard.reveal(try self.pinBoard.pinImage(image), at: fitted) }
                                catch { self.showProblem("无法创建长截图贴图。") }
                            }
                        } catch { self.showProblem(error.localizedDescription) }
                    case .pinImage:
                        do {
                            let pin = try self.pinBoard.pinImage(result.image)
                            self.pinBoard.reveal(pin, at: frame)
                            if let display {
                                self.pinHistory.remember(frame.offsetBy(dx: -origin.x, dy: -origin.y), on: display)
                            }
                        } catch { self.showProblem("无法创建贴图，请重试。") }
                    case .recognizeOnly, .translate:
                        self.translationPanelController.hide()
                        if result.kind == .translate {
                            do {
                                let pin = try self.pinBoard.pinImage(result.image)
                                self.pinBoard.reveal(pin, at: frame)
                                self.pinBoard.translate(pin)
                            } catch { self.showProblem("无法创建翻译贴图，请重试。") }
                        } else {
                            self.store.processCapture(result.image, mode: .ocr)
                            self.showMainWindow()
                        }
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
        case .overview: delegate.toggleOverview()
        case .screenshot: delegate.captureRequested()
        case .clipboard: delegate.translateClipboard()
        case .capture: delegate.captureRequested(mode: .translate)
        case nil: break
        }
    }
    return noErr
}
