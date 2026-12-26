import AppKit
import VisionKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinDragTests: XCTestCase {
    func testImageAndBorderDragWithLiveText() async throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let paste = NSPasteboard.withUniqueName()
        board.pasteboard = paste
        defer { paste.releaseGlobally() }
        let size = CGSize(width: 420, height: 180)
        let sample = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            ("Morning light" as NSString).draw(at: CGPoint(x: 24, y: 108), withAttributes: [
                .foregroundColor: NSColor.black, .font: NSFont.systemFont(ofSize: 32)])
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pin = try board.pinImage(image)
        defer { board.close(pin) }
        let window = pin.panel
        let visible = try XCTUnwrap(NSScreen.main).visibleFrame
        let start = CGRect(x: visible.minX+100, y: visible.minY+100, width: size.width, height: size.height)
        board.reveal(pin, at: start)
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()

        func drag(from point: CGPoint, crossing text: CGPoint? = nil) throws {
            let before = window.frame
            XCTAssertTrue(view.hitTest(view.convert(point, to: view.superview)) === view)
            func send(_ type: NSEvent.EventType, _ dx: CGFloat, _ dy: CGFloat) throws {
                let location = window.convertPoint(fromScreen: CGPoint(x: before.minX+point.x+dx, y: before.minY+point.y+dy))
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                    timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            try send(.leftMouseDown, 0, 0)
            XCTAssertTrue(NSCursor.current === NSCursor.closedHand)
            if let text {
                XCTAssertTrue(view.hitTest(view.convert(text, to: view.superview)) === view)
                try send(.leftMouseDragged, text.x - point.x, text.y - point.y)
            }
            try send(.leftMouseDragged, 20, 34)
            try send(.leftMouseDragged, 45, 19)
            try send(.leftMouseUp, 45, 19)
            XCTAssertTrue(NSCursor.current === NSCursor.openHand)
            XCTAssertEqual(window.frame, before.offsetBy(dx: 45, dy: 19))
        }
        try drag(from: CGPoint(x: 195, y: 55))
        try drag(from: CGPoint(x: 3, y: 65))
        XCTAssertNil(paste.data(forType: .png))
        guard ProcessInfo.processInfo.environment["MAC_TRANSLATOR_LIVE_OCR_TEST"] == "1",
              ImageAnalyzer.isSupported else { return }
        view.mouseEntered(with: try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            trackingNumber: 0, userData: nil)))
        var overlay: ImageAnalysisOverlayView?
        // VisionKit can take over a minute to start its service on a cold system.
        let deadline = ContinuousClock.now + .seconds(100)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
            overlay = view.subviews.compactMap { $0 as? ImageAnalysisOverlayView }.first
            if overlay?.text.isEmpty == false { break }
        }
        let live = try XCTUnwrap(overlay)
        let textPoint = CGPoint(x: 70, y: 134)
        XCTAssertFalse(view.hitTest(view.convert(textPoint, to: view.superview)) === view)
        view.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: textPoint,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0)))
        XCTAssertTrue(NSCursor.current === NSCursor.iBeam)
        XCTAssertTrue(live.isSupplementaryInterfaceHidden)
        try drag(from: CGPoint(x: 70, y: 62), crossing: textPoint)
        XCTAssertFalse(view.hitTest(view.convert(textPoint, to: view.superview)) === view)
        XCTAssertNil(paste.data(forType: .png))
        func selectAndCopy() throws {
            paste.clearContents()
            for (type,x) in [(NSEvent.EventType.leftMouseDown, 36), (.leftMouseDragged, 95),
                              (.leftMouseDragged, 146), (.leftMouseUp, 146)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: 134),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
            XCTAssertTrue(live.hasActiveTextSelection)
            XCTAssertTrue(live.selectedText.lowercased().contains("morning"))
            let commandC = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "c",
                charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
            XCTAssertTrue(window.performKeyEquivalent(with: commandC))
            XCTAssertEqual(paste.string(forType: .string), live.selectedText)
            XCTAssertEqual(pin.contentFrame, start.offsetBy(dx: 135, dy: 57))
        }
        try selectAndCopy()
        // A switch to another app can consume mouseUp. The next press starts a fresh gesture.
        window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
            location: CGPoint(x: 195, y: 55), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        XCTAssertTrue(NSCursor.current === NSCursor.closedHand)
        XCTAssertFalse(live.hasActiveTextSelection)
        try selectAndCopy()
    }
}
