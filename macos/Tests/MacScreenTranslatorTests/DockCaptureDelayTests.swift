import AppKit
import Carbon.HIToolbox
import XCTest
@testable import MacScreenTranslator

@MainActor
final class DockCaptureDelayTests: XCTestCase {
    func testReopenDuringLaunchKeepsSingleLaunchDelay() async throws {
        _ = NSApplication.shared
        let delay = DockCaptureDelay()
        let start = ContinuousClock.now
        var calls = 0
        delay.schedule(.launch) {
            XCTAssertGreaterThanOrEqual(start.duration(to: .now), DockCaptureDelay.Entry.launch.delay)
            calls += 1
        }
        let launch = try XCTUnwrap(delay.pending)
        delay.schedule(.reopen) { XCTFail("重复打开不应再次截图") }
        XCTAssertEqual(delay.pending, launch)
        XCTAssertEqual(calls, 0)
        await launch.value
        XCTAssertEqual(calls, 1)
        XCTAssertNil(delay.pending)
    }

    func testEscapeCancelsBeforeFreeze() async throws {
        let app = NSApplication.shared
        let delay = DockCaptureDelay()
        delay.schedule(.launch) { XCTFail("Esc 后不应冻结画面") }
        let request = try XCTUnwrap(delay.pending)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
            isARepeat: false, keyCode: UInt16(kVK_Escape)))
        app.sendEvent(escape)
        XCTAssertNil(delay.pending)
        await request.value
    }

    func testCancelAndReenterDoesNotDeliverStaleRequest() async throws {
        _ = NSApplication.shared
        let delay = DockCaptureDelay()
        delay.schedule(.launch) { XCTFail("取消后不应触发旧截图") }
        let first = try XCTUnwrap(delay.pending)
        delay.cancel()
        XCTAssertNil(delay.pending)
        var captured = false
        delay.schedule(.reopen) { captured = true }
        let next = try XCTUnwrap(delay.pending)
        await first.value
        await next.value
        XCTAssertTrue(captured)
        XCTAssertNil(delay.pending)
    }
}
