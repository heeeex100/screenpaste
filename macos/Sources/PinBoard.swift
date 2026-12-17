import AppKit

/// 贴图板只保存每张贴图自己的像素或文字，以及那张贴图的任务。
/// 不调用 `TranslationStore`。新建时窗口保持隐藏，`reveal` 之后才显示。
@MainActor
final class PinBoard: NSObject {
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
        installCloseMenu(on: panel, pin: pin)
        pins.append(pin)
        return pin
    }

    private func installCloseMenu(on panel: NSPanel, pin: ScreenPin) {
        let item = NSMenuItem(title: "关闭贴图", action: #selector(closePinned(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = pin
        let menu = NSMenu()
        menu.addItem(item)
        panel.contentView?.menu = menu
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
final class ScreenPin: NSObject {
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
        NSAttributedString(string: shown, attributes: attributes).draw(in: bounds.insetBy(dx: 8, dy: 8))
    }
}
