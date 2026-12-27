import AppKit
import XCTest

/// Native controls may start a nested tracking loop inside mouseDown.
/// Queue the release first so this test never depends on the main actor
/// resuming while the button is still tracking.
@MainActor
func clickWindow(_ window: NSWindow, at point: NSPoint) async throws {
    // Keep the active XCTest case visible even with redirected CI output.
    fflush(stdout)
    func event(_ kind: NSEvent.EventType) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    window.sendEvent(try event(.mouseMoved))
    try await Task.sleep(for: .milliseconds(30))
    let down = try event(.leftMouseDown)
    let up = try event(.leftMouseUp)
    NSApp.postEvent(up, atStart: true)
    window.sendEvent(down)
    // SwiftUI can also return immediately and receive mouseUp separately.
    if let next = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: false),
       next.windowNumber == up.windowNumber, next.locationInWindow == point {
        _ = NSApp.nextEvent(matching: .leftMouseUp, until: .distantPast, inMode: .default, dequeue: true)
        try await Task.sleep(for: .milliseconds(30))
        window.sendEvent(up)
    }
    try await Task.sleep(for: .milliseconds(50))
}

@MainActor
final class WindowClickTests: XCTestCase {
    private final class TrackingView: NSView {
        var receivedDuringTracking = false
        var releases = 0
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            let release = window?.nextEvent(matching: .leftMouseUp, until: Date().addingTimeInterval(0.5),
                                            inMode: .eventTracking, dequeue: true)
            if release?.windowNumber == event.windowNumber {
                receivedDuringTracking = true
                releases += 1
            }
        }
        override func mouseUp(with event: NSEvent) { releases += 1 }
    }

    func testSynchronousTrackingReceivesReleaseWithoutWaitingForMainActor() async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 220, height: 120),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = TrackingView(frame: window.contentLayoutRect)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        try await clickWindow(window, at: NSPoint(x: 44, y: 44))
        XCTAssertTrue(view.receivedDuringTracking)
        XCTAssertEqual(view.releases, 1)
    }
}
