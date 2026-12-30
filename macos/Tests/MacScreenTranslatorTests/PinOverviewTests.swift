import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinOverviewTests: XCTestCase {
    func testStatusBarEntry() throws {
        _ = NSApplication.shared
        let delegate = AppDelegate(store: TranslationStore(apiKey: ""))
        delegate.setupStatusItem()
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        let menu = try XCTUnwrap(delegate.statusItem?.menu)
        XCTAssertTrue(menu.items.contains { $0.title.hasPrefix("贴图总览") })
    }
}

extension PinOverviewTests {
    func testCenteredGridAndOverflow() {
        for width in [540, 1352, 2560] {
            for count in [1, 2, 3, 5, 8, 17, 64] {
                let size = CGSize(width: width, height: 680)
                let grid = OverviewGrid(count: count, viewport: size)
                var frames = [CGRect]()
                for i in 0..<count {
                    let point = grid.center(i)
                    let box = CGRect(x: point.x - grid.cell.width / 2, y: point.y - grid.cell.height / 2,
                                     width: grid.cell.width, height: grid.cell.height).insetBy(dx: 1, dy: 1)
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: size.width, height: grid.height).contains(box))
                    XCTAssertFalse(frames.contains(where: { $0.intersects(box) }))
                    frames.append(box)
                }
                XCTAssertEqual(frames.last!.maxX + frames[(count - 1) / grid.columns * grid.columns].minX,
                               size.width, accuracy: 0.01)
                if count == 64 { XCTAssertGreaterThan(grid.height, size.height) }
            }
        }
    }

    func testOverviewShortcutNeverStealsExistingBinding() {
        let key = HotKeyShortcut(keyCode: 35, modifiers: 123)
        var active = [HotKeyAction]()
        let registry = HotKeyRegistry(shortcuts: [.overview: key, .screenshot: key], register: { action, _ in
            active.append(action)
            return action
        }, unregister: { _ in })
        XCTAssertEqual(registry.setEnabled(true).count, 1)
        XCTAssertEqual(active, [.screenshot])
    }

    func testMenuEscapeReopenAndSelectHiddenPin() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let delegate = AppDelegate(store: TranslationStore(apiKey: ""))
        delegate.setupStatusItem()
        let board = delegate.pinBoard
        defer {
            delegate.overview?.dismiss(immediately: true)
            for pin in board.pins { board.close(pin) }
            delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        }
        let normal = try board.pinText("设计评审\n\n检查文字清晰度、夜间对比度和多屏布局。")
        let hidden = try board.pinText("第二轮反馈")
        let shelf = try board.pinText("周五 14:30\n\n项目同步")
        board.reveal(normal, at: CGRect(x: 100, y: 100, width: 330, height: 190))
        normal.panel.ignoresMouseEvents = true
        board.reveal(shelf, at: CGRect(x: 160, y: 180, width: 310, height: 160))
        shelf.panel.finishMove?(CGPoint(x: screen.visibleFrame.minX, y: screen.visibleFrame.midY))
        let tab = try XCTUnwrap(shelf.panel.shelf)
        let existing = board.pins.map(\.contentFrame)
        let menu = try XCTUnwrap(delegate.statusItem?.menu)
        let index = try XCTUnwrap(menu.items.firstIndex { $0.title.hasPrefix("贴图总览") })
        menu.performActionForItem(at: index)
        let panel = try XCTUnwrap(delegate.overview)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(panel.isVisible)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: 53))
        panel.sendEvent(escape)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertNil(delegate.overview)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(board.pins.map(\.contentFrame), existing)
        XCTAssertTrue(normal.panel.ignoresMouseEvents)
        XCTAssertTrue(shelf.panel.shelf === tab)
        XCTAssertFalse(hidden.isVisible)
        delegate.toggleOverview()
        try await Task.sleep(for: .milliseconds(300))
        let reopened = try XCTUnwrap(delegate.overview)
        let editor = try XCTUnwrap(reopened.firstResponder as? NSTextView)
        editor.insertText("第二轮", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await Task.sleep(for: .milliseconds(280))
        reopened.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: reopened.windowNumber, context: nil,
            characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertTrue(hidden.isVisible)
        XCTAssertTrue(normal.panel.ignoresMouseEvents)
        XCTAssertTrue(shelf.panel.shelf === tab)
        delegate.toggleOverview()
        delegate.toggleOverview()
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertNil(delegate.overview)
    }

    func testLocalSearchFavoriteAndClose() async throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let a = try board.pinText("light and shadow")
        let b = try board.pinText("second")
        defer { for pin in board.pins { board.close(pin) } }
        b.name = "Light"
        board.changeFavorite(a)
        XCTAssertEqual(board.overviewMatches("LIGHT", favorites: false, found: [:]), [b, a])
        XCTAssertEqual(board.overviewMatches("light", favorites: true, found: [:]), [a])
        board.close(a)
        XCTAssertTrue(board.recent.first?.favorite == true)
        XCTAssertFalse(b.isVisible)
    }
}

extension PinOverviewTests {
    func testMixedPreviewsAndSelection() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = PinBoard()
        defer { for pin in board.pins { board.close(pin) } }
        let base = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/design")
        for (file, name) in [("capin-mac-day", "翻译工作台"), ("capin-mac-editor-night", "标注工具"),
                             ("capin-mac-appearance", "外观设置")] {
            let url = base.appendingPathComponent(file + ".png")
            let image = try XCTUnwrap(NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let pin = try board.pinImage(image)
            pin.name = name
            if board.pins.count == 2 { board.changeFavorite(pin) }
            else { board.reveal(pin, at: CGRect(origin: CGPoint(x: 120, y: 140), size: pin.contentFrame.size)) }
        }
        let note = try board.pinText("设计评审   /   周五 14:30\n\n检查文字清晰度、夜间对比度和多屏布局。\n\n⌃ ⇧ P    贴图总览")
        note.name = "本周安排"
        var dismissed = false
        let panel = PinOverviewPanel(board: board, screen: screen) { dismissed = true }
        defer { panel.dismiss(immediately: true) }
        panel.present()
        try await Task.sleep(for: .milliseconds(950))
        XCTAssertTrue(panel.isVisible)
        if let folder = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
            try await Task.sleep(for: .milliseconds(1500))
            panel.displayIfNeeded()
            let view = try XCTUnwrap(panel.contentView?.subviews.first)
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to:
                URL(fileURLWithPath: folder).appendingPathComponent("overview.png"))
        }
        let grid = OverviewGrid(count: 4, viewport: CGSize(width: panel.frame.width - 64, height: panel.frame.height - 140))
        let point = grid.center(0)
        let location = CGPoint(x: point.x + 32, y: panel.frame.height - point.y - 86)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(dismissed)
        XCTAssertTrue(note.isVisible)
        XCTAssertFalse(board.pins[1].isVisible)
        let image = board.pins[0]
        board.edit(image, tool: .pen)
        XCTAssertTrue(image.isEditing)
        board.services = { PinServices(recognize: { _ in XCTFail("正在编辑的原图不能参与搜索"); return "" },
                                       translate: { _ in XCTFail(); return "" }) }
        let result = await board.searchText(for: image)
        XCTAssertNil(result)
    }
}

extension PinOverviewTests {
    func testPointerMoveReachesWidePreviewActionsWithoutPriorEnter() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = PinBoard()
        let other = try board.pinText("保持不变")
        defer { for pin in board.pins { board.close(pin) } }
        let context = try XCTUnwrap(CGContext(data: nil, width: 480, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 240))
        let pin = try board.pinImage(try XCTUnwrap(context.makeImage()))
        let panel = PinOverviewPanel(board: board, screen: screen) {}
        defer { panel.dismiss(immediately: true) }
        panel.present()
        try await Task.sleep(for: .milliseconds(500))
        let grid = OverviewGrid(count: 2, viewport: CGSize(width: panel.frame.width - 64, height: panel.frame.height - 140))
        let origin = grid.center(0)
        let center = CGPoint(x: origin.x + 32, y: panel.frame.height - origin.y - 86)
        let halfHeight = min((grid.cell.width - 40) / 4, (grid.cell.height - 68) / 2)
        let corner = CGPoint(x: center.x + halfHeight * 2, y: center.y + halfHeight + 16)
        func send(_ type: NSEvent.EventType, _ location: CGPoint) throws {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        try send(.mouseMoved, center)
        for dx in [58, 24] {
            let button = CGPoint(x: corner.x - CGFloat(dx), y: corner.y - 24)
            try send(.mouseMoved, button)
            try await Task.sleep(for: .milliseconds(210))
            try send(.leftMouseDown, button)
            try send(.leftMouseUp, button)
            try await Task.sleep(for: .milliseconds(220))
            XCTAssertTrue(panel.isVisible)
            XCTAssertTrue(pin.favorite)
            XCTAssertFalse(other.favorite)
        }
        XCTAssertEqual(board.pins, [other])
        XCTAssertFalse(other.isVisible)
    }
}
