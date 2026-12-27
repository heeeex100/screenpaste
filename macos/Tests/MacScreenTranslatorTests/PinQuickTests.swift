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

    func testRegionUploadCopyCancel() async throws {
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
        func select() throws {
            try mouse(panel, .leftMouseDown, CGPoint(x: 180, y: 110), flags: .shift)
            try mouse(panel, .leftMouseDragged, CGPoint(x: 60, y: 70))
            try mouse(panel, .leftMouseUp, CGPoint(x: 60, y: 70))
            XCTAssertEqual(panel.region?.selection, CGRect(x: 60, y: 70, width: 120, height: 40))
        }
        try select()
        XCTAssertNil(panel.translationFace)
        panel.region?.commit(translate: false)
        let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(paste.data(forType: .png))))
        XCTAssertEqual(png.pixelsWide, image.width / 2)
        XCTAssertEqual(png.pixelsHigh, image.height / 3)
        XCTAssertGreaterThan(try XCTUnwrap(png.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceGray)).whiteComponent, 0.95)
        try select()
        panel.region?.commit(translate: true)
        let session = try XCTUnwrap(panel.translationFace?.session)
        XCTAssertTrue(session.isRegion && session.confirming)
        XCTAssertTrue(uploads.isEmpty)
        let task = try XCTUnwrap(session.send(.init(store)))
        await task.value
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(uploads.first?.width, png.pixelsWide)
        XCTAssertEqual(uploads.first?.height, png.pixelsHigh)
        panel.translationFace?.turnBack(animated: false)
        XCTAssertTrue(pin.content.image === image)
        try select()
        board.imageTranslationEnabled = false
        XCTAssertNil(panel.region)
        XCTAssertEqual(uploads.count, 1)
    }
}
