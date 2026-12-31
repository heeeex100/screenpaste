import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinArrangementTests: XCTestCase {
    func testCommandClickKeepsOverviewOpen() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let board = PinBoard()
        for i in 0..<3 {
            let pin = try board.pinText("Sample \(i)")
            board.reveal(pin, at: CGRect(x: 100, y: 180, width: 360, height: 180))
        }
        var dismissed = false
        var panel = PinOverviewPanel(board: board, screen: screen) { dismissed = true }
        defer {
            panel.dismiss(immediately: true)
            for pin in board.pins { board.close(pin) }
        }
        panel.present()
        try await Task.sleep(for: .milliseconds(800))
        func click(_ point: CGPoint, flags: NSEvent.ModifierFlags = []) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
            }
        }
        let grid = OverviewGrid(count: 3, viewport: OverviewGrid.viewport(in: panel.frame.size))
        func tile(_ index: Int) -> CGPoint {
            let center = grid.center(index)
            return CGPoint(x: center.x + 32, y: panel.frame.height - 86 - center.y)
        }
        try click(tile(0), flags: .command)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertFalse(dismissed)
        XCTAssertEqual(panel.selectedIDs, [board.pins[2].id])
        try click(tile(1), flags: .command)
        try click(tile(0))
        try click(tile(2))
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(panel.selectedIDs, [board.pins[1].id, board.pins[0].id])
        try click(CGPoint(x: panel.frame.width / 2 - 25, y: 39))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(dismissed)
        XCTAssertTrue(board.canRestoreArrangement)
        XCTAssertGreaterThan(board.pins[1].contentFrame.minY, board.pins[0].contentFrame.maxY)
        XCTAssertEqual(board.pins[2].contentFrame.origin, CGPoint(x: 100, y: 180))
        dismissed = false
        panel = PinOverviewPanel(board: board, screen: screen) { dismissed = true }
        panel.present()
        try await Task.sleep(for: .milliseconds(550))
        try click(CGPoint(x: panel.frame.width / 2 + 120, y: 39))
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(dismissed)
        XCTAssertFalse(board.canRestoreArrangement)
        XCTAssertTrue(board.pins.allSatisfy { $0.contentFrame == CGRect(x: 100, y: 180, width: 360, height: 180) })
    }

    func testMixedSizesStayInsideWorkAreaAndDoNotOverlap() {
        let area = CGRect(x: -1520, y: 55, width: 1440, height: 800)
        for layout in PinArrangement.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: layout.symbol, accessibilityDescription: nil))
            for count in [2, 3, 4, 8, 17, 64] {
                var sizes: [CGSize] = []
                for i in 0..<count {
                    let width: Int = 120 + (i % 5) * 130
                    let height: Int = 85 + (i % 3) * 210
                    sizes.append(CGSize(width: CGFloat(width), height: CGFloat(height)))
                }
                let frames = layout.frames(for: sizes, in: area)
                XCTAssertEqual(frames.count, count)
                for (i, frame) in frames.enumerated() {
                    XCTAssertTrue(area.contains(frame))
                    XCTAssertFalse(frames.prefix(i).contains(where: frame.intersects))
                    XCTAssertEqual(frame.width / sizes[i].width, frame.height / sizes[i].height,
                                   accuracy: 1 / min(sizes[i].width, sizes[i].height))
                }
                if layout == .row { XCTAssertLessThan(frames[0].maxX, frames[1].minX) }
                if layout == .column { XCTAssertGreaterThan(frames[0].minY, frames[1].maxY) }
                if layout == .grid && count == 4 {
                    XCTAssertLessThan(frames[0].maxX, frames[1].minX)
                    XCTAssertGreaterThan(frames[0].minY, frames[2].maxY)
                }
            }
        }
    }

    func testArrangeAndRestoreShelfHiddenAndUntouched() throws {
        _ = NSApplication.shared
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        let board = PinBoard()
        defer { for pin in board.pins { board.close(pin) } }
        let pins = try (0..<4).map { try board.pinText("Pin \($0)") }
        for (i, pin) in pins.enumerated() {
            board.reveal(pin, at: CGRect(x: area.midX - 180, y: area.midY - 100, width: 200 + CGFloat(i) * 30, height: 180))
        }
        pins[1].panel.orderOut(nil)
        pins[2].panel.finishMove?(CGPoint(x: area.minX + 1, y: area.midY))
        let slot = try XCTUnwrap(pins[2].panel.shelf?.slot)
        let before = pins.map(\.contentFrame)
        for layout in PinArrangement.allCases {
            let ids = [pins[2].id, pins[0].id, pins[1].id]
            XCTAssertTrue(board.arrange(ids, as: layout, in: area, animated: false))
            XCTAssertTrue(pins.allSatisfy { $0.panel.isVisible && $0.panel.shelf == nil })
            XCTAssertEqual(pins[3].contentFrame, before[3])
            XCTAssertFalse(board.arrange([pins[0].id, pins[0].id], as: layout, in: area))
            board.restoreArrangement(animated: false)
            XCTAssertEqual(pins.map(\.contentFrame), before)
            XCTAssertFalse(pins[1].isVisible)
            XCTAssertEqual(pins[2].panel.shelf?.slot, slot)
            XCTAssertFalse(board.canRestoreArrangement)
        }
        XCTAssertTrue(board.arrange(pins.map(\.id), as: .grid, in: area, animated: false))
        board.close(pins[0])
        board.restoreArrangement(animated: false)
        XCTAssertEqual(board.pins.count, 3)
        XCTAssertEqual(board.pins.map(\.contentFrame), Array(before.dropFirst()))
    }
}
