import AppKit
import SwiftUI
import VisionKit

enum PinPlacement {
    static func beside(_ anchor: CGRect, size: CGSize, in bounds: CGRect) -> CGRect {
        let ratio = min(1, bounds.width / max(1, size.width), bounds.height / max(1, size.height))
        let w = size.width * ratio, h = size.height * ratio
        let x = min(max(anchor.minX, bounds.minX), bounds.maxX - w)
        let below = anchor.minY - h - 8
        let y = below >= bounds.minY ? below : min(bounds.maxY - h, anchor.maxY + 8)
        return CGRect(x: x, y: max(bounds.minY, y), width: w, height: h)
    }
}

extension PinContent {
    static func writeImage(_ image: CGImage, to pasteboard: NSPasteboard) -> Bool {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        pasteboard.clearContents()
        return pasteboard.setData(png, forType: .png)
    }

    func copy(to pasteboard: NSPasteboard) -> Bool {
        if let image { return Self.writeImage(image, to: pasteboard) }
        guard let text else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

/// 贴图板只保存每张贴图自己的像素或文字，以及那张贴图的任务。
/// 不调用 `TranslationStore`。新建时窗口保持隐藏，`reveal` 之后才显示。
@MainActor
final class PinBoard: NSObject, NSMenuDelegate {
    struct ClosedPin {
        let content: PinContent
        let frame: CGRect
        let date = Date()

        var bytes: Int {
            if let image = content.image { return image.bytesPerRow * image.height }
            return content.text?.utf8.count ?? 0
        }
    }

    private(set) var recent: [ClosedPin] = []

    private func remember(_ pin: ScreenPin) {
        let entry = ClosedPin(content: pin.content, frame: pin.contentFrame)
        guard entry.bytes <= 160 * 1024 * 1024 else { return }
        recent.insert(entry, at: 0)
        while recent.count > 10 || recent.reduce(0, { $0 + $1.bytes }) > 512 * 1024 * 1024 {
            recent.removeLast()
        }
    }

    @objc func clearHistory() { recent.removeAll() }

    @objc func reopen(_ item: NSMenuItem) {
        guard recent.indices.contains(item.tag) else { return }
        let entry = recent.remove(at: item.tag)
        let pin = add(entry.content)
        let screen = NSScreen.screens.max {
            $0.visibleFrame.overlap(entry.frame) < $1.visibleFrame.overlap(entry.frame)
        }
        var frame = entry.frame
        if let bounds = screen?.visibleFrame, !bounds.contains(frame) {
            let scale = min(1, bounds.width / frame.width, bounds.height / frame.height)
            frame.size = CGSize(width: frame.width * scale, height: frame.height * scale)
            frame.origin.x = min(max(bounds.minX, frame.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(bounds.minY, frame.minY), bounds.maxY - frame.height)
        }
        reveal(pin, at: frame)
    }

    @objc func restoreClicks() {
        for pin in pins { pin.panel.ignoresMouseEvents = false }
    }

    @objc private func enablePassThrough(_ item: NSMenuItem) {
        guard let pin = item.representedObject as? ScreenPin else { return }
        (pin.panel.contentView as? PinSurface)?.closeButton.isHidden = true
        pin.panel.ignoresMouseEvents = true
    }

    @objc func hideAll() {
        for pin in pins {
            pin.restoreEditor = pin.editor?.isVisible == true
            pin.editor?.orderOut(nil)
            pin.restoreDetail = pin.detail?.isVisible == true
            pin.detail?.orderOut(nil)
            (pin.panel.contentView as? PinSurface)?.closeButton.isHidden = true
            pin.panel.orderOut(nil)
        }
    }

    @objc func showAll() {
        for pin in pins where !pin.panel.isVisible {
            pin.panel.orderFrontRegardless()
            if pin.restoreDetail { pin.detail?.orderFrontRegardless() }
            pin.restoreDetail = false
            if pin.restoreEditor { pin.editor?.orderFrontRegardless() }
            pin.restoreEditor = false
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func action(_ title: String, _ selector: Selector, enabled: Bool = true) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            return item
        }
        _ = action("隐藏全部贴图", #selector(hideAll), enabled: pins.contains { $0.panel.isVisible })
        _ = action("显示全部贴图", #selector(showAll), enabled: pins.contains { !$0.panel.isVisible })
        _ = action("恢复鼠标点击", #selector(restoreClicks), enabled: pins.contains { $0.panel.ignoresMouseEvents })
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "最近关闭 · 退出后清空"))
        for (index, entry) in recent.enumerated() {
            let kind = entry.content.image.map { "图片  \($0.width) × \($0.height)" } ?? "文字"
            let time = entry.date.formatted(date: .omitted, time: .standard)
            action("\(index + 1).  \(kind)    \(time)", #selector(reopen(_:))).tag = index
        }
        _ = action("清空记录", #selector(clearHistory), enabled: !recent.isEmpty)
    }

    var pasteboard: NSPasteboard = .general
    var services: (() -> PinServices)?
    var previewImage: ((CGImage) -> Void)?
    var imageTranslationEnabled = false {
        didSet {
            guard imageTranslationEnabled != oldValue else { return }
            for pin in pins { installMenu(on: pin.panel, pin: pin) }
        }
    }

    @objc private func previewPinned(_ item: NSMenuItem) {
        guard imageTranslationEnabled, let pin = item.representedObject as? ScreenPin,
              let image = pin.content.image else { return }
        previewImage?(image)
    }

    var pinTranslation: ((String) -> Void)?
    private(set) var pins: [ScreenPin] = []

    @discardableResult
    func pinImage(_ image: CGImage) throws -> ScreenPin {
        try add(.fromImage(image))
    }

    @discardableResult
    func pinText(_ text: String) throws -> ScreenPin {
        try add(.fromText(text))
    }

    /// 把已钉的内容显示在给定的屏幕坐标。不在板上的贴图会被忽略。
    func reveal(_ pin: ScreenPin, at frame: NSRect) {
        guard pins.contains(where: { $0 === pin }) else { return }
        pin.panel.setFrame(frame.insetBy(dx: -pin.margin, dy: -pin.margin), display: true)
        pin.panel.orderFrontRegardless()
    }

    /// 截下一张图之前先藏起已经显示的贴图，避免把它们拍进去。
    func suspendVisiblePins() -> [ScreenPin] {
        let visible = pins.filter { $0.panel.isVisible }
        for pin in visible {
            (pin.panel.contentView as? PinSurface)?.closeButton.isHidden = true
            pin.panel.orderOut(nil)
        }
        return visible
    }

    func restoreSuspended(_ suspended: [ScreenPin]) {
        for pin in suspended where pins.contains(where: { $0 === pin }) {
            pin.panel.orderFrontRegardless()
        }
    }

    /// 只取消这一张的生存期。其他贴图的任务继续。
    func close(_ pin: ScreenPin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        if let editor = pin.editor {
            guard editor.windowShouldClose(editor) else { return }
            editor.close()
        }
        remember(pin)
        pins.remove(at: index)
        pin.inspector.cancel()
        pin.detail?.close()
        pin.detail = nil
        (pin.panel.contentView as? PinSurface)?.stopInteraction()
        pin.panel.contentView?.menu = nil
        pin.lifetime.cancel()
        pin.panel.orderOut(nil)
        pin.panel.close()
    }

    @objc private func closePinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        close(pin)
    }

    private func add(_ content: PinContent) -> ScreenPin {
        let panel = Self.makePanel(for: content, pasteboard: pasteboard)
        let pin = ScreenPin(content: content, panel: panel)
        (panel.contentView as? PinSurface)?.onClose = { [weak self, weak pin] in
            if let pin { self?.close(pin) }
        }
        panel.acceptsImageShortcuts = content.image != nil
        panel.copySelection = { [weak self, weak panel] in
            guard let self, let surface = panel?.contentView as? PinSurface,
                  let text = surface.selectedText else { return false }
            self.pasteboard.clearContents()
            if !self.pasteboard.setString(text, forType: .string) { NSSound.beep() }
            return true
        }
        installMenu(on: panel, pin: pin)
        pins.append(pin)
        return pin
    }

    private func installMenu(on panel: NSPanel, pin: ScreenPin) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.representedObject = pin
        }
        add(pin.content.image == nil ? "复制文字" : "复制图片", #selector(copyPinned(_:)), key: pin.content.image == nil ? "" : "c")
        if pin.content.image != nil {
            add("保存图片…", #selector(savePinned(_:)), key: "s")
            add("编辑图片…", #selector(editPinned(_:)), key: "e")
        }
        if imageTranslationEnabled && pin.content.image != nil {
            add("图片翻译…", #selector(previewPinned(_:)))
        }
        add(pin.content.image == nil ? "打开翻译…" : "本地识别与翻译…", #selector(inspectPinned(_:)))
        menu.addItem(.separator())
        add("鼠标穿透（在菜单栏「贴图管理」恢复）", #selector(enablePassThrough(_:)))
        add("关闭贴图", #selector(closePinned(_:)))
        panel.contentView?.menu = menu
    }

    @objc private func editPinned(_ sender: NSMenuItem) {
        if let pin = sender.representedObject as? ScreenPin { edit(pin) }
    }

    func edit(_ pin: ScreenPin) {
        guard pins.contains(where: { $0 === pin }), let image = pin.content.image else { return }
        if let editor = pin.editor { editor.showEditor(); return }
        let model = PinEditor(image) { [weak self, weak pin] output, result in
            guard let self, let pin, !pin.lifetime.isCancellationRequested else { return false }
            switch output {
            case .copy: return PinContent.writeImage(result, to: self.pasteboard)
            case .save: return ImageExport.save(result)
            case .pin:
                guard let copy = try? self.pinImage(result) else { return false }
                let bounds = pin.panel.screen?.visibleFrame ?? pin.panel.frame
                let size = CGSize(width: CGFloat(result.width) * pin.contentFrame.width / CGFloat(image.width),
                                  height: CGFloat(result.height) * pin.contentFrame.height / CGFloat(image.height))
                let area = bounds.insetBy(dx: copy.margin, dy: copy.margin)
                self.reveal(copy, at: PinPlacement.beside(pin.panel.frame, size: size, in: area))
                return true
            }
        }
        let editor = PinEditorWindow(model: model)
        editor.onClose = { [weak pin] in pin?.editor = nil }
        pin.editor = editor
        editor.showEditor()
    }

    @objc private func savePinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, let image = pin.content.image else { return }
        NSApp.activate(ignoringOtherApps: true)
        ImageExport.save(image)
    }

    @objc private func copyPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        if !pin.content.copy(to: pasteboard) { NSSound.beep() }
    }

    @objc private func inspectPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, let services else { return }
        let model = pin.inspector
        if pin.detail == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 450),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.minSize = NSSize(width: 340, height: 360)
            window.title = "Capin · 贴图翻译"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.delegate = pin
            window.contentView = NSHostingView(rootView: PinInspectorView(model: model, services: services,
                pinText: { [weak self] in self?.pinTranslation?($0) }))
            if let bounds = pin.panel.screen?.visibleFrame {
                window.setFrame(PinPlacement.beside(pin.panel.frame, size: window.frame.size, in: bounds), display: false)
            }
            pin.detail = window
        }
        NSApp.activate(ignoringOtherApps: true)
        pin.detail?.makeKeyAndOrderFront(nil)
        if pin.content.image != nil && model.source.isEmpty && !model.busy {
            model.run(services(), recognize: true)
        }
    }

    private static func makePanel(for content: PinContent, pasteboard: NSPasteboard) -> PinPanel {
        let size = panelSize(for: content)
        let margin = content.image == nil ? 0 : PinGlass.margin
        let outerSize = CGSize(width: size.width+2*margin, height: size.height+2*margin)
        let panel = PinPanel(
            contentRect: NSRect(origin: .zero, size: outerSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "贴图"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = content.image == nil
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = PinSurface(frame: NSRect(origin: .zero, size: outerSize))
        surface.autoresizingMask = [.width, .height]
        if let image = content.image {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            surface.installGlass(image, size: size)
            surface.toolTip = "拖动图片移动 · 拖选文字 · 双击空白处复制 · ⌘E 编辑"
            surface.copyImage = {
                if !content.copy(to: pasteboard) { NSSound.beep() }
            }
        } else {
            surface.text = content.text
        }
        surface.addSubview(surface.closeButton)
        panel.contentView = surface
        panel.orderOut(nil)
        return panel
    }

    private static func panelSize(for content: PinContent) -> NSSize {
        if let image = content.image {
            return NSSize(width: max(image.width, 1), height: max(image.height, 1))
        }
        return NSSize(width: 240, height: 80)
    }
}

@MainActor
final class ScreenPin: NSObject, NSWindowDelegate {
    private(set) lazy var inspector = PinInspector(pin: self)
    fileprivate var restoreEditor = false
    fileprivate(set) var editor: PinEditorWindow?
    fileprivate var restoreDetail = false
    fileprivate var detail: NSPanel?

    func windowWillClose(_ notification: Notification) { inspector.cancel() }

    let content: PinContent
    let lifetime: PinLifetime
    private(set) var job: TranslationJob
    let panel: NSPanel
    var margin: CGFloat { content.image == nil ? 0 : PinGlass.margin }
    var contentFrame: CGRect { panel.frame.insetBy(dx: margin, dy: margin) }

    fileprivate init(content: PinContent, panel: NSPanel) {
        self.content = content
        let lifetime = PinLifetime()
        self.lifetime = lifetime
        self.job = TranslationJob.start(lifetime: lifetime)
        self.panel = panel
        super.init()
    }

    /// 换一次新尝试，不取消换下去的那一次。调用方要丢掉旧结果时先 `cancel()`。
    @discardableResult
    func nextAttempt() -> TranslationJob {
        let next = job.nextAttempt()
        job = next
        return next
    }
}

private final class PinSurface: NSView {
    var onClose: (() -> Void)?
    lazy var closeButton: NSButton = {
        let button = NSButton(title: "", target: self, action: #selector(closePin))
        button.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭贴图")
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 10, weight: .semibold)
        button.controlSize = .small
        button.bezelStyle = .circular
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            button.bezelStyle = .glass
            button.borderShape = .circle
        }
        #endif
        button.toolTip = "关闭贴图，可从「贴图管理」恢复"
        button.setAccessibilityLabel("关闭贴图")
        button.isHidden = true
        return button
    }()

    @objc private func closePin() { onClose?() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        closeButton.isHidden = window?.ignoresMouseEvents != false
        if !closeButton.isHidden { prepareTextSelection() }
    }

    override func mouseExited(with event: NSEvent) { closeButton.isHidden = true }
    override func viewDidHide() { super.viewDidHide(); closeButton.isHidden = true }

    private var glass: PinGlass?

    private var sourceImage: CGImage?
    private var liveText: ImageAnalysisOverlayView?
    private var analysisTask: Task<Void, Never>?
    private var dragOrigin: (pointer: CGPoint, window: CGPoint)?

    var selectedText: String? {
        guard let liveText, liveText.hasActiveTextSelection, !liveText.selectedText.isEmpty else { return nil }
        return liveText.selectedText
    }

    func installGlass(_ image: CGImage, size: CGSize) {
        let overlay = PinGlass(image: NSImage(cgImage: image, size: size), frame: bounds)
        glass = overlay
        sourceImage = image
        addSubview(overlay)
    }

    private func prepareTextSelection() {
        guard analysisTask == nil, liveText == nil, let sourceImage, ImageAnalyzer.isSupported else { return }
        analysisTask = Task { [weak self] in
            guard let analysis = try? await ImageAnalyzer().analyze(sourceImage, orientation: .up,
                    configuration: .init([.text])), !Task.isCancelled, analysis.hasResults(for: .text),
                  let self, let glass = self.glass else { return }
            let overlay = ImageAnalysisOverlayView(frame: glass.picture.frame)
            overlay.autoresizingMask = [.width, .height]
            overlay.preferredInteractionTypes = .textSelection
            overlay.isSupplementaryInterfaceHidden = true
            self.addSubview(overlay, positioned: .below, relativeTo: self.closeButton)
            overlay.trackingImageView = glass.picture
            overlay.analysis = analysis
            self.liveText = overlay
        }
    }

    func stopInteraction() {
        dragOrigin = nil
        analysisTask?.cancel()
        analysisTask = nil
        liveText?.analysis = nil
        liveText?.removeFromSuperview()
        liveText = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: nil)
        if let window {
            NotificationCenter.default.addObserver(self, selector: #selector(repositionClose),
                name: NSWindow.didMoveNotification, object: window)
        }
    }

    @objc private func repositionClose() { needsLayout = true }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        let size = min(side, max(14, min(24, floor(side * 0.5))))
        let inset = max(0, min(3, floor((side-size)/2)))
        var origin = CGPoint(x: inset, y: bounds.maxY-size-inset)
        if let window, let screen = window.screen {
            // A capture can start against the screen edge, leaving the outer margin offscreen.
            let visible = window.frame.intersection(screen.visibleFrame)
            if visible.width >= size, visible.height >= size {
                origin.x += min(PinGlass.margin, visible.minX - window.frame.minX)
                origin.y -= min(PinGlass.margin, window.frame.maxY - visible.maxY)
            }
        }
        closeButton.frame = NSRect(origin: origin, size: CGSize(width: size, height: size))
    }

    // Keep the background material out of dragging, double-click and context menu handling.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === closeButton || hit.isDescendant(of: closeButton) { return closeButton }
        if dragOrigin == nil, let liveText, NSApp.currentEvent?.type != .rightMouseDown,
           NSApp.currentEvent?.modifierFlags.contains(.control) != true {
            // VisionKit tests against the top-left of the image. AppKit hitTest receives
            // a point in the superview's coordinate system, normally bottom-left.
            var local = liveText.convert(point, from: superview)
            if !liveText.isFlipped { local.y = liveText.bounds.height - local.y }
            if liveText.bounds.contains(local), liveText.hasText(at: local) {
                return hit.isDescendant(of: liveText) ? hit : liveText
            }
        }
        return self
    }

    var text: String?
    private var offset: CGFloat = 0
    private var maxOffset: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        offset = min(maxOffset, max(0, offset - event.scrollingDeltaY))
        needsDisplay = true
    }

    var copyImage: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let window, glass != nil else { super.mouseDown(with: event); return }
        window.makeKey()
        dragOrigin = nil
        liveText?.resetSelection()
        if event.clickCount == 2 { copyImage?(); return }
        dragOrigin = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOrigin, let window else { super.mouseDragged(with: event); return }
        // Use screen coordinates: the window itself moves between successive events.
        let point = window.convertPoint(toScreen: event.locationInWindow)
        window.setFrameOrigin(CGPoint(x: dragOrigin.window.x + point.x - dragOrigin.pointer.x,
                                      y: dragOrigin.window.y + point.y - dragOrigin.pointer.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard glass != nil else { super.mouseUp(with: event); return }
        dragOrigin = nil
    }

    override var mouseDownCanMoveWindow: Bool { glass == nil }

    override func draw(_ dirtyRect: NSRect) {
        if glass != nil { return }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let shown = text ?? ""
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor
        ]
        let body = NSAttributedString(string: shown, attributes: attributes)
        let area = CGRect(x: 23, y: 10, width: max(1, bounds.width-33), height: max(1, bounds.height-20))
        let height = ceil(body.boundingRect(with: NSSize(width: area.width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        maxOffset = max(0, height - area.height)
        offset = min(offset, maxOffset)
        NSBezierPath(rect: area).addClip()
        body.draw(in: NSRect(x: area.minX, y: area.maxY - height + offset, width: area.width, height: height))
    }
}

private extension CGRect {
    func overlap(_ other: CGRect) -> CGFloat {
        let rect = intersection(other)
        return rect.isNull ? 0 : rect.width * rect.height
    }
}
