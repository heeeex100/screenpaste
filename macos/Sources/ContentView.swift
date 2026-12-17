import SwiftUI

struct ContentView: View {
    @EnvironmentObject var store: TranslationStore
    @EnvironmentObject var visibilityController: AppVisibilityController
    let capture: () -> Void
    let recognize: () -> Void
    let pin: () -> Void
    let pinClipboard: () -> Void
    let pinText: (String) -> Void
    let setHotkeyEnabled: (Bool) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settingsShown = false

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    actionPanel(width: geometry.size.width)
                    statusRow
                    if geometry.size.width >= 720 {
                        HStack(spacing: 14) {
                            sourceTextCard
                            translationCard
                        }
                        .frame(height: editorHeight(geometry.size))
                    } else {
                        sourceTextCard.frame(height: editorHeight(geometry.size))
                        translationCard.frame(height: editorHeight(geometry.size))
                    }
                    if store.hasCurrentTranslation && store.canLearnCurrentText {
                        learningCard.frame(height: notesHeight)
                    }
                }
                .padding(20)
                .frame(maxWidth: 1100)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 520, minHeight: 480)
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.accent)
        .background(AppTheme.background)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.state)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.isLoadingLearningNote)
        .sheet(isPresented: $settingsShown) { SettingsView(setHotkeyEnabled: setHotkeyEnabled).environmentObject(store) }
        .onReceive(NotificationCenter.default.publisher(for: .openTranslationSettings)) { _ in
            settingsShown = true
        }
    }

    private var notesHeight: CGFloat {
        store.learningNote == nil && store.learningError == nil ? 68 : 180
    }

    private func editorHeight(_ size: CGSize) -> CGFloat {
        guard size.width >= 720 else { return 260 }
        let footer: CGFloat = store.hasCurrentTranslation && store.canLearnCurrentText ? notesHeight + 14 : 0
        return max(260, min(560, size.height - 244 - footer))
    }

    private var isTranslationStale: Bool { !store.translation.isEmpty && !store.hasCurrentTranslation }

    private var translationCard: some View {
        textCard(title: "译文", subtitle: store.translation.isEmpty ? store.targetLanguage :
                    (store.hasCurrentTranslation ? store.targetLanguage : "待更新"),
                 text: store.translation, color: AppTheme.accent)
    }

    private var learningCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "lightbulb.fill")
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 30, height: 30)
                    .background(AppTheme.tint, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("学习笔记").font(.headline)
                    Text("句意、表达和词汇")
                        .font(.caption).foregroundStyle(AppTheme.secondary)
                }
                Spacer()
                if store.isLoadingLearningNote {
                    ProgressView().controlSize(.small)
                } else if store.learningNote == nil && store.canLearnCurrentText && store.hasCurrentTranslation {
                    Button(store.learningError == nil ? "理解这句话" : "重试学习") { store.loadLearningNote() }
                        .buttonStyle(CapinButtonStyle()).tint(AppTheme.accent)
                }
            }
            if let note = store.learningNote {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(note.summary).font(.callout)
                        if !note.keyPoints.isEmpty { learningSection("表达要点", note.keyPoints, icon: "text.book.closed") }
                        if !note.words.isEmpty { learningSection("重点词汇", note.words, icon: "character.book.closed") }
                    }
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let error = store.learningError {
                Text(error).font(.callout).foregroundStyle(AppTheme.secondary)
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .capinCard(fill: AppTheme.tint.opacity(0.45))
    }

    private func learningSection(_ title: String, _ text: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(AppTheme.secondary)
            Text(text).font(.callout)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            BrandIcon(size: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text("Capin").font(.system(size: 25, weight: .bold, design: .rounded))
                Text("截图 · 贴图 · 翻译")
                    .font(.subheadline).foregroundStyle(AppTheme.secondary)
            }
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(store.isTranslating || store.state == .failed || store.learningError != nil ? AppTheme.accent : AppTheme.success).frame(width: 7, height: 7)
                Text(store.isTranslating ? "处理中" : (store.state == .failed || store.learningError != nil ? "需重试" : (isTranslationStale ? "待翻译" : "已就绪")))
                    .font(.caption.weight(.medium)).foregroundStyle(AppTheme.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Capsule().fill(AppTheme.surface))
            Button { settingsShown = true } label: {
                Label("设置", systemImage: "gearshape")
            }
            .buttonStyle(CapinButtonStyle())
            Button { visibilityController.hideToMenuBar() } label: {
                Image(systemName: "menubar.arrow.up.rectangle").accessibilityLabel("隐藏到菜单栏")
            }
            .buttonStyle(.borderless)
            .help("隐藏到菜单栏")
        }
    }

    private func actionPanel(width: CGFloat) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: width >= 740 ? 4 : 2),
                  spacing: 10) {
            actionButton("框选钉住", detail: store.pinShortcutTitle, icon: "pin.fill", tint: AppTheme.accent, action: pin)
            actionButton("钉住剪贴板", detail: "图片或文字", icon: "doc.on.clipboard", tint: AppTheme.ocean, action: pinClipboard)
            actionButton("识别并复制", detail: store.imageRecognitionMode == .local ? "本地 OCR" : "大模型识图",
                         icon: "text.viewfinder", tint: AppTheme.ink, action: recognize)
            actionButton("框选翻译", detail: store.captureShortcutTitle, icon: "character.bubble", tint: AppTheme.accent, action: capture)
        }
    }

    private func actionButton(_ title: String, detail: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.ink)
                    Text(detail).font(.caption2).foregroundStyle(AppTheme.secondary).lineLimit(1)
                }
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            .padding(13)
        }
        .buttonStyle(CapinActionStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var statusRow: some View {
        HStack(spacing: 9) {
            Image(systemName: statusIcon)
                .foregroundStyle(statusColor)
            Text(isTranslationStale && !store.isTranslating && store.state == .succeeded ? "原文已修改，点击“翻译原文”更新译文。" : store.status).contentTransition(.opacity).font(.callout).foregroundStyle(store.state == .failed ? AppTheme.accent : AppTheme.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if store.isTranslating {
                ProgressView().controlSize(.small)
                Button("取消") { store.cancelTranslation() }.buttonStyle(CapinButtonStyle())
                if let mode = store.activeCaptureMode {
                    Button("取消并重选") {
                        store.prepareForCapture()
                        if mode == .ocr { recognize() } else { capture() }
                    }.buttonStyle(CapinButtonStyle())
                }
            } else if !store.source.isEmpty && store.state == .failed {
                Button("重试") { store.retryLastTranslation() }.buttonStyle(CapinButtonStyle())
            }
            if store.state == .failed || store.learningError != nil || (store.apiKey.isEmpty && !store.source.isEmpty) {
                Button("检查设置") { settingsShown = true }.buttonStyle(CapinButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(statusColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusIcon: String {
        if store.isTranslating { return "arrow.triangle.2.circlepath" }
        if store.learningError != nil { return "exclamationmark.triangle.fill" }
        if isTranslationStale && store.state == .succeeded { return "pencil" }
        if store.state == .succeeded { return "checkmark.circle.fill" }
        if store.state == .failed { return "exclamationmark.triangle.fill" }
        return "info.circle.fill"
    }

    private var statusColor: Color {
        if store.isTranslating || store.learningError != nil { return AppTheme.accent }
        if isTranslationStale && store.state == .succeeded { return AppTheme.ocean }
        if store.state == .succeeded { return AppTheme.success }
        if store.state == .failed { return AppTheme.accent }
        return .secondary
    }

    private func textCard(title: String, subtitle: String, text: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).font(.headline)
                Spacer()
                Text(subtitle).font(.caption2.weight(.semibold)).foregroundStyle(AppTheme.secondary)
                if store.hasCurrentTranslation {
                    Button("钉住译文") { pinText(text) }.buttonStyle(CapinButtonStyle())
                }
                if !text.isEmpty { CopyTextButton(text: text) }
            }
            .frame(minHeight: 30)
            ZStack(alignment: .topLeading) {
                ScrollView {
                    if !store.hasCurrentTranslation && !text.isEmpty {
                        Label("原文已修改，请重新翻译", systemImage: "pencil.circle")
                            .font(.caption).foregroundStyle(AppTheme.accent).padding(.top, 10)
                    }
                    Text(text.isEmpty ? "" : text)
                        .font(.system(size: 16))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(12)
                }
                    .background(RoundedRectangle(cornerRadius: 12).fill(AppTheme.input))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.border.opacity(0.7), lineWidth: 1))
                if text.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Image(systemName: title == "识别原文" ? "text.viewfinder" : "character.bubble")
                            .foregroundStyle(color.opacity(0.65))
                        Text(store.isTranslating ? "正在处理，请稍候…" : "翻译结果会显示在这里")
                            .font(.callout).foregroundStyle(AppTheme.secondary)
                    }
                    .padding(18)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .capinCard()
    }

    private var sourceTextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(AppTheme.ocean).frame(width: 8, height: 8)
                Text("原文").font(.headline)
                Spacer()
                Text("\(store.source.count) 字").font(.caption).foregroundStyle(AppTheme.secondary)
            }
            .frame(minHeight: 30)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $store.source)
                    .accessibilityLabel("原文输入")
                    .disabled(store.state == .recognizing)
                    .font(.system(size: 16))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(AppTheme.input))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppTheme.border.opacity(0.7), lineWidth: 1))
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        store.translateInput(store.source)
                        return .handled
                    }
                if store.source.isEmpty {
                    Text("框选区域后，或直接在这里输入原文")
                        .font(.callout).foregroundStyle(AppTheme.secondary).padding(18)
                        .allowsHitTesting(false)
                }
            }
            HStack {
                Button("翻译剪贴板") { store.translateClipboard() }
                    .buttonStyle(.borderless).help("翻译剪贴板  \(store.clipboardShortcutTitle)")
                Spacer()
                Button("翻译原文 ⌘↩") { store.translateInput(store.source) }
                    .buttonStyle(CapinButtonStyle(prominent: true))
                    .disabled(store.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .capinCard()
    }
}

private struct SettingsView: View {
    let setHotkeyEnabled: (Bool) -> Void
    @EnvironmentObject var store: TranslationStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: SettingsField?
    @State private var saveFeedback = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum SettingsField { case apiKey, model }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                BrandIcon(size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Capin 设置").font(.title2.bold())
                    Text("服务、语言与快捷键").font(.caption).foregroundStyle(AppTheme.secondary)
                }
                Spacer()
            }
            .padding(20)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    settingsSection("翻译服务", icon: "bubble.left.and.bubble.right") {
                        Picker("服务商", selection: $store.providerRaw) {
                            ForEach(APIProvider.allCases) { provider in
                                Text(provider.title).tag(provider.rawValue)
                            }
                        }
                        .onChange(of: store.providerRaw) { _, rawValue in
                            store.provider = APIProvider(rawValue: rawValue) ?? .deepSeek
                        }
                        Text("\(store.provider.title) API Key").font(.caption.weight(.medium))
                        SecureField("输入 API Key", text: $store.apiKey)
                            .focused($focusedField, equals: .apiKey)
                        if let error = store.apiKeyStorageError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                        Text("翻译模型").font(.caption.weight(.medium))
                        TextField("模型名称", text: $store.model)
                            .focused($focusedField, equals: .model)
                        HStack {
                            Text("密钥保存在 macOS 钥匙串中")
                                .font(.caption).foregroundStyle(AppTheme.secondary)
                            Spacer()
                            Button("保存密钥") { saveFeedback = store.saveAPIKey() ? "翻译密钥已保存" : "保存失败，请检查上方提示" }.buttonStyle(CapinButtonStyle())
                        }
                    }
                    settingsSection("图片识别", icon: "text.viewfinder") {
                        Picker("识别模式", selection: $store.imageRecognitionModeRaw) {
                            ForEach(ImageRecognitionMode.allCases) { mode in
                                Text(mode.title).tag(mode.rawValue)
                            }
                        }
                        if store.imageRecognitionMode == .local {
                            Text("使用 macOS 自带 OCR，图片在本机识别；原文发送给翻译服务。")
                                .font(.caption).foregroundStyle(AppTheme.secondary)
                        } else {
                            Text("识别服务 Base URL").font(.caption.weight(.medium))
                            TextField("https://api.openai.com/v1", text: $store.visionBaseURL)
                            Text("图片识别模型").font(.caption.weight(.medium))
                            TextField("支持图片输入的模型名称", text: $store.visionModel)
                            Text("图片识别 API Key").font(.caption.weight(.medium))
                            SecureField("输入识别服务密钥", text: $store.visionAPIKey)
                            if let error = store.visionKeyStorageError {
                                Text(error).font(.caption).foregroundStyle(.red)
                            }
                            Text("图片会发送至此服务，可能产生费用。需支持 Chat Completions 图片输入；模型由你指定。识别原文后，再使用上方翻译服务。更换服务时请更换对应密钥。")
                                .font(.caption).foregroundStyle(AppTheme.secondary)
                            Button("保存识别密钥") { saveFeedback = store.saveVisionAPIKey() ? "识别密钥已保存" : "保存失败，请检查上方提示" }
                                .buttonStyle(CapinButtonStyle())
                        }
                    }
                    settingsSection("语言偏好", icon: "character.bubble") {
                        Picker("识别语言", selection: $store.recognitionLanguage) {
                            Text("自动识别（中英日韩）").tag("自动识别")
                            Text("中文").tag("中文")
                            Text("English").tag("English")
                            Text("日本語").tag("日本語")
                            Text("한국어").tag("한국어")
                        }
                        Picker("目标语言", selection: $store.targetLanguage) {
                            Text("中文（简体）").tag("中文（简体）")
                            Text("English").tag("English")
                            Text("日本語").tag("日本語")
                            Text("한국어").tag("한국어")
                        }
                    }
                    settingsSection("快捷操作", icon: "keyboard") {
                        if let error = store.shortcutError {
                            Text(error).font(.caption).foregroundStyle(.red)
                        }
                        shortcutRow("框选钉住", title: store.pinShortcutTitle) { keyCode, modifiers in
                            store.setPinShortcut(keyCode: keyCode, modifiers: modifiers)
                        }
                        shortcutRow("框选翻译", title: store.captureShortcutTitle) { keyCode, modifiers in
                            store.setCaptureShortcut(keyCode: keyCode, modifiers: modifiers)
                        }
                        shortcutRow("翻译剪贴板", title: store.clipboardShortcutTitle) { keyCode, modifiers in
                            store.setClipboardShortcut(keyCode: keyCode, modifiers: modifiers)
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
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 24)
                .padding(.bottom, 18)
            }
            HStack {
                Text(saveFeedback.isEmpty ? "语言与快捷键修改后立即生效" : saveFeedback)
                    .font(.caption).foregroundStyle(AppTheme.secondary)
                Spacer()
                Button("完成") {
                    let translationSaved = store.saveAPIKey()
                    let visionSaved = store.saveVisionAPIKey()
                    if translationSaved && visionSaved { dismiss() }
                    else { saveFeedback = "密钥未保存，请检查提示后重试" }
                }
                    .buttonStyle(CapinButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            .background(AppTheme.surface)
        }
        .frame(width: 500, height: 560)
        .foregroundStyle(AppTheme.ink)
        .tint(AppTheme.accent)
        .background(AppTheme.background)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: store.imageRecognitionModeRaw)
        .onAppear {
            setHotkeyEnabled(false)
            NSApp.activate(ignoringOtherApps: true)
            DispatchQueue.main.async {
                focusedField = nil
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
        .onDisappear { setHotkeyEnabled(true) }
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
            ShortcutRecorder(title: title, onRecord: onChange)
                .frame(width: 180, height: 28)
        }
    }
}

struct CopyTextButton: View {
    let text: String
    var label = "复制译文"
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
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
        .buttonStyle(CapinButtonStyle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: copied)
        .onChange(of: text) { _, _ in copied = false; resetTask?.cancel() }
        .onDisappear { resetTask?.cancel() }
    }
}
