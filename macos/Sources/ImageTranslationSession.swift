import SwiftUI

/// One pinned image owns its requests and results. Only preferences and plugins are shared.
@MainActor
final class ImageTranslationSession: ObservableObject {
    let image: CGImage
    var isRegion = false
    var uploadScope: String { isRegion ? "仅选中区域" : "整张图片" }
    let store: TranslationStore
    @Published var language: String
    @Published var style: TranslationStyle
    @Published private var bodyResult: TranslationDisplayResult?
    @Published private(set) var showingAll = false
    var hasInterface: Bool { bodyResult?.peripheral != nil }
    var result: TranslationDisplayResult? { showingAll ? bodyResult?.includingInterface : bodyResult }

    var interfaceStart: Int? {
        guard showingAll, let bodyResult else { return nil }
        return bodyResult.translation.utf16.count + TranslationDisplayResult.regionBreak.utf16.count
    }

    func toggleInterface() {
        guard hasInterface, !editing, !confirming, !sending, !closed else { return }
        clearNotes()
        setExpanded(false)
        showingAll.toggle()
    }

    @Published private(set) var translatedLanguage = ""
    @Published private(set) var confirming = true {
        didSet {
            // The first streamed translation already opened the reader. Preserve any user resize.
            if oldValue != confirming && (confirming || partial.isEmpty) { showConfirmation?(confirming) }
        }
    }
    var showConfirmation: ((Bool) -> Void)?
    @Published private(set) var restored = false
    private var started = false
    @Published private(set) var sending = false
    @Published private(set) var error: String?
    @Published private(set) var reply: PluginCatalog.ImageReply?
    @Published private(set) var note: LearningNote?
    @Published private(set) var noteError: String?
    @Published private(set) var loadingNote = false
    @Published private(set) var expanded = false
    @Published private(set) var revision = 0
    var resize: ((Bool) -> Void)?
    var close: (() -> Void)?
    var configure: (() -> Void)?
    @Published private(set) var partial = ""
    private var upload: Task<Void, Never>?
    private let notes = LearningNoteTask()
    private var closed = false

    typealias Profile = TranslationStore.Profile
    @Published private(set) var editing = false
    @Published var draft = ""
    @Published private(set) var segmentProgress: String?
    private(set) var originalSource = ""
    private var translatedWith: Profile?

    init(_ image: CGImage, store: TranslationStore) {
        self.image = image
        self.store = store
        language = store.targetLanguage
        style = store.style
    }

    // Only a new translation command may bypass the prompt, never view updates or retries.
    @discardableResult
    func start(restoring entry: TranslationHistory.Entry? = nil) -> Task<Void, Never>? {
        guard !started, !closed, confirming else { return nil }
        started = true
        if let saved = entry ?? store.history.cached(image, store: store), saved.image === image {
            bodyResult = saved.result
            originalSource = saved.result.includingInterface.source
            translatedLanguage = saved.language
            if saved.model == store.model && saved.provider == store.provider { translatedWith = Profile(store) }
            restored = true
            confirming = false
            return nil
        }
        return sendIfRequested()
    }

    private func sendIfRequested() -> Task<Void, Never>? {
        guard !store.confirmImageUpload, store.imageServiceProblem == nil else { return nil }
        return send(Profile(store))
    }

    @discardableResult
    func send(_ displayed: Profile) -> Task<Void, Never>? {
        guard confirming, !sending, !closed else { return nil }
        started = true
        let operation = store.imageRecognitionOperation
        var settings = store.imageService
        do { settings.instruction = try store.plugins.prompt(language: language, style: style) }
        catch { self.error = error.localizedDescription; return nil }
        return submit(displayed, language: language) { [image] in
            let raw = try await operation(image, .model(settings))
            return try PluginCatalog.parse(raw, allowMissingSource: true)
        }
    }

    func editSource() {
        guard let result, !confirming, !sending, !closed else { return }
        setExpanded(false)
        draft = result.source
        error = nil
        editing = true
    }

    @discardableResult
    func translateDraft(_ displayed: Profile) -> Task<Void, Never>? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard editing, !text.isEmpty else { return nil }
        let operation = store.translationOperation
        let target = translatedLanguage
        let originalDraft = draft
        return submit(displayed, language: target) { [weak self] in
            let translated = try await TextSegments.translate(text, profile: displayed, target: target,
                                                              operation: operation) { progress in
                guard let self, !self.closed, self.editing, self.sending else { throw CancellationError() }
                guard Profile(self.store) == displayed else {
                    throw TranslationError.message("模型服务已更改，请重新确认。")
                }
                guard self.draft == originalDraft else {
                    throw TranslationError.message("原文已修改，请重新翻译。")
                }
                self.segmentProgress = progress
            }
            guard self?.draft == originalDraft else { throw TranslationError.message("原文已修改，请重新翻译。") }
            return TranslationDisplayResult(source: text, translation: translated.text)
        }
    }

    private func submit(_ displayed: Profile, language: String,
                        operation: @escaping () async throws -> TranslationDisplayResult) -> Task<Void, Never>? {
        guard !closed, !sending else { return nil }
        store.refreshPlugins()
        guard !closed, store.plugins.enabled(.image), store.imageServiceProblem == nil else { return nil }
        guard displayed == Profile(store) else { error = "服务已更改，请核对后重新确认。"; return nil }
        error = nil
        reply = nil
        sending = true
        let scene = store.plugins.enabled(.scene)
        let selectedStyle = style
        let task = Task { [weak self] in
            do {
                try Task.checkCancellation()
                let result = try await ChatCompletion.$progress.withValue({ [weak self] content in
                    guard let self, !self.closed, self.sending, !Task.isCancelled, Profile(self.store) == displayed else { return }
                    let text: String
                    if self.editing { text = content }
                    else {
                        guard let body = PluginCatalog.streamedBody(content) else { return }
                        text = body
                    }
                    guard !text.isEmpty, text != self.partial else { return }
                    if self.partial.isEmpty && self.confirming { self.showConfirmation?(false) }
                    self.partial = text
                }) { try await operation() }
                try Task.checkCancellation()
                guard let self, !self.closed else { return }
                guard Profile(self.store) == displayed else {
                    throw TranslationError.message("模型服务已更改，请重新确认。")
                }
                self.store.history.remember(result, profile: displayed, language: language,
                    image: self.editing ? nil : self.image, style: self.editing ? nil : selectedStyle, scene: scene,
                    imageText: true)
                self.restored = false
                if !self.editing { self.originalSource = result.includingInterface.source }
                self.draft = ""
                self.editing = false
                self.clearNotes()
                self.showingAll = false
                self.bodyResult = result
                self.translatedWith = displayed
                self.translatedLanguage = language
                self.revision += 1
                self.confirming = false
            } catch {
                guard !Task.isCancelled, let self, !self.closed else { return }
                if let reply = error as? PluginCatalog.ImageReply {
                    self.reply = reply
                } else {
                    self.error = error.localizedDescription
                }
            }
            if let self, self.confirming, !self.partial.isEmpty { self.showConfirmation?(true) }
            self?.partial = ""
            self?.segmentProgress = nil
            self?.sending = false
            self?.upload = nil
        }
        upload = task
        return task
    }

    func reviewImage() { reply = nil }

    @discardableResult
    func retranslate() -> Task<Void, Never>? {
        guard result != nil, !confirming, !sending, !closed, !editing else { return nil }
        setExpanded(false)
        error = nil
        confirming = true
        return sendIfRequested()
    }

    func cancel() {
        if sending {
            upload?.cancel()
            if confirming && !partial.isEmpty { showConfirmation?(true) }
            partial = ""
            segmentProgress = nil
            upload = nil
            sending = false
            error = "已取消发送。"
        } else if editing {
            editing = false
            draft = ""
            error = nil
        } else if loadingNote && expanded {
            notes.cancel()
            loadingNote = false
            noteError = "已取消生成笔记。"
        } else if expanded {
            setExpanded(false)
        } else if confirming && result != nil {
            reply = nil
            confirming = false
            error = nil
        } else { close?() }
    }

    func setExpanded(_ value: Bool) {
        guard expanded != value else { return }
        expanded = value
        resize?(value)
    }

    @discardableResult
    func showNotes(retry: Bool = false) -> Task<Void, Never>? {
        guard !closed, !confirming, !editing, let result, store.plugins.enabled(.notes) else { return nil }
        setExpanded(true)
        guard !loadingNote, note == nil, retry || noteError == nil else { return nil }
        guard !result.source.isEmpty else { noteError = "模型未返回原文，无法生成阅读笔记。"; return nil }
        let profile = Profile(store)
        guard profile == translatedWith else {
            noteError = "模型服务已更改，请重新翻译并确认服务。"
            return nil
        }
        guard !profile.key.isEmpty, !profile.model.isEmpty else {
            noteError = "请配置模型服务后重试。"
            return nil
        }
        let instruction: String
        do { instruction = try store.plugins.instruction(.notes) }
        catch { noteError = error.localizedDescription; return nil }
        noteError = nil
        loadingNote = true
        let operation = store.learningOperation
        return notes.start(operation: {
            if let operation {
                return try await operation(result.source, result.translation, profile.key, profile.model, profile.provider)
            }
            return try await TranslationStore.callLearning(text: result.source, translation: result.translation,
                apiKey: profile.key, model: profile.model, provider: profile.provider, instruction: instruction)
        }, completion: { [weak self] outcome in
            guard let self else { return }
            self.loadingNote = false
            guard Profile(self.store) == profile else {
                self.noteError = "模型服务已更改，请重新翻译并确认服务。"
                return
            }
            switch outcome {
            case .success(let value): self.note = value
            case .failure(let error): self.noteError = error.localizedDescription
            }
        })
    }

    private func clearNotes() {
        notes.cancel()
        loadingNote = false
        note = nil
        noteError = nil
    }

    func syncPlugins() {
        if !store.plugins.enabled(.image) { shutdown(); close?() }
        else if !store.plugins.enabled(.notes) { clearNotes(); setExpanded(false) }
    }

    func shutdown() {
        closed = true
        segmentProgress = nil
        upload?.cancel()
        upload = nil
        sending = false
        clearNotes()
    }
}
