import SwiftUI

enum PinEdge: CaseIterable {
    case left, right, top, bottom

    var vertical: Bool { self == .left || self == .right }

    static func near(_ point: CGPoint, in area: CGRect) -> PinEdge? {
        if point.x <= area.minX + 12 { return .left }
        if point.x >= area.maxX - 12 { return .right }
        if point.y >= area.maxY - 12 { return .top }
        if point.y <= area.minY + 12 { return .bottom }
        return nil
    }

    func slot(near point: CGPoint, in area: CGRect, occupied: [CGRect]) -> CGRect? {
        slots(in: area, occupied: occupied).min { abs(axis($0) - axis(point)) < abs(axis($1) - axis(point)) }
    }

    func axis(_ point: CGPoint) -> CGFloat { vertical ? point.y : point.x }
    func axis(_ frame: CGRect) -> CGFloat { vertical ? frame.midY : frame.midX }

    func inward(_ delta: CGPoint) -> CGFloat {
        switch self {
        case .left: delta.x
        case .right: -delta.x
        case .top: -delta.y
        case .bottom: delta.y
        }
    }

    func slots(in area: CGRect, occupied: [CGRect]) -> [CGRect] {
        let length: CGFloat = 66, depth: CGFloat = 28
        let available = vertical ? area.height : area.width
        let count = Int(available / (length + 6))
        guard count > 0 else { return [] }
        let start = (vertical ? area.midY : area.midX) - CGFloat(count) * (length + 6) / 2 + 3
        return (0..<count).compactMap { index in
            let position = start + CGFloat(index) * (length + 6)
            let rect = vertical
                ? CGRect(x: self == .left ? area.minX : area.maxX - depth, y: position, width: depth, height: length)
                : CGRect(x: position, y: self == .bottom ? area.minY : area.maxY - depth, width: length, height: depth)
            if !occupied.contains(where: { $0.insetBy(dx: -2, dy: -2).intersects(rect) }) { return rect }
            return nil
        }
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
    private weak var board: PinBoard?
    private let edge: PinEdge
    private(set) var area: CGRect
    private(set) var slot: CGRect
    var anchor: CGPoint {
        switch edge {
        case .left: CGPoint(x: slot.minX + 1, y: slot.midY)
        case .right: CGPoint(x: slot.maxX - 1, y: slot.midY)
        case .top: CGPoint(x: slot.midX, y: slot.maxY - 1)
        case .bottom: CGPoint(x: slot.midX, y: slot.minY + 1)
        }
    }
    private var motion: Task<Void, Never>?
    private enum Mode { case click, reorder, pull }
    private var mode = Mode.click
    private var dragging: (point: CGPoint, origin: CGPoint, tab: CGRect)?

    init(board: PinBoard, panel: PinPanel, slot: CGRect, edge: PinEdge, area: CGRect, symbol: String, title: String) {
        self.board = board
        self.slot = slot
        self.edge = edge
        self.area = area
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
        for member in [panel] + panel.companions {
            member.hidePinControls?()
            member.orderOut(nil)
        }
        position(panel)
        tab.orderFrontRegardless()
    }

    private func position(_ panel: PinPanel) {
        let bounds = panel.groupBounds
        let origin = edge.origin(for: bounds.size, by: slot, in: area)
        panel.moveTogether(to: CGPoint(x: origin.x + panel.frame.minX - bounds.minX,
                                       y: origin.y + panel.frame.minY - bounds.minY))
    }

    func refit(in newArea: CGRect) -> Bool {
        guard let board else { return false }
        let occupied = board.pins.compactMap { $0.panel.shelf }.filter { $0 !== self }.map(\.slot)
        let center = CGPoint(x: slot.midX, y: slot.midY)
        guard let destination = edge.slot(near: center, in: newArea, occupied: occupied) else { return false }
        area = newArea
        settle(at: destination)
        return true
    }

    func hide() {
        dragging = nil
        motion?.cancel()
        tab.setFrameOrigin(slot.origin)
        tab.orderOut(nil)
        if let panel { for member in [panel] + panel.companions { member.orderOut(nil) } }
    }

    func detach(show: Bool) {
        motion?.cancel()
        tab.close()
        guard let panel else { return }
        for member in [panel] + panel.companions {
            member.snap.clear()
            member.shelf = nil
            if show {
                member.orderFrontRegardless()
                member.restorePinControls?()
            }
        }
    }

    func begin(at point: CGPoint) {
        motion?.cancel()
        mode = .click
        if let panel { dragging = (point, panel.frame.origin, tab.frame) }
    }

    func end() {
        guard dragging != nil else { return }
        dragging = nil
        if mode == .reorder { settle(at: slot) }
        else { detach(show: true) }
    }

    // Reserve the slot immediately. A reversing drag must not use intermediate animation frames.
    private func settle(at destination: CGRect) {
        motion?.cancel()
        slot = destination
        if let panel {
            position(panel)
        }
        let start = tab.frame.origin
        let end = destination.origin
        guard start != end, tab.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            tab.setFrameOrigin(end)
            return
        }
        motion = Task { [weak tab] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, let tab {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / 0.14)
                let amount = 1 - pow(1 - t, 3)
                tab.setFrameOrigin(CGPoint(x: start.x + (end.x - start.x) * amount,
                                           y: start.y + (end.y - start.y) * amount))
                if t >= 1 { return }
                do { try await Task.sleep(for: .milliseconds(12)) } catch { return }
            }
        }
    }

    private func reorder(_ proposed: CGRect) {
        guard let board else { return }
        let others = board.pins.compactMap { $0.panel.shelf }.filter { $0 !== self }
        let neighbors = others.filter { $0.edge == edge && $0.area == area }
        let blocked = others.filter { $0.edge != edge || $0.area != area }.map(\.slot)
        let places = edge.slots(in: area, occupied: blocked)
        guard let from = places.firstIndex(of: slot),
              let to = places.indices.min(by: {
                  abs(edge.axis(places[$0]) - edge.axis(proposed)) < abs(edge.axis(places[$1]) - edge.axis(proposed))
              }) else { return }
        let x = max(places[0].minX, min(proposed.minX, places[places.count - 1].minX))
        let y = max(places[0].minY, min(proposed.minY, places[places.count - 1].minY))
        tab.setFrameOrigin(CGPoint(x: x, y: y))
        guard from != to else { return }
        let step = to > from ? 1 : -1
        for index in stride(from: from + step, through: to, by: step) {
            neighbors.first { $0.slot == places[index] }?.settle(at: places[index - step])
        }
        slot = places[to]
    }

    func drag(to point: CGPoint, flags: NSEvent.ModifierFlags = []) {
        guard let panel, let dragging else { return }
        let delta = CGPoint(x: point.x - dragging.point.x, y: point.y - dragging.point.y)
        if mode == .click {
            guard hypot(delta.x, delta.y) >= 4 else { return }
            mode = edge.inward(delta) > abs(edge.axis(delta)) ? .pull : .reorder
            tab.orderFrontRegardless()
        }
        if mode == .reorder {
            if edge.inward(delta) < 18 {
                reorder(dragging.tab.offsetBy(dx: edge.vertical ? 0 : delta.x, dy: edge.vertical ? delta.y : 0))
                return
            }
            mode = .pull
        }
        if !panel.isVisible {
            for member in [panel] + panel.companions { member.orderFrontRegardless() }
        }
        var origin = CGPoint(x: dragging.origin.x + point.x - dragging.point.x,
                             y: dragging.origin.y + point.y - dragging.point.y)
        if let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame {
            let bounds = panel.groupBounds
            let dx = panel.frame.minX - bounds.minX, dy = panel.frame.minY - bounds.minY
            origin.x = dx + max(area.minX, min(origin.x - dx, area.maxX - bounds.width))
            origin.y = dy + max(area.minY, min(origin.y - dy, area.maxY - bounds.height))
        }
        panel.snap.move(panel, origin: origin, point: point, flags: flags)
    }
}

private final class ShelfHandle: NSView {
    weak var shelf: PinShelf?
    private let icon = NSImageView()

    init(shelf: PinShelf, size: CGSize, symbol: String, title: String) {
        self.shelf = shelf
        super.init(frame: CGRect(origin: .zero, size: size))
        addSubview(PinGlass.material(in: bounds))
        icon.frame = bounds.insetBy(dx: 5, dy: 5)
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        icon.contentTintColor = .labelColor
        addSubview(icon)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
        toolTip = title + " · 单击展开 · 沿边拖动排序 · 向内拖出"
        setAccessibilityRole(.button)
        setAccessibilityLabel(toolTip)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { shelf?.detach(show: true); return true }
    override func mouseEntered(with event: NSEvent) { icon.contentTintColor = .controlAccentColor }
    override func mouseExited(with event: NSEvent) { icon.contentTintColor = .labelColor }
    override func mouseDown(with event: NSEvent) {
        if let window { shelf?.begin(at: window.convertPoint(toScreen: event.locationInWindow)) }
    }
    override func mouseDragged(with event: NSEvent) {
        if let window { shelf?.drag(to: window.convertPoint(toScreen: event.locationInWindow), flags: event.modifierFlags) }
    }
    override func mouseUp(with event: NSEvent) { shelf?.end() }
}
