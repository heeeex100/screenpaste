import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

/// 默认松手钉住。按住 Shift 松手时复用选区工具条进行精调。
final class SelectionOverlay: NSPanel {
    private let selectionView = SelectionView(frame: .zero)
    private var completion: ((CaptureCommit?, NSRect) -> Void)?
    private let defaultAction: OutputKind
    private let snapshot: CGImage
    private var actions: [NSButton] = []
    private var saving = false
    private let pasteboard: NSPasteboard

    init(screen: NSScreen, snapshot: CGImage, action: OutputKind, smart: SmartCapture? = nil, previous: CGRect? = nil,
         allowTranslation: Bool = false,
         confirmImageUpload: Bool = true,
         pasteboard: NSPasteboard = .general,
         completion: @escaping (CaptureCommit?, NSRect) -> Void) {
        self.pasteboard = pasteboard
        self.snapshot = snapshot
        self.defaultAction = action
        self.completion = completion
        // 在当前桌面接收框选和键盘事件，避免激活 Capin 后切回工作台所在的空间。
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        animationBehavior = .none
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        selectionView.snapshot = snapshot
        contentView = selectionView
        selectionView.pinCapture = action == .pinImage
        if action == .pinImage, let smart {
            selectionView.smart = smart
            selectionView.regions = FrozenRegions(snapshot)
            selectionView.previous = previous
            acceptsMouseMovedEvents = true
        }
        selectionView.hint = switch action {
        case .pinImage: allowTranslation ? "松手钉住，右键贴图可翻译" : "松手钉住，右键贴图可取字"
        case .scroll: "框选滚动正文，避开固定标题与滚动条，松手开始"
        case .translate: confirmImageUpload ? "拖动框选，松手后确认发送" : "松手后直接发送选区图片并翻译"
        case .recognizeOnly: "拖动框选，回车识别并复制"
        default: "拖动框选，回车复制图片"
        }
        if action == .pinImage || action == .translate || action == .scroll {
            selectionView.released = { [weak self] in self?.commit(action) }
        } else {
            selectionView.doubleClicked = { [weak self] in self?.commit(action) }
            installActions(action: action, allowTranslation: allowTranslation, confirmImageUpload: confirmImageUpload)
        }
        if action == .pinImage {
            // Ordinary drag-to-pin does not create or lay out a toolbar.
            selectionView.prepareAdjustment = { [weak self] in
                self?.installActions(action: .pinImage, allowTranslation: false, confirmImageUpload: true)
            }
        }
    }

    private func installActions(action: OutputKind, allowTranslation: Bool, confirmImageUpload: Bool) {
        let bar = NSStackView()
        bar.spacing = 5
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        bar.layer?.cornerRadius = 11
        bar.layer?.shadowColor = NSColor.black.cgColor
        bar.layer?.shadowOpacity = 0.24
        bar.layer?.shadowRadius = 7
        bar.layer?.shadowOffset = CGSize(width: 0, height: -2)
        // 长截图在主操作左侧，给右侧的识别和翻译按钮留出空间。
        for (kind, title) in [(OutputKind.pinImage, "钉住"), (.scroll, "长截图"), (.copyImage, "复制"),
                              (.savePNG, "保存"), (.recognizeOnly, "识别并复制"),
                              (.translate, confirmImageUpload ? "确认翻译" : "直接翻译")] {
            if action == .pinImage && ![.pinImage, .copyImage, .savePNG].contains(kind) { continue }
            if kind == .translate && !allowTranslation { continue }
            let button = NSButton(title: title + (kind == action ? " ↩" : ""), target: self, action: #selector(choose(_:)))
            let symbol: String = switch kind {
            case .scroll: "arrow.up.and.down"
            case .pinImage: "pin"
            case .copyImage: "doc.on.doc"
            case .savePNG: "square.and.arrow.down"
            case .recognizeOnly: "text.viewfinder"
            case .translate: "character.bubble"
            }
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            button.controlSize = .large
            if kind == action { button.bezelColor = .controlAccentColor }
            button.tag = kind.rawValue
            button.isEnabled = false
            actions.append(button)
            bar.addArrangedSubview(button)
        }
        let cancel = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "取消")!,
                              target: self, action: #selector(cancelSelection))
        cancel.isBordered = false
        cancel.toolTip = "取消截图  Esc"
        bar.addArrangedSubview(cancel)
        let compact = selectionView.bounds.width < (action == .pinImage ? 342 : 722)
        for button in actions {
            button.imagePosition = compact ? .imageOnly : .imageLeading
            button.toolTip = button.title
        }
        let size = bar.fittingSize
        bar.setFrameSize(size)
        selectionView.addSubview(bar)
        selectionView.changed = { [weak self] in
            guard let self else { return }
            let rect = self.selectionView.adjustment == nil ? self.selectionView.selection : nil
            self.actions.forEach { $0.isEnabled = rect != nil }
            bar.isHidden = rect == nil
            if let rect {
                let bounds = self.selectionView.bounds.insetBy(dx: 6, dy: 6)
                if action == .pinImage {
                    // Keep all handles accessible, even for a full-height crop.
                    let x = min(bounds.maxX - size.width, max(bounds.minX, rect.maxX - size.width))
                    let below = rect.minY - size.height - 12
                    let above = rect.maxY + 12
                    let y = below >= bounds.minY ? below : (above + size.height <= bounds.maxY
                        ? above : rect.minY + 14)
                    bar.setFrameOrigin(CGPoint(x: x, y: y))
                    self.selectionView.actionFrame = bar.frame
                    return
                }
                // 让工具条靠近松手位置，即使选区很宽也不必把鼠标移回起点。
                bar.layoutSubtreeIfNeeded()
                let primary = self.actions.first { $0.tag == action.rawValue }
                let offset = primary.map { bar.convert($0.bounds, from: $0).midX } ?? size.width / 2
                var anchor = rect
                anchor.origin.x = self.selectionView.releasePoint.x - offset
                var frame = PinPlacement.beside(anchor, size: size, in: bounds)
                if self.selectionView.releasePoint.y > rect.midY, rect.maxY + 8 + size.height <= bounds.maxY {
                    frame.origin.y = rect.maxY + 8
                }
                bar.frame = frame
                self.selectionView.actionFrame = bar.frame
            }
        }
        bar.isHidden = true
    }

    func present() {
        guard !saving, completion != nil else { return }
        orderFrontRegardless()
        makeKey()
        makeFirstResponder(selectionView)
        selectionView.hover(at: mouseLocationOutsideOfEventStream)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    @objc private func choose(_ sender: NSButton) {
        if let kind = OutputKind(rawValue: sender.tag) { commit(kind) }
    }

    @objc private func cancelSelection() { cancelOperation(nil) }

    private func commit(_ requested: OutputKind) {
        guard !saving, completion != nil, let rect = selectionView.selection else { return }
        let kind: OutputKind = requested == .pinImage && selectionView.quickScroll ? .scroll : requested
        guard let crop = ScreenCapture.crop(displayImage: snapshot, selection: rect, screenSize: selectionView.bounds.size),
              let result = try? CaptureCommit(image: crop, kind: kind) else {
            NSSound.beep()
            return
        }
        if kind == .savePNG {
            saving = true
            orderOut(nil)
            let saved = ImageExport.save(result.image)
            saving = false
            guard saved else { present(); return }
        } else if kind == .copyImage {
            guard PinContent.writeImage(result.image, to: pasteboard) else { NSSound.beep(); return }
        }
        finish(result, frame: convertToScreen(rect))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleShortcut(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.control, .option, .command, .shift]) == .command else { return false }
        switch event.keyCode {
        case 8: commit(.copyImage)
        case 1: commit(.savePNG)
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if handleShortcut(event) { return }
        if selectionView.shortcut(event) { return }
        if event.keyCode == 36 || event.keyCode == 76 { commit(defaultAction) }
        else if event.keyCode == 53 { cancelOperation(nil) }
        else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if !saving { finish(nil, frame: .zero) }
    }

    private func finish(_ result: CaptureCommit?, frame: NSRect) {
        selectionView.stopHover()
        let callback = completion
        completion = nil
        orderOut(nil)
        callback?(result, frame)
    }
}

private final class SelectionView: NSView {
    var pinCapture = false
    var snapshot: CGImage?
    var prepareAdjustment: (() -> Void)?
    private var canAdjust: Bool { pinCapture && !quickScroll }
    private(set) var quickScroll = false
    var smart: SmartCapture?
    var regions: FrozenRegions?
    var previous: CGRect?
    private var candidates: [CGRect] = []
    private var hoverTask: Task<Void, Never>?
    private var hoverPoint: CGPoint?
    private var hoverWindow: SmartCapture.Window?
    private var level = 0
    private var candidate: CGRect? {
        guard !candidates.isEmpty else { return nil }
        let count = candidates.count
        return candidates[((level % count) + count) % count]
    }
    private var clicked: CGRect?

    func stopHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hoverPoint = nil
        hoverWindow = nil
        level = 0
        candidates = []
    }

    func hover(at point: CGPoint) {
        guard let smart, !quickScroll, !dragging, start == nil else { return }
        let target = smart.front(at: point)
        let sameWindow = target == hoverWindow
        if sameWindow, let hoverPoint, abs(hoverPoint.x - point.x) <= 4, abs(hoverPoint.y - point.y) <= 4,
           candidates.allSatisfy({ $0.contains(point) }) { return }
        // Keep the current highlight while refining within the same target.
        let retained = sameWindow ? candidate : nil
        stopHover()
        needsDisplay = true
        guard let target else { return }
        let frame = smart.local(target.frame)
        guard frame.width > 8 && frame.height > 8 else { return }
        hoverPoint = point
        hoverWindow = target
        candidates = [frame]
        if let retained, retained != frame, retained.contains(point) { candidates.insert(retained, at: 0) }
        hoverTask = Task { [weak self, regions] in
            do { try await Task.sleep(for: .milliseconds(110)) } catch { return }
            var children = await smart.controls(at: point, in: target)
            guard !Task.isCancelled else { return }
            if children.isEmpty, let regions {
                children = await regions.regions(at: point, in: frame, screen: smart.screen.size)
            }
            guard let self, !Task.isCancelled else { return }
            self.candidates = children + [frame]
            self.needsDisplay = true
        }
    }

    override func mouseMoved(with event: NSEvent) { hover(at: clampedPoint(event)) }

    func shortcut(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if pinCapture, modifiers.isEmpty, [kVK_ANSI_S, kVK_F3].contains(Int(event.keyCode)) {
            // Reuse this frozen frame. A held key must not change a drag's destination.
            guard !event.isARepeat, !dragging, start == nil else { return true }
            stopHover()
            quickScroll.toggle()
            if !quickScroll, let window { hover(at: window.mouseLocationOutsideOfEventStream) }
            needsDisplay = true
            return true
        }
        guard canAdjust, !dragging, modifiers.subtracting(.shift).isEmpty else { return false }
        if event.keyCode == 48, !candidates.isEmpty {
            // A quick Tab must survive an in-flight control lookup.
            level += event.modifierFlags.contains(.shift) ? -1 : 1
            needsDisplay = true
            return true
        }
        if event.keyCode == kVK_ANSI_R, let previous, bounds.contains(previous) {
            guard !event.isARepeat, adjustment == nil else { return true }
            if modifiers.contains(.shift) {
                setSelection(previous)
            } else {
                select(selection ?? previous)
            }
            return true
        }
        guard let rect = selection, adjustment == nil else { return false }
        let step: CGFloat = modifiers.contains(.shift) ? 10 : 1
        switch Int(event.keyCode) {
        case kVK_LeftArrow: move(rect, dx: -step / pixelScale, dy: 0)
        case kVK_RightArrow: move(rect, dx: step / pixelScale, dy: 0)
        case kVK_UpArrow: move(rect, dx: 0, dy: step / pixelScale)
        case kVK_DownArrow: move(rect, dx: 0, dy: -step / pixelScale)
        default: return false
        }
        return true
    }

    private(set) var adjustment: (point: CGPoint, rect: CGRect, grip: SelectionGrip)?
    private var resizeFocus: CGPoint?
    private var pixelScale: CGFloat {
        guard let snapshot, bounds.width > 0 else { return 1 }
        return CGFloat(snapshot.width) / bounds.width
    }

    private func move(_ rect: CGRect, dx: CGFloat, dy: CGFloat) {
        setSelection(SelectionGrip.move.applying(to: rect, dx: dx, dy: dy, scale: pixelScale, bounds: bounds))
    }

    private func select(_ rect: CGRect) {
        setSelection(rect, preview: false)
        released?()
    }

    private func setSelection(_ rect: CGRect, preview: Bool = true) {
        if preview {
            prepareAdjustment?()
            prepareAdjustment = nil
        }
        stopHover()
        dragging = false
        start = rect.origin
        current = CGPoint(x: rect.maxX, y: rect.maxY)
        window?.invalidateCursorRects(for: self)
        changed?()
        needsDisplay = true
    }

    private var start: NSPoint?
    private var current: NSPoint?
    private var dragging = false
    private var pendingStart: CGPoint?
    var hint = ""

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        if canAdjust, let selection {
            addCursorRect(SelectionGrip.move.hitBox(in: selection), cursor: adjustment == nil ? .openHand : .closedHand)
            for grip in SelectionGrip.handles {
                addCursorRect(grip.hitBox(in: selection).intersection(bounds), cursor: grip.cursor)
            }
        }
    }

    private func badge(_ text: String, at position: CGPoint, centered: Bool = false) {
        let label = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = label.size()
        let left = centered ? bounds.midX - (size.width + 24) / 2 : position.x
        let x = max(6, min(bounds.width-size.width-30, left))
        let y = max(6, min(bounds.height-size.height-20, position.y))
        let box = CGRect(x: x, y: y, width: size.width+24, height: size.height+14)
        NSColor.black.withAlphaComponent(0.92).setFill()
        NSBezierPath(roundedRect: box, xRadius: 9, yRadius: 9).fill()
        label.draw(at: CGPoint(x: x+12, y: y+7))
    }
    var actionFrame: NSRect = .zero
    var releasePoint: CGPoint { current ?? .zero }
    var doubleClicked: (() -> Void)?
    var released: (() -> Void)?
    var changed: (() -> Void)?

    var selection: NSRect? {
        guard !dragging, let start, let current else { return nil }
        let rect = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                          width: abs(current.x - start.x), height: abs(current.y - start.y))
        return rect.width > 8 && rect.height > 8 ? rect : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func reset() {
        adjustment = nil
        resizeFocus = nil
        clicked = nil
        start = nil; current = nil; dragging = false; pendingStart = nil
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        changed?()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        clicked = candidate?.contains(point) == true ? candidate : nil
        stopHover()
        pendingStart = nil
        adjustment = nil
        resizeFocus = nil
        if let selection {
            if canAdjust, let grip = (SelectionGrip.handles + [.move]).first(where: { $0.hitBox(in: selection).contains(point) }) {
                if event.clickCount == 2 && grip == .move { released?(); return }
                adjustment = (point, selection, grip)
                changed?()
                window?.invalidateCursorRects(for: self)
                return
            } else if !canAdjust && selection.contains(point) {
                if event.clickCount == 2 { doubleClicked?() }
                else { pendingStart = point }
                return
            }
        }
        beginSelection(at: point)
    }

    private func beginSelection(at point: CGPoint) {
        start = point
        current = start
        dragging = true
        window?.invalidateCursorRects(for: self)
        changed?()
        needsDisplay = true
    }
    private func clampedPoint(_ event: NSEvent) -> CGPoint {
        let point = convert(event.locationInWindow, from: nil)
        return CGPoint(x: max(0, min(point.x, bounds.width)), y: max(0, min(point.y, bounds.height)))
    }

    override func mouseDragged(with event: NSEvent) {
        if let adjustment {
            let point = clampedPoint(event)
            let rect = adjustment.grip.applying(to: adjustment.rect, dx: point.x - adjustment.point.x,
                dy: point.y - adjustment.point.y, scale: pixelScale, bounds: bounds)
            if adjustment.grip != .move { resizeFocus = adjustment.grip.focus(in: rect, near: point) }
            setSelection(rect)
            return
        }
        if let point = pendingStart {
            pendingStart = nil
            beginSelection(at: point)
        }
        guard dragging else { return }
        current = clampedPoint(event)
        if let start, let current, abs(start.x - current.x) >= 3 || abs(start.y - current.y) >= 3 {
            clicked = nil
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if adjustment != nil {
            mouseDragged(with: event)
            adjustment = nil
            resizeFocus = nil
            changed?()
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
            return
        }
        pendingStart = nil
        guard dragging else { return }
        current = clampedPoint(event)
        let preview = canAdjust && event.modifierFlags.intersection([.shift, .control, .command, .option]) == .shift
        if let clicked, let start, let current, abs(start.x - current.x) < 3, abs(start.y - current.y) < 3 {
            self.clicked = nil
            if preview { setSelection(clicked) } else { select(clicked) }
            return
        }
        clicked = nil
        dragging = false
        if preview, let selection {
            setSelection(selection)
            return
        }
        changed?()
        needsDisplay = true
        if selection != nil { released?() }
        else if smart != nil || quickScroll { reset(); hover(at: clampedPoint(event)) }
    }
    override func rightMouseDown(with event: NSEvent) {
        reset()
        hover(at: clampedPoint(event))
    }
    override func keyDown(with event: NSEvent) { window?.keyDown(with: event) }

    private func drawLoupe(at point: CGPoint, in rect: CGRect, dimensions: String) -> Bool {
        guard let snapshot, let lens = CaptureLoupe(point: point, selection: rect, bounds: bounds,
            imageSize: CGSize(width: snapshot.width, height: snapshot.height)) else { return false }
        lens.draw(image: snapshot, caption: dimensions)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if let snapshot { NSGraphicsContext.current?.cgContext.draw(snapshot, in: bounds) }
        let outside = NSBezierPath(rect: bounds)
        outside.windingRule = .evenOdd
        if let candidate { outside.append(NSBezierPath(rect: candidate)) }
        if let start, let current {
            outside.append(NSBezierPath(rect: NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                                      width: abs(current.x - start.x), height: abs(current.y - start.y))))
        }
        NSColor.black.withAlphaComponent(0.36).setFill()
        outside.fill()
        guard let start, let current else {
            if let candidate {
                NSColor.controlAccentColor.setStroke()
                let path = NSBezierPath(rect: candidate.insetBy(dx: 1, dy: 1))
                path.lineWidth = 2
                path.stroke()
            }
            var help = candidate == nil ? hint : "单击钉住高亮区域 · 拖动自由框选"
            if candidates.count > 1, let candidate, let index = candidates.firstIndex(of: candidate) {
                help += " · Tab 切换范围  \(index + 1)/\(candidates.count)"
                if let snapshot, let pixels = ScreenshotGeometry.cropRect(selection: candidate, screenSize: bounds.size,
                               imageSize: CGSize(width: snapshot.width, height: snapshot.height)) {
                    help += " · \(Int(pixels.width)) × \(Int(pixels.height))"
                }
            }
            if quickScroll {
                help = "长截图 · 框选滚动正文，避开固定栏 · S 切回钉住"
            } else {
                if smart != nil && previous != nil { help += " · R 重截 · ⇧R 微调" }
                if pinCapture { help += " · ⇧ 松手调整 · S 长截图" }
            }
            // Leave the target visible when pointing at a toolbar near the top.
            let nearTop = hoverPoint.map { $0.y > bounds.maxY - 132 } ?? false
            badge(help + " · Esc 取消", at: CGPoint(x: bounds.midX, y: nearTop ? 52 : bounds.maxY - 88), centered: true)
            return
        }
        let rect = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                          width: abs(current.x - start.x), height: abs(current.y - start.y))
        let adjusting = canAdjust && !dragging
        (adjusting ? NSColor.controlAccentColor : NSColor.systemCyan).setStroke()
        let outline = NSBezierPath(rect: rect)
        outline.lineWidth = 2
        outline.stroke()
        if let snapshot, let pixels = ScreenshotGeometry.cropRect(selection: rect, screenSize: bounds.size,
                imageSize: CGSize(width: snapshot.width, height: snapshot.height)) {
            let dimensions = "\(Int(pixels.width)) × \(Int(pixels.height))"
            if adjusting {
                if adjustment == nil {
                    for grip in SelectionGrip.handles {
                        if min(rect.width, rect.height) < 24 && (grip.x == .middle || grip.y == .middle) { continue }
                        let center = grip.focus(in: rect, near: CGPoint(x: rect.midX, y: rect.midY))
                        let dot = NSBezierPath(ovalIn: CGRect(x: center.x - 4, y: center.y - 4, width: 8, height: 8))
                        NSColor.white.setFill()
                        dot.fill()
                        dot.lineWidth = 1.5
                        dot.stroke()
                    }
                }
                if let resizeFocus, drawLoupe(at: resizeFocus, in: rect, dimensions: dimensions) { return }
                let showBelow = rect.midY > bounds.midY && actionFrame.minY > 92
                let y = showBelow ? 52 : bounds.maxY - 88
                badge(dimensions + "  ·  拖动边角调整  ·  方向键微调  ·  右键重选  ·  Esc 取消",
                      at: CGPoint(x: bounds.midX, y: y), centered: true)
                return
            }
            if dragging, clicked == nil, drawLoupe(at: current, in: rect,
                dimensions: (quickScroll ? "长图 · " : "") + dimensions) { return }
            let title = (quickScroll ? "长截图 · " : "") + dimensions
                + (dragging ? "" : "    ·    右键重选")
            let y = rect.maxY + 42 < bounds.maxY ? rect.maxY + 6 : rect.maxY - 40
            if dragging || actionFrame.minY < rect.minY {
                badge(title, at: CGPoint(x: rect.minX, y: y))
            } else if rect.minY > 44 {
                badge(title, at: CGPoint(x: rect.minX, y: rect.minY - 38))
            }
        }
    }
}

@MainActor
enum ImageExport {
    static func write(_ image: CGImage, to url: URL) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw TranslationError.message("无法生成 PNG 图片。") }
        try png.write(to: url, options: .atomic)
    }

    @discardableResult
    static func save(_ image: CGImage) -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Capin.png"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        do {
            try write(image, to: url)
            return true
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
    }
}
