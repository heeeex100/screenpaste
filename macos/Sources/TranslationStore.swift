import AppKit
import Carbon.HIToolbox
import Vision
import SwiftUI

extension Notification.Name {
    static let translationCompleted = Notification.Name("translationCompleted")
    static let ocrCompleted = Notification.Name("ocrCompleted")
}

enum CaptureOperation { case translation, ocr }

enum TranslationState: Equatable {
    case idle
    case recognizing
    case translating
    case succeeded
    case failed
    case cancelled
}

struct OCRDisplayResult {
    let text: String
}

struct LearningNote: Equatable {
    let summary: String
    let keyPoints: String
    let words: String
}

enum APIProvider: String, CaseIterable, Identifiable {
    case deepSeek = "deepseek"
    case openAI = "openai"

    func verifyKey(_ key: String, session: URLSession = .shared) async throws {
        let token = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: { $0.isWhitespace }) else {
            throw TranslationError.message("请只粘贴密钥本身，不要包含 Bearer 或空格。")
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("models"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 401: throw TranslationError.message("\(title) 拒绝了此密钥（401）。请核对服务商并更换 API Key。")
        case 200:
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["data"] is [[String: Any]] else {
                throw TranslationError.message("模型列表格式异常，无法验证密钥。")
            }
        default: throw TranslationError.message("无法查询模型列表（HTTP \(status)），暂时无法确认密钥。")
        }
    }

    var id: String { rawValue }
    var title: String { self == .openAI ? "OpenAI" : "DeepSeek" }
    var defaultModel: String { self == .openAI ? "gpt-4o-mini" : "deepseek-flash" }
    var baseURL: URL { URL(string: self == .openAI ? "https://api.openai.com/v1" : "https://api.deepseek.com")! }
}

/// 保存界面状态，并串联截图、Vision OCR 和可切换的翻译服务。
@MainActor
final class TranslationStore: ObservableObject {
    struct Profile: Equatable {
        let model, key: String
        let provider: APIProvider
        @MainActor init(_ store: TranslationStore) {
            (provider, model, key) = (store.provider, store.model, store.apiKey)
        }
    }

    private struct TranslationContext: Equatable {
        let profile: Profile
        let language: String
        @MainActor init(_ store: TranslationStore) {
            profile = Profile(store)
            language = store.targetLanguage
        }
    }

    struct Preview: Identifiable {
        let id = UUID()
        let image: CGImage
        var hideOnCancel = false
    }
    @Published var preview: Preview?
    @Published private(set) var plugins: PluginCatalog
    @Published private(set) var sendingPreview: Preview?
    var uploading: Bool { sendingPreview != nil }
    @Published private(set) var previewError: String?
    var imageService: VisionModelSettings {
        VisionModelSettings(baseURL: provider.baseURL.absoluteString, model: model, apiKey: apiKey)
    }

    var imageServiceProblem: String? {
        let settings = imageService
        if settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "请填写 \(provider.title) API Key。"
        }
        do { _ = try ImageRecognition.endpoint(settings); return nil }
        catch { return error.localizedDescription }
    }
    private var previousImage: CGImage?
    private(set) var failedImage: CGImage?
    @Published var confirmImageUpload = UserDefaults.standard.object(forKey: "capinConfirmImageUpload") as? Bool ?? true {
        didSet { UserDefaults.standard.set(confirmImageUpload, forKey: "capinConfirmImageUpload") }
    }
    @AppStorage("capinTranslationStyle") var style = TranslationStyle.natural
    var presentImage: ((CGImage) -> Void)?
    var pluginsChanged: (() -> Void)?

    func changePlugin(_ plugin: CapinPlugin, _ change: PluginCatalog.Change) throws {
        defer { refreshPlugins() }
        try plugins.change(plugin, change)
    }

    func refreshPlugins() {
        plugins.refresh()
        if !plugins.enabled(.image) {
            preview = nil
            failedImage = nil
            if uploading { cancelTranslation() }
        }
        if !plugins.enabled(.notes) { invalidateLearningNote() }
        pluginsChanged?()
    }

    func dismissPreview() {
        if uploading { cancelTranslation() }
        if previewError != nil {
            failedImage = nil
            showsStatus = false
        }
        previewError = nil
        preview = nil
    }

    func previewImage(_ image: CGImage, hideOnCancel: Bool = false) {
        refreshPlugins()
        guard plugins.enabled(.image) else {
            status = "请在设置的插件页安装并启用图片翻译。"
            return
        }
        if let presentImage { presentImage(image); return }
        if isTranslating { cancelTranslation() }
        previewError = nil
        preview = Preview(image: image, hideOnCancel: hideOnCancel)
    }

    @discardableResult
    func confirmImage(_ id: UUID) -> Task<Void, Never>? {
        refreshPlugins()
        guard !uploading, let pending = preview, pending.id == id, imageServiceProblem == nil else { return nil }
        let context = TranslationContext(self)
        var settings = imageService
        do { settings.instruction = try plugins.prompt(language: context.language, style: style) }
        catch { previewError = error.localizedDescription; return nil }
        previewError = nil
        preview = nil
        beginRequest(.translating, captureMode: .translation)
        sendingPreview = pending
        previousImage = sourceImage
        sourceImage = pending.image
        status = "正在翻译图片…"
        let requestID = activeRequestID
        let operation = imageRecognitionOperation
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let response = try await operation(pending.image, .model(settings))
                try Task.checkCancellation()
                guard let self, requestID == self.activeRequestID else { return }
                guard context == TranslationContext(self) else {
                    self.finishAbortedUpload()
                    self.rejectChangedSettings()
                    return
                }
                let result = try PluginCatalog.parse(response).includingInterface
                self.sendingPreview = nil
                self.previousImage = nil
                self.source = result.source
                self.imageDerived = true
                self.translation = result.translation
                self.isTranslating = false
                self.state = .succeeded
                self.status = "图片翻译完成"
                self.showsStatus = false
                NotificationCenter.default.post(name: .translationCompleted, object: result)
            } catch {
                guard let self, requestID == self.activeRequestID else { return }
                self.finishAbortedUpload()
                if error is CancellationError { self.cancelled() }
                else {
                    self.preview = Preview(image: pending.image, hideOnCancel: pending.hideOnCancel)
                    self.previewError = error.localizedDescription
                    self.failedImage = pending.image
                    self.fail(error.localizedDescription)
                }
            }
        }
        activeTask = task
        return task
    }

    @Published private(set) var sourceImage: CGImage?

    func dismissSourceImage() { sourceImage = nil; failedImage = nil }

    private(set) var imageDerived = false
    func pasteSource(from pasteboard: NSPasteboard = .general) -> Bool {
        guard let value = pasteboard.string(forType: .string), !value.isEmpty else { return false }
        source = value
        imageDerived = pasteboard.types?.contains(ClipboardInput.imageText) == true
        return true
    }
    @Published var source = "" {
        didSet {
            if source.isEmpty { imageDerived = false }
            if source != oldValue { invalidateLearningNote() }
            // Canonically equivalent strings can still have different UTF-16 offsets.
            if !segmentPairs.isEmpty && !source.utf16.elementsEqual(oldValue.utf16) { segmentPairs = [] }
        }
    }
    @Published private(set) var partialTranslation = ""
    @Published private(set) var segmentProgress: String?
    @Published private(set) var segmentPairs: [TextSegments.Pair] = []
    @Published var translation = "" {
        didSet {
            segmentPairs = []
            translatedSource = source
            translatedWith = translation.isEmpty ? nil : TranslationContext(self)
            invalidateLearningNote()
        }
    }
    private var translatedSource = ""
    private var translatedWith: TranslationContext?
    var hasCurrentTranslation: Bool {
        !translation.isEmpty && translatedSource == source && translatedWith == TranslationContext(self)
    }
    @Published var learningError: String?
    @Published var learningNote: LearningNote?
    @Published var isLoadingLearningNote = false
    @Published var status = "" {
        didSet { showsStatus = !status.isEmpty }
    }
    @Published private(set) var showsStatus = false
    @Published var isTranslating = false
    let history: TranslationHistory
    @Published var apiKey: String {
        didSet { if oldValue != apiKey { history.clearSession() } }
    }
    @Published var apiKeyStorageError: String?
    @Published var shortcutError: String?
    var registerShortcut: ((HotKeyAction, HotKeyShortcut) -> String?)?
    typealias LearningOperation = (String, String, String, String, APIProvider) async throws -> LearningNote
    typealias TranslationOperation = (String, String, String, String, APIProvider) async throws -> String
    typealias ImageRecognitionOperation = (CGImage, ImageRecognitionConfiguration) async throws -> String
    let imageRecognitionOperation: ImageRecognitionOperation
    let translationOperation: TranslationOperation
    @Published private(set) var activeCaptureMode: CaptureOperation?
    let learningOperation: LearningOperation?
    private let learningTask = LearningNoteTask()
    @Published private(set) var state: TranslationState = .idle

    @AppStorage("apiProvider") var providerRaw = APIProvider.deepSeek.rawValue
    @AppStorage("deepseekModel") var model = "deepseek-flash"
    @AppStorage("targetLanguage") var targetLanguage = "中文（简体）"

    @AppStorage("recognitionLanguage") var recognitionLanguage = "自动识别"
    @AppStorage("captureHotKeyCode") private var captureHotKeyCode = Int(kVK_ANSI_T)
    @AppStorage("captureHotKeyModifiers") private var captureHotKeyModifiers = Int(controlKey | shiftKey)
    @AppStorage("clipboardHotKeyCode") private var clipboardHotKeyCode = Int(kVK_ANSI_V)
    @AppStorage("clipboardHotKeyModifiers") private var clipboardHotKeyModifiers = Int(controlKey | shiftKey)

    @AppStorage("screenshotHotKeyCode") private var screenshotKey = Int(kVK_ANSI_X)
    @AppStorage("screenshotHotKeyModifiers") private var screenshotModifiers = Int(cmdKey | shiftKey)
    var screenshotShortcut: (keyCode: UInt32, modifiers: UInt32) {
        (UInt32(screenshotKey), UInt32(screenshotModifiers))
    }
    var screenshotShortcutTitle: String {
        ShortcutFormatter.title(keyCode: screenshotShortcut.keyCode, modifiers: screenshotShortcut.modifiers)
    }
    func setScreenshotShortcut(keyCode: UInt32, modifiers: UInt32) {
        guard acceptShortcut(.screenshot, keyCode: keyCode, modifiers: modifiers) else { return }
        screenshotKey = Int(keyCode)
        screenshotModifiers = Int(modifiers)
        objectWillChange.send()
    }

    init(apiKey: String? = nil, plugins: PluginCatalog = PluginCatalog(),
         archive: TextHistoryArchive? = nil, learningOperation: LearningOperation? = nil,
         translationOperation: TranslationOperation? = nil,
         imageRecognitionOperation: ImageRecognitionOperation? = nil) {
        self.history = TranslationHistory(archive: archive)
        self.imageRecognitionOperation = imageRecognitionOperation ?? { image, configuration in
            try await ImageRecognition.recognize(image, configuration: configuration)
        }
        self.translationOperation = translationOperation ?? { text, key, model, language, provider in
            try await Self.callChatCompletion(text: text, apiKey: key, model: model, targetLanguage: language, provider: provider)
        }
        self.plugins = plugins
        self.learningOperation = learningOperation
        // 注入密钥和请求以便测试异步流程，不访问钥匙串或真实 API。
        if let apiKey { self.apiKey = apiKey; return }
        AppLogger.shared.info("应用启动")
        let provider = APIProvider(rawValue: UserDefaults.standard.string(forKey: "apiProvider") ?? "deepseek") ?? .deepSeek
        // 首次升级时，把旧版本 UserDefaults 中的明文 Key 一次性迁移到钥匙串。
        let legacyKey = UserDefaults.standard.string(forKey: "deepseekAPIKey") ?? ""
        do {
            if let storedKey = try KeychainStore.loadAPIKey(provider: provider) {
                self.apiKey = storedKey
                apiKeyStorageError = nil
            } else if provider == .deepSeek && !legacyKey.isEmpty {
                try KeychainStore.saveAPIKey(legacyKey, provider: .deepSeek)
                self.apiKey = legacyKey
                apiKeyStorageError = nil
                UserDefaults.standard.removeObject(forKey: "deepseekAPIKey")
            } else {
                self.apiKey = ""
                apiKeyStorageError = nil
            }
        } catch {
            self.apiKey = legacyKey
            apiKeyStorageError = error.localizedDescription
        }
    }

    var provider: APIProvider {
        get { APIProvider(rawValue: providerRaw) ?? .deepSeek }
        set {
            providerRaw = newValue.rawValue
            apiKeyStorageError = nil
            do { apiKey = try KeychainStore.loadAPIKey(provider: newValue) ?? "" }
            catch { apiKey = ""; apiKeyStorageError = error.localizedDescription }
            if model == APIProvider.deepSeek.defaultModel || model == APIProvider.openAI.defaultModel {
                model = newValue.defaultModel
            }
        }
    }

    var captureShortcutTitle: String {
        ShortcutFormatter.title(keyCode: UInt32(captureHotKeyCode), modifiers: UInt32(captureHotKeyModifiers))
    }

    var captureShortcut: (keyCode: UInt32, modifiers: UInt32) {
        (UInt32(captureHotKeyCode), UInt32(captureHotKeyModifiers))
    }

    @AppStorage("overviewHotKeyCode") private var overviewKey = Int(kVK_ANSI_P)
    @AppStorage("overviewHotKeyModifiers") private var overviewModifiers = Int(controlKey | shiftKey)

    var overviewShortcut: (keyCode: UInt32, modifiers: UInt32) {
        (UInt32(overviewKey), UInt32(overviewModifiers))
    }

    var overviewShortcutTitle: String {
        ShortcutFormatter.title(keyCode: overviewShortcut.keyCode, modifiers: overviewShortcut.modifiers)
    }

    func setOverviewShortcut(keyCode: UInt32, modifiers: UInt32) {
        guard acceptShortcut(.overview, keyCode: keyCode, modifiers: modifiers) else { return }
        overviewKey = Int(keyCode)
        overviewModifiers = Int(modifiers)
        objectWillChange.send()
    }

    var clipboardShortcutTitle: String {
        ShortcutFormatter.title(keyCode: UInt32(clipboardHotKeyCode), modifiers: UInt32(clipboardHotKeyModifiers))
    }

    var clipboardShortcut: (keyCode: UInt32, modifiers: UInt32) {
        (UInt32(clipboardHotKeyCode), UInt32(clipboardHotKeyModifiers))
    }

    @discardableResult
    func saveAPIKey() -> Bool {
        do {
            try KeychainStore.saveAPIKey(apiKey, provider: provider)
            apiKeyStorageError = nil
            AppLogger.shared.info("API Key 已保存")
            return true
        } catch {
            apiKeyStorageError = error.localizedDescription
            AppLogger.shared.error("保存 API Key 失败：\(error.localizedDescription)")
            return false
        }
    }

    var logFileURL: URL { AppLogger.shared.fileURL }

    func openLogFile() {
        AppLogger.shared.openInFinder()
    }

    func setCaptureShortcut(keyCode: UInt32, modifiers: UInt32) {
        guard acceptShortcut(.capture, keyCode: keyCode, modifiers: modifiers) else { return }
        captureHotKeyCode = Int(keyCode)
        captureHotKeyModifiers = Int(modifiers)
        objectWillChange.send()
    }

    func setClipboardShortcut(keyCode: UInt32, modifiers: UInt32) {
        guard acceptShortcut(.clipboard, keyCode: keyCode, modifiers: modifiers) else { return }
        clipboardHotKeyCode = Int(keyCode)
        clipboardHotKeyModifiers = Int(modifiers)
        objectWillChange.send()
    }

    private func acceptShortcut(_ action: HotKeyAction, keyCode: UInt32, modifiers: UInt32) -> Bool {
        let shortcuts: [HotKeyAction: (keyCode: UInt32, modifiers: UInt32)] =
            [.capture: captureShortcut, .clipboard: clipboardShortcut, .screenshot: screenshotShortcut, .overview: overviewShortcut]
        if shortcuts.contains(where: { $0.key != action && $0.value == (keyCode, modifiers) }) {
            shortcutError = "两个快捷键不能设置为同一组合键，已保留原配置。"
        } else if let registerShortcut {
            shortcutError = registerShortcut(action, HotKeyShortcut(keyCode: keyCode, modifiers: modifiers))
        } else {
            shortcutError = "快捷键服务尚未就绪，请稍后重试。"
        }
        if let shortcutError { status = shortcutError; return false }
        return true
    }

    @discardableResult
    func processCapture(_ image: CGImage, mode: CaptureOperation, pasteboard: NSPasteboard = .general) -> Task<Void, Never>? {
        if mode == .translation { previewImage(image); return nil }
        return copyRecognizedText(image, to: pasteboard)
    }

    /// 只把当前配置和服务交给贴图。贴图的编辑、取消和结果与工作台隔离。
    func pinServices() -> PinServices {
        let languages = recognitionLanguages()
        let recognize = imageRecognitionOperation
        let translate = translationOperation
        let (key, name, target, service) = (apiKey, model, targetLanguage, provider)
        return PinServices(recognize: { image in
            try await recognize(image, .local(languages: languages))
        }, translate: { text in
            guard !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw TranslationError.message("请在设置中填写翻译密钥和模型。")
            }
            return try await translate(text, key, name, target, service)
        })
    }

    // Local extraction never supplies the workbench's translation input.
    private func copyRecognizedText(_ image: CGImage, to pasteboard: NSPasteboard) -> Task<Void, Never> {
        beginRequest(.recognizing, captureMode: .ocr)
        let configuration = ImageRecognitionConfiguration.local(languages: recognitionLanguages())
        status = "正在本地取字…"
        let requestID = activeRequestID
        let operation = imageRecognitionOperation
        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await operation(image, configuration).trimmingCharacters(in: .whitespacesAndNewlines)
                try Task.checkCancellation()
                guard self.activeRequestID == requestID else { return }
                guard !text.isEmpty else { throw TranslationError.message("没有识别到文字。") }
                pasteboard.clearContents()
                guard pasteboard.setString(text, forType: .string) else {
                    throw TranslationError.message("无法复制文字，请重试。")
                }
                pasteboard.setData(Data(), forType: ClipboardInput.imageText)
                self.status = "文字识别完成，结果已复制"
                self.isTranslating = false
                self.state = .succeeded
                NotificationCenter.default.post(name: .ocrCompleted, object: OCRDisplayResult(text: text))
            } catch is CancellationError {
                guard self.activeRequestID == requestID else { return }
                self.cancelled()
            } catch {
                guard self.activeRequestID == requestID else { return }
                self.fail(error.localizedDescription)
            }
        }
        activeTask = task
        return task
    }

    @discardableResult
    func translateInput(_ text: String) -> Task<Void, Never>? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { status = "请输入要翻译的文字。"; return nil }
        return beginTextTranslation(value, status: "正在翻译输入文字…")
    }

    private func beginTextTranslation(_ text: String, status: String) -> Task<Void, Never>? {
        beginRequest(.translating)
        source = text
        translation = ""
        guard !apiKey.isEmpty else {
            self.status = "已读取原文；请先在设置中填写 \(provider.title) API Key。"
            state = .idle
            isTranslating = false
            return nil
        }
        self.status = status
        let context = TranslationContext(self)
        let requestID = activeRequestID
        let textSession = sourceImage == nil && !imageDerived ? history.savingSession : nil
        let task = Task { [weak self] in
            guard let self else { return }
            do { try await self.translateText(text, context: context, requestID: requestID, textSession: textSession) }
            catch is CancellationError { guard self.activeRequestID == requestID, self.isTranslating else { return }; self.cancelled() }
            catch { guard self.activeRequestID == requestID else { return }; self.fail(error.localizedDescription) }
        }
        activeTask = task
        return task
    }

    @discardableResult
    func translateClipboard(from pasteboard: NSPasteboard = .general, hideOnCancel: Bool = false) -> Task<Void, Never>? {
        translateClipboard(ClipboardInput.read(from: pasteboard), hideOnCancel: hideOnCancel)
    }

    @discardableResult
    func translateClipboard(_ input: ClipboardInput, hideOnCancel: Bool = false) -> Task<Void, Never>? {
        switch input {
        case .image(let image):
            previewImage(image, hideOnCancel: hideOnCancel)
            return nil
        case .recognized(let text), .text(let text):
            if case .recognized = input { imageDerived = true } else { imageDerived = false }
            dismissSourceImage()
            return beginTextTranslation(text, status: "正在翻译剪贴板文字…")
        case .empty: status = "剪贴板中没有可翻译的文字或图片。"; return nil
        }
    }

    /// 立即停止旧任务，允许框选而不等待旧服务请求完成。
    func prepareForCapture() {
        invalidateActiveTranslation()
        invalidateLearningNote()
        activeCaptureMode = nil
        state = .idle
        isTranslating = false
    }

    func cancelTranslation() {
        invalidateActiveTranslation()
        invalidateLearningNote()
        cancelled()
    }

    func retryLastTranslation() {
        guard !isTranslating else { return }
        if let failedImage { previewImage(failedImage, hideOnCancel: preview?.hideOnCancel ?? false); return }
        translateInput(source)
    }

    private var activeTask: Task<Void, Never>?
    private var activeRequestID = UUID()

    private func finishAbortedUpload() {
        guard uploading else { return }
        sourceImage = previousImage
        previousImage = nil
        sendingPreview = nil
    }

    private func invalidateActiveTranslation() {
        partialTranslation = ""
        segmentProgress = nil
        finishAbortedUpload()
        failedImage = nil
        activeTask?.cancel()
        activeTask = nil
        activeRequestID = UUID()
    }

    private func beginRequest(_ newState: TranslationState, captureMode: CaptureOperation? = nil) {
        invalidateActiveTranslation()
        invalidateLearningNote()
        activeCaptureMode = captureMode
        state = newState
        isTranslating = newState == .recognizing || newState == .translating
    }

    private func cancelled() {
        state = .cancelled
        status = "请求已取消"
        isTranslating = false
        AppLogger.shared.info("翻译流程已取消")
    }

    private func fail(_ message: String) {
        state = .failed
        status = message
        isTranslating = false
        AppLogger.shared.error("翻译流程失败：\(message)")
    }

    private func rejectChangedSettings() {
        cancelled()
        status = "目标语言或模型服务已修改，请重新翻译。"
    }

    private func translateText(_ text: String, context: TranslationContext, requestID: UUID, textSession: UUID?) async throws {
        func isCurrent() -> Bool {
            guard activeRequestID == requestID else { return false }
            guard context == TranslationContext(self) else { rejectChangedSettings(); return false }
            guard source.utf16.elementsEqual(text.utf16) else {
                cancelled()
                status = "原文已修改，请重新翻译。"
                return false
            }
            return true
        }

        try Task.checkCancellation()
        guard isCurrent() else { return }
        let profile = context.profile
        guard !profile.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw TranslationError.message("请在设置中填写翻译模型名称。")
        }
        AppLogger.shared.info("开始翻译：原文长度 \(text.count)，模型 \(profile.model)，目标语言 \(context.language)")
        defer {
            if activeRequestID == requestID {
                partialTranslation = ""
                segmentProgress = nil
            }
        }
        let output = try await ChatCompletion.$progress.withValue({ [weak self] partial in
            guard let self, self.activeRequestID == requestID, self.source.utf16.elementsEqual(text.utf16),
                  TranslationContext(self) == context else { return }
            self.partialTranslation = partial
        }) {
            try await TextSegments.translate(text, profile: profile, target: context.language,
                                             operation: translationOperation, compareParagraphs: !imageDerived) { progress in
                guard isCurrent() else { throw CancellationError() }
                segmentProgress = progress
            }
        }
        try Task.checkCancellation()
        guard isCurrent() else { return }
        let result = output.text
        translation = result
        segmentPairs = output.pairs
        history.remember(TranslationDisplayResult(source: text, translation: result), profile: profile,
                         language: context.language, textSession: textSession, imageText: imageDerived)
        status = "翻译完成"
        showsStatus = false
        AppLogger.shared.info("翻译完成：译文长度 \(result.count)")
        isTranslating = false
        state = .succeeded
        NotificationCenter.default.post(name: .translationCompleted,
                                        object: TranslationDisplayResult(source: text, translation: result))
    }

    var canLearnCurrentText: Bool {
        plugins.enabled(.notes) && !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func invalidateLearningNote() {
        learningTask.cancel()
        learningNote = nil
        learningError = nil
        isLoadingLearningNote = false
    }

    @discardableResult
    func loadLearningNote() -> Task<Void, Never>? {
        guard canLearnCurrentText, hasCurrentTranslation, !isTranslating, !isLoadingLearningNote, !translation.isEmpty else { return nil }
        guard !apiKey.isEmpty else { status = "请先在设置中填写 \(provider.title) API Key。"; return nil }
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            learningError = "请在设置中填写翻译模型名称。"
            status = learningError!
            return nil
        }
        let text = source
        let translated = translation
        let key = apiKey
        let selectedModel = model
        let selectedProvider = provider
        let instruction: String
        do { instruction = try plugins.instruction(.notes) }
        catch { refreshPlugins(); status = error.localizedDescription; return nil }
        learningError = nil
        isLoadingLearningNote = true
        let operation = learningOperation ?? { text, translation, key, model, provider in
            try await Self.callLearning(text: text, translation: translation, apiKey: key,
                                        model: model, provider: provider, instruction: instruction)
        }
        return learningTask.start(operation: {
            try await operation(text, translated, key, selectedModel, selectedProvider)
        }, completion: { [weak self] result in
            guard let self, self.source == text, self.translation == translated else { return }
            self.isLoadingLearningNote = false
            guard self.hasCurrentTranslation else { return }
            switch result {
            case .success(let note): self.learningNote = note
            case .failure(let error): self.learningError = error.localizedDescription; self.status = error.localizedDescription
            }
        })
    }

    func recognitionLanguages() -> [String] {
        switch recognitionLanguage {
        case "中文": return ["zh-Hans"]
        case "English": return ["en-US"]
        case "日本語": return ["ja-JP"]
        case "한국어": return ["ko-KR"]
        default: return ["en-US", "zh-Hans", "ja-JP", "ko-KR"]
        }
    }

    private nonisolated static func callChatCompletion(text: String, apiKey: String, model: String, targetLanguage: String, provider: APIProvider) async throws -> String {
        let pairing = TextSegments.usesParagraphIDs
            ? "每个段落前的 <<<CAPIN_P数字>>> 是定位标记。将每个标记原样保留一次，单独放在对应译文的上一行，不合并段落。"
            : ""
        let body: [String: Any] = ["model": model, "stream": ChatCompletion.progress != nil, "temperature": 0.2, "messages": [
            ["role": "system", "content": "你是专业翻译。准确、完整、自然地翻译用户提供的内容，不得删减、概括、改写或补充原文信息。只输出译文，不要解释、前言或引号。保留原有段落、换行、项目符号、编号、专有名词、变量名、代码和占位符。根据上下文选择准确含义。" + pairing],
            ["role": "user", "content": "请将下面的内容翻译成\(targetLanguage)：\n\n原文：\n\(text)"]
        ]]
        var request = URLRequest(url: provider.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"; request.timeoutInterval = 45
        request.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await ChatCompletion.send(request)
    }

    nonisolated static func callLearning(text: String, translation: String, apiKey: String, model: String, provider: APIProvider, instruction: String) async throws -> LearningNote {
        let body: [String: Any] = ["model": model, "temperature": 0.3, "messages": [
            ["role": "system", "content": instruction],
            ["role": "user", "content": "原文：\n\(text)\n\n译文：\n\(translation)"]
        ]]
        var request = URLRequest(url: provider.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"; request.timeoutInterval = 45
        request.setValue("Bearer \(apiKey.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let content = try await ChatCompletion.send(request)
        return try LearningNoteParser.parse(content)
    }
}

enum ShortcutFormatter {
    static func title(keyCode: UInt32, modifiers: UInt32) -> String {
        var title = ""
        if modifiers & UInt32(controlKey) != 0 { title += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { title += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { title += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { title += "⌘" }
        return title + keyTitle(for: keyCode)
    }

    private static func keyTitle(for keyCode: UInt32) -> String {
        let names: [UInt32: String] = [
            UInt32(kVK_ANSI_A): "A", UInt32(kVK_ANSI_B): "B", UInt32(kVK_ANSI_C): "C",
            UInt32(kVK_ANSI_D): "D", UInt32(kVK_ANSI_E): "E", UInt32(kVK_ANSI_F): "F",
            UInt32(kVK_ANSI_G): "G", UInt32(kVK_ANSI_H): "H", UInt32(kVK_ANSI_I): "I",
            UInt32(kVK_ANSI_J): "J", UInt32(kVK_ANSI_K): "K", UInt32(kVK_ANSI_L): "L",
            UInt32(kVK_ANSI_M): "M", UInt32(kVK_ANSI_N): "N", UInt32(kVK_ANSI_O): "O",
            UInt32(kVK_ANSI_P): "P", UInt32(kVK_ANSI_Q): "Q", UInt32(kVK_ANSI_R): "R",
            UInt32(kVK_ANSI_S): "S", UInt32(kVK_ANSI_T): "T", UInt32(kVK_ANSI_U): "U",
            UInt32(kVK_ANSI_V): "V", UInt32(kVK_ANSI_W): "W", UInt32(kVK_ANSI_X): "X",
            UInt32(kVK_ANSI_Y): "Y", UInt32(kVK_ANSI_Z): "Z",
            UInt32(kVK_ANSI_0): "0", UInt32(kVK_ANSI_1): "1", UInt32(kVK_ANSI_2): "2",
            UInt32(kVK_ANSI_3): "3", UInt32(kVK_ANSI_4): "4", UInt32(kVK_ANSI_5): "5",
            UInt32(kVK_ANSI_6): "6", UInt32(kVK_ANSI_7): "7", UInt32(kVK_ANSI_8): "8",
            UInt32(kVK_ANSI_9): "9"
        ]
        return names[keyCode] ?? "键码 \(keyCode)"
    }
}

enum TranslationError: LocalizedError { case message(String); var errorDescription: String? { if case let .message(value) = self { return value }; return nil } }
