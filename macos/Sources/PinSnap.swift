import AppKit

/// Keep the drag anchor in screen coordinates. Only the displayed frame snaps.
struct PinSnap {
    static let preference = "capinSmartSnap"
    static let engage: CGFloat = 8
    static let release: CGFloat = 13
    static let reach: CGFloat = 80

    struct Match: Equatable {
        let origin: CGFloat
        let line: CGFloat
        let target: CGRect?
    }

    private(set) var x: Match?
    private(set) var y: Match?

    mutating func align(_ frame: CGRect, targets: [CGRect], in area: CGRect, scale: CGFloat) -> CGRect {
        func best(horizontal: Bool, previous: Match?) -> Match? {
            func low(_ r: CGRect) -> CGFloat { horizontal ? r.minX : r.minY }
            func high(_ r: CGRect) -> CGFloat { horizontal ? r.maxX : r.maxY }
            func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
                horizontal ? max(a.minY - b.maxY, b.minY - a.maxY) : max(a.minX - b.maxX, b.minX - a.maxX)
            }
            var winner: Match?
            var distance = CGFloat.infinity
            let size = high(frame) - low(frame)
            func offer(_ line: CGFloat, offset: CGFloat, target: CGRect? = nil) {
                let origin = ((line - offset) * scale).rounded() / scale
                let delta = abs(origin - low(frame))
                let match = Match(origin: origin, line: line, target: target)
                let held = match == previous
                guard delta <= (held ? Self.release : Self.engage),
                      origin >= low(area), origin + size <= high(area),
                      held || delta < distance else { return }
                winner = match
                distance = held ? -1 : delta
            }

            for target in targets where area.intersects(target) && gap(frame, target) <= Self.reach {
                if gap(frame, target) <= Self.release {
                    offer(high(target), offset: 0, target: target)
                    offer(low(target), offset: size, target: target)
                }
                offer(low(target), offset: 0, target: target)
                offer(high(target), offset: size, target: target)
                offer((low(target) + high(target)) / 2, offset: size / 2, target: target)
            }
            offer(low(area), offset: 0)
            offer(high(area), offset: size)
            return winner
        }
        x = best(horizontal: true, previous: x)
        y = best(horizontal: false, previous: y)
        return CGRect(x: x?.origin ?? frame.minX, y: y?.origin ?? frame.minY, width: frame.width, height: frame.height)
    }
}

@MainActor
final class PinSnapSession {
    weak var board: PinBoard?
    private var snap = PinSnap()
    private var vertical: NSPanel?
    private var horizontal: NSPanel?
    private var watchdog: Task<Void, Never>?
    private var unsnapped: CGPoint?
    var showingGuides: Bool { vertical?.isVisible == true || horizontal?.isVisible == true }

    func move(_ panel: PinPanel, origin: CGPoint, point: CGPoint, flags: NSEvent.ModifierFlags) {
        guard let board, board.snapEnabled(), !flags.contains(.command),
              let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }),
              PinEdge.near(point, in: screen.visibleFrame) == nil else {
            clear()
            panel.moveTogether(to: origin)
            return
        }
        let targets = board.pins.compactMap { pin -> CGRect? in
            let other = pin.panel
            guard other !== panel, panel.groupNumber == nil || other.groupNumber != panel.groupNumber,
                  other.isVisible, other.shelf == nil, !other.lookingThrough,
                  other.screen === screen else { return nil }
            return other.frame
        }
        let area = screen.visibleFrame
        let bounds = panel.groupBounds
        let dx = panel.frame.minX - bounds.minX, dy = panel.frame.minY - bounds.minY
        let proposed = CGRect(x: origin.x - dx, y: origin.y - dy, width: bounds.width, height: bounds.height)
        let frame = snap.align(proposed, targets: targets, in: area, scale: screen.backingScaleFactor)
        panel.moveTogether(to: CGPoint(x: frame.minX + dx, y: frame.minY + dy))
        show(&vertical, snap.x, frame: frame, area: area, upright: true)
        show(&horizontal, snap.y, frame: frame, area: area, upright: false)
        if showingGuides {
            unsnapped = origin
            // A mouse-up can go to a different window. Never leave a line floating on the desktop.
            if watchdog == nil, NSEvent.pressedMouseButtons & 1 != 0 {
                watchdog = Task { [weak self, weak panel] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                        guard let self, let panel else { return }
                        if NSEvent.pressedMouseButtons & 1 == 0 { clear(); return }
                        if NSEvent.modifierFlags.contains(.command) { bypass(panel); return }
                    }
                }
            }
        } else { unsnapped = nil }
    }

    func bypass(_ panel: PinPanel) {
        guard let unsnapped else { return }
        panel.moveTogether(to: unsnapped)
        clear()
    }

    func clear() {
        watchdog?.cancel()
        watchdog = nil
        unsnapped = nil
        snap = PinSnap()
        vertical?.orderOut(nil)
        horizontal?.orderOut(nil)
    }

    private func show(_ guide: inout NSPanel?, _ match: PinSnap.Match?, frame: CGRect, area: CGRect, upright: Bool) {
        guard let match else { guide?.orderOut(nil); return }
        let span = frame.union(match.target ?? frame).insetBy(dx: -9, dy: -9)
        let rect = upright
            ? CGRect(x: min(match.line, area.maxX - 1), y: span.minY, width: 1, height: span.height)
            : CGRect(x: span.minX, y: min(match.line, area.maxY - 1), width: span.width, height: 1)
        let bounds = rect.intersection(area)
        guard !bounds.isEmpty else { guide?.orderOut(nil); return }
        if guide == nil {
            let line = NSPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                               backing: .buffered, defer: false)
            line.identifier = NSUserInterfaceItemIdentifier("CapinPinGuide")
            line.level = .init(rawValue: NSWindow.Level.floating.rawValue + 1)
            line.isReleasedWhenClosed = false
            line.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            line.ignoresMouseEvents = true
            line.backgroundColor = .systemPink
            line.alphaValue = 0.65
            line.hasShadow = false
            line.hidesOnDeactivate = false
            line.animationBehavior = .none
            guide = line
        }
        guide?.setFrame(bounds, display: true)
        if guide?.isVisible != true { guide?.orderFrontRegardless() }
    }
}
