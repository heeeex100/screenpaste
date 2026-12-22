import AppKit

/// 独立的 NSMenu 窗口在其他应用的全屏空间可能不可见。用贴图作锚点，
/// 仍由原菜单提供标题、快捷键和操作，避免维护两套命令。
final class PinContextMenu: NSViewController, NSPopoverDelegate {
    private weak var popover: NSPopover?
    private let commands: NSMenu
    private var rows: [MenuRow] = []
    private var selected: MenuRow? {
        didSet {
            oldValue?.isMenuSelection = false
            selected?.isMenuSelection = true
        }
    }

    init(menu: NSMenu) {
        commands = menu
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ popover: NSPopover, at point: NSPoint, in anchor: NSView) {
        self.popover = popover
        popover.appearance = anchor.effectiveAppearance
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        popover.contentViewController = self
        popover.contentSize = view.frame.size
        popover.show(relativeTo: NSRect(origin: point, size: NSSize(width: 1, height: 1)),
                     of: anchor, preferredEdge: .maxX)
    }

    func popoverDidClose(_ notification: Notification) {
        popover?.contentViewController = nil
    }

    override func loadView() {
        let font = NSFont.menuFont(ofSize: 0)
        let height = ceil(font.ascender - font.descender) + 7
        let inset: CGFloat = 6
        let items = commands.items.filter { !$0.isHidden }
        let width = items.reduce(CGFloat(156)) { width, item in
            let text = (item.title as NSString).size(withAttributes: [.font: font]).width
            return max(width, ceil(text) + (item.keyEquivalent.isEmpty ? 40 : 80))
        }
        let total = items.reduce(2 * inset) { $0 + ($1.isSeparatorItem ? 11 : height) }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width + 2 * inset, height: total))
        content.setAccessibilityRole(.menu)
        var y = total - inset
        for (index, item) in commands.items.enumerated() where !item.isHidden {
            if item.isSeparatorItem {
                let line = NSBox(frame: NSRect(x: inset + 9, y: y - 6, width: width - 18, height: 1))
                line.boxType = .separator
                content.addSubview(line)
                y -= 11
                continue
            }
            y -= height
            let row = MenuRow(frame: NSRect(x: inset, y: y, width: width, height: height))
            row.title = item.title
            row.font = font
            row.shortcut = item.keyEquivalent.isEmpty ? "" : "⌘" + item.keyEquivalent.uppercased()
            row.isBordered = false
            row.focusRingType = .none
            row.isEnabled = item.isEnabled
            row.setAccessibilityRole(.menuItem)
            row.setAccessibilityLabel(item.title)
            row.target = self
            row.action = #selector(choose(_:))
            row.tag = index
            row.hover = { [weak self] in self?.selected = $0 }
            row.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                               owner: row, userInfo: nil))
            rows.append(row)
            content.addSubview(row)
        }
        view = content
    }

    @objc private func choose(_ row: MenuRow) {
        guard row.isEnabled, let popover, popover.isShown else { return }
        let menu = commands
        popover.close()
        menu.performActionForItem(at: row.tag)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let enabled = rows.filter(\.isEnabled)
        switch event.keyCode {
        case 53: popover?.close()
        case 125, 126:
            guard !enabled.isEmpty else { break }
            let down = event.keyCode == 125
            let index = selected.flatMap { enabled.firstIndex(of: $0) } ?? (down ? -1 : 0)
            selected = enabled[(index + (down ? 1 : -1) + enabled.count) % enabled.count]
        case 36, 76, 49:
            if let selected { choose(selected) }
        default: return false
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    private final class MenuRow: NSButton {
        var shortcut = ""
        var hover: ((MenuRow?) -> Void)?
        var isMenuSelection = false { didSet { needsDisplay = true } }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { if isEnabled { hover?(self) } }
        override func mouseExited(with event: NSEvent) { hover?(nil) }

        override func draw(_ dirtyRect: NSRect) {
            let active = isMenuSelection || isHighlighted
            if active {
                NSColor.controlAccentColor.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
            }
            func label(_ text: String, color: NSColor, trailing: Bool = false) {
                let attributes: [NSAttributedString.Key: Any] = [
                    .font: font ?? NSFont.menuFont(ofSize: 0),
                    .foregroundColor: active ? NSColor.selectedMenuItemTextColor : color
                ]
                let size = (text as NSString).size(withAttributes: attributes)
                let x = trailing ? bounds.width - size.width - 12 : 12
                (text as NSString).draw(at: NSPoint(x: x, y: floor((bounds.height - size.height) / 2)),
                                        withAttributes: attributes)
            }
            label(title, color: isEnabled ? .labelColor : .disabledControlTextColor)
            label(shortcut, color: .secondaryLabelColor, trailing: true)
        }
    }
}
