import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class TranslationHistoryTests: XCTestCase {
    func testSamePinReusesResultButExplicitRefreshMakesOneRequest() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "demo", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            calls += 1
            ChatCompletion.progress?("Morning")
            ChatCompletion.progress?("Morning<<<TRANSLATION>>>清")
            return "Morning<<<TRANSLATION>>>清晨"
        })
        let image = try XCTUnwrap(CGContext(data: nil, width: 40, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let initial = ImageTranslationSession(image, store: store)
        var transitions: [Bool] = []
        initial.showConfirmation = { transitions.append($0) }
        await initial.send(.init(store))?.value
        XCTAssertEqual(transitions, [false])
        let again = ImageTranslationSession(image, store: store)
        XCTAssertNil(again.start())
        XCTAssertTrue(again.restored)
        XCTAssertEqual(again.result?.translation, "清晨")
        XCTAssertEqual(calls, 1)
        if let direct = again.retranslate() { await direct.value }
        else { await again.send(.init(store))?.value }
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(store.history.entries.count, 1)
        let copy = try PinContent.fromImage(image)
        XCTAssertNil(store.history.cached(try XCTUnwrap(copy.image), store: store))
        store.apiKey = "another"
        XCTAssertTrue(store.history.entries.isEmpty)
    }

    func testHistoryLimitSearchAndClear() async throws {
        let store = TranslationStore(apiKey: "demo", translationOperation: { text,_,_,_,_ in "已译 " + text })
        for index in 1...21 { await store.translateInput("Sample \(index)")?.value }
        XCTAssertEqual(store.history.entries.count, 20)
        let recent = try XCTUnwrap(store.history.entries.first)
        XCTAssertTrue(recent.matches("sample 21"))
        XCTAssertTrue(recent.matches("已译"))
        XCTAssertFalse(recent.matches("missing"))
        store.history.remove(recent.id)
        XCTAssertEqual(store.history.entries.count, 19)
        store.history.clear()
        XCTAssertTrue(store.history.entries.isEmpty)
    }
}
