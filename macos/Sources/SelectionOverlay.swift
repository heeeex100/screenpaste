import AppKit
import UniformTypeIdentifiers

/// 直接钉住在松手时提交。其他入口允许在同一张冻结画面上重新选择输出。
final class SelectionOverlay: NSPanel {
    private let selectionView = SelectionView(frame: .zero)
    private var completion: ((CaptureCommit?, NSRect) -> Void)?
    private let defaultAction: OutputKind
    private let snapshot: CGImage
    private var actions: [NSButton] = []
    private var saving = false

    init(screen: NSScreen, snapshot: CGImage, action: OutputKind, usesCloudOCR: Bool = false,
         completion: @escaping (CaptureCommit?, NSRect) -> Void) {
        self.snapshot = snapshot
        self.defaultAction = action
        self.completion = completion
        super.init(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        selectionView.frozen = NSImage(cgImage: snapshot, size: screen.frame.size)
        contentView = selectionView
        if action == .pinImage {
            selectionView.released = { [weak self] in self?.commit(.pinImage) }
        } else {
            let bar = NSStackView()
            bar.spacing = 6
            bar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
            bar.wantsLayer = true
            bar.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            bar.layer?.cornerRadius = 12
            for (kind, title) in [(OutputKind.pinImage, "钉住"), (.copyImage, "复制"), (.savePNG, "保存"),
                                  (.recognizeOnly, usesCloudOCR ? "上传识别并复制" : "识别并复制"),
                                  (.translate, usesCloudOCR ? "上传识别并翻译" : "翻译")] {
                let button = NSButton(title: title + (kind == action ? " ↩" : ""), target: self, action: #selector(choose(_:)))
                button.tag = kind.rawValue
                button.isEnabled = false
                actions.append(button)
                bar.addArrangedSubview(button)
            }
            bar.addArrangedSubview(NSButton(title: "取消 Esc", target: self, action: #selector(cancelSelection)))
            selectionView.addSubview(bar)
            selectionView.changed = { [weak self] in
                guard let self else { return }
                let rect = self.selectionView.selection
                self.actions.forEach { $0.isEnabled = rect != nil }
                bar.isHidden = rect == nil
                if let rect { bar.frame = PinPlacement.beside(rect, size: bar.fittingSize, in: self.selectionView.bounds) }
            }
            bar.isHidden = true
        }
    }

    func present() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(selectionView)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    @objc private func choose(_ sender: NSButton) {
        if let kind = OutputKind(rawValue: sender.tag) { commit(kind) }
    }

    @objc private func cancelSelection() { cancelOperation(nil) }

    private func commit(_ kind: OutputKind) {
        guard !saving, completion != nil, let rect = selectionView.selection else { return }
        guard let crop = ScreenCapture.crop(displayImage: snapshot, selection: rect, screenSize: selectionView.bounds.size),
              let result = try? CaptureCommit(image: crop, kind: kind) else {
            NSSound.beep()
            return
        }
        if kind == .savePNG {
            saving = true
            orderOut(nil)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.png]
            panel.nameFieldStringValue = "Capin.png"
            defer { saving = false }
            guard panel.runModal() == .OK, let url = panel.url else { present(); return }
            do {
                guard let png = NSBitmapImageRep(cgImage: result.image).representation(using: .png, properties: [:])
                else { throw TranslationError.message("无法生成 PNG 图片。") }
                try png.write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).runModal()
                present()
                return
            }
        } else if kind == .copyImage {
            guard PinContent.writeImage(result.image, to: .general) else { NSSound.beep(); return }
        }
        finish(result, frame: convertToScreen(rect))
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { commit(defaultAction) }
        else if event.keyCode == 53 { cancelOperation(nil) }
        else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) {
        if !saving { finish(nil, frame: .zero) }
    }

    private func finish(_ result: CaptureCommit?, frame: NSRect) {
        let callback = completion
        completion = nil
        orderOut(nil)
        callback?(result, frame)
    }
}

private final class SelectionView: NSView {
    private var start: NSPoint?
    private var current: NSPoint?
    private var dragging = false
    var frozen: NSImage?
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
        start = nil; current = nil; dragging = false
        needsDisplay = true
        changed?()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        start = convert(event.locationInWindow, from: nil)
        current = start
        dragging = true
        changed?()
        needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        dragging = false
        changed?()
        needsDisplay = true
        if selection != nil { released?() }
    }
    override func rightMouseDown(with event: NSEvent) { reset() }
    override func keyDown(with event: NSEvent) { window?.keyDown(with: event) }

    override func draw(_ dirtyRect: NSRect) {
        frozen?.draw(in: bounds)
        let outside = NSBezierPath(rect: bounds)
        outside.windingRule = .evenOdd
        if let start, let current {
            outside.append(NSBezierPath(rect: NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                                      width: abs(current.x - start.x), height: abs(current.y - start.y))))
        }
        NSColor.black.withAlphaComponent(0.36).setFill()
        outside.fill()
        guard let start, let current else { return }
        let rect = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                          width: abs(current.x - start.x), height: abs(current.y - start.y))
        NSColor.systemCyan.setStroke()
        let path = NSBezierPath(rect: rect); path.lineWidth = 2; path.stroke()
    }
}
