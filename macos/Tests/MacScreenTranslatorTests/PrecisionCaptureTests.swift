import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PrecisionCaptureTests: XCTestCase {
    private let initial = CGRect(x: 120, y: 180, width: 180, height: 100)

    private func mouse(_ view: NSView, _ type: NSEvent.EventType, _ point: CGPoint,
                       _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
            timestamp: 0, windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 1,
            clickCount: 1, pressure: 1))
        switch type {
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .rightMouseDown: view.rightMouseDown(with: event)
        case .mouseMoved: view.mouseMoved(with: event)
        default: view.mouseUp(with: event)
        }
    }

    private func fixture(_ screen: NSScreen) throws -> CGImage {
        let size = screen.frame.size
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 600, y: 360, width: 1, height: 201))
        return try XCTUnwrap(context.makeImage())
    }

    func testShiftReleaseThenResizeAndPin() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let source = try fixture(screen)
        var frames: [CGRect] = []
        var image: CGImage?
        let overlay = SelectionOverlay(screen: screen, snapshot: source, action: .pinImage,
            smart: SmartCapture(screen: screen.frame, desktopTop: screen.frame.maxY, windows: [])) { commit, frame in
            if let commit {
                frames.append(frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY))
                image = commit.image
            }
        }
        defer { overlay.cancelOperation(nil) }
        let view = try XCTUnwrap(overlay.contentView)
        let corner = CGPoint(x: initial.maxX, y: initial.maxY)
        try mouse(view, .leftMouseDown, corner)
        try mouse(view, .leftMouseDragged, initial.origin)
        try mouse(view, .leftMouseUp, initial.origin, .shift)
        XCTAssertTrue(frames.isEmpty)
        guard frames.isEmpty else { return }
        let end = CGPoint(x: corner.x + 0.5, y: corner.y + 3)
        try mouse(view, .leftMouseDown, corner)
        try mouse(view, .leftMouseDragged, end)
        try mouse(view, .leftMouseUp, end)
        XCTAssertTrue(frames.isEmpty)
        overlay.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: overlay.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)))
        let expected = CGRect(origin: initial.origin, size: CGSize(width: 180.5, height: 103))
        XCTAssertEqual(frames, [expected])
        let crop = try XCTUnwrap(ScreenCapture.crop(displayImage: source, selection: expected, screenSize: screen.frame.size))
        XCTAssertEqual(image?.dataProvider?.data as Data?, try PinImages.copy(crop).dataProvider?.data as Data?)
    }
    func testEveryHandleAndTinySelectionKeepOppositeEdgesFixed() {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        XCTAssertEqual(SelectionGrip.handles.count, 8)
        for grip in SelectionGrip.handles {
            let center = CGPoint(x: initial.midX, y: initial.midY)
            let point = grip.focus(in: initial, near: center)
            let hits = SelectionGrip.handles.filter { $0.hitBox(in: initial).contains(point) }
            XCTAssertEqual(hits, [grip])
            let changed = grip.applying(to: initial, dx: 10.3, dy: -6.4, scale: 2, bounds: bounds)
            XCTAssertEqual(changed.minX, initial.minX + (point.x == initial.minX ? 10.5 : 0))
            XCTAssertEqual(changed.maxX, initial.maxX + (point.x == initial.maxX ? 10.5 : 0))
            XCTAssertEqual(changed.minY, initial.minY - (point.y == initial.minY ? 6.5 : 0))
            XCTAssertEqual(changed.maxY, initial.maxY - (point.y == initial.maxY ? 6.5 : 0))
            for delta: CGFloat in [-1000, 1000] {
                let clamped = grip.applying(to: initial, dx: delta, dy: delta, scale: 1, bounds: bounds)
                XCTAssertTrue(bounds.contains(clamped))
                XCTAssertGreaterThanOrEqual(min(clamped.width, clamped.height), 9)
            }
            let tiny = CGRect(x: 3, y: 7, width: 9, height: 9)
            XCTAssertFalse(grip.hitBox(in: tiny).contains(CGPoint(x: tiny.midX, y: tiny.midY)))
        }
    }

    func testLoupeSamplesInsideCropAtAllFourScreenCorners() throws {
        let bounds = CGRect(x: 0, y: 0, width: 640, height: 480)
        for scale: CGFloat in [1, 2] {
            let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            for x in [bounds.minX, bounds.maxX] {
                for y in [bounds.minY, bounds.maxY] {
                    let point = CGPoint(x: x, y: y)
                    let lens = try XCTUnwrap(CaptureLoupe(point: point, selection: bounds, bounds: bounds, imageSize: size))
                    XCTAssertTrue(bounds.contains(lens.frame))
                    XCTAssertFalse(lens.frame.insetBy(dx: -12, dy: -12).contains(point))
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(lens.sample))
                    XCTAssertTrue(lens.destination.contains(lens.pixel))
                    let column = lens.sample.minX + (lens.pixel.minX - lens.destination.minX) / lens.pixel.width
                    let row = lens.sample.minY + (lens.destination.maxY - lens.pixel.maxY) / lens.pixel.height
                    XCTAssertEqual(column, x == 0 ? 0 : size.width - 1)
                    XCTAssertEqual(row, y == 0 ? size.height - 1 : 0)
                }
            }
            let lens = try XCTUnwrap(CaptureLoupe(point: CGPoint(x: initial.maxX, y: initial.minY),
                                                 selection: initial, bounds: bounds, imageSize: size))
            XCTAssertFalse(lens.frame.intersects(initial))
            XCTAssertEqual(lens.sample.midX - 0.5, initial.maxX * scale - 1)
            XCTAssertEqual(lens.sample.midY - 0.5, (bounds.height - initial.minY) * scale - 1)
        }
    }

    func testSmartShiftClickAdjustCopyAndCancel() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let bounds = screen.frame
        let smart = SmartCapture(screen: bounds, desktopTop: bounds.maxY, windows: [
            .init(frame: CGRect(x: bounds.minX + initial.minX, y: bounds.height - initial.maxY,
                                width: initial.width, height: initial.height), pid: -1)
        ])
        let source = try fixture(screen)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        for cancel in [true, false] {
            var results: [OutputKind?] = []
            let panel = SelectionOverlay(screen: screen, snapshot: source, action: .pinImage,
                                         smart: smart, pasteboard: board) { result, _ in results.append(result?.kind) }
            defer { panel.cancelOperation(nil) }
            let view = try XCTUnwrap(panel.contentView)
            let center = CGPoint(x: initial.midX, y: initial.midY)
            try mouse(view, .mouseMoved, center)
            try mouse(view, .leftMouseDown, center)
            try mouse(view, .leftMouseUp, center, .shift)
            try await Task.sleep(for: .milliseconds(160))
            XCTAssertTrue(results.isEmpty)
            let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first)
            XCTAssertFalse(bar.isHidden)
            XCTAssertFalse(bar.frame.intersects(initial))
            let buttons = bar.arrangedSubviews.compactMap { $0 as? NSButton }
            XCTAssertTrue(buttons.contains { $0.title == "保存" && $0.isEnabled })
            if cancel {
                try mouse(view, .rightMouseDown, center)
                XCTAssertTrue(bar.isHidden)
                panel.cancelOperation(nil)
                XCTAssertEqual(results, [nil])
                XCTAssertNil(board.data(forType: .png))
            } else {
                let right = CGPoint(x: initial.maxX, y: initial.midY)
                try mouse(view, .leftMouseDown, right)
                try mouse(view, .leftMouseDragged, CGPoint(x: right.x + 1, y: right.y + 10))
                XCTAssertTrue(bar.isHidden)
                try mouse(view, .leftMouseUp, CGPoint(x: right.x + 1, y: right.y + 10))
                try XCTUnwrap(buttons.first { $0.title == "复制" }).performClick(nil)
                XCTAssertEqual(results, [.copyImage])
                let png = try XCTUnwrap(board.data(forType: .png))
                let copied = try XCTUnwrap(NSBitmapImageRep(data: png))
                XCTAssertEqual(copied.pixelsWide, 362)
                XCTAssertEqual(copied.pixelsHigh, 200)
                XCTAssertLessThan(try XCTUnwrap(copied.colorAt(x: 360, y: 50)?.usingColorSpace(.deviceGray)).whiteComponent, 0.1)
            }
        }
    }
}
