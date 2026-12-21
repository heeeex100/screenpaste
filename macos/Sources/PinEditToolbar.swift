import AppKit

/// Display-only controls, outside the pin's source image and editor document.
final class PinEditToolbar: NSView {
    private let material: NSView
    private let row = NSStackView()
    private let compact = NSButton()
    var edit: ((PinTool?) -> Void)?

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
            row.addArrangedSubview(button)
        }
        configure(compact, symbol: "pencil.and.outline", label: "编辑图片")
        compact.tag = -1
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
        button.widthAnchor.constraint(equalToConstant: 30).isActive = true
        button.heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    @objc private func choose(_ sender: NSButton) {
        edit?(sender === compact ? nil : PinTool.allCases[sender.tag])
    }

    func position(in area: CGRect) {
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
