import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class CapinIntegrationTests: XCTestCase {
    private func sample() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        return try XCTUnwrap(context.makeImage())
    }

    func testPinOCRIsLocalAndOnlyEditedTextIsTranslated() async throws {
        let board = PinBoard()
        let pin = try board.pinImage(sample())
        let inspector = pin.inspector
        var submitted = [String]()
        let store = TranslationStore(apiKey: "fixture", translationOperation: { text, _, _, _, _ in
            submitted.append(text)
            return "已校对"
        }, imageRecognitionOperation: { _, config in
            guard case .local = config else { XCTFail("Unexpected upload"); return "" }
            return "mistkae"
        }, recognitionConfiguration: { .model(.init(baseURL: "", model: "", apiKey: "")) })
        store.source = "工作台"
        store.translation = "保留原译文"
        await inspector.run(store.pinServices(), recognize: true)?.value
        XCTAssertEqual(inspector.source, "mistkae")
        XCTAssertTrue(submitted.isEmpty)
        inspector.source = "corrected"
        await inspector.run(store.pinServices(), recognize: false)?.value
        XCTAssertEqual(submitted, ["corrected"])
        let pinned = try board.pinText(inspector.translation)
        inspector.source = "next draft"
        XCTAssertEqual(inspector.translation, "")
        board.close(pin)
        XCTAssertEqual(pinned.content.text, "已校对")
        XCTAssertEqual(store.source, "工作台")
        XCTAssertEqual(store.translation, "保留原译文")
        board.close(pinned)
    }

    func testConcurrentPinsRejectClosedAndEditedResults() async throws {
        let board = PinBoard()
        let first = try board.pinText("first"), second = try board.pinText("second")
        let a = first.inspector, b = second.inspector
        let started = expectation(description: "both requests started")
        started.expectedFulfillmentCount = 2
        var pending = [String: CheckedContinuation<String, Never>]()
        let service = PinServices(recognize: { _ in "" }, translate: { text in
            await withCheckedContinuation { continuation in
                pending[text] = continuation
                started.fulfill()
            }
        })
        let oldA = a.run(service, recognize: false)
        let oldB = b.run(service, recognize: false)
        await fulfillment(of: [started], timeout: 2)
        board.close(first)
        XCTAssertTrue(oldA?.isCancelled == true)
        XCTAssertFalse(second.job.isCancellationRequested)
        b.source = "corrected"
        await b.run(PinServices(recognize: { _ in "" }, translate: { _ in "新结果" }), recognize: false)?.value
        pending.values.forEach { $0.resume(returning: "迟到") }
        await oldA?.value
        await oldB?.value
        XCTAssertTrue(a.translation.isEmpty)
        XCTAssertEqual(b.translation, "新结果")
        XCTAssertFalse(b.busy)
        board.close(second)
    }

    func testNoKeyStillAllowsPinCopyAndKeepsSourceOnFailure() async throws {
        let board = PinBoard()
        let pin = try board.pinText("copy me")
        let model = pin.inspector
        let store = TranslationStore(apiKey: "", translationOperation: { _, _, _, _, _ in
            XCTFail("No request without credentials"); return ""
        })
        await model.run(store.pinServices(), recognize: false)?.value
        XCTAssertEqual(model.source, "copy me")
        XCTAssertTrue(model.message.contains("密钥"))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(pin.content.copy(to: pasteboard))
        XCTAssertEqual(pasteboard.string(forType: .string), "copy me")
        let image = try board.pinImage(sample())
        XCTAssertTrue(image.content.copy(to: pasteboard))
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 400)
        board.close(image)
        board.close(pin)
    }

    func testOversizePinFitsNegativeScreenWithoutDistortion() {
        let screen = CGRect(x: -1200, y: 90, width: 1200, height: 780)
        let result = PinPlacement.beside(CGRect(x: -20, y: 102, width: 0, height: 0),
                                         size: CGSize(width: 3000, height: 1500), in: screen)
        XCTAssertTrue(screen.contains(result))
        XCTAssertEqual(result.width / result.height, 2, accuracy: 0.001)
    }

    func testThreeShortcutsKeepOriginalIDsAndConflictIsolation() {
        XCTAssertEqual(HotKeyAction.capture.id, 1)
        XCTAssertEqual(HotKeyAction.clipboard.id, 2)
        var active = Set<HotKeyAction>()
        let shortcuts = [HotKeyAction.capture: HotKeyShortcut(keyCode: 17, modifiers: 1),
                         .clipboard: .init(keyCode: 9, modifiers: 1), .pin: .init(keyCode: 7, modifiers: 1)]
        let registry = HotKeyRegistry<HotKeyAction>(shortcuts: shortcuts, register: { action, _ in
            guard action != .pin else { return nil }
            active.insert(action)
            return action
        }, unregister: { active.remove($0) })
        XCTAssertEqual(registry.setEnabled(true).count, 1)
        XCTAssertNotNil(registry.update(.pin, to: shortcuts[.capture]!))
        XCTAssertEqual(active, [.capture, .clipboard])
    }

    func testSelectionReleaseDefaultAndCancellationWithSyntheticFrame() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        for mode in [OutputKind.pinImage, .translate, .recognizeOnly] {
            var results = [OutputKind?]()
            let overlay = SelectionOverlay(screen: screen, snapshot: try sample(), action: mode) { result, _ in
                results.append(result?.kind)
            }
            let view = try XCTUnwrap(overlay.contentView)
            func event(_ type: NSEvent.EventType, _ position: CGPoint) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: position, modifierFlags: [],
                                                  timestamp: 0, windowNumber: overlay.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1))
            }
            view.mouseDown(with: try event(.leftMouseDown, CGPoint(x: 10, y: 20)))
            view.mouseUp(with: try event(.leftMouseUp, CGPoint(x: 210, y: 140)))
            if mode == .pinImage {
                XCTAssertEqual(results, [.pinImage])
            } else {
                XCTAssertTrue(results.isEmpty)
                let bar = try XCTUnwrap(view.subviews.compactMap { $0 as? NSStackView }.first)
                XCTAssertFalse(bar.isHidden)
                XCTAssertGreaterThan(bar.frame.width, 100)
                if mode == .translate {
                    let pin = try XCTUnwrap(bar.arrangedSubviews.compactMap { $0 as? NSButton }.first)
                    pin.performClick(nil)
                    XCTAssertEqual(results, [.pinImage])
                } else {
                    overlay.cancelOperation(nil)
                    XCTAssertEqual(results, [nil])
                }
            }
            overlay.cancelOperation(nil)
            XCTAssertEqual(results.count, 1)
        }
    }
}
