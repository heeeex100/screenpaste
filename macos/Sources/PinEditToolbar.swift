import AppKit

/// Display-only controls, outside the pin's source image and editor document.
final class PinEditToolbar: NSView {
    private let material: NSView
    private let row = NSStackView()
    private let compact = NSButton()
    var edit: ((PinTool?) -> Void)?
    var undo: (() -> Void)?
    var done: (() -> Void)?
    private let undoButton = NSButton()
    private let doneButton = NSButton()
    private let detailButton = NSButton()
    private var tools = [NSButton]()
    private lazy var detailWidth = detailButton.widthAnchor.constraint(equalToConstant: 28)

    func select(_ tool: PinTool?) {
        for (button, item) in zip(tools, PinTool.allCases) {
            button.contentTintColor = item == tool ? .controlAccentColor : nil
            button.showsBorderOnlyWhileMouseInside = item != tool
        }
        undoButton.isHidden = tool == nil
        doneButton.isHidden = tool == nil
        superview?.needsLayout = true
    }

    override init(frame: NSRect) {
        material = Self.background()
        super.init(frame: frame)
        isHidden = true
        addSubview(material)
        row.orientation = .horizontal
        row.spacing = 2
        row.alignment = .centerY
        for (index, tool) in PinTool.allCases.enumerated() {
            if tool == .mosaic {
                let line = NSBox()
                line.boxType = .separator
                line.widthAnchor.constraint(equalToConstant: 1).isActive = true
                line.heightAnchor.constraint(equalToConstant: 16).isActive = true
                row.addArrangedSubview(line)
            }
            let button = NSButton()
            configure(button, symbol: tool.icon, label: tool.rawValue)
            button.tag = index
            tools.append(button)
            row.addArrangedSubview(button)
        }
        configure(undoButton, symbol: "arrow.uturn.backward", label: "撤销  ⌘Z")
        configure(doneButton, symbol: "checkmark.circle.fill", label: "完成编辑  ↩")
        doneButton.contentTintColor = .controlAccentColor
        configure(detailButton, symbol: "slider.horizontal.3", label: "详细编辑  ⌘E")
        detailButton.title = "详细编辑"
        detailButton.font = .systemFont(ofSize: 12, weight: .medium)
        detailWidth.isActive = true
        for button in [undoButton, detailButton, doneButton] { row.addArrangedSubview(button) }
        select(nil)
        configure(compact, symbol: "pencil.and.outline", label: "编辑工具")
        addSubview(row)
        addSubview(compact)
    }

    required init?(coder: NSCoder) { nil }

    private static func background() -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.style = .regular
            glass.cornerRadius = 19
            glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(0.45)
            return glass
        }
        #endif
        let blur = NSVisualEffectView()
        blur.material = .popover
        blur.blendingMode = .withinWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 19
        blur.layer?.masksToBounds = true
        return blur
    }

    private func configure(_ button: NSButton, symbol: String, label: String) {
        button.title = ""
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        button.imagePosition = .imageOnly
        button.symbolConfiguration = .init(pointSize: 15, weight: .medium)
        button.bezelStyle = .accessoryBarAction
        button.showsBorderOnlyWhileMouseInside = true
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = #selector(choose(_:))
        if button !== detailButton { button.widthAnchor.constraint(equalToConstant: 28).isActive = true }
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    @objc private func choose(_ sender: NSButton) {
        switch sender {
        case compact:
            let menu = NSMenu()
            for button in tools + [undoButton, detailButton, doneButton] where !button.isHidden {
                let item = menu.addItem(withTitle: button.toolTip ?? "", action: #selector(chooseMenu(_:)), keyEquivalent: "")
                item.target = self
                item.image = button.image
                item.representedObject = button
            }
            menu.popUp(positioning: nil, at: .zero, in: compact)
        case undoButton: undo?()
        case doneButton: done?()
        case detailButton: edit?(nil)
        default: edit?(PinTool.allCases[sender.tag])
        }
    }

    @objc private func chooseMenu(_ item: NSMenuItem) {
        if let button = item.representedObject as? NSButton { choose(button) }
    }

    func position(in area: CGRect) {
        let showLabel = area.width >= 400
        let labelWidth: CGFloat = showLabel ? 84 : 28
        if detailWidth.constant != labelWidth {
            detailWidth.constant = labelWidth
            detailButton.imagePosition = showLabel ? .imageLeading : .imageOnly
        }
        let width = row.fittingSize.width + 12
        let narrow = area.width < width + 16
        row.isHidden = narrow
        compact.isHidden = !narrow
        let size = CGSize(width: narrow ? 38 : width, height: 38)
        frame = CGRect(x: floor(area.midX - size.width / 2), y: 8, width: size.width, height: size.height)
        material.frame = bounds
        row.frame = bounds.insetBy(dx: 6, dy: 4)
        compact.frame = CGRect(x: 4, y: 4, width: 30, height: 30)
    }
}
