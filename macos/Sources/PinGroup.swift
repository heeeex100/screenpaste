import AppKit

extension PinBoard {
    func members(of panel: PinPanel) -> [ScreenPin] {
        pins.filter { $0.panel === panel || (panel.groupNumber != nil && $0.panel.groupNumber == panel.groupNumber) }
    }

    func isWholeGroup(_ ids: [UUID]) -> Bool {
        guard let first = pins.first(where: { ids.contains($0.id) }), first.panel.groupNumber != nil else { return false }
        return Set(members(of: first.panel).map(\.id)) == Set(ids)
    }

    func includesWholeGroups(_ ids: [UUID]) -> Bool {
        let selected = Set(ids)
        let numbers = Set(pins.filter { selected.contains($0.id) }.compactMap { $0.panel.groupNumber })
        return pins.allSatisfy { pin in
            guard let number = pin.panel.groupNumber, numbers.contains(number) else { return true }
            return selected.contains(pin.id)
        }
    }

    @discardableResult
    func groupPins(_ ids: [UUID]) -> Bool {
        let chosen = pins.filter { ids.contains($0.id) }
        guard chosen.count >= 2, chosen.count == ids.count, chosen.allSatisfy(\.canArrange),
              includesWholeGroups(ids), !isWholeGroup(ids) else { return false }
        let number = (pins.compactMap { $0.panel.groupNumber }.max() ?? 0) + 1
        for pin in chosen { pin.panel.shelf?.detach(show: true) }
        for pin in chosen {
            pin.panel.arrangementMotion?.cancel()
            pin.panel.groupNumber = number
            pin.panel.orderFrontRegardless()
            installMenu(on: pin.panel, pin: pin)
        }
        // Keep a compatible layout undo, but never restore half a new group or split it across tabs.
        let saved = arrangementUndo.filter { ids.contains($0.id) }
        if !saved.isEmpty && (saved.count != ids.count || saved.contains { $0.anchor != nil }
            || Set(saved.map(\.visible)).count > 1) {
            arrangementUndo.removeAll { ids.contains($0.id) }
        }
        objectWillChange.send()
        return true
    }

    func ungroup(_ pin: ScreenPin) {
        guard pin.panel.groupNumber != nil else { return }
        let members = members(of: pin.panel)
        if let shelf = pin.panel.shelf { shelf.detach(show: shelf.tab.isVisible) }
        for member in members {
            member.panel.groupNumber = nil
            installMenu(on: member.panel, pin: member)
        }
        objectWillChange.send()
    }

    @objc func hideGroup(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, pin.panel.groupNumber != nil else { return }
        for member in members(of: pin.panel) { hidePin(member) }
        objectWillChange.send()
    }

    @objc func dissolveGroup(_ sender: NSMenuItem) {
        if let pin = sender.representedObject as? ScreenPin { ungroup(pin) }
    }
}

extension PinPanel {
    var companions: [PinPanel] {
        guard groupNumber != nil, let board = snap.board else { return [] }
        return board.members(of: self).map(\.panel).filter { $0 !== self }
    }

    var groupBounds: CGRect {
        companions.reduce(frame) { $0.union($1.frame) }
    }

    func moveTogether(to origin: CGPoint) {
        let old = frame.origin
        setFrameOrigin(origin)
        let dx = frame.minX - old.x, dy = frame.minY - old.y
        guard dx != 0 || dy != 0 else { return }
        for other in companions {
            other.setFrameOrigin(CGPoint(x: other.frame.minX + dx, y: other.frame.minY + dy))
        }
    }
}
