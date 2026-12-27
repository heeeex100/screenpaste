import SwiftUI
import QuartzCore

struct ImageReadingScopeButton: View {
    @ObservedObject var session: ImageTranslationSession

    var body: some View {
        Button(session.showingAll ? "只看正文" : "显示全部", action: session.toggleInterface)
            .font(.callout.weight(.medium)).fixedSize()
            .help(session.showingAll ? "隐藏侧栏和控件" : "查看正文后的侧栏和控件，无需重新翻译")
    }
}

/// Keep the reader at its destination layout while the window opens around it.
/// Avoid a temporary switch to narrow-window tabs during expansion.
@MainActor final class ImagePageMotion: ObservableObject {
    @Published var readerSize: CGSize?
    static let duration = 0.34
}

private final class ImageReaderWindow: NSWindow {
    weak var session: ImageTranslationSession?
    let motion = ImagePageMotion()
    private var frameLink: CADisplayLink?
    private var startTime = 0.0
    private var originFrame = CGRect.zero
    private var destination = CGRect.zero
    private var compact = true
    private var readerFrame = CGRect.zero

    func show(compact next: Bool, preferred: CGRect, on fallback: NSScreen?) {
        guard !styleMask.contains(.fullScreen) else { return }
        let initial = readerFrame.isEmpty
        guard initial || next != compact else { return }
        stopMotion()
        let display = initial ? fallback : screen ?? fallback
        let area = display?.visibleFrame ?? preferred
        let from = initial ? preferred : frame
        if initial { readerFrame = preferred }
        else if next && motion.readerSize == nil { readerFrame = frame }
        compact = next
        let size = next ? CGSize(width: min(390, area.width), height: min(168, area.height)) :
            CGSize(width: min(readerFrame.width, area.width), height: min(readerFrame.height, area.height))
        let x = min(max(area.minX, from.midX - size.width / 2), area.maxX - size.width)
        let y = min(max(area.minY, from.midY - size.height / 2), area.maxY - size.height)
        destination = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let animate = isVisible && !isMiniaturized && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        contentMinSize = .zero
        styleMask = next ? [.titled, .fullSizeContentView] : [.titled, .closable, .miniaturizable, .resizable]
        titleVisibility = next ? .hidden : .visible
        titlebarAppearsTransparent = next
        isMovableByWindowBackground = next
        guard animate else { finishMotion(); return }
        originFrame = from
        motion.readerSize = next ? nil : contentRect(forFrameRect: destination).size
        setFrame(from, display: false)
        startTime = CACurrentMediaTime()
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        frameLink = link
        link.add(to: .main, forMode: .common)
        // Occluded windows may get no display-link ticks. Only finish this
        // transition, never a later retry or an already closed window.
        let duration = next ? 0.25 : ImagePageMotion.duration
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.04) { [weak self, weak link] in
            guard let self, let link, self.frameLink === link else { return }
            self.finishMotion()
        }
    }

    @objc private func tick(_ link: CADisplayLink) {
        let duration = compact ? 0.25 : ImagePageMotion.duration
        let t = min(1, max(0, (link.targetTimestamp - startTime) / duration))
        guard t < 1, isVisible else { finishMotion(); return }
        // Ease out without overshooting the screen edge.
        let f = 1 - pow(1 - t, 3) * (1 + 2 * t)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * f }
        setFrame(CGRect(x: mix(originFrame.minX, destination.minX), y: mix(originFrame.minY, destination.minY),
                        width: mix(originFrame.width, destination.width), height: mix(originFrame.height, destination.height)),
                 display: false)
    }

    private func finishMotion() {
        stopMotion()
        setFrame(destination, display: true)
        if !compact { contentMinSize = CGSize(width: 356, height: 350) }
        motion.readerSize = nil
    }

    func stopMotion() {
        frameLink?.invalidate()
        frameLink = nil
    }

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
            if let text = firstResponder as? NSTextView, text.isFieldEditor {
                super.sendEvent(event)
                return
            }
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
              restoring: TranslationHistory.Entry? = nil,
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
        let width = min(1024, bounds.width - 48), height = min(564, bounds.height - 24)
        let offset = CGFloat(sessions.count % 5) * 20
        let frame = CGRect(x: bounds.midX - width / 2 + offset, y: bounds.midY - height / 2 - offset,
                           width: width, height: height)
        let preferred = window.constrainFrameRect(frame, to: screen)
        session.showConfirmation = { [weak window] compact in
            window?.show(compact: compact, preferred: preferred, on: screen)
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
        let host = NSHostingView(rootView: ImageTranslationView(session: session, store: store, motion: window.motion))
        host.sizingOptions = []
        window.contentView = host
        if sessions.count == 1 { visibility.settingsWindow?.orderOut(nil) }
        NSApp.activate(ignoringOtherApps: true)
        session.start(restoring: restoring)
        window.makeKeyAndOrderFront(nil)
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        (window as? ImageReaderWindow)?.stopMotion()
        sessions.removeValue(forKey: window)?.shutdown()
    }
}

struct ImageTranslationView: View {
    @ObservedObject var session: ImageTranslationSession
    @ObservedObject var store: TranslationStore
    @ObservedObject var motion: ImagePageMotion
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private enum Stage { case prompt, waiting, reply, reader }
    private var stage: Stage {
        if !session.confirming || !session.partial.isEmpty { return .reader }
        if session.sending { return .waiting }
        return session.reply == nil ? .prompt : .reply
    }

    @AppStorage("imageTranslationTextSize") private var fontSize = 17.0
    @State private var findRequest = 0
    @State private var page = 1
    @State private var split = 0.5
    @State private var noteWidth: CGFloat = 316
    @State private var zoom: CGFloat?
    @State private var links: (revision: Int, map: ImageParagraphMap, comparison: SegmentComparison)?

    private var mappingRevision: Int? {
        guard !session.confirming, !session.editing, !session.sending,
              session.result?.pairs.isEmpty == false else { return nil }
        return session.revision
    }

    private var comparison: SegmentComparison? {
        links?.revision == mappingRevision ? links?.comparison : nil
    }
    @Environment(\.displayScale) private var scale

    var body: some View {
        ZStack {
            switch stage {
            case .waiting:
                TranslationWaiting(title: "正在翻译图片", cancel: { session.cancel() })
                    .ignoresSafeArea(.container, edges: .top)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
            case .prompt:
                confirmation.ignoresSafeArea(.container, edges: .top).transition(.opacity)
            case .reply:
                if let reply = session.reply { replyPane(reply).transition(.opacity) }
            case .reader:
                reader.frame(width: motion.readerSize?.width, height: motion.readerSize?.height)
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 10))
                        .animation(.easeOut(duration: 0.23).delay(0.08)),
                        removal: .opacity.animation(.easeOut(duration: 0.13))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: stage)
        .foregroundStyle(Reader.ink).tint(Reader.accent).background(stage == .reader ? Reader.canvas : Reader.result)
        .onChange(of: session.expanded) { _, value in page = value ? 2 : 1 }
        .onChange(of: session.editing) { _, _ in page = 1 }
        .onChange(of: session.confirming) { _, _ in page = 1 }
        .onChange(of: session.reply != nil) { _, hasReply in
            if session.confirming { session.showConfirmation?(!hasReply) }
        }
        .onChange(of: session.revision) { _, _ in page = 1 }
        .task(id: mappingRevision) {
            guard let id = mappingRevision, links?.revision != id, let result = session.result else { return }
            links = nil
            guard let map = try? await ImageParagraphMap.locate(result, in: session.image,
                                                               languages: store.recognitionLanguages()),
                  !Task.isCancelled, mappingRevision == id, !map.matches.isEmpty else { return }
            links = (id, map, SegmentComparison(map.matches.map(\.pair)))
        }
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
            if !session.editing && !session.sending && store.plugins.enabled(.notes) { Text("深入理解").tag(2) }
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
                    if comparison != nil {
                        Image(systemName: "link").foregroundStyle(Reader.muted)
                            .help("悬停原图或译文，查看对应段落")
                    }
                    Spacer()
                    Button { zoom = max(0.001, factor / 1.25) } label: { Image(systemName: "minus") }.help("缩小")
                    Button("\(Int((factor * 100).rounded()))%") { zoom = 1 }.monospacedDigit().help("原始像素")
                    Button { zoom = min(4, factor * 1.25) } label: { Image(systemName: "plus") }.help("放大")
                    Button { zoom = nil } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }.help("适应窗口")
                }.buttonStyle(.borderless).paneHeader()
                ScrollView([.horizontal, .vertical]) {
                    Image(decorative: session.image, scale: scale).resizable().interpolation(.high)
                        .frame(width: pixels.width * factor / scale, height: pixels.height * factor / scale)
                        .overlay {
                            if let links, let comparison {
                                ImageParagraphOverlay(map: links.map, comparison: comparison)
                            }
                        }
                        .shadow(color: .black.opacity(0.12), radius: 5, y: 2).padding(12)
                        .frame(minWidth: available.width, minHeight: available.height)
                }
            }
        }.background(Reader.canvas)
    }

    private var output: some View {
        let streaming = !session.partial.isEmpty
        let editing = session.editing && !streaming
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(editing ? "调整原文" : "译文", systemImage: "translate").font(.headline)
                Spacer()
                if streaming {
                    Text(session.editing ? session.translatedLanguage : session.language)
                        .font(.caption).foregroundStyle(Reader.muted).lineLimit(1)
                } else if editing {
                    Button("恢复全部原文") { session.draft = session.originalSource }
                        .disabled(session.sending || session.originalSource.isEmpty || session.draft == session.originalSource)
                } else if let result = session.result {
                    if session.restored {
                        Image(systemName: "clock.arrow.circlepath").foregroundStyle(Reader.muted)
                            .help("来自本次运行的翻译记录，未重新上传。可点击下方循环箭头重新翻译。")
                    }
                    if session.hasInterface {
                        ImageReadingScopeButton(session: session)
                    } else {
                        Text(session.translatedLanguage).font(.caption).foregroundStyle(Reader.muted).lineLimit(1)
                    }
                    FindTranslationButton(request: $findRequest)
                    Menu("Aa") {
                        ForEach([14, 16, 17, 19, 22, 26], id: \.self) { size in
                            Button("\(size) 点" + (fontSize == Double(size) ? " ✓" : "")) { fontSize = Double(size) }
                        }
                    }.menuStyle(.borderlessButton).fixedSize().help("译文字号")
                    CopyTextButton(text: result.translation, label: "复制", imageText: true)
                }
            }.buttonStyle(.borderless).paneHeader()
            if editing { sourceEditor }
            else if streaming || session.result != nil {
                TranslationReader(text: streaming ? session.partial : session.result?.translation ?? "",
                                  size: fontSize, findRequest: findRequest, streaming: streaming, imageLayout: true,
                                  interfaceStart: streaming ? nil : session.interfaceStart,
                                  comparison: comparison)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if streaming {
                    HStack {
                        TranslationActivity(title: session.segmentProgress)
                        Spacer()
                        Button("取消翻译") { session.cancel() }.help("取消翻译  Esc")
                    }.paneFooter()
                } else {
                    HStack {
                        Button("调整原文") { session.editSource() }
                            .help("保留需要的文字，无需重新发送图片")
                        Button { session.retranslate() } label: { Image(systemName: "arrow.clockwise") }
                            .help(session.isRegion ? "重新翻译选区" : "重新翻译整张图片").accessibilityLabel(session.isRegion ? "重新翻译选区" : "重新翻译整张图片")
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
                if session.sending { TranslationActivity(title: session.segmentProgress) }
                Spacer()
                Button(session.sending ? "取消翻译" : "取消") { session.cancel() }
                if !session.sending {
                    if store.imageServiceProblem != nil {
                        Button("配置模型服务") { session.configure?() }
                    } else {
                        let segmented = session.draft.prefix(TextSegments.limit + 1).count > TextSegments.limit
                        Button(segmented ? "分段翻译文字" : "翻译这些文字") { session.translateDraft(profile) }
                            .buttonStyle(.borderedProminent)
                            .disabled(session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }.paneFooter()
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
                        CopyTextButton(text: message, label: "复制回复", imageText: true)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(22)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Button("返回确认") { session.reviewImage() }
                Spacer()
                Button(session.result == nil ? "关闭" : "返回译文") { session.cancel() }
                    .buttonStyle(.borderedProminent)
            }.paneFooter()
        }
    }

    private var confirmation: some View {
        let profile = ImageTranslationSession.Profile(store)
        let issue = store.imageServiceProblem ?? session.error
        return VStack(alignment: .leading, spacing: 10) {
            Text(issue == nil ? "发送图片并翻译？" : "图片未能翻译")
                .font(.system(size: 17, weight: .semibold))
            ScrollView {
                Text(issue ?? "\(session.uploadScope)将发送至 \(profile.provider.title)（\(profile.model)）。\n请确认图片中没有敏感信息。")
                    .foregroundStyle(Reader.muted).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }.scrollBounceBehavior(.basedOnSize)
            HStack {
                Spacer()
                Button(session.result == nil ? "取消" : "返回译文") { session.cancel() }
                if store.imageServiceProblem != nil {
                    Button("配置模型服务") { session.configure?() }.buttonStyle(.borderedProminent)
                } else {
                    Button(issue == nil ? "发送并翻译" : "重新发送") { session.send(profile) }
                        .buttonStyle(.borderedProminent)
                }
            }.controlSize(.large)
        }
        .padding(22)
        .frame(maxWidth: 390, maxHeight: 168)
        .background(Reader.result)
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
