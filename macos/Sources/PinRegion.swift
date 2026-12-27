import SwiftUI

/// Selection is in bottom-left panel points. Only the cropped image crosses
/// the boundary into the translator, including retries and history.
final class PinRegion: NSView {
    private let image: CGImage
    private let finish: (CGImage?, Bool) -> Void
    private var anchor: CGPoint?
    private(set) var selection = CGRect.zero
    private let actions = NSPopover()

    init(frame: CGRect, image: CGImage, finish: @escaping (CGImage?, Bool) -> Void) {
        self.image = image
        self.finish = finish
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        actions.behavior = .applicationDefined
        actions.animates = false
    }

    required init?(coder: NSCoder) { nil }

    static func crop(_ rect: CGRect, in size: CGSize, image: CGImage) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let sx = CGFloat(image.width) / size.width, sy = CGFloat(image.height) / size.height
        let area = rect.intersection(CGRect(origin: .zero, size: size))
        guard area.width >= 2, area.height >= 2 else { return nil }
        let pixels = CGRect(x: area.minX * sx, y: (size.height - area.maxY) * sy,
                            width: area.width * sx, height: area.height * sy).integral
        return image.cropping(to: pixels)
    }

    override func draw(_ dirtyRect: NSRect) {
        let shade = NSBezierPath(rect: bounds)
        shade.windingRule = .evenOdd
        shade.append(NSBezierPath(rect: selection))
        NSColor.black.withAlphaComponent(0.43).setFill()
        shade.fill()
        if selection.isEmpty {
            let hint = "拖动框选翻译区域 · Esc 取消" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white
            ]
            let size = hint.size(withAttributes: attributes)
            if bounds.width > size.width + 16 && bounds.height > 32 {
                hint.draw(at: CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                          withAttributes: attributes)
            }
        } else {
            NSColor.white.setStroke()
            NSBezierPath(rect: selection).stroke()
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        actions.close()
        anchor = convert(event.locationInWindow, from: nil)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: anchor.x, y: anchor.y, width: point.x - anchor.x, height: point.y - anchor.y)
            .standardized.intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard anchor != nil else { return }
        mouseDragged(with: event)
        anchor = nil
        guard selection.width >= 2, selection.height >= 2 else { cancel(); return }
        let bar = HStack(spacing: 8) {
            Button("翻译", systemImage: "translate") { [weak self] in self?.commit(translate: true) }
                .capinButton(prominent: true).help("仅翻译选区  ↩")
            Button("复制", systemImage: "doc.on.doc") { [weak self] in self?.commit(translate: false) }
                .capinButton().help("复制选区图片  ⌘C")
            Button { [weak self] in self?.cancel() } label: { Image(systemName: "xmark") }
                .buttonStyle(.borderless).help("取消  Esc")
        }.fixedSize().padding(8)
        let controller = NSHostingController(rootView: bar)
        actions.contentViewController = controller
        actions.contentSize = controller.view.fittingSize
        actions.show(relativeTo: selection, of: self, preferredEdge: .minY)
        window?.makeKey()
    }

    func dismiss() {
        actions.close()
        removeFromSuperview()
    }

    func cancel() { finish(nil, false) }

    func commit(translate: Bool) {
        guard anchor == nil, let crop = Self.crop(selection, in: bounds.size, image: image) else { return }
        finish(crop, translate)
    }
}
