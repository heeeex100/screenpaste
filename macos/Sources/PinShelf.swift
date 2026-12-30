import SwiftUI

enum PinEdge: CaseIterable {
    case left, right, top, bottom

    private var vertical: Bool { self == .left || self == .right }

    static func near(_ point: CGPoint, in area: CGRect) -> PinEdge? {
        if point.x <= area.minX + 12 { return .left }
        if point.x >= area.maxX - 12 { return .right }
        if point.y >= area.maxY - 12 { return .top }
        if point.y <= area.minY + 12 { return .bottom }
        return nil
    }

    func slot(near point: CGPoint, in area: CGRect, occupied: [CGRect]) -> CGRect? {
        let length: CGFloat = 66, depth: CGFloat = 28
        let available = vertical ? area.height : area.width
        let count = Int(available / (length + 6))
        guard count > 0 else { return nil }
        let start = (vertical ? area.midY : area.midX) - CGFloat(count) * (length + 6) / 2 + 3
        let target = vertical ? point.y : point.x
        let positions = (0..<count).map { start + CGFloat($0) * (length + 6) }
        for position in positions.sorted(by: { abs($0 + length / 2 - target) < abs($1 + length / 2 - target) }) {
            let rect = vertical
                ? CGRect(x: self == .left ? area.minX : area.maxX - depth, y: position, width: depth, height: length)
                : CGRect(x: position, y: self == .bottom ? area.minY : area.maxY - depth, width: length, height: depth)
            if !occupied.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(rect) }) { return rect }
        }
        return nil
    }

    func origin(for size: CGSize, by tab: CGRect, in area: CGRect) -> CGPoint {
        var x = tab.midX - size.width / 2, y = tab.midY - size.height / 2
        switch self {
        case .left: x = tab.maxX + 3
        case .right: x = tab.minX - size.width - 3
        case .top: y = tab.minY - size.height - 3
        case .bottom: y = tab.maxY + 3
        }
        return CGPoint(x: max(area.minX, min(x, area.maxX - size.width)),
                       y: max(area.minY, min(y, area.maxY - size.height)))
    }
}

/// The small handle is a separate nonactivating panel. Never resize a live
/// translation, rebuild its session or put a copy of its pixels in the handle.
@MainActor
final class PinShelf {
    private weak var panel: PinPanel?
    let tab: NSPanel
    private var waitForExit = false
    private var pending: Task<Void, Never>?
    private var dragging: (point: CGPoint, origin: CGPoint)?

    init(panel: PinPanel, slot: CGRect, edge: PinEdge, area: CGRect, symbol: String, title: String) {
        self.panel = panel
        tab = NSPanel(contentRect: slot, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        tab.isReleasedWhenClosed = false
        tab.level = .floating
        tab.collectionBehavior = panel.collectionBehavior
        tab.hidesOnDeactivate = false
        tab.isOpaque = false
        tab.backgroundColor = .clear
        tab.animationBehavior = .none
        tab.contentView = ShelfHandle(shelf: self, size: slot.size, symbol: symbol, title: title)
        panel.hidePinControls?()
        panel.orderOut(nil)
        panel.setFrameOrigin(edge.origin(for: panel.frame.size, by: slot, in: area))
        waitForExit = slot.contains(NSEvent.mouseLocation)
        tab.orderFrontRegardless()
    }

    func hover(_ inside: Bool) {
        // Releasing the drag directly over the new handle isn't a hover.
        if !inside { waitForExit = false }
        guard !waitForExit else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(inside ? 160 : 240)) } catch { return }
            guard let self, let panel = self.panel, self.tab.isVisible, self.dragging == nil else { return }
            let point = NSEvent.mouseLocation
            if self.tab.frame.contains(point) { self.preview() }
            else if !panel.frame.contains(point) { panel.hidePinControls?(); panel.orderOut(nil) }
        }
    }

    func preview(animated: Bool = true) {
        guard let panel, !panel.isVisible, tab.isVisible else { return }
        let origin = panel.frame.origin
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animate {
            let dx = tab.frame.midX - panel.frame.midX, dy = tab.frame.midY - panel.frame.midY
            let scale = 18 / max(1, hypot(dx, dy))
            panel.setFrameOrigin(CGPoint(x: origin.x + dx * scale, y: origin.y + dy * scale))
        }
        panel.orderFrontRegardless()
        tab.orderFrontRegardless()
        if animate {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().setFrameOrigin(origin)
            }
        }
    }

    func hide() {
        pending?.cancel()
        dragging = nil
        tab.orderOut(nil)
        panel?.orderOut(nil)
    }

    func detach(show: Bool) {
        pending?.cancel()
        tab.close()
        guard let panel else { return }
        panel.snap.clear()
        panel.shelf = nil
        if show {
            panel.orderFrontRegardless()
            panel.restorePinControls?()
        }
    }

    func begin(at point: CGPoint) {
        pending?.cancel()
        preview(animated: false)
        if let panel { dragging = (point, panel.frame.origin) }
    }

    func drag(to point: CGPoint, flags: NSEvent.ModifierFlags = []) {
        guard let panel, let dragging else { return }
        var origin = CGPoint(x: dragging.origin.x + point.x - dragging.point.x,
                             y: dragging.origin.y + point.y - dragging.point.y)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            origin.x = max(area.minX, min(origin.x, area.maxX - panel.frame.width))
            origin.y = max(area.minY, min(origin.y, area.maxY - panel.frame.height))
        }
        panel.snap.move(panel, origin: origin, point: point, flags: flags)
    }
}

private final class ShelfHandle: NSView {
    weak var shelf: PinShelf?

    init(shelf: PinShelf, size: CGSize, symbol: String, title: String) {
        self.shelf = shelf
        super.init(frame: CGRect(origin: .zero, size: size))
        addSubview(PinGlass.material(in: bounds))
        let icon = NSImageView(frame: bounds.insetBy(dx: 5, dy: 5))
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.contentTintColor = .labelColor
        addSubview(icon)
        toolTip = title + " · 悬停预览，点击或拖出固定"
        setAccessibilityRole(.button)
        setAccessibilityLabel(toolTip)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { shelf?.detach(show: true); return true }
    override func mouseEntered(with event: NSEvent) { shelf?.hover(true) }
    override func mouseExited(with event: NSEvent) { shelf?.hover(false) }
    override func mouseDown(with event: NSEvent) {
        if let window { shelf?.begin(at: window.convertPoint(toScreen: event.locationInWindow)) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let window { shelf?.drag(to: window.convertPoint(toScreen: event.locationInWindow), flags: event.modifierFlags) }
    }
    override func mouseUp(with event: NSEvent) { shelf?.detach(show: true) }
}
