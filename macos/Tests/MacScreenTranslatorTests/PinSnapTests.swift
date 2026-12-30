import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinSnapTests: XCTestCase {
    func testDragBetweenVisiblePins() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = PinBoard()
        board.snapEnabled = { true }
        let first = try board.pinText("A")
        let second = try board.pinText("B")
        defer { board.close(first); board.close(second) }
        let area = screen.visibleFrame
        let target = CGRect(x: floor(area.midX) - 200, y: floor(area.midY) - 70, width: 200, height: 140)
        let start = target.offsetBy(dx: 280, dy: -90)
        board.reveal(first, at: target)
        board.reveal(second, at: start)
        let panel = second.panel
        func send(_ type: NSEvent.EventType, _ origin: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
            let point = panel.convertPoint(fromScreen: CGPoint(x: origin.x + 60, y: origin.y + 35))
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        let near = CGPoint(x: target.maxX + 5, y: target.minY + 4)
        try send(.leftMouseDown, start.origin)
        try send(.leftMouseDragged, near)
        XCTAssertEqual(panel.frame, target.offsetBy(dx: 200, dy: 0))
        XCTAssertTrue(panel.snap.showingGuides)
        let lines = NSApp.windows.filter { $0.identifier?.rawValue == "CapinPinGuide" && $0.isVisible }
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines.allSatisfy { $0.ignoresMouseEvents && $0.level > panel.level && !$0.isKeyWindow })
        XCTAssertTrue(lines.contains { $0.frame.width == 1 && $0.frame.minX == target.maxX })
        XCTAssertTrue(lines.contains { $0.frame.height == 1 && $0.frame.minY == target.minY })
        let held = CGPoint(x: target.maxX + 12, y: target.minY + 11)
        try send(.leftMouseDragged, held)
        XCTAssertEqual(panel.frame.origin, CGPoint(x: target.maxX, y: target.minY))
        let released = CGPoint(x: target.maxX + 14, y: target.minY + 20)
        try send(.leftMouseDragged, released)
        XCTAssertEqual(panel.frame.origin, released)
        XCTAssertFalse(panel.snap.showingGuides)
        try send(.leftMouseDragged, near, flags: .command)
        XCTAssertEqual(panel.frame.origin, near)
        XCTAssertFalse(panel.snap.showingGuides)
        try send(.leftMouseDragged, near)
        try send(.leftMouseUp, near)
        XCTAssertFalse(panel.snap.showingGuides)
        XCTAssertEqual(panel.frame, target.offsetBy(dx: 200, dy: 0))

        try send(.leftMouseDown, panel.frame.origin)
        try send(.leftMouseDragged, near)
        panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .flagsChanged, location: .zero,
            modifierFlags: .command, timestamp: 0, windowNumber: panel.windowNumber,
            context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)))
        XCTAssertEqual(panel.frame.origin, near)
        XCTAssertFalse(panel.snap.showingGuides)
        board.snapEnabled = { false }
        try send(.leftMouseDragged, near)
        XCTAssertEqual(panel.frame.origin, near)
        board.snapEnabled = { true }
        first.panel.orderOut(nil)
        try send(.leftMouseDragged, near)
        XCTAssertEqual(panel.frame.origin, near)
        board.reveal(first, at: target)
        try send(.leftMouseDragged, near)
        XCTAssertTrue(panel.snap.showingGuides)
        board.hideAll()
        XCTAssertFalse(panel.snap.showingGuides)
    }

    func testImageDragAndShelfPullOut() throws {
        _ = NSApplication.shared
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        let board = PinBoard()
        board.snapEnabled = { true }
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let a = try board.pinImage(image), b = try board.pinImage(image)
        defer { board.close(a); board.close(b) }
        let target = CGRect(x: floor(area.midX) - 200, y: floor(area.midY) - 60, width: 200, height: 120)
        board.reveal(a, at: target)
        board.reveal(b, at: target.offsetBy(dx: 270, dy: 60))
        let panel = b.panel
        func send(_ type: NSEvent.EventType, _ point: CGPoint) throws {
            panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        try send(.leftMouseDown, CGPoint(x: panel.frame.midX, y: panel.frame.midY))
        try send(.leftMouseDragged, CGPoint(x: target.maxX + 98, y: target.midY + 3))
        XCTAssertEqual(panel.frame, target.offsetBy(dx: 200, dy: 0))
        let edge = CGPoint(x: area.minX + 2, y: area.midY)
        try send(.leftMouseDragged, edge)
        XCTAssertFalse(panel.snap.showingGuides)
        try send(.leftMouseUp, edge)
        let shelf = try XCTUnwrap(panel.shelf)
        shelf.begin(at: edge)
        shelf.drag(to: CGPoint(x: edge.x + target.maxX - panel.frame.minX + 4,
                               y: edge.y + target.minY - panel.frame.minY + 2))
        XCTAssertTrue(panel.snap.showingGuides)
        shelf.detach(show: true)
        XCTAssertFalse(panel.snap.showingGuides)
        XCTAssertEqual(panel.frame, target.offsetBy(dx: 200, dy: 0))
        XCTAssertTrue(b.content.image?.width == 400 && b.content.image?.height == 240)
    }

    func testAllEdgesAndCenters() {
        let area = CGRect(x: -1600, y: 28, width: 1600, height: 1000)
        let target = CGRect(x: -900, y: 500, width: 300, height: 200)
        let rect = CGRect(x: 0, y: 0, width: 150, height: 100)
        for dx in [-150, 0, 75, 150, 300] {
            for dy in [-100, 0, 50, 100, 200] {
                var snap = PinSnap()
                let aligned = rect.offsetBy(dx: target.minX + CGFloat(dx), dy: target.minY + CGFloat(dy))
                XCTAssertEqual(snap.align(aligned.offsetBy(dx: 6, dy: -7), targets: [target],
                                          in: area, scale: 2), aligned)
            }
        }
    }

    func testClosestTargetWinsUntilReleaseAndNeverSnapsAcrossDisplays() {
        let area = CGRect(x: 0, y: 0, width: 1400, height: 900)
        let a = CGRect(x: 300, y: 300, width: 150, height: 100)
        let b = a.offsetBy(dx: 10, dy: 0)
        var snap = PinSnap()
        func align(_ x: CGFloat, _ y: CGFloat, _ targets: [CGRect]) -> CGPoint {
            snap.align(CGRect(x: x, y: y, width: 120, height: 80), targets: targets, in: area, scale: 1).origin
        }
        XCTAssertEqual(align(457, 302, [a, b]), CGPoint(x: 460, y: 300))
        XCTAssertEqual(align(450, 302, [a, b]).x, 460)
        XCTAssertEqual(align(446, 302, [a, b]).x, 450)
        XCTAssertEqual(align(446, 302, []).x, 446)
        XCTAssertEqual(align(306, 600, [a]).x, 306)
        let wide = CGRect(x: 300, y: 300, width: 200, height: 100)
        XCTAssertEqual(align(308, 450, [wide]).x, 300)
        XCTAssertEqual(align(313, 450, [wide]).x, 300)
        XCTAssertEqual(align(314, 450, [wide]).x, 314)
        XCTAssertEqual(align(309, 450, [wide]).x, 309)
        XCTAssertEqual(align(4, 814, []), CGPoint(x: 0, y: 820))
        XCTAssertEqual(align(1276, 6, []), CGPoint(x: 1280, y: 0))
        let external = CGRect(x: -100, y: 300, width: 100, height: 120)
        XCTAssertEqual(align(20, 305, [external]).y, 305)
    }
}
