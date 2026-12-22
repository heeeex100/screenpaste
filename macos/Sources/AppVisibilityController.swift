import AppKit
import SwiftUI

enum MainWindowClose: String, CaseIterable {
    case hide = "隐藏到菜单栏", ask = "询问", exit = "退出"
}

/// 持有唯一主窗口，关闭后仍可通过菜单栏恢复。
@MainActor
final class AppVisibilityController: NSObject, ObservableObject, NSWindowDelegate {
    @AppStorage("capinMainWindowClose") private var closeBehavior = MainWindowClose.hide

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === settingsWindow { return true }
        if let store = workbenchStore, store.preview != nil || store.uploading {
            hideToMenuBar()
            return false
        }
        switch closeBehavior {
        case .hide: hideToMenuBar()
        case .exit: NSApp.terminate(nil)
        case .ask:
            let alert = NSAlert()
            alert.messageText = "关闭工作台后要继续运行 Capin 吗？"
            alert.informativeText = "隐藏后仍可使用快捷键。退出会关闭所有贴图。"
            for title in ["隐藏到菜单栏", "退出", "取消"] { alert.addButton(withTitle: title) }
            switch alert.runModal() {
            case .alertFirstButtonReturn: hideToMenuBar()
            case .alertSecondButtonReturn: NSApp.terminate(nil)
            default: break
            }
        }
        return false
    }

    let appearance = AppearanceController()
    private var mainWindow: NSWindow?
    private weak var workbenchStore: TranslationStore?
    private(set) var settingsWindow: NSWindow?
    private let selection = SettingsSelection()
    private var settingsClosed: (() -> Void)?

    func showSettings(store: TranslationStore, page: SettingsView.Page? = nil,
                      setHotkeyEnabled: @escaping (Bool) -> Void, onClose: (() -> Void)? = nil) {
        if settingsWindow == nil {
            selection.page = page ?? .general
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 570),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Capin 设置"
            window.isReleasedWhenClosed = false
            window.delegate = self
            let settings = SettingsView(setHotkeyEnabled: setHotkeyEnabled,
                                        closeSettings: { [weak window] in window?.close() }, selection: selection)
            window.contentView = NSHostingView(rootView: settings.environmentObject(store)
                .environmentObject(appearance))
            window.center()
            settingsWindow = window
            settingsClosed = { setHotkeyEnabled(true) }
        } else if let page {
            selection.page = page
        }
        if store.preview != nil, let workbench = mainWindow, workbench.isVisible {
            workbench.orderOut(nil)
            let previous = settingsClosed
            settingsClosed = { [weak workbench, weak store] in
                previous?()
                guard store?.preview != nil else { return }
                workbench?.makeKeyAndOrderFront(nil)
            }
        }
        if let onClose {
            let previous = settingsClosed
            settingsClosed = { previous?(); onClose() }
        }
        guard let window = settingsWindow else { return }
        NSApp.unhide(nil)
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        settingsWindow = nil
        let finish = settingsClosed
        settingsClosed = nil
        finish?()
    }

    var captureOptions: (() -> Void)?
    var floatResult: (() -> Void)?
    var isReadingInWorkbench: Bool {
        if workbenchStore?.activeCaptureMode == .translation, mainWindow?.isVisible == true { return true }
        return NSApp.isActive && mainWindow?.isKeyWindow == true
    }

    static func styleWorkbench(_ window: NSWindow) {
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
    }

    private var previousApplication: NSRunningApplication?

    func hideToMenuBar() {
        // Hide before clearing the preview so SwiftUI cannot reveal the workbench.
        mainWindow?.orderOut(nil)
        if let store = workbenchStore, store.preview != nil || store.uploading {
            let external = (store.preview ?? store.sendingPreview)?.hideOnCancel == true
            store.dismissPreview()
            if external, NSApp.isActive { previousApplication?.activate() }
        }
        previousApplication = nil
    }

    func showMainWindow(store: TranslationStore, capture: @escaping () -> Void,
                        recognize: @escaping () -> Void,
                        pin: @escaping () -> Void, pinClipboard: @escaping () -> Void,
                        pinImage: @escaping (CGImage) -> Void, pinText: @escaping (String) -> Void,
                        setHotkeyEnabled: @escaping (Bool) -> Void) {
        if store.preview?.hideOnCancel == true, !NSApp.isActive {
            previousApplication = NSWorkspace.shared.frontmostApplication
        } else {
            previousApplication = nil
        }
        workbenchStore = store
        if mainWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 510),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            Self.styleWorkbench(window)
            window.delegate = self
            window.minSize = NSSize(width: 560, height: 450)
            window.setFrameAutosaveName("translatorMainWindow")
            window.title = "Capin"
            window.identifier = NSUserInterfaceItemIdentifier("translatorMainWindow")
            window.isReleasedWhenClosed = false
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: ContentView(capture: capture,
                                                recognize: recognize, pin: pin, pinClipboard: pinClipboard,
                                                pinImage: pinImage, pinText: pinText, setHotkeyEnabled: setHotkeyEnabled)
                .environmentObject(store)
                .environmentObject(appearance)
                .environmentObject(self))
            window.center()
            mainWindow = window
        }

        // 等菜单收起，再激活并恢复明确持有的主窗口。
        let previewID = store.preview?.id
        DispatchQueue.main.async { [weak self] in
            guard let window = self?.mainWindow, previewID == nil || store.preview?.id == previewID else { return }
            if store.preview != nil { self?.settingsWindow?.orderOut(nil) }
            NSApp.unhide(nil)
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }
}
