import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class AppEntryTests: XCTestCase {
    func testStatusMenuAndDockShareOneSettingsWindow() throws {
        let app = NSApplication.shared
        let delegate = AppDelegate(store: TranslationStore(apiKey: ""))
        let visibility = delegate.visibilityController
        delegate.setupStatusItem()
        defer {
            visibility.settingsWindow?.close()
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        }
        let menu = try XCTUnwrap(delegate.statusItem?.menu)
        XCTAssertEqual(menu.items.first?.title, "截图钉住  " + delegate.store.screenshotShortcutTitle)
        XCTAssertNotNil(menu.item(withTitle: "贴图管理")?.submenu)
        XCTAssertNil(visibility.settingsWindow)
        XCTAssertFalse(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: false))
        let settings = try XCTUnwrap(visibility.settingsWindow)
        XCTAssertTrue(settings.isVisible)
        XCTAssertNil(settings.sheetParent)
        XCTAssertFalse(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true))
        XCTAssertTrue(visibility.settingsWindow === settings)
        settings.performClose(nil)
        XCTAssertNil(visibility.settingsWindow)
        let index = menu.indexOfItem(withTitle: "设置…")
        XCTAssertGreaterThanOrEqual(index, 0)
        if index >= 0 { menu.performActionForItem(at: index) }
        XCTAssertTrue(visibility.settingsWindow?.isVisible == true)
    }

    func testCommandCommaReusesSettingsAndReopensAfterClose() throws {
        let app = NSApplication.shared
        let oldMenus = (app.mainMenu, app.servicesMenu, app.windowsMenu)
        let delegate = AppDelegate(store: TranslationStore(apiKey: ""))
        let visibility = delegate.visibilityController
        defer {
            visibility.settingsWindow?.close()
            (app.mainMenu, app.servicesMenu, app.windowsMenu) = oldMenus
        }
        delegate.setupMainMenu(app)
        let menu = try XCTUnwrap(app.mainMenu)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: 0, context: nil, characters: ",", charactersIgnoringModifiers: ",",
            isARepeat: false, keyCode: 43))
        XCTAssertTrue(menu.performKeyEquivalent(with: event))
        let settings = try XCTUnwrap(visibility.settingsWindow)
        XCTAssertTrue(settings.isVisible)
        XCTAssertGreaterThan(try XCTUnwrap(settings.contentView).fittingSize.height, 0)
        XCTAssertFalse(delegate.applicationShouldHandleReopen(app, hasVisibleWindows: true))
        XCTAssertTrue(menu.performKeyEquivalent(with: event))
        XCTAssertTrue(visibility.settingsWindow === settings)
        settings.performClose(nil)
        XCTAssertNil(visibility.settingsWindow)
        XCTAssertTrue(menu.performKeyEquivalent(with: event))
        XCTAssertTrue(visibility.settingsWindow?.isVisible == true)
        XCTAssertFalse(visibility.settingsWindow === settings)
    }

    func testChangingSettingsPagePreservesWindowAndRestoresPreviewOnce() throws {
        _ = NSApplication.shared
        let visibility = AppVisibilityController()
        let store = TranslationStore(apiKey: "")
        var restored = 0
        visibility.showSettings(store: store, setHotkeyEnabled: { _ in })
        let window = try XCTUnwrap(visibility.settingsWindow)
        visibility.showSettings(store: store, page: .translation, setHotkeyEnabled: { _ in }) { restored += 1 }
        XCTAssertTrue(visibility.settingsWindow === window)
        XCTAssertEqual(restored, 0)
        window.close()
        XCTAssertEqual(restored, 1)
    }

    func testRecorderRestoresHotkeysWhenFocusMoves() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 240, height: 80),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        var states: [Bool] = []
        let recorder = ShortcutRecorderButton(frame: try XCTUnwrap(window.contentView).bounds)
        recorder.setHotkeyEnabled = { states.append($0) }
        window.contentView?.addSubview(recorder)
        recorder.performClick(nil)
        XCTAssertEqual(states, [false])
        window.makeFirstResponder(nil)
        XCTAssertFalse(recorder.isRecording)
        XCTAssertEqual(states, [false, true])
    }
}
