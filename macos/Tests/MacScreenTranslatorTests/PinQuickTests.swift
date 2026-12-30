import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinQuickTests: XCTestCase {
    private func sample(_ board: PinBoard) throws -> ScreenPin {
        _ = NSApplication.shared
        let image = NSImage(size: CGSize(width: 480, height: 240), flipped: false) { bounds in
            NSColor.black.setFill()
            bounds.fill()
            NSColor.white.setFill()
            CGRect(x: 0, y: 120, width: 480, height: 120).fill()
            return true
        }
        let pin = try board.pinImage(XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        board.reveal(pin, at: CGRect(x: screen.midX - 120, y: screen.midY - 60, width: 240, height: 120))
        pin.panel.contentView?.layoutSubtreeIfNeeded()
        return pin
    }

    private func mouse(_ panel: NSWindow, _ type: NSEvent.EventType, _ point: CGPoint,
                       flags: NSEvent.ModifierFlags = []) throws {
        panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
            eventNumber: 1, clickCount: 1, pressure: 1)))
    }

    func testEdgeSlotsAndPreviewPlacement() throws {
        let area = CGRect(x: -1360, y: 54, width: 1360, height: 820)
        let size = CGSize(width: 450, height: 260)
        var slots: [CGRect] = []
        XCTAssertNil(PinEdge.near(CGPoint(x: -160, y: 130), in: area))
        for edge in PinEdge.allCases {
            for _ in 0..<3 {
                let slot = try XCTUnwrap(edge.slot(near: CGPoint(x: 0, y: area.maxY), in: area, occupied: slots))
                XCTAssertTrue(area.contains(slot))
                XCTAssertFalse(slots.contains(where: { $0.intersects(slot) }))
                let origin = edge.origin(for: size, by: slot, in: area)
                XCTAssertTrue(area.contains(CGRect(origin: origin, size: size)))
                slots.append(slot)
            }
        }
    }

    func testShelfRequiresClickOrDragToRestore() throws {
        let board = PinBoard()
        let a = try sample(board)
        let b = try sample(board)
        defer { board.close(a); board.close(b) }
        let area = try XCTUnwrap(a.panel.screen).visibleFrame
        let edge = CGPoint(x: area.minX + 2, y: area.midY)
        func park(_ panel: PinPanel) throws -> PinShelf {
            try mouse(panel, .leftMouseDown, CGPoint(x: 110, y: 62))
            try mouse(panel, .leftMouseDragged, panel.convertPoint(fromScreen: edge))
            try mouse(panel, .leftMouseUp, panel.convertPoint(fromScreen: edge))
            return try XCTUnwrap(panel.shelf)
        }
        let first = try park(a.panel)
        let second = try park(b.panel)
        XCTAssertFalse(first.tab.frame.intersects(second.tab.frame))
        XCTAssertTrue(first.tab.isVisible && second.tab.isVisible)
        XCTAssertFalse(a.panel.isVisible)
        let suspended = board.suspendVisiblePins()
        XCTAssertEqual(suspended.count, 2)
        XCTAssertFalse(first.tab.isVisible || second.tab.isVisible)
        board.restoreSuspended(suspended)
        XCTAssertFalse(a.panel.isVisible)
        XCTAssertTrue(area.contains(a.panel.frame))
        let before = a.panel.frame
        try mouse(first.tab, .leftMouseDown, CGPoint(x: 14, y: 33))
        XCTAssertFalse(a.panel.isVisible)
        try mouse(first.tab, .leftMouseDragged, CGPoint(x: 126, y: 39))
        try mouse(first.tab, .leftMouseUp, CGPoint(x: 126, y: 39))
        XCTAssertNil(a.panel.shelf)
        XCTAssertFalse(first.tab.isVisible)
        XCTAssertEqual(a.panel.frame, before.offsetBy(dx: 112, dy: 6))
        board.hideAll()
        board.showAll()
        XCTAssertTrue(second.tab.isVisible)
        board.locatePin(b.id)
        XCTAssertNil(b.panel.shelf)
        XCTAssertTrue(b.panel.isVisible)
        XCTAssertFalse(second.tab.isVisible)
        let again = try park(b.panel)
        try mouse(again.tab, .leftMouseDown, CGPoint(x: 14, y: 33))
        XCTAssertFalse(b.panel.isVisible)
        try mouse(again.tab, .leftMouseUp, CGPoint(x: 14, y: 33))
        XCTAssertTrue(b.panel.isVisible)
        XCTAssertNil(b.panel.shelf)
        XCTAssertFalse(again.tab.isVisible)
        let last = try park(b.panel)
        board.close(b)
        XCTAssertFalse(last.tab.isVisible)
    }

    func testTemporaryPassThroughResetsAndRespectsPersistentMode() throws {
        let board = PinBoard()
        let pin = try sample(board)
        defer { board.close(pin) }
        let panel = pin.panel
        panel.setLookingThrough(true, animated: false)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertLessThan(panel.alphaValue, 0.25)
        panel.setLookingThrough(false, animated: false)
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.alphaValue, 1)
        panel.ignoresMouseEvents = true
        panel.setLookingThrough(true)
        panel.setLookingThrough(false)
        XCTAssertTrue(panel.ignoresMouseEvents)
        board.restoreClicks()
        panel.setLookingThrough(true, animated: false)
        board.hideAll()
        board.showAll()
        XCTAssertFalse(panel.ignoresMouseEvents)
        XCTAssertEqual(panel.alphaValue, 1)
        board.edit(pin, tool: .pen)
        panel.setLookingThrough(true)
        XCTAssertFalse(panel.ignoresMouseEvents)
        panel.inlineCanvas?.cancelOperation(nil)
    }

    func testLargerCloseButtonClosesOnlyThisPin() throws {
        let board = PinBoard()
        let pin = try sample(board)
        defer { if pin.isVisible { board.close(pin) } }
        let surface = try XCTUnwrap(pin.panel.contentView)
        let close = try XCTUnwrap(surface.subviews.compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "关闭贴图" })
        XCTAssertGreaterThanOrEqual(close.frame.width, 32)
        XCTAssertGreaterThanOrEqual(close.frame.height, 32)
        func hover(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.enterExitEvent(with: type, location: close.frame.origin,
                modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil,
                eventNumber: 0, trackingNumber: 0, userData: nil))
        }
        surface.mouseExited(with: try hover(.mouseExited))
        XCTAssertTrue(close.isHidden)
        surface.mouseEntered(with: try hover(.mouseEntered))
        XCTAssertFalse(close.isHidden)
        XCTAssertTrue(surface.hitTest(CGPoint(x: 31, y: surface.bounds.maxY - 18)) === close)
        board.reveal(pin, at: CGRect(x: 160, y: 180, width: 420, height: 29))
        surface.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(close.frame.width, 24)
        XCTAssertTrue(surface.bounds.contains(close.frame))
        XCTAssertEqual(close.frame.width, close.frame.height)
        close.performClick(nil)
        XCTAssertFalse(pin.isVisible)
        XCTAssertTrue(board.pins.isEmpty)
    }

    func testShiftDragMovesPinAndOnlyExplicitTranslationUsesWholeImage() async throws {
        let board = PinBoard()
        let paste = NSPasteboard.withUniqueName()
        board.pasteboard = paste
        let pin = try sample(board)
        let panel = pin.panel
        let image = try XCTUnwrap(pin.content.image)
        var uploads: [CGImage] = []
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(),
            imageRecognitionOperation: { crop, _ in
                uploads.append(crop)
                return "sky<<<TRANSLATION>>>天空"
            })
        let confirm = store.confirmImageUpload
        defer { store.confirmImageUpload = confirm; board.close(pin); paste.releaseGlobally() }
        store.confirmImageUpload = true
        board.imageTranslationEnabled = true
        board.makeTranslation = { source, _ in ImageTranslationSession(source, store: store) }
        let menu = try XCTUnwrap(panel.contentView?.menu)
        XCTAssertFalse(menu.items.contains { $0.title.contains("局部翻译") })
        let origin = panel.frame.origin
        let change = paste.changeCount
        try mouse(panel, .leftMouseDown, CGPoint(x: 150, y: 90), flags: .shift)
        try mouse(panel, .leftMouseDragged, CGPoint(x: 170, y: 90), flags: .shift)
        try mouse(panel, .leftMouseUp, CGPoint(x: 150, y: 90), flags: .shift)
        XCTAssertEqual(panel.frame.origin.x, origin.x + 20)
        XCTAssertNil(panel.translationFace)
        XCTAssertEqual(paste.changeCount, change)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "图片翻译…" }))
        let session = try XCTUnwrap(panel.translationFace?.session)
        XCTAssertTrue(session.confirming)
        XCTAssertTrue(uploads.isEmpty)
        let task = try XCTUnwrap(session.send(.init(store)))
        await task.value
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(uploads.first?.width, image.width)
        XCTAssertEqual(uploads.first?.height, image.height)
        board.imageTranslationEnabled = false
        XCTAssertNil(panel.translationFace)
        XCTAssertTrue(pin.content.image === image)
    }
}
