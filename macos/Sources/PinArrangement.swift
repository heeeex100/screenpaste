import AppKit

enum PinArrangement: String, CaseIterable {
    case row = "横排", column = "竖排", grid = "网格"

    var symbol: String {
        switch self {
        case .row: "rectangle.split.3x1"
        case .column: "rectangle.grid.1x3"
        case .grid: "square.grid.2x2"
        }
    }

    /// Screen coordinates, in selection order from the upper left. Preserve relative scale.
    func frames(for sizes: [CGSize], in area: CGRect) -> [CGRect] {
        guard sizes.count >= 2, area.width > 48, area.height > 48,
              sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return [] }
        let columns: Int
        switch self {
        case .row: columns = sizes.count
        case .column: columns = 1
        case .grid: columns = Int(ceil(sqrt(Double(sizes.count))))
        }
        let rows = (sizes.count + columns - 1) / columns
        let space = area.insetBy(dx: 20, dy: 20)
        let gap = min(12, floor(space.width / CGFloat(columns * 3)), floor(space.height / CGFloat(rows * 3)))
        var widths = Array(repeating: CGFloat.zero, count: columns)
        var heights = Array(repeating: CGFloat.zero, count: rows)
        for (index, size) in sizes.enumerated() {
            widths[index % columns] = max(widths[index % columns], size.width)
            heights[index / columns] = max(heights[index / columns], size.height)
        }
        let scale = min(1, (space.width - CGFloat(columns - 1) * gap) / widths.reduce(0, +),
                           (space.height - CGFloat(rows - 1) * gap) / heights.reduce(0, +))
        func centers(_ lengths: [CGFloat], around middle: CGFloat) -> [CGFloat] {
            let span = lengths.reduce(0, +) * scale + CGFloat(lengths.count - 1) * gap
            var start = middle - span / 2
            return lengths.map { length in
                defer { start += length * scale + gap }
                return start + length * scale / 2
            }
        }
        let xs = centers(widths, around: space.midX)
        let ys = centers(heights, around: 0)
        return sizes.enumerated().map { index, size in
            let width = max(1, floor(size.width * scale)), height = max(1, floor(size.height * scale))
            return CGRect(x: floor(xs[index % columns] - width / 2),
                          y: floor(space.midY - ys[index / columns] - height / 2),
                          width: width, height: height)
        }
    }
}

extension ScreenPin {
    var canArrange: Bool { !isEditing && panel.translationFace == nil }
}

struct PinPlacementSnapshot {
    let id: UUID
    let frame: CGRect
    let visible: Bool
    let anchor: CGPoint?

    @MainActor init(_ pin: ScreenPin) {
        id = pin.id
        frame = pin.contentFrame
        visible = pin.isVisible
        anchor = pin.panel.shelf?.anchor
    }
}

extension PinBoard {
    var canRestoreArrangement: Bool {
        arrangementUndo.contains { entry in pins.contains { $0.id == entry.id && $0.canArrange } }
    }

    @discardableResult
    func arrange(_ ids: [UUID], as layout: PinArrangement, in area: CGRect, animated: Bool = true) -> Bool {
        let selected = ids.compactMap { id in pins.first { $0.id == id && $0.canArrange } }
        guard includesWholeGroups(ids), selected.count == ids.count, Set(ids).count == ids.count, selected.count >= 2 else { return false }
        let saved = selected.map { PinPlacementSnapshot($0) }
        let frames = layout.frames(for: saved.map { $0.frame.size }, in: area)
        guard frames.count == ids.count else { return false }
        arrangementUndo = saved
        for (pin, frame) in zip(selected, frames) {
            pin.panel.shelf?.detach(show: false)
            pin.panel.setLookingThrough(false, animated: false)
            pin.panel.orderFrontRegardless()
            place(pin.panel, at: frame, animated: animated)
        }
        return true
    }

    func restoreArrangement(animated: Bool = true) {
        let previous = arrangementUndo
        arrangementUndo.removeAll()
        var parked: [(ScreenPin, CGPoint, Bool)] = []
        for entry in previous {
            guard let pin = pins.first(where: { $0.id == entry.id }) else { continue }
            guard members(of: pin.panel).allSatisfy(\.canArrange) else { arrangementUndo.append(entry); continue }
            let panel = pin.panel
            panel.shelf?.detach(show: false)
            if !entry.visible { panel.orderOut(nil) }
            let available = NSScreen.screens.contains { $0.visibleFrame.intersects(entry.frame) }
            if available {
                place(panel, at: entry.frame, animated: animated && entry.visible && entry.anchor == nil)
            } else {
                panel.setFrame(entry.frame, display: false)
                panel.center()
            }
            if entry.visible || entry.anchor != nil { panel.orderFrontRegardless() }
            if let anchor = entry.anchor, available {
                parked.append((pin, anchor, entry.visible))
            }
        }
        for (pin, anchor, visible) in parked where pin.panel.shelf == nil {
            shelve(pin, at: anchor)
            if !visible { hidePin(pin) }
        }
    }

    private func place(_ panel: PinPanel, at frame: CGRect, animated: Bool) {
        panel.arrangementMotion?.cancel()
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(frame, display: true)
            return
        }
        // Window-server animations can stall while the display is asleep.
        let start = panel.frame
        panel.arrangementMotion = Task { [weak panel] in
            let began = ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled, let panel {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / 0.21)
                let progress = 1 - pow(1 - t, 3)
                func value(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
                let next = CGRect(x: value(start.minX, frame.minX), y: value(start.minY, frame.minY),
                                  width: value(start.width, frame.width), height: value(start.height, frame.height))
                panel.setFrame(t == 1 ? frame : next, display: true)
                if t == 1 { return }
                do { try await Task.sleep(for: .milliseconds(12)) } catch { return }
            }
        }
    }
}
