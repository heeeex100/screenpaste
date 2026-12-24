import SwiftUI

private final class ImageReaderWindow: NSWindow {
    weak var session: ImageTranslationSession?

    // A pinned screenshot floats above normal windows. Cover it only while reading.
    override func becomeKey() {
        super.becomeKey()
        level = .floating
        orderFront(nil)
    }

    override func resignKey() {
        super.resignKey()
        level = .normal
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53, attachedSheet == nil {
            if !event.isARepeat { session?.cancel() }
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ImageTranslationWindows: NSObject, NSWindowDelegate {
    private var sessions: [NSWindow: ImageTranslationSession] = [:]

    func syncPlugins() {
        for session in Array(sessions.values) { session.syncPlugins() }
    }

    @discardableResult
    func open(_ image: CGImage, store: TranslationStore, visibility: AppVisibilityController,
              setHotkeyEnabled: @escaping (Bool) -> Void) -> NSWindow {
        let session = ImageTranslationSession(image, store: store)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let window = ImageReaderWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.session = session
        window.title = "图片翻译"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.contentMinSize = CGSize(width: 356, height: 350)
        let width = min(1024, bounds.width - 48), height = min(564, bounds.height - 24)
        let offset = CGFloat(sessions.count % 5) * 20
        let frame = CGRect(x: bounds.midX - width / 2 + offset, y: bounds.midY - height / 2 - offset,
                           width: width, height: height)
        var readerFrame = window.constrainFrameRect(frame, to: screen)
        session.showConfirmation = { [weak window] compact in
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            let display = window.screen ?? screen
            let area = display?.visibleFrame ?? bounds
            if compact {
                if window.isVisible { readerFrame = window.frame }
                let size = CGSize(width: min(452, area.width), height: min(500, area.height))
                let dialog = CGRect(x: readerFrame.midX - size.width / 2, y: readerFrame.midY - size.height / 2,
                                    width: size.width, height: size.height)
                window.setFrame(window.constrainFrameRect(dialog, to: display), display: true)
            } else {
                window.setFrame(window.constrainFrameRect(readerFrame, to: display), display: true)
            }
        }
        session.showConfirmation?(true)
        sessions[window] = session
        session.close = { [weak window] in window?.close() }
        session.configure = { [weak self, weak visibility, weak window] in
            window?.orderOut(nil)
            visibility?.showSettings(store: store, page: .translation, setHotkeyEnabled: setHotkeyEnabled) {
                [weak self, weak window] in
                guard let window, self?.sessions[window] != nil else { return }
                window.makeKeyAndOrderFront(nil)
            }
        }
        var original: NSRect?
        var expandedWidth: CGFloat?
        session.resize = { [weak window] expanded in
            guard let window, let area = window.screen?.visibleFrame, !window.styleMask.contains(.fullScreen) else { return }
            var rect = window.frame
            if expanded {
                guard rect.width >= 680 else { return }
                original = rect
                rect.size.width = max(rect.width, min(area.width - 32, rect.width + 286))
                expandedWidth = rect.width
                rect.origin.x = min(area.maxX - rect.width, max(area.minX, window.frame.midX - rect.width / 2))
            } else if let before = original, expandedWidth == rect.width {
                rect.size.width = min(before.width, area.width)
                rect.origin.x = min(area.maxX - rect.width, max(area.minX, before.minX))
                original = nil
            } else { return }
            window.setFrame(rect, display: true)
        }
        let host = NSHostingView(rootView: ImageTranslationView(session: session, store: store))
        host.sizingOptions = []
        window.contentView = host
        if sessions.count == 1 { visibility.settingsWindow?.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        session.start()
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        sessions.removeValue(forKey: window)?.shutdown()
    }
}

struct ImageTranslationView: View {
    @ObservedObject var session: ImageTranslationSession
    @ObservedObject var store: TranslationStore
    @AppStorage("imageTranslationTextSize") private var fontSize = 17.0
    @State private var inspecting = false
    @State private var page = 1
    @State private var split = 0.5
    @State private var noteWidth: CGFloat = 316
    @State private var zoom: CGFloat?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if session.confirming {
                if session.sending {
                    VStack(spacing: 18) {
                        ProgressView()
                        Text("正在翻译图片…").font(.headline)
                        Button("取消翻译") { session.cancel() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let reply = session.reply { replyPane(reply) }
                else { confirmation }
            } else { reader }
        }
        .foregroundStyle(Reader.ink).tint(Reader.accent).background(Reader.canvas)
        .onChange(of: session.expanded) { _, value in page = value ? 2 : 1 }
        .onChange(of: session.editing) { _, _ in page = 1 }
        .onChange(of: session.confirming) { _, _ in page = 1 }
        .onChange(of: session.revision) { _, _ in page = 1 }
    }

    private var reader: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let solo = width < (session.expanded ? 938 : 680)
            let notes = session.expanded && !solo ? min(width - 680, max(258, noteWidth)) : 0
            let pair = width - notes
            let left = solo ? width : min(pair - 350, max(290, pair * split))
            VStack(spacing: 0) {
                if solo { tabs }
                ZStack(alignment: .topLeading) {
                    original.frame(width: left).accessibilityHidden(solo && page != 0)
                        .opacity(!solo || page == 0 ? 1 : 0).allowsHitTesting(!solo || page == 0)
                    output.frame(width: solo ? width : pair - left).accessibilityHidden(solo && page != 1)
                        .offset(x: solo ? 0 : left)
                        .opacity(!solo || page == 1 ? 1 : 0).allowsHitTesting(!solo || page == 1)
                    if session.result != nil && !session.editing {
                        reading.frame(width: solo ? width : notes > 0 ? notes : noteWidth)
                            .accessibilityHidden(!session.expanded || (solo && page != 2))
                            .offset(x: solo ? 0 : pair)
                            .opacity(session.expanded && (!solo || page == 2) ? 1 : 0)
                            .allowsHitTesting(session.expanded && (!solo || page == 2))
                    }
                    if !solo {
                        ColumnGrip { delta in
                            split = min((pair - 350) / pair, max(290 / pair, (left + delta) / pair))
                        } reset: { split = 0.5 }
                        .offset(x: left - 5)
                        if session.expanded {
                            ColumnGrip { delta in noteWidth = min(width - 680, max(258, notes - delta)) }
                                reset: { noteWidth = 316 }
                                .offset(x: pair - 5)
                        }
                    }
                }.frame(width: width, alignment: .topLeading).clipped()
            }
        }
    }

    private var tabs: some View {
        Picker("查看", selection: Binding(get: { page }, set: { value in
            if value == 2 { session.showNotes() }
            page = value
        })) {
            Text("原图").tag(0)
            Text(session.editing ? "调整原文" : "译文").tag(1)
            if !session.editing && store.plugins.enabled(.notes) { Text("深入理解").tag(2) }
        }.labelsHidden().pickerStyle(.segmented).padding(9)
    }

    private var original: some View {
        GeometryReader { geo in
            let pixels = CGSize(width: session.image.width, height: session.image.height)
            let available = CGSize(width: geo.size.width, height: max(1, geo.size.height - 44))
            let factor = zoom ?? min(2.5, max(1, available.width - 44) * scale / pixels.width,
                                     max(1, available.height - 44) * scale / pixels.height)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Label("原图", systemImage: "photo").font(.headline)
                    Spacer()
                    Button { zoom = max(0.001, factor / 1.25) } label: { Image(systemName: "minus") }.help("缩小")
                    Button("\(Int((factor * 100).rounded()))%") { zoom = 1 }.monospacedDigit().help("原始像素")
                    Button { zoom = min(4, factor * 1.25) } label: { Image(systemName: "plus") }.help("放大")
                    Button { zoom = nil } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("适应窗口")
                }.buttonStyle(.borderless).paneHeader()
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: session.image, scale: scale).resizable().interpolation(.high)
                        .frame(width: pixels.width * factor / scale, height: pixels.height * factor / scale)
                        .shadow(color: .black.opacity(0.12), radius: 5, y: 2).padding(12)
                        .frame(minWidth: available.width, minHeight: available.height)
                }
            }
        }.background(Reader.canvas)
    }

    private func formatted(_ translation: String) -> Text {
        let parts = translation.components(separatedBy: "\n\n")
        let body = Font.system(size: fontSize)
        guard let first = parts.first, parts.count > 1, first.count <= 32, !first.contains("\n") else {
            return Text(translation).font(body)
        }
        return Text(first).font(.system(size: fontSize + 3, weight: .semibold))
            + Text("\n\n" + parts.dropFirst().joined(separator: "\n\n")).font(body)
    }

    private var output: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(session.editing ? "调整原文" : "译文", systemImage: "translate").font(.headline)
                Spacer()
                if session.editing {
                    Button("恢复全部原文") { session.draft = session.originalSource }
                        .disabled(session.sending || session.originalSource.isEmpty || session.draft == session.originalSource)
                } else if let result = session.result {
                    Text(session.translatedLanguage).font(.caption).foregroundStyle(Reader.muted)
                    Menu("Aa") {
                        ForEach([14, 16, 17, 19, 22, 26], id: \.self) { size in
                            Button("\(size) 点" + (fontSize == Double(size) ? " ✓" : "")) { fontSize = Double(size) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().help("译文字号")
                    CopyTextButton(text: result.translation, label: "复制")
                }
            }.buttonStyle(.borderless).paneHeader()
            if session.editing { sourceEditor }
            else if let result = session.result {
                ScrollView {
                    formatted(result.translation).lineSpacing(6)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                }.id(session.revision).frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    Button("调整原文") { session.editSource() }
                        .help("保留需要的文字，无需重新发送图片")
                    Button { session.retranslate() } label: { Image(systemName: "arrow.clockwise") }
                        .help("重新翻译整张图片").accessibilityLabel("重新翻译整张图片")
                    Spacer()
                    if store.plugins.enabled(.notes) {
                        Button {
                            if session.expanded && page == 1 { page = 2 }
                            else if session.expanded { session.setExpanded(false) } else { session.showNotes() }
                        } label: { Label(session.expanded && page == 2 ? "收起笔记" : "深入理解", systemImage: "sparkles") }
                            .buttonStyle(.borderedProminent)
                            .help("仅将原文与译文发送给 \(store.provider.title) 生成笔记")
                    }
                }.paneFooter()
            }
        }.background(Reader.result)
    }

    private var sourceEditor: some View {
        let profile = ImageTranslationSession.Profile(store)
        return VStack(alignment: .leading, spacing: 0) {
            TextEditor(text: $session.draft)
                .font(.system(size: 16)).lineSpacing(5).scrollContentBackground(.hidden)
                .padding(14).disabled(session.sending)
            VStack(alignment: .leading, spacing: 6) {
                Text("仅发送框内文字至 \(profile.provider.title) · \(profile.model)")
                    .foregroundStyle(Reader.muted)
                if let issue = store.imageServiceProblem ?? session.error {
                    Text(issue).foregroundStyle(.red)
                }
            }.font(.callout).padding(.horizontal, 16).padding(.bottom, 12)
            HStack {
                if session.sending { ProgressView().controlSize(.small) }
                Spacer()
                Button(session.sending ? "取消翻译" : "取消") { session.cancel() }
                if !session.sending {
                    if store.imageServiceProblem != nil {
                        Button("配置模型服务") { session.configure?() }
                    } else {
                        Button("翻译这些文字") { session.translateDraft(profile) }
                            .buttonStyle(.borderedProminent)
                            .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }.paneFooter()
        }
    }

    private func field(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack {
            Text(title).foregroundStyle(Reader.muted).fixedSize()
            Spacer()
            content()
        }
    }

    private func replyPane(_ reply: PluginCatalog.ImageReply) -> some View {
        VStack(spacing: 0) {
            switch reply {
            case .noText:
                ContentUnavailableView("未识别到可翻译的文字", systemImage: "text.viewfinder",
                    description: Text("请重新框选包含清晰文字的区域。"))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .unstructured(let message):
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Label("模型回复", systemImage: "text.bubble").font(.headline)
                        Text(message).font(.system(size: fontSize)).lineSpacing(5).textSelection(.enabled)
                        CopyTextButton(text: message, label: "复制回复")
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button("返回预览") { session.reviewImage() }
                Spacer()
                Button(session.result == nil ? "关闭" : "返回译文") { session.cancel() }
                    .buttonStyle(.borderedProminent)
            }.paneFooter()
        }
    }

    private var confirmation: some View {
        let profile = ImageTranslationSession.Profile(store)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("翻译这张图片？").font(.title2.bold())
                        Spacer()
                        Button("模型服务…") { session.configure?() }
                            .buttonStyle(.link)
                    }
                    Button { inspecting = true } label: {
                        Image(decorative: session.image, scale: scale)
                            .resizable().scaledToFit().padding(6)
                            .frame(maxWidth: .infinity).frame(height: 126)
                            .background(Reader.canvas, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "plus.magnifyingglass").padding(6)
                                    .background(.regularMaterial, in: Circle()).padding(6)
                            }
                    }.buttonStyle(.plain).accessibilityLabel("放大查看原图")
                        .popover(isPresented: $inspecting) { original.frame(width: 560, height: 370) }
                    Text("将发送整张图片，请先检查是否包含敏感信息。")
                        .font(.callout).foregroundStyle(Reader.muted).fixedSize(horizontal: false, vertical: true)
                    Divider()
                    Group {
                        field("翻译服务") { Text(profile.provider.title).textSelection(.enabled) }
                        field("模型") { Text(profile.model).lineLimit(2).textSelection(.enabled) }
                        field("目标语言") {
                            Picker("目标语言", selection: $session.language) {
                                ForEach(Reader.languages, id: \.self) { Text($0).tag($0) }
                            }.labelsHidden().fixedSize()
                        }
                        field("翻译风格") {
                            Picker("翻译风格", selection: $session.style) {
                                ForEach(TranslationStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }.labelsHidden().fixedSize()
                        }
                    }
                    if let issue = store.imageServiceProblem ?? session.error {
                        Text(issue).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button(session.result == nil ? "取消" : "返回译文") { session.cancel() }
                if store.imageServiceProblem != nil {
                    Button("配置模型服务") { session.configure?() }.buttonStyle(.borderedProminent)
                } else {
                    Button("发送图片并翻译") { session.send(profile) }.buttonStyle(.borderedProminent)
                }
            }.controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }.background(Reader.result)
    }

    private var reading: some View {
        VStack(spacing: 0) {
            HStack {
                Label("阅读笔记", systemImage: "book").font(.headline)
                Spacer()
                Button { session.setExpanded(false) } label: { Image(systemName: "sidebar.right") }
                    .buttonStyle(.borderless).help("收起笔记")
            }.paneHeader()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let note = session.note {
                        section("句意", note.summary)
                        Divider()
                        section("表达", note.keyPoints)
                        Divider()
                        section("词汇", note.words)
                    } else if let issue = session.noteError {
                        Text(issue)
                        if session.result?.source.isEmpty == false {
                            Button("重试笔记") { session.showNotes(retry: true) }
                            Button("模型服务…") { session.configure?() }
                        }
                    } else if session.loadingNote { ProgressView("正在整理笔记…") }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.background(Reader.canvas)
    }

    private func section(_ title: String, _ content: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).foregroundStyle(Reader.accent)
            Text(content).font(.system(size: 15)).lineSpacing(5).textSelection(.enabled)
        }
    }
}

private struct ColumnGrip: View {
    let adjust: (CGFloat) -> Void
    let reset: () -> Void
    var body: some View {
        ZStack {
            Reader.line.frame(width: 1)
            Capsule().fill(Reader.accent.opacity(0.4)).frame(width: 3, height: 30)
            GripInput(adjust: adjust, reset: reset)
        }.frame(width: 10)
    }
}

private struct GripInput: NSViewRepresentable {
    let adjust: (CGFloat) -> Void
    let reset: () -> Void
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {
        view.adjust = adjust
        view.reset = reset
    }

    final class Handle: NSView {
        var adjust: ((CGFloat) -> Void)?
        var reset: (() -> Void)?
        private var lastX: CGFloat?
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { lastX = nil; reset?() }
            else { lastX = event.locationInWindow.x }
        }
        override func mouseDragged(with event: NSEvent) {
            guard let lastX else { return }
            adjust?(event.locationInWindow.x - lastX)
            self.lastX = event.locationInWindow.x
        }
        override func mouseUp(with event: NSEvent) { lastX = nil }
    }
}
