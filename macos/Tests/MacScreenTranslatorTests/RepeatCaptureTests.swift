import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class RepeatCaptureTests: XCTestCase {
    func testPerDisplayHistoryOnlyReusesMatchingGeometry() {
        var history = PinCaptureHistory()
        let size = CGSize(width: 1352, height: 878)
        let first = PinCaptureHistory.Display(id: 12, size: size, scale: 2)
        let second = PinCaptureHistory.Display(id: 13, size: size, scale: 2)
        let rect = CGRect(x: 35, y: 56, width: 230, height: 150)
        let other = rect.offsetBy(dx: 250, dy: 30)
        history.remember(rect, on: first)
        XCTAssertNil(history.previous(on: second))
        history.remember(other, on: second)
        XCTAssertEqual(history.previous(on: first), rect)
        XCTAssertNil(history.previous(on: .init(id: first.id, size: size, scale: 1)))
        XCTAssertNil(history.previous(on: .init(id: first.id, size: .init(width: 1024, height: 768), scale: 2)))
        history.remember(rect.offsetBy(dx: -50, dy: 0), on: second)
        XCTAssertEqual(history.previous(on: second), other)
        history.remember(rect, on: second)
        XCTAssertEqual(history.previous(on: second), rect)
        XCTAssertNil(PinCaptureHistory().previous(on: first))
    }

    func testPreviewMoveConfirmAndCancel() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        let smart = SmartCapture(screen: screen.frame, desktopTop: screen.frame.maxY, windows: [])
        let previous = CGRect(x: 40, y: 120, width: 180, height: 100)
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(previous)
        let image = try XCTUnwrap(context.makeImage())
        for cancel in [false, true] {
            var results = [CGRect?]()
            var output: CGImage?
            let overlay = SelectionOverlay(screen: screen, snapshot: image, action: .pinImage, smart: smart,
                                            previous: previous) { commit, frame in
                results.append(commit == nil ? nil : frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
                output = commit?.image
            }
            defer { overlay.orderOut(nil) }
            func key(_ code: UInt16, shift: Bool = false) throws {
                overlay.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                    modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                    characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
            }
            try key(15, shift: true)
            XCTAssertTrue(results.isEmpty)
            guard results.isEmpty else { continue }
            let view = try XCTUnwrap(overlay.contentView)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                let point = type == .leftMouseDown ? CGPoint(x: 90, y: 150) : CGPoint(x: 30, y: 170)
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: 0, windowNumber: overlay.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
            try key(124)
            try key(125, shift: true)
            XCTAssertTrue(results.isEmpty)
            try key(cancel ? 53 : 36)
            if cancel { XCTAssertEqual(results, [nil]); continue }
            let expected = CGRect(x: 1 / scale, y: 140 - 10 / scale, width: 180, height: 100)
            XCTAssertEqual(results, [expected])
            let crop = try XCTUnwrap(ScreenCapture.crop(displayImage: image, selection: expected, screenSize: size))
            XCTAssertEqual(output?.dataProvider?.data as Data?, try PinImages.copy(crop).dataProvider?.data as Data?)
        }
    }
}
