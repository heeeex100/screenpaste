import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class WorkbenchLayoutTests: XCTestCase {
    func testLongTranslationSupportsNativeFindAndSelection() async throws {
        _ = NSApplication.shared
        let text = "标题\n\n" + String(repeating: "原文与翻译 🌿\n", count: 120)
        let host = NSHostingView(rootView: TranslationReader(text: text, size: 16, findRequest: 0))
        let panel = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 300),
                             styleMask: [.titled], backing: .buffered, defer: false)
        panel.contentView = host
        panel.orderFront(nil)
        defer { panel.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        func reader(in view: NSView) -> NSTextView? {
            if let view = view as? NSTextView { return view }
            for child in view.subviews {
                if let found = reader(in: child) { return found }
            }
            return nil
        }
        let view = try XCTUnwrap(reader(in: host))
        XCTAssertTrue(view.isSelectable && !view.isEditable)
        XCTAssertEqual(view.string, text)
        view.setSelectedRange(NSRange(location: 0, length: 2))
        host.rootView = TranslationReader(text: text, size: 18, findRequest: 0)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(view.selectedRange().length, 2)
        host.rootView = TranslationReader(text: text, size: 18, findRequest: 1)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(view.enclosingScrollView?.isFindBarVisible == true)
    }

    // Liquid Glass 由窗口服务器合成，离屏缓存无法呈现。只截取本测试的样例窗口。
    private func preview(_ window: NSWindow, name: String, center: Bool = true) throws {
        if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
            let host = try XCTUnwrap(window.contentView)
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.32))
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
        }
        guard let path = ProcessInfo.processInfo.environment["CAPIN_WINDOW_PREVIEW_DIR"] else { return }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.title = "Capin"
        window.animationBehavior = .none
        if center { window.center() }
        window.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.9))
        let capture = Process()
        capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        capture.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                             URL(fileURLWithPath: path).appendingPathComponent(name).path]
        try capture.run()
        capture.waitUntilExit()
        XCTAssertEqual(capture.terminationStatus, 0)
    }

    func testHistoryReaderDoesNotSendOrReplaceDraft() async throws {
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture())
        store.source = "保留这份草稿"
        let delegate = AppDelegate(store: store)
        delegate.setupStatusItem()
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        for (source, result) in [("Hello", "你好"), ("Notes", "春日笔记"), ("The forest wakes at first light.", "晨光初现，森林苏醒。")] {
            store.history.remember(.init(source: source, translation: result), profile: .init(store), language: "中文（简体）")
        }
        let menu = try XCTUnwrap(delegate.statusItem?.menu)
        let index = menu.indexOfItem(withTitle: "翻译历史…")
        XCTAssertGreaterThanOrEqual(index, 0)
        guard index >= 0 else { return }
        menu.performActionForItem(at: index)
        let window = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "翻译历史" })
        defer { window.close() }
        try preview(window, name: "history.png")
        XCTAssertEqual(store.source, "保留这份草稿")
    }

    func testLiveAppearanceSwitchAndRelaunch() throws {
        let app = NSApplication.shared
        let oldAppearance = app.appearance
        let suite = "Capin.AppearanceTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            app.appearance = oldAppearance
            defaults.removePersistentDomain(forName: suite)
        }
        let controller = AppearanceController(defaults: defaults)
        XCTAssertEqual(controller.mode, .system)
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture())
        let source = "Light moves across the valley, tracing each ridge in a different shade of blue."
        let translation = "光线掠过山谷，为每一道山脊勾勒出深浅不一的蓝。"
        store.source = source
        store.translation = translation
        let view = ContentView(capture: {}, recognize: {}, pin: {}, pinClipboard: {}, pinImage: { _ in },
                               pinText: { _ in }, setHotkeyEnabled: { _ in })
            .environmentObject(store).environmentObject(AppVisibilityController()).environmentObject(controller)
        let window = NSWindow(contentRect: CGRect(x: 0,y: 0,width: 900,height: 510), styleMask: [.titled,.closable],
                              backing: .buffered, defer: false)
        AppVisibilityController.styleWorkbench(window)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        let panel = NSPanel(contentRect: CGRect(x: 0,y: 0,width: 490,height: 282),
                            styleMask: [.titled,.closable,.utilityWindow], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.titlebarAppearsTransparent = true
        panel.contentView = NSHostingView(rootView: FloatingTranslationView(
            result: .init(source: source, translation: translation), store: store, pinText: { _ in }))
        defer { window.close(); panel.close() }
        for mode in [AppearanceMode.day, .night] {
            controller.select(mode)
            let expected: NSAppearance.Name = mode == .day ? .aqua : .darkAqua
            XCTAssertEqual(AppearanceController(defaults: defaults).mode, mode)
            XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]), expected)
            XCTAssertEqual(panel.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]), expected)
            try preview(window, name: "reader-\(mode.rawValue).png")
            try preview(panel, name: "float-\(mode.rawValue).png")
            let settings = NSWindow(contentRect: CGRect(x: 0,y: 0,width: 860,height: 570),
                                    styleMask: [.titled,.closable], backing: .buffered, defer: false)
            settings.isReleasedWhenClosed = false
            settings.contentView = NSHostingView(rootView: SettingsView(setHotkeyEnabled: { _ in })
                .environmentObject(store).environmentObject(controller))
            XCTAssertEqual(settings.effectiveAppearance.bestMatch(from: [.aqua,.darkAqua]), expected)
            try preview(settings, name: "general-\(mode.rawValue).png")
            settings.close()
            XCTAssertEqual(store.source, source)
            XCTAssertEqual(store.translation, translation)
        }
        controller.select(.system)
        XCTAssertNil(app.appearance)
        defaults.set("invalid", forKey: AppearanceController.key)
        XCTAssertEqual(AppearanceController(defaults: defaults).mode, .system)
    }


    func testTranslateInPlaceAndFlipBack() async throws {
        _ = NSApplication.shared
        let sample = NSImage(size: NSSize(width: 720, height: 253), flipped: false) { bounds in
            NSColor(srgbRed: 0.10, green: 0.115, blue: 0.15, alpha: 1).setFill()
            bounds.fill()
            ("FIELD NOTES    /    06" as NSString).draw(at: CGPoint(x: 34, y: 192), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.systemTeal])
            ("The forest wakes at first light.\nMist rises from the valley, and a trail appears\nbetween the pines." as NSString)
                .draw(at: CGPoint(x: 34, y: 46), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 27, weight: .medium), .foregroundColor: NSColor.white])
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let text = "田野笔记   /   06\n\n晨光初现，森林苏醒。薄雾从山谷中升起，一条小径在松林间显现。"
        let board = PinBoard()
        let paste = NSPasteboard.withUniqueName()
        board.pasteboard = paste
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            calls += 1
            ChatCompletion.progress?("Field notes<<<TRANSLATION>>>田野笔记   /   06")
            try await Task.sleep(for: .milliseconds(150))
            return "Field notes<<<TRANSLATION>>>" + text
        })
        let saved = store.confirmImageUpload
        store.confirmImageUpload = true
        board.imageTranslationEnabled = true
        board.makeTranslation = { source, _ in ImageTranslationSession(source, store: store) }
        let pin = try board.pinImage(image)
        defer {
            store.confirmImageUpload = saved
            board.close(pin)
            paste.releaseGlobally()
        }
        let panel = pin.panel
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        let frame = CGRect(x: floor(area.midX - 360), y: floor(area.midY - 126), width: 720, height: 253)
        board.reveal(pin, at: frame)
        let pixels = pin.content.image
        try preview(panel, name: "face-original.png", center: false)
        let menu = try XCTUnwrap(panel.contentView?.menu)
        let item = try XCTUnwrap(menu.item(withTitle: "图片翻译…"))
        menu.performActionForItem(at: menu.index(of: item))
        let back = try XCTUnwrap(panel.translationFace)
        XCTAssertEqual(calls, 0)
        try await Task.sleep(for: .milliseconds(450))
        try preview(panel, name: "face-confirm.png", center: false)
        let request = try XCTUnwrap(back.session.send(.init(store)))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(back.session.partial.isEmpty)
        await request.value
        XCTAssertEqual(back.session.result?.translation, text)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertTrue(pin.content.image === pixels)
        XCTAssertEqual(board.pins.count, 1)
        back.copy()
        XCTAssertEqual(paste.string(forType: .string), text)
        try preview(panel, name: "face-result.png", center: false)
        try await Task.sleep(for: .milliseconds(400))
        func click(_ point: NSPoint) async throws {
            for kind in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        func translation(in view: NSView) -> NSTextView? {
            if let view = view as? NSTextView, view.string == text { return view }
            for child in view.subviews {
                if let found = translation(in: child) { return found }
            }
            return nil
        }
        let compactReader = try XCTUnwrap(translation(in: try XCTUnwrap(panel.contentView)))
        let selection = NSRange(location: 0, length: 4)
        compactReader.setSelectedRange(selection)
        let number = panel.windowNumber
        let button = NSPoint(x: frame.width - 136, y: frame.height - 22)
        try await click(button)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(back.isReading)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.windowNumber, number)
        XCTAssertGreaterThan(panel.frame.height, frame.height)
        XCTAssertEqual(calls, 1)
        try preview(panel, name: "face-expanded.png", center: false)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        back.session.editSource()
        XCTAssertTrue(back.session.editing)
        panel.sendEvent(escape)
        XCTAssertFalse(back.session.editing)
        XCTAssertTrue(back.isReading)
        panel.sendEvent(escape)
        XCTAssertFalse(back.isReading)
        XCTAssertEqual(compactReader.selectedRange(), selection)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertTrue(panel.translationFace === back)
        try await click(button)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(back.isReading)
        try await click(CGPoint(x: 60, y: panel.frame.height - 22))
        XCTAssertFalse(back.isReading)
        XCTAssertEqual(panel.frame, frame)
        XCTAssertEqual(calls, 1)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: " ",
                charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)))
            XCTAssertEqual(back.isPeeking, type == .keyDown)
        }
        XCTAssertTrue(panel.translationFace === back)
        XCTAssertEqual(compactReader.selectedRange(), selection)
        XCTAssertEqual(back.session.result?.translation, text)
        XCTAssertEqual(calls, 1)
        panel.sendEvent(escape)
        XCTAssertNil(panel.translationFace)
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertEqual(panel.frame, frame)
        XCTAssertTrue(pin.content.image === pixels)
        let tiny = CGRect(x: frame.minX, y: frame.minY, width: 96, height: 36)
        board.reveal(pin, at: tiny)
        board.translate(pin)
        XCTAssertTrue(panel.translationFace?.session.restored == true)
        XCTAssertGreaterThan(panel.frame.width, tiny.width)
        XCTAssertEqual(calls, 1)
        board.imageTranslationEnabled = false
        XCTAssertNil(panel.translationFace)
        XCTAssertEqual(panel.frame, tiny)
        store.history.clear()
        board.imageTranslationEnabled = true
        store.confirmImageUpload = false
        board.translate(pin)
        try await Task.sleep(for: .milliseconds(40))
        board.close(pin)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(panel.translationFace)
        XCTAssertTrue(store.history.entries.isEmpty)
        XCTAssertFalse(panel.isVisible)
    }

    func testStreamingWindowExpandsInPlaceAndKeepsTheReader() async throws {
        _ = NSApplication.shared
        let sample = NSImage(size: NSSize(width: 600, height: 200), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            ("FIELD NOTES   /   06" as NSString).draw(at: CGPoint(x: 30, y: 142), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: NSColor.systemBlue])
            ("The forest wakes at first light.\nMist lifts from the valley." as NSString)
                .draw(at: CGPoint(x: 30, y: 35), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 31, weight: .medium), .foregroundColor: NSColor.black])
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var start = false
        var finish = false
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            while !start { try await Task.sleep(for: .milliseconds(10)) }
            let part = "Field notes<<<TRANSLATION>>>田野笔记   /   06\n\n晨光初现，森林苏醒。"
            ChatCompletion.progress?(part)
            while !finish { try await Task.sleep(for: .milliseconds(10)) }
            return part + "薄雾从山谷中升起。"
        })
        let windows = ImageTranslationWindows()
        let saved = store.confirmImageUpload
        store.confirmImageUpload = false
        defer { store.confirmImageUpload = saved }
        let window = windows.open(image, store: store, visibility: AppVisibilityController(), setHotkeyEnabled: { _ in })
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView as? NSHostingView<ImageTranslationView>)
        let session = host.rootView.session
        try await Task.sleep(for: .milliseconds(120))
        try preview(window, name: "waiting.png", center: false)
        let compact = window.frame
        XCTAssertLessThan(compact.width, 500)
        start = true
        for _ in 0..<100 where session.partial.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertGreaterThan(window.frame.width, compact.width)
        XCTAssertEqual(window.frame.midX, compact.midX, accuracy: 1)
        XCTAssertEqual(window.frame.midY, compact.midY, accuracy: 1)
        XCTAssertNil(host.rootView.motion.readerSize)
        try preview(window, name: "streaming.png", center: false)
        func textView(_ view: NSView) -> NSTextView? {
            if let field = view as? NSTextView, field.string.contains("晨光") { return field }
            for child in view.subviews {
                if let match = textView(child) { return match }
            }
            return nil
        }
        let reader = try XCTUnwrap(textView(host))
        reader.setSelectedRange(NSRange(location: 0, length: 4))
        let finalFrame = window.frame
        finish = true
        for _ in 0..<100 where session.sending { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(textView(host) === reader)
        XCTAssertTrue(reader.string.hasSuffix("薄雾从山谷中升起。"))
        XCTAssertEqual(reader.selectedRange(), NSRange(location: 0, length: 4))
        XCTAssertEqual(window.frame, finalFrame)
        store.confirmImageUpload = true
        session.retranslate()
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(window.frame.width, compact.width, accuracy: 1)
        XCTAssertFalse(window.styleMask.contains(.resizable))
        session.cancel()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(window.frame, finalFrame)
    }

    func testCompactImagePromptAndDirectReader() async throws {
        _ = NSApplication.shared
        let sample = NSImage(size: NSSize(width: 600, height: 180), flipped: false) { bounds in
            NSColor(srgbRed: 0.93, green: 0.96, blue: 0.99, alpha: 1).setFill()
            bounds.fill()
            ("FIELD NOTES   /   06" as NSString).draw(at: CGPoint(x: 30, y: 114), withAttributes: [
                .font: NSFont.boldSystemFont(ofSize: 18), .foregroundColor: NSColor.systemBlue])
            ("The forest wakes at first light." as NSString).draw(at: CGPoint(x: 30, y: 52), withAttributes: [
                .font: NSFont.systemFont(ofSize: 32, weight: .medium), .foregroundColor: NSColor.black])
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _, _ in
            calls += 1
            return "The forest wakes at first light.<<<TRANSLATION>>>晨光初现，森林苏醒。"
        })
        let saved = store.confirmImageUpload
        defer { store.confirmImageUpload = saved }
        let windows = ImageTranslationWindows()
        let visibility = AppVisibilityController()
        store.confirmImageUpload = true
        let prompt = windows.open(image, store: store, visibility: visibility, setHotkeyEnabled: { _ in })
        defer { prompt.close() }
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertLessThan(prompt.frame.width, 500)
        XCTAssertLessThan(prompt.frame.height, 210)
        XCTAssertFalse(prompt.styleMask.contains(.resizable))
        XCTAssertEqual(calls, 0)
        try preview(prompt, name: "mac-image-prompt.png")
        store.confirmImageUpload = false
        let direct = windows.open(image, store: store, visibility: visibility, setHotkeyEnabled: { _ in })
        defer { direct.close() }
        for _ in 0..<100 where direct.frame.width < 500 { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertGreaterThan(direct.frame.width, 500)
        XCTAssertTrue(direct.styleMask.contains(.resizable))
        XCTAssertEqual(calls, 1)
        XCTAssertLessThan(prompt.frame.width, 500)
    }

    func testModelSettingsKeepOneSharedKeyAcrossImagePluginChanges() throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(installed: false))
        let view = SettingsView(setHotkeyEnabled: { _ in }, selection: SettingsSelection(.translation))
            .environmentObject(store).environmentObject(AppearanceController())
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 860, height: 570),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        func secureFields(_ view: NSView) -> Int {
            (view is NSSecureTextField ? 1 : 0) + view.subviews.map(secureFields).reduce(0, +)
        }
        for (name, change, enabled) in [("default", nil, false), ("installed", PluginCatalog.Change.install(), true),
                                      ("disabled", .enable(false), false), ("enabled", .enable(true), true)] {
            if let change { try store.changePlugin(.image, change) }
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(store.plugins.enabled(.image), enabled, name)
            XCTAssertEqual(secureFields(host), 1, name)
            XCTAssertEqual(store.imageService.apiKey, "fixture", name)
            XCTAssertEqual(store.imageService.model, store.model, name)
            try preview(window, name: "models-\(name).png")
        }
    }

    func testSettingsPages() throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture())
        for page in SettingsView.Page.allCases {
            let view = SettingsView(setHotkeyEnabled: { _ in }, selection: SettingsSelection(page)).environmentObject(store).environmentObject(AppearanceController())
            let host = NSHostingView(rootView: view)
            let frame = CGRect(x: 0, y: 0, width: 860, height: 570)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(host.fittingSize, frame.size)
            try preview(window, name: "settings-\(page).png")
            window.close()
        }
    }

    func testPinTranslationAndImagePreview() async throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture())
        let board = PinBoard()
        let pin = try board.pinText("The mountains are calling and I must go.")
        defer { board.close(pin) }
        let services = PinServices(recognize: { _ in "" }, translate: { _ in "群山在召唤，我得出发了。" })
        await pin.inspector.run(services)?.value
        let host = NSHostingView(rootView: PinInspectorView(model: pin.inspector, services: { services }, pinText: { _ in }))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 430, height: 450), styleMask: [.titled,.closable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.width, 430)
        try preview(window, name: "pin-reader.png")
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let pending = TranslationStore.Preview(image: try XCTUnwrap(bitmap.cgImage))
        let view = ImageUploadPreview(pending: pending, configure: {}).environmentObject(store)
        window.contentView = NSHostingView(rootView: view)
        window.setContentSize(NSSize(width: 810, height: 450))
        try preview(window, name: "confirm.png")
        window.close()
    }

    func testPictureFitsAtNativeScaleOrShrinksToAvailableArea() {
        let available = CGSize(width: 424, height: 324)
        XCTAssertEqual(PicturePane.fit(CGSize(width: 800, height: 600), scale: 2, available: available), 1)
        XCTAssertEqual(PicturePane.fit(CGSize(width: 800, height: 600), scale: 1, available: available), 0.5)
        XCTAssertEqual(PicturePane.fit(CGSize(width: 200, height: 1200), scale: 2, available: available), 0.5)
    }

    func testEmptyAndFloatingReader() throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(installed: false))
        let window = NSWindow(contentRect: CGRect(x: 0,y: 0,width: 900,height: 510), styleMask: [.titled,.closable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        AppVisibilityController.styleWorkbench(window)
        let content = ContentView(capture: {}, recognize: {}, pin: {}, pinClipboard: {}, pinImage: { _ in },
                                  pinText: { _ in }, setHotkeyEnabled: { _ in })
            .environmentObject(store).environmentObject(AppVisibilityController()).environmentObject(AppearanceController())
        window.contentView = NSHostingView(rootView: content)
        try preview(window, name: "empty.png")
        window.close()
        let result = TranslationDisplayResult(source: "The mountains are calling and I must go.", translation: "群山在召唤，我得出发了。")
        let panel = NSPanel(contentRect: CGRect(x: 0,y: 0,width: 490,height: 270),
                            styleMask: [.titled,.utilityWindow,.closable,.resizable], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.titlebarAppearsTransparent = true
        let host = NSHostingView(rootView: FloatingTranslationView(result: result, store: store, pinText: { _ in }))
        panel.contentView = host
        host.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(host.fittingSize.width, 490)
        try preview(panel, name: "floating.png")
        panel.close()
    }

    func testWorkbenchAtCompactAndRegularWidths() throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture())
        store.source = "At dusk, the last light slipped behind the mountains. For a few minutes, the whole valley seemed to hold its breath."
        store.translation = "暮色降临，最后一缕阳光隐入群山。那几分钟里，整座山谷仿佛都屏住了呼吸。"
        let content = ContentView(capture: {}, recognize: {}, pin: {}, pinClipboard: {}, pinImage: { _ in }, pinText: { _ in },
                                  setHotkeyEnabled: { _ in })
            .environmentObject(store)
            .environmentObject(AppVisibilityController()).environmentObject(AppearanceController())
        for width in [560, 810, 880, 1100] {
            let frame = CGRect(x: 0, y: 0, width: width, height: width == 560 ? 600 : 510)
            let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            AppVisibilityController.styleWorkbench(window)
            window.setFrame(frame, display: false)
            let host = NSHostingView(rootView: content)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.fittingSize.width, frame.width)
            XCTAssertEqual(host.bounds.size, frame.size)
            if width == 1100 { window.appearance = NSAppearance(named: .darkAqua) }
            try preview(window, name: "mac-\(width).png")
            window.close()
        }
    }
}
