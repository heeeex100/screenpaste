import AppKit

/// When another app owns the pointer, show the current tool next to the
/// system arrow. This view is never part of the document or the hit target.
final class PinToolBadge: NSImageView {
    private(set) var tool: PinTool?
    private var color: NSColor?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 23, height: 23))
        isHidden = true
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.88).cgColor
        layer?.cornerRadius = 11.5
        layer?.borderColor = NSColor.white.withAlphaComponent(0.8).cgColor
        layer?.borderWidth = 1
        contentTintColor = .white
        imageScaling = .scaleNone
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ model: PinEditor, at point: CGPoint, in area: CGRect) {
        // The canvas is flipped. Keep the hot spot clear, even near an edge.
        let side = bounds.width
        let right = point.x + 14
        let x = right + side <= area.maxX ? right : point.x - 14 - side
        let y = max(area.minY, min(point.y - side, area.maxY - side))
        let box = CGRect(x: x, y: y, width: side, height: side)
        guard area.contains(box) else { isHidden = true; return }

        let ink = model.tool.hasStylePalette ? PinEditor.colors[model.color].1 : nil
        if tool != model.tool || color != ink {
            tool = model.tool
            color = ink
            image = NSImage(systemSymbolName: model.tool.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 12, weight: .semibold))
            layer?.borderWidth = ink == nil ? 1 : 2
            layer?.borderColor = (ink ?? NSColor.white.withAlphaComponent(0.8)).cgColor
        }
        setFrameOrigin(box.origin)
        isHidden = false
    }
}
