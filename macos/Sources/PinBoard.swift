import AppKit
import SwiftUI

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
final class PinBoard: NSObject {
    var services: (() -> PinServices)?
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
        pin.panel.setFrame(frame, display: true)
        pin.panel.orderFrontRegardless()
    }

    /// 截下一张图之前先藏起已经显示的贴图，避免把它们拍进去。
    func suspendVisiblePins() -> [ScreenPin] {
        let visible = pins.filter { $0.panel.isVisible }
        visible.forEach { $0.panel.orderOut(nil) }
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
        pins.remove(at: index)
        pin.inspector.cancel()
        pin.detail?.close()
        pin.detail = nil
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
        let panel = Self.makePanel(for: content)
        let pin = ScreenPin(content: content, panel: panel)
        installMenu(on: panel, pin: pin)
        pins.append(pin)
        return pin
    }

    private func installMenu(on panel: NSPanel, pin: ScreenPin) {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = pin
        }
        add(pin.content.image == nil ? "复制文字" : "复制图片", #selector(copyPinned(_:)))
        add(pin.content.image == nil ? "打开翻译…" : "本地识别与翻译…", #selector(inspectPinned(_:)))
        menu.addItem(.separator())
        add("关闭贴图", #selector(closePinned(_:)))
        panel.contentView?.menu = menu
    }

    @objc private func copyPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        if !pin.content.copy(to: .general) { NSSound.beep() }
    }

    @objc private func inspectPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, let services else { return }
        let model = pin.inspector
        if pin.detail == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 370),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.minSize = NSSize(width: 340, height: 330)
            window.title = "Capin · 贴图翻译"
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

    private static func makePanel(for content: PinContent) -> NSPanel {
        let size = panelSize(for: content)
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "贴图"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = PinSurface(frame: NSRect(origin: .zero, size: size))
        surface.autoresizingMask = [.width, .height]
        if let image = content.image {
            surface.image = NSImage(cgImage: image, size: size)
        } else {
            surface.text = content.text
        }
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
    fileprivate var detail: NSPanel?

    func windowWillClose(_ notification: Notification) { inspector.cancel() }

    let content: PinContent
    let lifetime: PinLifetime
    private(set) var job: TranslationJob
    let panel: NSPanel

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
    var image: NSImage?
    var text: String?
    private var offset: CGFloat = 0
    private var maxOffset: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        offset = min(maxOffset, max(0, offset - event.scrollingDeltaY))
        needsDisplay = true
    }

    override var mouseDownCanMoveWindow: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if let image {
            image.draw(in: bounds)
            return
        }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let shown = text ?? ""
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor
        ]
        let body = NSAttributedString(string: shown, attributes: attributes)
        let area = bounds.insetBy(dx: 10, dy: 10)
        let height = ceil(body.boundingRect(with: NSSize(width: area.width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        maxOffset = max(0, height - area.height)
        offset = min(offset, maxOffset)
        NSBezierPath(rect: area).addClip()
        body.draw(in: NSRect(x: area.minX, y: area.maxY - height + offset, width: area.width, height: height))
    }
}
