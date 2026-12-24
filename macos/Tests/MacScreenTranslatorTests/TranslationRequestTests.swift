import XCTest
@testable import MacScreenTranslator

@MainActor
final class TranslationRequestTests: XCTestCase {
    private final class Gate {
        let started = XCTestExpectation(description: "translation started")
        var continuation: CheckedContinuation<String, Error>?
        func run() async throws -> String {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                started.fulfill()
            }
        }
    }

    func testImmediateCancelAndReplacementSkipQueuedOperations() async {
        var calls: [String] = []
        let store = TranslationStore(apiKey: "fixture", translationOperation: { text, _, _, _, _ in
            calls.append(text)
            return text
        })
        let cancelled = store.translateInput("cancel")
        store.cancelTranslation()
        await cancelled?.value
        XCTAssertEqual(store.state, .cancelled)
        let old = store.translateInput("old")
        let latest = store.translateInput("latest")
        await old?.value
        await latest?.value
        XCTAssertEqual(calls, ["latest"])
        XCTAssertEqual(store.translation, "latest")
    }

    func testServiceChangeBeforeDispatchSkipsTranslation() async {
        let store = TranslationStore(apiKey: "fixture", translationOperation: { _, _, _, _, _ in
            XCTFail("Changed credentials must not receive a queued request")
            return ""
        })
        let task = store.translateInput("sample")
        store.apiKey = "changed"
        await task?.value
        XCTAssertEqual(store.state, .cancelled)
        XCTAssertFalse(store.isTranslating)
    }

    func testLanguageChangeDuringTranslationSuppressesCompletion() async {
        let gate = Gate()
        let store = TranslationStore(apiKey: "fixture", translationOperation: { _, _, _, _, _ in
            try await gate.run()
        })
        let original = store.targetLanguage
        let observer = NotificationCenter.default.addObserver(forName: .translationCompleted, object: nil, queue: nil) {
            if ($0.object as? TranslationDisplayResult)?.source == "language fixture" {
                XCTFail("Stale translation opened a result panel")
            }
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
            store.targetLanguage = original
        }
        let task = store.translateInput("language fixture")
        await fulfillment(of: [gate.started], timeout: 2)
        store.targetLanguage = original == "English" ? "日本語" : "English"
        gate.continuation?.resume(returning: "stale")
        await task?.value
        XCTAssertEqual(store.state, .cancelled)
        XCTAssertTrue(store.translation.isEmpty)
        XCTAssertFalse(store.isTranslating)
    }

    func testNotesRequireSameProviderModelAndKeyUntilRetranslation() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), learningOperation: { _, _, _, _, _ in
            calls += 1
            return LearningNote(summary: "note", keyPoints: "", words: "")
        }, translationOperation: { _, _, _, _, _ in "译文" })
        let original = (store.providerRaw, store.model)
        defer { (store.providerRaw, store.model) = original }
        await store.translateInput("sample")?.value
        store.model += "-changed"
        XCTAssertNil(store.loadLearningNote())
        store.model = original.1
        store.apiKey = "changed"
        XCTAssertNil(store.loadLearningNote())
        store.apiKey = "fixture"
        store.providerRaw = store.provider == .deepSeek ? "openai" : "deepseek"
        XCTAssertFalse(store.hasCurrentTranslation)
        XCTAssertNil(store.loadLearningNote())
        XCTAssertEqual(calls, 0)
        await store.translateInput("sample")?.value
        await store.loadLearningNote()?.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.learningNote?.summary, "note")
    }

    func testTargetChangeMarksExistingResultStaleUntilExplicitTranslation() async {
        var requests = 0
        let store = TranslationStore(apiKey: "fixture", translationOperation: { _,_,_,language,_ in
            requests += 1
            return language
        })
        let original = store.targetLanguage
        defer { store.targetLanguage = original }
        await store.translateInput("Test")?.value
        XCTAssertTrue(store.hasCurrentTranslation)
        XCTAssertFalse(store.showsStatus)
        store.targetLanguage = original == "English" ? "日本語" : "English"
        XCTAssertFalse(store.hasCurrentTranslation)
        XCTAssertEqual(requests, 1)
        await store.translateInput(store.source)?.value
        XCTAssertTrue(store.hasCurrentTranslation)
        XCTAssertEqual(store.translation, store.targetLanguage)
        XCTAssertEqual(requests, 2)
    }

    func testNewTranslationReplacesPendingRequestAndRejectsLateSuccess() async {
        let a = Gate(), b = Gate()
        let store = TranslationStore(apiKey: "test", translationOperation: { text, _, _, _, _ in
            try await (text == "A" ? a : b).run()
        })
        let old = store.translateInput("A")
        await fulfillment(of: [a.started], timeout: 2)
        let current = store.translateInput("B")
        await fulfillment(of: [b.started], timeout: 2)
        b.continuation?.resume(returning: "译文 B")
        await current?.value
        a.continuation?.resume(returning: "译文 A")
        await old?.value
        XCTAssertEqual(store.source, "B")
        XCTAssertEqual(store.translation, "译文 B")
        XCTAssertEqual(store.state, .succeeded)
    }

    func testPreparingCaptureImmediatelyCancelsPendingRequestAndRejectsLateFailure() async {
        let gate = Gate()
        let store = TranslationStore(apiKey: "test", translationOperation: { _, _, _, _, _ in try await gate.run() })
        let old = store.translateInput("A")
        await fulfillment(of: [gate.started], timeout: 2)
        XCTAssertTrue(store.isTranslating)
        store.prepareForCapture()
        XCTAssertFalse(store.isTranslating)
        XCTAssertEqual(store.state, .idle)
        store.status = "请框选要翻译的区域…"
        gate.continuation?.resume(throwing: NSError(domain: "old", code: 1))
        await old?.value
        XCTAssertEqual(store.status, "请框选要翻译的区域…")
        XCTAssertEqual(store.state, .idle)
    }

    func testOldFailureCannotStopReplacementTranslation() async {
        let a = Gate(), b = Gate()
        let store = TranslationStore(apiKey: "test", translationOperation: { text, _, _, _, _ in
            try await (text == "A" ? a : b).run()
        })
        let old = store.translateInput("A")
        await fulfillment(of: [a.started], timeout: 2)
        store.prepareForCapture()
        let current = store.translateInput("B")
        await fulfillment(of: [b.started], timeout: 2)
        a.continuation?.resume(throwing: NSError(domain: "old", code: 1))
        await old?.value
        XCTAssertTrue(store.isTranslating)
        XCTAssertEqual(store.state, .translating)
        XCTAssertEqual(store.status, "正在翻译输入文字…")
        b.continuation?.resume(returning: "译文 B")
        await current?.value
        XCTAssertEqual(store.translation, "译文 B")
    }
    func testEditingSourceWhileRequestRunsRejectsMismatchedResult() async {
        let gate = Gate()
        let store = TranslationStore(apiKey: "test", translationOperation: { _, _, _, _, _ in try await gate.run() })
        let task = store.translateInput("Original sentence")
        await fulfillment(of: [gate.started], timeout: 2)
        store.source = "Edited sentence"
        gate.continuation?.resume(returning: "旧原文的译文")
        await task?.value
        XCTAssertTrue(store.translation.isEmpty)
        XCTAssertFalse(store.isTranslating)
        XCTAssertEqual(store.status, "原文已修改，请重新翻译。")
    }

    func testRetryUsesEditedSource() async {
        var inputs: [String] = []
        let store = TranslationStore(apiKey: "test", translationOperation: { text, _, _, _, _ in
            inputs.append(text)
            throw TranslationError.message("暂时不可用")
        })
        await store.translateInput("Original")?.value
        store.source = "Edited"
        store.retryLastTranslation()
        for _ in 0..<20 where inputs.count < 2 { await Task.yield() }
        XCTAssertEqual(inputs, ["Original", "Edited"])
    }

    func testEditedSourceCannotGenerateLearningFromOldTranslation() async {
        let store = TranslationStore(apiKey: "test", translationOperation: { _, _, _, _, _ in "译文" })
        await store.translateInput("This sentence is worth learning.")?.value
        XCTAssertTrue(store.hasCurrentTranslation)
        store.source = "This is a different sentence."
        XCTAssertFalse(store.hasCurrentTranslation)
        XCTAssertNil(store.loadLearningNote())
    }

    func testMissingModelFailsBeforeCallingService() async {
        let store = TranslationStore(apiKey: "test", translationOperation: { _, _, _, _, _ in
            XCTFail("empty model should not reach network operation")
            return ""
        })
        let originalModel = store.model
        defer { store.model = originalModel }
        store.model = "  "
        await store.translateInput("Test sentence")?.value
        XCTAssertEqual(store.state, .failed)
        XCTAssertEqual(store.status, "请在设置中填写翻译模型名称。")
    }

}
