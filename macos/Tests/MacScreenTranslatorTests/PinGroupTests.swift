import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinGroupTests: XCTestCase {
    private func makePins(_ board: PinBoard) throws -> [ScreenPin] {
        _ = NSApplication.shared
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        return try (0..<3).map { i in
            let pin = try board.pinText("Sample \(i)")
            let dx = CGFloat(i - 1) * 180
            board.reveal(pin, at: CGRect(x: floor(area.midX) - 80 + dx, y: floor(area.midY) - 60, width: 160, height: 120))
            return pin
        }
    }

    private func mouse(_ panel: NSWindow, _ type: NSEvent.EventType, _ point: CGPoint,
                       flags: NSEvent.ModifierFlags = []) throws {
        panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: panel.convertPoint(fromScreen: point),
            modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
    }

    func testOverviewGroupDragHideLocateAndDissolve() async throws {
        let board = PinBoard()
        board.snapEnabled = { true }
        let pins = try makePins(board)
        let screen = try XCTUnwrap(NSScreen.main)
        let before = pins.map(\.contentFrame)
        let overview = PinOverviewPanel(board: board, screen: screen) {}
        defer {
            overview.dismiss(immediately: true)
            for pin in board.pins { board.close(pin) }
        }
        overview.present()
        try await Task.sleep(for: .milliseconds(800))
        let grid = OverviewGrid(count: 3, viewport: OverviewGrid.viewport(in: overview.frame.size))
        for index in [0, 1] {
            let pos = grid.center(index)
            let point = CGPoint(x: overview.frame.minX + 32 + pos.x, y: overview.frame.maxY - OverviewGrid.header - pos.y)
            try mouse(overview, .leftMouseDown, point, flags: .command)
            try mouse(overview, .leftMouseUp, point, flags: .command)
        }
        try await Task.sleep(for: .milliseconds(220))
        let button = CGPoint(x: overview.frame.midX + 161, y: overview.frame.minY + 39)
        try mouse(overview, .leftMouseDown, button)
        try mouse(overview, .leftMouseUp, button)
        try await Task.sleep(for: .milliseconds(320))
        XCTAssertTrue(board.isWholeGroup([pins[1].id, pins[2].id]))
        XCTAssertEqual(pins.map(\.contentFrame), before)
        for i in [1, 2] {
            let start = CGPoint(x: pins[i].contentFrame.midX, y: pins[i].contentFrame.midY)
            let end = CGPoint(x: start.x + 20, y: start.y + 25)
            try mouse(pins[i].panel, .leftMouseDown, start)
            try mouse(pins[i].panel, .leftMouseDragged, end)
            try mouse(pins[i].panel, .leftMouseUp, end)
        }
        XCTAssertEqual(pins[0].contentFrame, before[0])
        for i in [1,2] { XCTAssertEqual(pins[i].contentFrame, before[i].offsetBy(dx: 40, dy: 50)) }
        let menu = try XCTUnwrap(pins[1].panel.contentView?.menu)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title.hasPrefix("隐藏整组") }))
        XCTAssertEqual(pins.map(\.isVisible), [true,false,false])
        board.locatePin(pins[2].id)
        XCTAssertTrue(pins.allSatisfy(\.isVisible))
        let frames = pins.map(\.contentFrame)
        menu.performActionForItem(at: try XCTUnwrap(menu.items.firstIndex { $0.title == "解散分组" }))
        XCTAssertTrue(pins.allSatisfy { $0.panel.groupNumber == nil })
        XCTAssertEqual(pins.map(\.contentFrame), frames)
    }

    func testGroupAfterArrangementUndoAndSnapAsUnit() throws {
        let board = PinBoard()
        board.snapEnabled = { true }
        let pins = try makePins(board)
        defer { for pin in board.pins { board.close(pin) } }
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        let ids = [pins[0].id, pins[1].id]
        let original = pins.map(\.contentFrame)
        XCTAssertTrue(board.arrange(ids, as: .column, in: area, animated: false))
        XCTAssertTrue(board.groupPins(ids))
        XCTAssertTrue(board.canRestoreArrangement)
        board.restoreArrangement(animated: false)
        XCTAssertEqual(pins.map(\.contentFrame), original)
        let panel = pins[0].panel
        let origin = CGPoint(x: panel.frame.minX + 15, y: panel.frame.minY + 4)
        panel.snap.move(panel, origin: origin, point: CGPoint(x: area.midX, y: area.midY), flags: [])
        XCTAssertEqual(pins[1].contentFrame.maxX, original[2].minX)
        XCTAssertEqual(panel.frame.minX, original[0].minX + 20)
        panel.snap.bypass(panel)
        XCTAssertEqual(panel.frame.origin, origin)
        XCTAssertEqual(pins[1].contentFrame, original[1].offsetBy(dx: 15, dy: 4))
        XCTAssertFalse(board.groupPins([pins[1].id,pins[2].id]))
        XCTAssertTrue(board.groupPins(pins.map(\.id)))
        XCTAssertEqual(panel.companions.count, 2)
        board.ungroup(pins[1])
        XCTAssertTrue(panel.companions.isEmpty)
    }

    func testSharedTabAndCloseLeader() throws {
        let board = PinBoard()
        let pins = try makePins(board)
        defer { for pin in board.pins { board.close(pin) } }
        let ids = pins.map(\.id)
        XCTAssertTrue(board.groupPins(ids))
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        let edge = CGPoint(x: area.minX + 2, y: area.midY)
        pins[1].panel.finishMove?(edge)
        let shelf = try XCTUnwrap(pins[1].panel.shelf)
        XCTAssertTrue(pins.allSatisfy { $0.panel.shelf === shelf && !$0.panel.isVisible })
        let frames = pins.map(\.contentFrame)
        XCTAssertFalse(board.arrange(Array(ids.prefix(2)), as: .row, in: area))
        XCTAssertTrue(board.arrange(ids, as: .column, in: area, animated: false))
        board.restoreArrangement(animated: false)
        XCTAssertEqual(pins.map(\.contentFrame), frames)
        let tab = try XCTUnwrap(pins[0].panel.shelf?.tab)
        let point = CGPoint(x: tab.frame.midX, y: tab.frame.midY)
        try mouse(tab, .leftMouseDown, point)
        try mouse(tab, .leftMouseUp, point)
        XCTAssertTrue(pins.allSatisfy { $0.panel.isVisible && $0.panel.shelf == nil })
        pins[1].panel.finishMove?(edge)
        board.close(pins[1])
        let handle = try XCTUnwrap(pins[0].panel.shelf)
        XCTAssertTrue(handle === pins[2].panel.shelf)
        XCTAssertTrue(handle.tab.isVisible)
        let out = CGPoint(x: point.x + 90, y: point.y + 36)
        try mouse(handle.tab, .leftMouseDown, point)
        try mouse(handle.tab, .leftMouseDragged, out)
        try mouse(handle.tab, .leftMouseUp, out)
        XCTAssertTrue(board.pins.allSatisfy { $0.panel.isVisible && $0.panel.shelf == nil })
        XCTAssertEqual(pins[2].contentFrame.minX - pins[0].contentFrame.minX, 360)
        board.close(pins[2])
        XCTAssertNil(pins[0].panel.groupNumber)
        XCTAssertTrue(pins[0].panel.isVisible)
    }
}
