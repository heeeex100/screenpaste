import AppKit
import XCTest
@testable import MacScreenTranslator

extension XCTestCase {
    func pluginFixture(installed: Bool = true) throws -> PluginCatalog {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        var plugins = PluginCatalog(directory: directory)
        if installed {
            for plugin in CapinPlugin.allCases { try plugins.change(plugin, .install()) }
        }
        return plugins
    }
}

@MainActor
final class PluginTests: XCTestCase {
    private func sample() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    func testIndependentInstallRepairAndPreferences() throws {
        var plugins = try pluginFixture(installed: false)
        XCTAssertTrue(plugins.installed.isEmpty)
        XCTAssertThrowsError(try plugins.change(.scene, .install()))
        try plugins.change(.image, .install())
        try plugins.change(.scene, .install())
        XCTAssertFalse(plugins.enabled(.scene))
        try plugins.change(.scene, .enable(true))
        try plugins.change(.image, .enable(false))
        XCTAssertFalse(plugins.enabled(.scene))
        plugins = PluginCatalog(directory: plugins.directory)
        XCTAssertTrue(plugins.selected(.scene))
        XCTAssertFalse(plugins.enabled(.image))
        try plugins.change(.image, .enable(true))
        XCTAssertTrue(plugins.enabled(.scene))
        let file = plugins.directory.appendingPathComponent(CapinPlugin.image.file)
        XCTAssertThrowsError(try plugins.change(.notes, .install(file)))
        try Data("broken".utf8).write(to: file)
        XCTAssertThrowsError(try plugins.prompt(language: "中文", style: .natural))
        plugins.refresh()
        XCTAssertTrue(plugins.damaged.contains(.image))
        XCTAssertFalse(plugins.enabled(.scene))
        try plugins.change(.image, .install())
        try plugins.change(.image, .uninstall)
        XCTAssertFalse(plugins.enabled(.scene))
        try plugins.change(.image, .install())
        XCTAssertTrue(plugins.enabled(.scene))
        try FileManager.default.removeItem(at: file)
        plugins.refresh()
        XCTAssertFalse(plugins.enabled(.image))
    }

    func testFailedWriteKeepsPreviousSelection() throws {
        var catalog = try pluginFixture()
        let flag = catalog.directory.appendingPathComponent("toggle-image-translation")
        try FileManager.default.createDirectory(at: flag, withIntermediateDirectories: false)
        catalog.refresh()
        XCTAssertFalse(catalog.enabled(.image))
        XCTAssertThrowsError(try catalog.change(.image, .enable(true)))
        XCTAssertFalse(catalog.enabled(.image))
        XCTAssertTrue(FileManager.default.fileExists(atPath: flag.path))
    }

    func testPromptStylesAndOptionalScene() throws {
        var plugins = try pluginFixture()
        for style in TranslationStyle.allCases {
            let prompt = try plugins.prompt(language: "日本語", style: style)
            XCTAssertTrue(prompt.contains(style.instruction))
            XCTAssertTrue(prompt.contains("日本語"))
            XCTAssertFalse(prompt.contains("Silently infer"))
        }
        try plugins.change(.scene, .enable(true))
        XCTAssertTrue(try plugins.prompt(language: "中文", style: .software).contains("Silently infer"))
        XCTAssertThrowsError(try PluginCatalog.parse("missing separator"))
    }

    func testPinPreviewSharesOnlyTheSelectedService() async throws {
        _ = NSApplication.shared
        var requests: [URLRequest] = []
        let store = TranslationStore(apiKey: "text-only", plugins: try pluginFixture(),
            imageRecognitionOperation: { _, config in
                guard case .model(let settings) = config else { XCTFail(); return "" }
                requests.append(try ImageRecognition.makeRequest(png: Data([1]), settings: settings))
                return "Hello\n<<<TRANSLATION>>>\n你好"
            })
        let board = PinBoard()
        board.imageTranslationEnabled = true
        let pin = try board.pinImage(sample())
        defer { board.close(pin) }
        let windows = AppVisibilityController()
        windows.showSettings(store: store, page: .translation, setHotkeyEnabled: { _ in })
        board.previewImage = { image in
            store.previewImage(image, hideOnCancel: true)
            windows.showMainWindow(store: store, capture: {}, recognize: {}, pin: {}, pinClipboard: {},
                                   pinImage: { _ in }, pinText: { _ in }, setHotkeyEnabled: { _ in })
        }
        let menu = try XCTUnwrap(pin.panel.contentView?.menu)
        let entry = try XCTUnwrap(menu.item(withTitle: "图片翻译…"))
        menu.performActionForItem(at: menu.index(of: entry))
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        let preview = try XCTUnwrap(store.preview)
        let window = try XCTUnwrap(NSApp.windows.first { $0.identifier?.rawValue == "translatorMainWindow" && $0.isVisible })
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.sheets.isEmpty)
        XCTAssertFalse(windows.settingsWindow?.isVisible == true)
        windows.showSettings(store: store, page: .translation, setHotkeyEnabled: { _ in })
        XCTAssertFalse(window.isVisible)
        store.apiKey = ""
        XCTAssertNotNil(store.imageServiceProblem)
        XCTAssertNil(store.confirmImage(preview.id))
        XCTAssertTrue(requests.isEmpty)
        store.apiKey = "text-only"
        windows.settingsWindow?.close()
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(store.preview?.id, preview.id)
        XCTAssertNil(store.imageServiceProblem)
        let task = store.confirmImage(preview.id)
        XCTAssertNil(store.confirmImage(preview.id))
        await task?.value
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.url?.host, store.provider.baseURL.host)
        XCTAssertEqual(requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer text-only")
        XCTAssertEqual(store.translation, "你好")
        XCTAssertNil(store.sendingPreview)
        XCTAssertNil(store.preview)
        XCTAssertTrue(window.sheets.isEmpty)
        menu.performActionForItem(at: menu.index(of: entry))
        await withCheckedContinuation { continuation in DispatchQueue.main.async { continuation.resume() } }
        XCTAssertTrue(store.preview?.hideOnCancel == true)
        windows.hideToMenuBar()
        XCTAssertFalse(window.isVisible)
        XCTAssertNil(store.preview)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(store.translation, "你好")
    }

    func testUnifiedModelAndCancellation() async throws {
        let store = TranslationStore(apiKey: "text-only", plugins: try pluginFixture(),
            imageRecognitionOperation: { _,_ in "Late\n<<<TRANSLATION>>>\n迟到" })
        XCTAssertEqual(store.imageService.apiKey, store.apiKey)
        XCTAssertEqual(store.imageService.model, store.model)
        XCTAssertEqual(store.imageService.baseURL, store.provider.baseURL.absoluteString)
        store.source = "Keep"
        store.translation = "保留"
        store.previewImage(try sample())
        let task = try XCTUnwrap(store.confirmImage(try XCTUnwrap(store.preview?.id)))
        store.dismissPreview()
        await task.value
        XCTAssertTrue(task.isCancelled)
        XCTAssertNil(store.sourceImage)
        XCTAssertFalse(store.uploading)
        XCTAssertEqual(store.translation, "保留")
    }

    func testPreviewAndConfirmedSingleRequest() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), translationOperation: { _,_,_,_,_ in
            XCTFail("No second translation request"); return ""
        }, imageRecognitionOperation: { image, config in
            guard case .model(let settings) = config else { XCTFail(); return "" }
            XCTAssertTrue(settings.instruction?.contains("<<<TRANSLATION>>>") == true)
            XCTAssertEqual(image.width, 40)
            calls += 1
            return "Hello\r\n<<<TRANSLATION>>>\r\n你好"
        })
        store.source = "Hi"
        store.translation = "你好"
        let image = try sample()
        XCTAssertNil(store.processCapture(image, mode: .translation))
        let first = try XCTUnwrap(store.preview)
        store.preview = nil
        XCTAssertNil(store.confirmImage(first.id))
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        XCTAssertTrue(PinContent.writeImage(image, to: board))
        XCTAssertNil(store.translateClipboard(from: board))
        XCTAssertEqual(calls, 0)
        let id = try XCTUnwrap(store.preview?.id)
        await store.confirmImage(id)?.value
        XCTAssertNil(store.confirmImage(id))
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.source, "Hello")
        XCTAssertTrue(store.hasCurrentTranslation)
        XCTAssertEqual(store.translation, "你好")
        try store.changePlugin(.image, .enable(false))
        XCTAssertEqual(store.translation, "你好")
        XCTAssertFalse(store.canLearnCurrentText)
    }

    func testRetryAfterMalformedResponseRequiresNewConsent() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            calls += 1
            return "missing separator"
        })
        store.source = "Previous"
        store.translation = "之前"
        store.previewImage(try sample(), hideOnCancel: true)
        let original = try XCTUnwrap(store.preview)
        await store.confirmImage(original.id)?.value
        XCTAssertEqual(store.state, .failed)
        XCTAssertTrue(store.preview?.hideOnCancel == true)
        store.retryLastTranslation()
        XCTAssertTrue(store.preview?.hideOnCancel == true)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(store.preview?.image === original.image)
        XCTAssertNil(store.confirmImage(original.id))
        XCTAssertEqual(store.translation, "之前")
    }

    func testImageReplyWithoutTextOrSeparator() async throws {
        var responses = ["<<<NO_TEXT>>>", "图中没有文字。", "Hi  <<<TRANSLATION>>>  你好", "<<<TRANSLATION>>>"]
        let store = TranslationStore(apiKey: "mock", plugins: try pluginFixture(),
            imageRecognitionOperation: { _, config in
                guard case .model(let settings) = config else { XCTFail(); return "" }
                XCTAssertTrue(settings.instruction?.contains("<<<NO_TEXT>>>") == true)
                return responses.removeFirst()
            })
        let session = ImageTranslationSession(try sample(), store: store)
        let profile = ImageTranslationSession.Profile(store)
        await session.send(profile)?.value
        guard case .noText? = session.reply else { XCTFail(); return }
        XCTAssertNil(session.error)
        XCTAssertNil(session.result)
        XCTAssertNil(session.showNotes())
        session.reviewImage()
        XCTAssertEqual(responses.count, 3)
        await session.send(profile)?.value
        guard case .unstructured(let reply)? = session.reply else { XCTFail(); return }
        XCTAssertEqual(reply, "图中没有文字。")
        XCTAssertNil(session.result)
        session.reviewImage()
        await session.send(profile)?.value
        XCTAssertEqual(session.result?.source, "Hi")
        XCTAssertEqual(session.result?.translation, "你好")
        session.retranslate()
        await session.send(profile)?.value
        guard case .noText? = session.reply else { XCTFail(); return }
        session.cancel()
        XCTAssertNil(session.reply)
        XCTAssertEqual(session.result?.translation, "你好")
        XCTAssertTrue(responses.isEmpty)
        XCTAssertThrowsError(try PluginCatalog.parse("Hi<<<TRANSLATION>>>", allowMissingSource: true))
        XCTAssertThrowsError(try PluginCatalog.parse("A<<<TRANSLATION>>>B<<<TRANSLATION>>>C", allowMissingSource: true))
        XCTAssertThrowsError(try PluginCatalog.parse("  ", allowMissingSource: true))
    }

    func testEditRecognizedSourceOnlySendsTextAndKeepsOriginal() async throws {
        var images = 0
        var sent: [String] = []
        var learned: [String] = []
        let store = TranslationStore(apiKey: "test", plugins: try pluginFixture(),
            learningOperation: { source, _, key, model, provider in
                XCTAssertEqual(key, "test")
                learned.append(source)
                return LearningNote(summary: source, keyPoints: "", words: "")
            }, translationOperation: { text, key, _, target, _ in
                XCTAssertEqual(key, "test")
                XCTAssertEqual(target, "English")
                sent.append(text)
                if sent.count == 1 { throw URLError(.timedOut) }
                return "Bird"
            }, imageRecognitionOperation: { _, config in
                guard case .model(let settings) = config else { XCTFail(); return "" }
                XCTAssertEqual(settings.apiKey, "test")
                images += 1
                return "菜单\n鸟\n<<<TRANSLATION>>>\nMenu Bird"
            })
        let session = ImageTranslationSession(try sample(), store: store)
        let profile = ImageTranslationSession.Profile(store)
        session.language = "English"
        await session.send(profile)?.value
        await session.showNotes()?.value
        session.editSource()
        XCTAssertEqual(session.draft, "菜单\n鸟")
        session.draft = " "
        XCTAssertNil(session.translateDraft(profile))
        session.cancel()
        XCTAssertTrue(sent.isEmpty)
        session.editSource()
        session.draft = "鸟"
        await session.translateDraft(profile)?.value
        XCTAssertEqual(session.draft, "鸟")
        XCTAssertEqual(session.result?.translation, "Menu Bird")
        XCTAssertNotNil(session.note)
        let request = session.translateDraft(profile)
        XCTAssertNil(session.translateDraft(profile))
        await request?.value
        XCTAssertNil(session.note)
        XCTAssertEqual(session.result?.translation, "Bird")
        XCTAssertEqual(session.originalSource, "菜单\n鸟")
        await session.showNotes()?.value
        XCTAssertEqual(images, 1)
        XCTAssertEqual(sent, ["鸟", "鸟"])
        XCTAssertEqual(learned, ["菜单\n鸟", "鸟"])
    }

    func testImageConfirmationPreferenceOnlyAffectsNewCommands() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _, _ in
            calls += 1
            if calls == 2 { throw URLError(.timedOut) }
            return "Hello<<<TRANSLATION>>>你好"
        })
        let saved = store.confirmImageUpload
        defer { store.confirmImageUpload = saved }
        store.confirmImageUpload = true
        let waiting = ImageTranslationSession(try sample(), store: store)
        XCTAssertNil(waiting.start())
        store.confirmImageUpload = false
        XCTAssertFalse(TranslationStore(apiKey: "fixture", plugins: store.plugins).confirmImageUpload)
        XCTAssertNil(waiting.start())
        XCTAssertEqual(calls, 0)
        waiting.shutdown()

        let session = ImageTranslationSession(try sample(), store: store)
        await session.start()?.value
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(session.result?.translation, "你好")
        XCTAssertNil(session.start())
        await session.retranslate()?.value
        XCTAssertNotNil(session.error)
        XCTAssertNil(session.start())
        XCTAssertEqual(calls, 2)
        session.cancel()
        store.confirmImageUpload = true
        XCTAssertNil(session.retranslate())
        XCTAssertTrue(session.confirming)
        XCTAssertEqual(calls, 2)
    }

    func testDirectImageTranslationStillChecksKeyPluginAndCancellation() async throws {
        var calls = 0
        let store = TranslationStore(apiKey: "", plugins: try pluginFixture(), imageRecognitionOperation: { _, _ in
            calls += 1
            return "Hello<<<TRANSLATION>>>你好"
        })
        let saved = store.confirmImageUpload
        defer { store.confirmImageUpload = saved }
        store.confirmImageUpload = false
        let image = try sample()
        let missingKey = ImageTranslationSession(image, store: store)
        XCTAssertNil(missingKey.start())
        store.apiKey = "fixture"
        XCTAssertNil(missingKey.start())
        let cancelled = ImageTranslationSession(image, store: store)
        let task = try XCTUnwrap(cancelled.start())
        cancelled.cancel()
        await task.value
        XCTAssertNil(cancelled.start())
        try store.changePlugin(.image, .enable(false))
        let disabled = ImageTranslationSession(image, store: store)
        XCTAssertNil(disabled.start())
        XCTAssertEqual(calls, 0)
    }

    func testImageSessionConsentCacheAndRetranslation() async throws {
        var images = 0, notes = 0
        let store = TranslationStore(apiKey: "mock", plugins: try pluginFixture(),
            learningOperation: { source, translated, _, _, _ in
                notes += 1
                XCTAssertEqual(source, "Bird")
                XCTAssertEqual(translated, "鸟")
                return LearningNote(summary: "句意", keyPoints: "表达", words: "词汇")
            }, imageRecognitionOperation: { _, _ in
                images += 1
                if images == 2 { throw URLError(.notConnectedToInternet) }
                return "Bird\n<<<TRANSLATION>>>\n鸟"
            })
        store.source = "草稿"
        store.translation = "draft"
        let session = ImageTranslationSession(try sample(), store: store)
        let profile = ImageTranslationSession.Profile(store)
        XCTAssertEqual(images, 0)
        let first = session.send(profile)
        XCTAssertNil(session.send(profile))
        await first?.value
        XCTAssertEqual(images, 1)
        XCTAssertEqual(notes, 0)
        await session.showNotes()?.value
        session.cancel()
        XCTAssertNil(session.showNotes())
        XCTAssertEqual(images + notes, 2)
        session.retranslate()
        await session.send(profile)?.value
        XCTAssertNotNil(session.error)
        XCTAssertEqual(session.result?.translation, "鸟")
        XCTAssertNotNil(session.note)
        session.cancel()
        XCTAssertFalse(session.confirming)
        session.retranslate()
        await session.send(profile)?.value
        XCTAssertNil(session.note)
        XCTAssertEqual(store.source, "草稿")
        XCTAssertEqual(store.translation, "draft")
        store.apiKey = "changed"
        XCTAssertNil(session.showNotes())
        XCTAssertNotNil(session.noteError)
        session.retranslate()
        XCTAssertNil(session.send(profile))
        XCTAssertEqual(images, 3)
    }

    func testImageWindowsIgnoreLateResultsAndProtectOtherImages() async throws {
        var pending: CheckedContinuation<String, Never>?
        let firstImage = try sample()
        let store = TranslationStore(apiKey: "mock", plugins: try pluginFixture(),
            imageRecognitionOperation: { image, _ in
                if image === firstImage { return await withCheckedContinuation { pending = $0 } }
                return "<<<TRANSLATION>>>\n第二张"
            })
        let a = ImageTranslationSession(firstImage, store: store)
        let b = ImageTranslationSession(try sample(), store: store)
        let first = a.send(.init(store))
        await b.send(.init(store))?.value
        XCTAssertTrue(a.sending)
        XCTAssertEqual(b.result?.translation, "第二张")
        XCTAssertNil(b.showNotes())
        XCTAssertNotNil(b.noteError)
        a.shutdown()
        pending?.resume(returning: "Late\n<<<TRANSLATION>>>\n迟到")
        await first?.value
        XCTAssertNil(a.result)
        XCTAssertEqual(b.result?.translation, "第二张")
        XCTAssertNil(a.send(.init(store)))
    }

    func testImageSessionNoteRetryAndPluginShutdown() async throws {
        var notes = 0, images = 0
        var pending: CheckedContinuation<LearningNote, Never>?
        let store = TranslationStore(apiKey: "mock", plugins: try pluginFixture(),
            learningOperation: { _, _, _, _, _ in
                notes += 1
                if notes == 1 { throw URLError(.timedOut) }
                return await withCheckedContinuation { pending = $0 }
            }, imageRecognitionOperation: { _, _ in
                images += 1
                return "Hi\n<<<TRANSLATION>>>\n你好"
            })
        let session = ImageTranslationSession(try sample(), store: store)
        store.pluginsChanged = { [weak session] in session?.syncPlugins() }
        await session.send(.init(store))?.value
        await session.showNotes()?.value
        XCTAssertNotNil(session.noteError)
        let task = session.showNotes(retry: true)
        while pending == nil && session.loadingNote { await Task.yield() }
        try store.changePlugin(.notes, .enable(false))
        pending?.resume(returning: LearningNote(summary: "late", keyPoints: "", words: ""))
        await task?.value
        XCTAssertFalse(session.expanded)
        XCTAssertNil(session.note)
        XCTAssertEqual(session.result?.translation, "你好")
        XCTAssertEqual(images, 1)
        var closed = false
        session.close = { closed = true }
        try store.changePlugin(.image, .enable(false))
        XCTAssertTrue(closed)
    }

    func testDisableCancelsPendingUploadAndRejectsLateResult() async throws {
        let started = expectation(description: "upload")
        var pending: CheckedContinuation<String, Never>?
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _,_ in
            await withCheckedContinuation { pending = $0; started.fulfill() }
        })
        store.source = "Saved"
        store.translation = "保留"
        store.previewImage(try sample())
        let task = store.confirmImage(try XCTUnwrap(store.preview?.id))
        await fulfillment(of: [started], timeout: 2)
        try store.changePlugin(.image, .uninstall)
        XCTAssertTrue(task?.isCancelled == true)
        pending?.resume(returning: "Hello\n<<<TRANSLATION>>>\n你好")
        await task?.value
        XCTAssertEqual(store.translation, "保留")
        XCTAssertEqual(store.source, "Saved")
        XCTAssertNil(store.sourceImage)
        XCTAssertFalse(store.uploading)
    }
}
