import SwiftUI
import NaturalLanguage

struct ContentView: View {
    @EnvironmentObject var store: TranslationStore
    @EnvironmentObject var visibilityController: AppVisibilityController
    let capture: () -> Void
    let recognize: () -> Void
    let pin: () -> Void
    let pinClipboard: () -> Void
    let pinImage: (CGImage) -> Void
    let pinText: (String) -> Void
    let setHotkeyEnabled: (Bool) -> Void

    @AppStorage("readerSize") private var fontSize = 17.0
    @State private var showNotes = false
    @State private var showImage = true
    @State private var fontControls = false
    @State private var detectedLanguage: String?
    @State private var pasteHint = ""
    @FocusState private var editing: Bool

    private var stale: Bool { !store.translation.isEmpty && !store.hasCurrentTranslation }
    private var canLearn: Bool { store.hasCurrentTranslation && store.canLearnCurrentText && !store.isTranslating }

    var body: some View {
        Group {
            if let pending = store.preview ?? store.sendingPreview {
                ImageUploadPreview(pending: pending, configure: { showSettings(.translation) }, cancel: {
                    if pending.hideOnCancel { visibilityController.hideToMenuBar() }
                    else { store.dismissPreview() }
                })
                    .id(pending.id)
            } else {
                workbench
            }
        }
        .frame(minWidth: 520, minHeight: 410)
        .foregroundStyle(Reader.ink)
        .tint(Reader.accent)
        .background(Reader.canvas)
        .ignoresSafeArea(.container, edges: .top)
    }

    private var workbench: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let wide = width >= 1000
            VStack(spacing: 0) {
                CaptureTools(compact: width < 745, capture: capture, recognize: recognize, pin: pin,
                             pinClipboard: pinClipboard, settings: showSettings)
                    .padding(.leading, 74).padding(.vertical, 4)
                    .background(.regularMaterial)
                Divider()
                if width < 695 {
                    VStack(spacing: 0) {
                        sourcePane
                        Divider()
                        resultPane(wide: false)
                    }
                } else {
                    HSplitView {
                        sourcePane.frame(minWidth: 298, maxWidth: .infinity)
                        resultPane(wide: wide).frame(minWidth: 334, maxWidth: .infinity)
                        if wide && showNotes && canLearn {
                            notes.frame(minWidth: 239, idealWidth: 270, maxWidth: 370)
                        }
                    }
                }
                if shouldShowStatus {
                    Divider()
                    statusRow.padding(.horizontal, 12).padding(.vertical, 7)
                }
            }
        }
        .onChange(of: store.status) { _, _ in pasteHint = "" }
        .onChange(of: store.translation) { _, _ in showNotes = false }
        .onChange(of: store.isTranslating) { _, busy in if busy { showNotes = false } }
        .onChange(of: store.plugins.enabled(.notes)) { _, enabled in if !enabled { showNotes = false } }
        .onChange(of: store.source) { _, _ in pasteHint = "" }
        .task(id: store.source) {
            let sample = String(store.source.prefix(600))
            guard sample.count >= 4 else { detectedLanguage = nil; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let language = NLLanguageRecognizer.dominantLanguage(for: sample)
            detectedLanguage = language.flatMap { Locale(identifier: "zh_CN").localizedString(forLanguageCode: $0.rawValue) }
        }
        .onChange(of: store.sourceImage.map(ObjectIdentifier.init), initial: true) { _, _ in
            showImage = true
        }
        .onChange(of: store.targetLanguage) { _, _ in showNotes = false }
    }

    private func showSettings(_ page: SettingsView.Page) {
        visibilityController.showSettings(store: store, page: page, setHotkeyEnabled: setHotkeyEnabled)
    }

    private var sourcePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if store.sourceImage != nil {
                    Picker("查看", selection: $showImage) {
                        Text("原图").tag(true)
                        Text("原文").tag(false)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                } else {
                    Text("原文").font(.headline)
                    Text(detectedLanguage ?? "自动检测").foregroundStyle(Reader.muted).font(.callout).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let image = store.sourceImage, showImage {
                    Button { pinImage(image) } label: { Image(systemName: "pin") }.readingIcon("钉住原图")
                    Button { store.dismissSourceImage() } label: { Image(systemName: "xmark") }
                        .readingIcon("移除原图").disabled(store.isTranslating)
                } else {
                    Button {
                        if let value = NSPasteboard.general.string(forType: .string), !value.isEmpty {
                            store.source = value
                            editing = true
                        } else { pasteHint = "剪贴板里没有文字" }
                    } label: { Image(systemName: "doc.on.clipboard") }
                        .readingIcon("粘贴文字").disabled(store.isTranslating)
                    if !store.source.isEmpty {
                        Button { store.source = ""; editing = true } label: { Image(systemName: "xmark.circle") }
                            .readingIcon("清空原文").disabled(store.isTranslating)
                    }
                }
            }.paneHeader()
            if let image = store.sourceImage, showImage {
                PicturePane(image: image).id(ObjectIdentifier(image))
            } else {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $store.source)
                        .font(.system(size: fontSize)).lineSpacing(5)
                        .accessibilityLabel("原文输入").focused($editing)
                        .disabled(store.state == .recognizing || store.uploading)
                        .scrollContentBackground(.hidden).padding(.horizontal, -5)
                        .onKeyPress(.return, phases: .down) { press in
                            guard press.modifiers.contains(.command) else { return .ignored }
                            if !store.isTranslating { store.translateInput(store.source) }
                            return .handled
                        }
                    if store.source.isEmpty {
                        Text(store.state == .recognizing ? "正在识别图片…" : "输入或粘贴原文")
                            .font(.system(size: fontSize)).foregroundStyle(Reader.muted.opacity(0.76))
                            .allowsHitTesting(false)
                    }
                }.padding(18)
            }
            HStack(spacing: 10) {
                if store.isTranslating {
                    ProgressView().controlSize(.small)
                    Button("取消") { store.cancelTranslation() }.capinButton()
                } else if let image = store.sourceImage, showImage {
                    if store.plugins.enabled(.image) {
                        Button("图片翻译…") { store.previewImage(image) }.capinButton()
                    }
                    Button("编辑原文") { showImage = false; editing = true }.capinButton()
                    Spacer()
                    Text("\(image.width) × \(image.height)").font(.caption).foregroundStyle(Reader.muted)
                } else {
                    Button(stale ? "重新翻译" : "翻译") { store.translateInput(store.source) }
                        .buttonStyle(.borderedProminent)
                        .help("翻译原文  ⌘ ↩")
                        .disabled(store.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    CopyTextButton(text: store.source, label: "复制原文").disabled(store.source.isEmpty)
                    Spacer()
                    Text("\(store.source.count) 字").font(.caption).foregroundStyle(Reader.muted)
                }
            }.paneFooter()
        }.background(Reader.paper)
    }

    private func resultPane(wide: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("译文").font(.headline)
                Menu {
                    Picker("翻译为", selection: $store.targetLanguage) {
                        ForEach(Reader.languages, id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.inline)
                } label: { Text(store.targetLanguage).foregroundStyle(Reader.accent) }
                    .menuStyle(.borderlessButton).fixedSize().disabled(store.isTranslating)
                Spacer(minLength: 0)
                Button { fontControls.toggle() } label: {
                    Text("Aa").font(.system(size: 16, weight: .medium, design: .serif))
                }.readingIcon("调整字号").popover(isPresented: $fontControls) {
                    HStack {
                        Text("字号")
                        Slider(value: $fontSize, in: 14...26, step: 1).frame(width: 138)
                        Text("\(Int(fontSize))").monospacedDigit()
                        Button("还原") { fontSize = 17 }
                    }.padding(16)
                }
                if store.hasCurrentTranslation {
                    Button { visibilityController.floatResult?() } label: {
                        Image(systemName: "macwindow.on.rectangle")
                    }.readingIcon("悬浮查看")
                }
            }.paneHeader()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if stale { Label("原文或目标语言已修改，请重新翻译", systemImage: "pencil").font(.callout).foregroundStyle(Reader.accent) }
                    if store.translation.isEmpty || store.uploading {
                        Text(store.isTranslating ? store.status : "译文将在这里显示")
                            .font(.system(size: fontSize)).foregroundStyle(Reader.muted.opacity(0.76))
                    } else {
                        Text(store.translation).font(.system(size: fontSize))
                            .lineSpacing(5).textSelection(.enabled)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
            }.id(store.translation)
            HStack(spacing: 16) {
                CopyTextButton(text: store.translation).disabled(!store.hasCurrentTranslation || store.uploading)
                Button { pinText(store.translation) } label: { Label("钉住", systemImage: "pin") }
                    .buttonStyle(.borderless).disabled(!store.hasCurrentTranslation || store.uploading)
                Spacer(minLength: 0)
                if canLearn {
                    Button {
                        showNotes.toggle()
                        if showNotes && store.learningNote == nil && !store.isLoadingLearningNote { store.loadLearningNote() }
                    } label: {
                        Label(showNotes ? "收起笔记" : "深入理解", systemImage: "sparkles")
                    }.buttonStyle(.plain).foregroundStyle(Reader.accent).fixedSize()
                    .popover(isPresented: Binding(get: { showNotes && !wide }, set: { showNotes = $0 })) {
                        notes.frame(width: 328, height: 318)
                    }
                }
            }.paneFooter()
        }.background(Reader.result)
    }

    private var notes: some View {
        VStack(spacing: 0) {
            HStack {
                Text("阅读笔记").font(.headline)
                Spacer()
                Button { showNotes = false } label: { Image(systemName: "xmark") }.readingIcon("收起笔记")
            }.paneHeader()
            ScrollView { LearningDetails(store: store).padding(16) }
        }.background(Reader.paper)
    }


    private var shouldShowStatus: Bool {
        !pasteHint.isEmpty || (store.isTranslating ? store.activeCaptureMode != nil : store.showsStatus)
    }

    private var statusRow: some View {
        HStack {
            Text(pasteHint.isEmpty ? store.status : pasteHint)
                .foregroundStyle(store.state == .failed ? Color.red : Reader.muted)
                .font(.callout).lineLimit(2).help(store.status)
            Spacer(minLength: 2)
            if store.isTranslating, let mode = store.activeCaptureMode {
                Button("取消并重选") {
                    store.prepareForCapture()
                    if mode == .ocr { recognize() } else { capture() }
                }.capinButton()
            } else if store.activeCaptureMode != .ocr && store.state == .failed && (store.failedImage != nil || !store.source.isEmpty) {
                Button(store.failedImage == nil ? "重试" : "重新预览") { store.retryLastTranslation() }.capinButton()
            }
            if store.state == .failed || store.learningError != nil || store.apiKey.isEmpty {
                Button("模型服务") { showSettings(.translation) }.capinButton()
            }
            if !pasteHint.isEmpty {
                Button { pasteHint = "" } label: { Image(systemName: "xmark") }.readingIcon("关闭")
            }
        }.padding(.horizontal, 4)
    }
}


@Observable
final class SettingsSelection {
    var page: SettingsView.Page
    init(_ page: SettingsView.Page = .general) { self.page = page }
}

struct SettingsView: View {
    let setHotkeyEnabled: (Bool) -> Void
    @EnvironmentObject var store: TranslationStore
    var closeSettings: () -> Void = {}
    @FocusState private var focusedField: SettingsField?
    @AppStorage("capinMainWindowClose") private var closeBehavior = MainWindowClose.hide
    @State private var saveFeedback = ""
    @State private var keyCheck: Task<Void, Never>?
    @State private var keyFeedback = ""
    @State private var editedTranslationKey = false
    @State private var editedVisionKey = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject var editing = PinEditPreferences.shared

    private enum SettingsField { case apiKey, model }

    enum Page: String, CaseIterable, Identifiable {
        var id: Self { self }
        case general = "常规", imageEditing = "图片编辑", shortcuts = "快捷键", plugins = "插件", translation = "模型服务"

        var symbol: String {
            switch self {
            case .general: "gearshape"
            case .imageEditing: "square.and.pencil"
            case .shortcuts: "keyboard"
            case .plugins: "puzzlepiece.extension"
            case .translation: "character.bubble"
            }
        }
    }

    var selection = SettingsSelection()
    private var page: Page {
        get { selection.page }
        nonmutating set { selection.page = newValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        BrandIcon(size: 36)
                        Text("Capin").font(.title2.bold())
                    }.padding(.bottom, 16)
                    ForEach(Page.allCases, id: \.self) { item in
                        Button {
                            focusedField = nil
                            page = item
                            saveFeedback = ""
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.symbol).frame(width: 20)
                                Text(item.rawValue)
                            }
                            .font(.body.weight(page == item ? .semibold : .regular))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .foregroundStyle(page == item ? AppTheme.accent : AppTheme.ink)
                            .background(page == item ? AppTheme.accent.opacity(0.14) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(page == item ? .isSelected : [])
                    }
                    Spacer()
                }
                .padding(14)
                .frame(width: 156)
                .capinGlass()
                .padding([.leading, .vertical], 10)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            Text(page.rawValue).font(.title2.bold())
                            if page == .imageEditing {
                                Spacer()
                                Button("恢复本页默认值") { editing.reset() }
                                    .buttonStyle(.borderless)
                            }
                        }
                        switch page {
                        case .general: generalSettings
                        case .imageEditing: PinEditSettings(preferences: editing)
                        case .shortcuts: shortcutSettings
                        case .plugins: PluginSettings { page = .translation }
                        case .translation: translationSettings
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .padding(20)
                }.id(page)
            }
            Divider()
            HStack {
                Text(footerText)
                    .font(.caption).foregroundStyle(AppTheme.secondary)
                Spacer()
                Button("完成") {
                    let translationSaved = !editedTranslationKey || store.saveAPIKey()
                    let visionSaved = !editedVisionKey || store.saveVisionAPIKey()
                    if translationSaved && visionSaved { closeSettings() }
                    else {
                        page = .translation
                        saveFeedback = "密钥未保存，请检查提示后重试"
                    }
                }
                    .capinButton(prominent: true)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .background(AppTheme.surface)
        }
        .frame(width: 860, height: 570)
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.accent)
        .background(AppTheme.background)
        .onAppear {
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                focusedField = nil
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }

    }

    private var footerText: String {
        if page == .imageEditing {
            return editing.toolbar.visibility == .hidden
                ? "工具栏已隐藏，右键或按 ⌘E 仍可编辑图片。"
                : "默认样式只用于新贴图，已有贴图保持原样。"
        }
        if !saveFeedback.isEmpty { return saveFeedback }
        if page == .translation { return "模型选择自动保存，点击「完成」保存密钥。" }
        return "语言与快捷键修改后立即生效"
    }

    private var translationSettings: some View {
        HStack(alignment: .top, spacing: 14) {
            settingsSection(store.plugins.enabled(.notes) ? "文字翻译与学习" : "文字翻译", icon: "bubble.left.and.bubble.right") {
                Picker("服务商", selection: Binding(get: { store.providerRaw }, set: { raw in
                    guard let provider = APIProvider(rawValue: raw), provider != store.provider else { return }
                    guard !editedTranslationKey || store.saveAPIKey() else {
                        saveFeedback = "当前密钥未保存，请检查后再切换服务商"
                        return
                    }
                    editedTranslationKey = false
                    store.provider = provider
                })) {
                    ForEach(APIProvider.allCases) { provider in
                        Text(provider.title).tag(provider.rawValue)
                    }
                }
                Text("\(store.provider.title) API Key").font(.caption.weight(.medium))
                SecureField("输入 API Key", text: Binding(get: { store.apiKey }, set: {
                    store.apiKey = $0
                    editedTranslationKey = true
                }))
                    .focused($focusedField, equals: .apiKey)
                if let error = store.apiKeyStorageError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Text("翻译模型").font(.caption.weight(.medium))
                TextField("模型名称", text: $store.model)
                    .focused($focusedField, equals: .model)
                HStack {
                    Button(keyCheck == nil ? "验证密钥" : "验证中…") {
                        let provider = store.provider
                        let key = store.apiKey
                        keyFeedback = ""
                        keyCheck = Task {
                            let result: String
                            do {
                                try await provider.verifyKey(key)
                                result = "密钥验证通过。未测试图片翻译。"
                            } catch { result = error.localizedDescription }
                            guard !Task.isCancelled else { return }
                            keyFeedback = result
                            keyCheck = nil
                        }
                    }.disabled(keyCheck != nil || store.apiKey.isEmpty)
                        .help("仅向所选服务商查询模型列表，不发送图片或原文")
                    Spacer()
                    Button("保存密钥") {
                        editedTranslationKey = !store.saveAPIKey()
                        saveFeedback = editedTranslationKey ? "保存失败，请检查上方提示" : "翻译密钥已保存"
                    }.capinButton().disabled(!editedTranslationKey)
                }
                if !keyFeedback.isEmpty {
                    Text(keyFeedback).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
            }
            .onChange(of: store.apiKey) { clearKeyCheck() }
            .onChange(of: store.providerRaw) { clearKeyCheck() }
            .onDisappear { clearKeyCheck() }
            if store.plugins.enabled(.image) {
                imageServiceSettings
            }
        }
    }

    private func clearKeyCheck() {
        keyCheck?.cancel()
        keyCheck = nil
        keyFeedback = ""
    }

    private var imageServiceSettings: some View {
        settingsSection("图片翻译", icon: "photo") {
            Picker("模型来源", selection: $store.usesTextService) {
                Text("沿用文字服务").tag(true)
                Text("独立配置").tag(false)
            }.pickerStyle(.segmented).labelsHidden()
            if store.usesTextService {
                Label(store.provider.title + " · " + store.model, systemImage: "link")
                Text("共用左侧的模型和密钥。请使用支持图片输入的模型。")
                    .font(.callout).foregroundStyle(AppTheme.secondary)
            } else {
                Text("图片服务 Base URL").font(.caption.weight(.medium))
                TextField("https://api.openai.com/v1", text: $store.visionBaseURL)
                Text("图片翻译模型").font(.caption.weight(.medium))
                TextField("支持图片输入的模型名称", text: $store.visionModel)
                Text("图片翻译 API Key").font(.caption.weight(.medium))
                SecureField("输入图片服务密钥", text: Binding(get: { store.visionAPIKey }, set: {
                    store.visionAPIKey = $0
                    editedVisionKey = true
                }))
                if let error = store.visionKeyStorageError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                Text("仅确认后才向此服务发送图片。模型需支持 Chat Completions 图片输入。")
                    .font(.caption).foregroundStyle(AppTheme.secondary)
                Button("保存图片密钥") {
                    editedVisionKey = !store.saveVisionAPIKey()
                    saveFeedback = editedVisionKey ? "保存失败，请检查上方提示" : "图片密钥已保存"
                }.capinButton().disabled(!editedVisionKey)
            }
            if let problem = store.imageServiceProblem {
                Text(problem).font(.caption).foregroundStyle(.orange)
            } else {
                Label("已配置，确认后才发送图片", systemImage: "checkmark.circle")
                    .font(.caption).foregroundStyle(AppTheme.secondary)
            }
        }
    }

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsSection("外观", icon: "circle.lefthalf.filled") {
                AppearanceChoices()
            }
            settingsSection("窗口", icon: "macwindow") {
                Picker("关闭工作台时", selection: $closeBehavior) {
                    ForEach(MainWindowClose.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                Text("隐藏后可从菜单栏恢复工作台和贴图。退出将清空最近关闭的贴图。")
                    .font(.callout).foregroundStyle(AppTheme.secondary)
            }
            settingsSection("语言偏好", icon: "character.bubble") {
                HStack(spacing: 22) {
                    Picker("本地 OCR", selection: $store.recognitionLanguage) {
                        Text("自动识别（中英日韩）").tag("自动识别")
                        Text("中文").tag("中文")
                        Text("English").tag("English")
                        Text("日本語").tag("日本語")
                        Text("한국어").tag("한국어")
                    }
                    Picker("目标语言", selection: $store.targetLanguage) {
                        ForEach(Reader.languages, id: \.self) { Text($0).tag($0) }
                    }
                }
            }
            DisclosureGroup("连接信息与日志") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("接口：\(store.provider.baseURL.absoluteString)/chat/completions\n默认模型：\(store.provider.defaultModel)")
                        .font(.caption).foregroundStyle(AppTheme.secondary)
                    HStack {
                        Text(store.logFileURL.path)
                            .font(.caption2).foregroundStyle(AppTheme.secondary)
                            .textSelection(.enabled)
                        Spacer()
                        Button("打开日志") { store.openLogFile() }
                    }
                }
                .padding(.top, 8)
            }
            .padding(16)
            .capinCard()
        }
    }

    private var shortcutSettings: some View {
        VStack(alignment: .leading, spacing: 14) {
            settingsSection("快捷操作", icon: "keyboard") {
                if let error = store.shortcutError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
                shortcutRow("截图钉住", title: store.screenshotShortcutTitle) { keyCode, modifiers in
                    store.setScreenshotShortcut(keyCode: keyCode, modifiers: modifiers)
                }
                if store.plugins.enabled(.image) {
                    shortcutRow("框选翻译", title: store.captureShortcutTitle) { keyCode, modifiers in
                        store.setCaptureShortcut(keyCode: keyCode, modifiers: modifiers)
                    }
                }
                shortcutRow("翻译剪贴板", title: store.clipboardShortcutTitle) { keyCode, modifiers in
                    store.setClipboardShortcut(keyCode: keyCode, modifiers: modifiers)
                }
            }
        }
    }

    private func settingsSection<Content: View>(_ title: String, icon: String,
                                                @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(AppTheme.accent)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .capinCard()
    }

    private func shortcutRow(_ label: String, title: String,
                             onChange: @escaping (UInt32, UInt32) -> Void) -> some View {
        HStack {
            Text(label).font(.callout)
            Spacer()
            ShortcutRecorder(title: title, onRecord: onChange, setHotkeyEnabled: setHotkeyEnabled)
                .frame(width: 180, height: 28)
        }
    }
}

struct CopyTextButton: View {
    let text: String
    var label = "复制译文"
    var iconOnly = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resetTask: Task<Void, Never>?

    @ViewBuilder var body: some View {
        if iconOnly {
            copyButton.readingIcon(copied ? "已复制" : label)
        } else { copyButton.buttonStyle(.borderless) }
    }

    private var copyButton: some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
            resetTask?.cancel()
            resetTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Label(copied ? "已复制" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: copied)
        .onChange(of: text) { _, _ in copied = false; resetTask?.cancel() }
        .onDisappear { resetTask?.cancel() }
    }
}
