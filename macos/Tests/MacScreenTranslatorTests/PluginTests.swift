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
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var requests: [URLRequest] = []
        let store = TranslationStore(apiKey: "text-only", plugins: try pluginFixture(), imageDefaults: defaults,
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
        store.usesTextService = false
        XCTAssertNotNil(store.imageServiceProblem)
        XCTAssertNil(store.confirmImage(preview.id))
        XCTAssertTrue(requests.isEmpty)
        store.visionAPIKey = "image-only"
        XCTAssertEqual(store.imageService.apiKey, "image-only")
        store.usesTextService = true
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

    func testExistingImageKeyAndCancellation() async throws {
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = TranslationStore(apiKey: "text-only", plugins: try pluginFixture(), imageDefaults: defaults,
            imageRecognitionOperation: { _,_ in "Late\n<<<TRANSLATION>>>\n迟到" })
        XCTAssertTrue(store.usesTextService)
        store.visionAPIKey = "existing"
        XCTAssertFalse(store.usesTextService)
        XCTAssertEqual(store.imageService.apiKey, "existing")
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
        store.usesTextService = true
        let restored = TranslationStore(apiKey: "text-only", imageDefaults: defaults)
        restored.visionAPIKey = "existing"
        XCTAssertTrue(restored.usesTextService)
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
