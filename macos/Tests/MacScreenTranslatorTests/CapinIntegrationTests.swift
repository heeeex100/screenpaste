import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class CapinIntegrationTests: XCTestCase {
    func testSmartPinClickDragAndRepeat() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let target = CGRect(x: 100, y: 150, width: 320, height: 200)
        let previous = CGRect(x: 30, y: 20, width: 200, height: 100)
        let smart = SmartCapture(screen: screen.frame, desktopTop: screen.frame.maxY, windows: [
            .init(frame: CGRect(x: screen.frame.minX + 100, y: screen.frame.height - 350, width: 320, height: 200), pid: -1)
        ])
        for mode in ["click", "drag", "repeat", "return"] {
            var frames: [CGRect] = []
            let panel = SelectionOverlay(screen: screen, snapshot: try sample(), action: .pinImage,
                                         smart: smart, previous: previous) { result, frame in
                if result != nil { frames.append(frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)) }
            }
            defer { panel.orderOut(nil) }
            let view = try XCTUnwrap(panel.contentView)
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            }
            view.mouseMoved(with: try mouse(.mouseMoved, 120, 200))
            if mode == "repeat" {
                panel.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "r",
                    charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15)))
                XCTAssertEqual(frames, [previous])
                continue
            }
            view.mouseDown(with: try mouse(.leftMouseDown, 120, 200))
            if mode != "click" { view.mouseDragged(with: try mouse(.leftMouseDragged, 220, 280)) }
            view.mouseUp(with: try mouse(.leftMouseUp, mode == "drag" ? 220 : 121, mode == "drag" ? 280 : 201))
            if mode == "return" { XCTAssertTrue(frames.isEmpty) }
            else { XCTAssertEqual(frames, [mode == "click" ? target : CGRect(x: 120, y: 200, width: 100, height: 80)]) }
        }
    }

    func testSmartCaptureClipsWindowToSecondaryScreen() {
        let smart = SmartCapture(screen: CGRect(x: -1200, y: -200, width: 1200, height: 900), desktopTop: 1000, windows: [])
        XCTAssertEqual(smart.local(CGRect(x: -100, y: 400, width: 300, height: 200)),
                       CGRect(x: 1100, y: 600, width: 100, height: 200))
    }

    func testPinFirstKeepsOriginalUntilExplicitCopyOrExport() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = PinBoard()
        let pasteboard = NSPasteboard.withUniqueName()
        board.pasteboard = pasteboard
        defer {
            for pin in board.pins { board.close(pin) }
            pasteboard.releaseGlobally()
        }
        for index in 0..<3 {
            let overlay = SelectionOverlay(screen: screen, snapshot: try sample(), action: .pinImage,
                                           pasteboard: pasteboard) { result, frame in
                guard let result else { return }
                XCTAssertEqual(result.kind, .pinImage)
                if let pin = try? board.pinImage(result.image) {
                    board.reveal(pin, at: frame)
                }
            }
            let view = try XCTUnwrap(overlay.contentView)
            XCTAssertTrue(view.subviews.isEmpty)
            if index == 1 { overlay.cancelOperation(nil); XCTAssertEqual(board.pins.count, 1); continue }
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let point = type == .leftMouseDown ? CGPoint(x: 100, y: 200) : CGPoint(x: 300, y: 100)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: overlay.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if type == .leftMouseDown { view.mouseDown(with: event) } else { view.mouseUp(with: event) }
            }
            XCTAssertEqual(board.pins.count, index == 0 ? 1 : 2)
        }
        let pin = try XCTUnwrap(board.pins.last)
        XCTAssertTrue(pin.panel.isVisible)
        XCTAssertEqual(pin.contentFrame, CGRect(x: screen.frame.minX+100, y: screen.frame.minY+100, width: 200, height: 100))
        let surface = try XCTUnwrap(pin.panel.contentView)
        XCTAssertNotNil(surface.menu?.item(withTitle: "保存图片…"))
        XCTAssertNotNil(surface.menu?.item(withTitle: "本地取字…"))
        XCTAssertNil(surface.menu?.item(withTitle: "本地识别与翻译…"))
        XCTAssertNil(surface.menu?.item(withTitle: "图片翻译…"))
        board.imageTranslationEnabled = true
        XCTAssertNotNil(surface.menu?.item(withTitle: "图片翻译…"))
        board.imageTranslationEnabled = false
        XCTAssertNil(surface.menu?.item(withTitle: "图片翻译…"))
        XCTAssertNil(pasteboard.data(forType: .png))
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1))
        surface.mouseDown(with: event)
        let png = try XCTUnwrap(pasteboard.data(forType: .png))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        try ImageExport.write(try XCTUnwrap(pin.content.image), to: file)
        XCTAssertEqual(try Data(contentsOf: file), png)
        XCTAssertEqual(board.pins.count, 2)
    }

    func testCaptureFirstWithSyntheticScreen() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let size = screen.frame.size
        let rect = CGRect(x: 120, y: 132, width: 452, height: 126)
        let image = NSImage(size: size, flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            let title: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 24), .foregroundColor: NSColor.black]
            let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 18), .foregroundColor: NSColor.darkGray]
            ("Field notes" as NSString).draw(at: CGPoint(x: 139, y: 310), withAttributes: title)
            ("Light moves across the valley, tracing each ridge\nin a different shade of blue." as NSString)
                .draw(at: CGPoint(x: 139, y: 174), withAttributes: body)
            return true
        }
        let snapshot = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let board = PinBoard()
        let old = try board.pinImage(sample())
        old.panel.setFrame(rect, display: false)
        defer { board.close(old) }
        for attempt in 0..<5 {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            var results = [OutputKind?]()
            let overlay = SelectionOverlay(screen: screen, snapshot: snapshot, action: .copyImage,
                                           allowTranslation: attempt == 4, pasteboard: pasteboard) { result, _ in
                results.append(result?.kind)
            }
            let view = try XCTUnwrap(overlay.contentView)
            let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first)
            func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ clicks: Int = 1) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [],
                                                  timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: clicks, pressure: 1))
            }
            func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
                try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                    timestamp: 0, windowNumber: overlay.windowNumber, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
            }
            view.mouseDown(with: try mouse(.leftMouseDown, size.width-150, 2))
            view.mouseUp(with: try mouse(.leftMouseUp, size.width-3, 92))
            XCTAssertGreaterThan(bar.frame.minY, 92)
            XCTAssertTrue(view.bounds.contains(bar.frame))
            view.rightMouseDown(with: try mouse(.rightMouseDown, 5, 5))
            XCTAssertTrue(bar.isHidden)
            view.keyDown(with: try key(36))
            view.mouseDown(with: try mouse(.leftMouseDown, rect.minX, rect.maxY))
            view.mouseDragged(with: try mouse(.leftMouseDragged, rect.maxX, rect.minY))
            XCTAssertTrue(bar.isHidden)
            view.mouseUp(with: try mouse(.leftMouseUp, rect.maxX, rect.minY))
            XCTAssertFalse(bar.isHidden)
            XCTAssertLessThan(bar.frame.maxY, rect.minY)
            if size.width >= 1000 {
                let copy = try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? NSButton }
                    .first { $0.title.hasPrefix("复制") })
                XCTAssertEqual(view.convert(copy.bounds, from: copy).midX, rect.maxX, accuracy: 2)
            }
            XCTAssertTrue(results.isEmpty)
            XCTAssertNil(pasteboard.data(forType: .png))
            let preview = bar.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "确认翻译" }
            XCTAssertEqual(preview != nil, attempt == 4)
            switch attempt {
            case 0: view.keyDown(with: try key(36))
            case 1: XCTAssertTrue(overlay.performKeyEquivalent(with: try key(8, .command)))
            case 2: view.keyDown(with: try key(53))
            case 3:
                view.mouseDown(with: try mouse(.leftMouseDown, 210, 177))
                view.mouseUp(with: try mouse(.leftMouseUp, 210, 177))
                view.mouseDown(with: try mouse(.leftMouseDown, 210, 177, 2))
            default:
                if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
                    view.layoutSubtreeIfNeeded()
                    let area = CGRect(x: 78, y: 38, width: min(size.width - 78, 942), height: 318)
                    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: area))
                    view.cacheDisplay(in: area, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("capture.png"))
                }
                try XCTUnwrap(preview).performClick(nil)
            }
            overlay.cancelOperation(nil)
            if attempt == 2 || attempt == 4 {
                XCTAssertEqual(results, [attempt == 2 ? nil : .translate])
                XCTAssertNil(pasteboard.data(forType: .png))
            } else {
                XCTAssertEqual(results, [.copyImage])
                let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(pasteboard.data(forType: .png))))
                let expected = try XCTUnwrap(ScreenCapture.crop(displayImage: snapshot, selection: rect, screenSize: size))
                XCTAssertEqual(rep.pixelsWide, expected.width)
                XCTAssertEqual(rep.pixelsHigh, expected.height)
                XCTAssertGreaterThan(try XCTUnwrap(rep.colorAt(x: 4, y: 4)?.redComponent), 0.98)
            }
        }
    }

    func testHistoryRestoresPixelsWithFreshLifetime() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        for index in 0..<10 { board.close(try board.pinText("样例 \(index)")) }
        let original = try board.pinImage(sample())
        board.close(original)
        XCTAssertEqual(board.recent.count, 10)
        XCTAssertEqual(board.recent.last?.content.text, "样例 1")
        XCTAssertTrue(original.lifetime.isCancellationRequested)
        let menu = NSMenu()
        board.menuNeedsUpdate(menu)
        let item = try XCTUnwrap(menu.items.first { $0.title.contains("400 × 300") })
        board.reopen(item)
        let restored = try XCTUnwrap(board.pins.first)
        XCTAssertFalse(restored.lifetime.isCancellationRequested)
        XCTAssertTrue(restored.content.image === original.content.image)
        XCTAssertEqual(board.recent.count, 9)
        board.clearHistory()
        XCTAssertTrue(board.recent.isEmpty)
        XCTAssertTrue(restored.panel.isVisible)
        board.close(restored)
    }

    func testPinManagementRestoresInteraction() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let pin = try board.pinText("离线样例")
        board.reveal(pin, at: CGRect(x: 90, y: 90, width: 240, height: 80))
        let item = try XCTUnwrap(pin.panel.contentView?.menu?.items.first { $0.title.contains("鼠标穿透") })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertTrue(pin.panel.ignoresMouseEvents)
        board.hideAll()
        XCTAssertFalse(pin.panel.isVisible)
        board.showAll()
        board.restoreClicks()
        XCTAssertFalse(pin.panel.ignoresMouseEvents)
        XCTAssertTrue(pin.panel.isVisible)
        XCTAssertTrue(board.recent.isEmpty)
        board.close(pin)
    }

    private func sample() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        return try XCTUnwrap(context.makeImage())
    }

    func testPinOCRRemainsLocalEvenOnRetry() async throws {
        let board = PinBoard()
        let pin = try board.pinImage(sample())
        let inspector = pin.inspector
        var attempts = 0
        let store = TranslationStore(apiKey: "fixture", translationOperation: { _,_,_,_,_ in
            XCTFail("取字不应发送文字"); return ""
        }, imageRecognitionOperation: { _, config in
            guard case .local = config else { XCTFail("Unexpected upload"); return "" }
            attempts += 1
            return "mistkae"
        })
        store.source = "工作台"
        store.translation = "保留原译文"
        await inspector.run(store.pinServices())?.value
        XCTAssertEqual(inspector.source, "mistkae")
        inspector.source = "corrected"
        await inspector.run(store.pinServices())?.value
        XCTAssertEqual(attempts, 2)
        XCTAssertEqual(inspector.translation, "")
        board.close(pin)
        XCTAssertEqual(store.source, "工作台")
        XCTAssertEqual(store.translation, "保留原译文")
    }

    func testConcurrentPinsRejectClosedAndEditedResults() async throws {
        let board = PinBoard()
        let first = try board.pinText("first"), second = try board.pinText("second")
        let a = first.inspector, b = second.inspector
        let started = expectation(description: "both requests started")
        started.expectedFulfillmentCount = 2
        var pending = [String: CheckedContinuation<String, Never>]()
        let service = PinServices(recognize: { _ in "" }, translate: { text in
            await withCheckedContinuation { continuation in
                pending[text] = continuation
                started.fulfill()
            }
        })
        let oldA = a.run(service)
        let oldB = b.run(service)
        await fulfillment(of: [started], timeout: 2)
        board.close(first)
        XCTAssertTrue(oldA?.isCancelled == true)
        XCTAssertFalse(second.job.isCancellationRequested)
        b.source = "corrected"
        await b.run(PinServices(recognize: { _ in "" }, translate: { _ in "新结果" }))?.value
        pending.values.forEach { $0.resume(returning: "迟到") }
        await oldA?.value
        await oldB?.value
        XCTAssertTrue(a.translation.isEmpty)
        XCTAssertEqual(b.translation, "新结果")
        XCTAssertFalse(b.busy)
        board.close(second)
    }

    func testNoKeyStillAllowsPinCopyAndKeepsSourceOnFailure() async throws {
        let board = PinBoard()
        let pin = try board.pinText("copy me")
        let model = pin.inspector
        let store = TranslationStore(apiKey: "", translationOperation: { _, _, _, _, _ in
            XCTFail("No request without credentials"); return ""
        })
        await model.run(store.pinServices())?.value
        XCTAssertEqual(model.source, "copy me")
        XCTAssertTrue(model.message.contains("密钥"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pin.content.copy(to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "copy me")
        let image = try board.pinImage(sample())
        XCTAssertTrue(image.content.copy(to: pasteboard))
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 400)
        board.close(image)
        board.close(pin)
    }

    func testOversizePinFitsNegativeScreenWithoutDistortion() {
        let screen = CGRect(x: -1200, y: 90, width: 1200, height: 780)
        let result = PinPlacement.beside(CGRect(x: -20, y: 102, width: 0, height: 0),
                                         size: CGSize(width: 3000, height: 1500), in: screen)
        XCTAssertTrue(screen.contains(result))
        XCTAssertEqual(result.width / result.height, 2, accuracy: 0.001)
    }

    func testThreeShortcutsKeepOriginalIDsAndConflictIsolation() {
        XCTAssertEqual(HotKeyAction.capture.id, 1)
        XCTAssertEqual(HotKeyAction.clipboard.id, 2)
        XCTAssertEqual(HotKeyAction.screenshot.id, 4)
        XCTAssertNil(HotKeyAction(rawValue: 3))
        var active = Set<HotKeyAction>()
        let shortcuts = [HotKeyAction.capture: HotKeyShortcut(keyCode: 17, modifiers: 1),
                         .clipboard: .init(keyCode: 9, modifiers: 1), .screenshot: .init(keyCode: 7, modifiers: 1)]
        let registry = HotKeyRegistry<HotKeyAction>(shortcuts: shortcuts, register: { action, _ in
            guard action != .screenshot else { return nil }
            active.insert(action)
            return action
        }, unregister: { active.remove($0) })
        XCTAssertEqual(registry.setEnabled(true).count, 1)
        XCTAssertNotNil(registry.update(.screenshot, to: shortcuts[.capture]!))
        XCTAssertEqual(active, [.capture, .clipboard])
    }

    func testOverlayAcceptsEscapeWithoutChangingForegroundApp() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        var cancellations = 0
        let overlay = SelectionOverlay(screen: screen, snapshot: try sample(), action: .pinImage) { result, _ in
            XCTAssertNil(result)
            cancellations += 1
        }
        defer { overlay.orderOut(nil) }
        XCTAssertTrue(overlay.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(overlay.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        XCTAssertEqual(overlay.animationBehavior, .none)
        // NSApp.isActive 也会反映面板的键盘焦点，前台应用以工作区为准。
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        overlay.present()
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, foreground)
        XCTAssertTrue(overlay.firstResponder === overlay.contentView)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
            characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        overlay.sendEvent(escape)
        XCTAssertFalse(overlay.isVisible)
        XCTAssertEqual(cancellations, 1)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, foreground)
    }

    func testSelectionReleaseDefaultAndCancellationWithSyntheticFrame() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        for (mode, repin) in [(OutputKind.pinImage, false), (.scroll, false), (.translate, false), (.recognizeOnly, true), (.recognizeOnly, false)] {
            var results = [OutputKind?]()
            let overlay = SelectionOverlay(screen: screen, snapshot: try sample(), action: mode) { result, _ in
                results.append(result?.kind)
            }
            let view = try XCTUnwrap(overlay.contentView)
            func event(_ type: NSEvent.EventType, _ position: CGPoint) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: position, modifierFlags: [],
                                                  timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 10, y: 20)))
            view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 210, y: 140)))
            if mode == .pinImage || mode == .translate || mode == .scroll {
                XCTAssertEqual(results, [mode])
            } else {
                XCTAssertTrue(results.isEmpty)
                let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first)
                XCTAssertFalse(bar.isHidden)
                XCTAssertGreaterThan(bar.frame.width, 100)
                if repin {
                    let pin = try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? NSButton }.first)
                    pin.performClick(nil)
                    XCTAssertEqual(results, [.pinImage])
                } else {
                    overlay.cancelOperation(nil)
                    XCTAssertEqual(results, [nil])
                }
            }
            overlay.cancelOperation(nil)
            XCTAssertEqual(results.count, 1)
        }
    }
}
