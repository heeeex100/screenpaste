import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class WorkbenchLayoutTests: XCTestCase {
    func testWorkbenchAtCompactAndRegularWidths() throws {
        _ = NSApplication.shared
        let store = TranslationStore(apiKey: "fixture")
        store.source = "Pin a screenshot to keep it visible while you work."
        store.translation = "把截图钉在屏幕上，工作时就能随时参考。"
        store.status = "翻译完成"
        let content = ContentView(capture: {}, recognize: {}, pin: {}, pinClipboard: {}, pinText: { _ in },
                                  setHotkeyEnabled: { _ in })
            .environmentObject(store)
            .environmentObject(AppVisibilityController())
        for width in [560, 880] {
            let frame = CGRect(x: 0, y: 0, width: width, height: 720)
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: content)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertLessThanOrEqual(host.fittingSize.width, frame.width)
            XCTAssertEqual(host.bounds.size, frame.size)
            if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("mac-\(width).png"))
            }
            window.close()
        }
    }
}
