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

    private weak var editor: PinEditor?
    private let palette = NSView()
    private var choices = [NSButton]()
    private var paletteOpen = false

    private func installPalette() {
        palette.frame.size = CGSize(width: 252, height: 36)
        let glass = Self.background()
        glass.frame = palette.bounds
        palette.addSubview(glass)
        addSubview(palette)
        let separator = NSBox(frame: CGRect(x: 158, y: 9, width: 1, height: 18))
        separator.boxType = .separator
        palette.addSubview(separator)
        for (index, pair) in PinEditor.colors.enumerated() {
            addChoice(pair.0, x: 5 + index * 25, width: 25)
        }
        for (index, width) in PinEditor.widths.enumerated() {
            addChoice("线宽 \(width) px", x: 163 + index * 28, width: 28)
        }
    }

    private func addChoice(_ label: String, x: Int, width: Int) {
        let button = NSButton(frame: NSRect(x: x, y: 4, width: width, height: 28))
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.target = self
        button.action = #selector(applyChoice(_:))
        button.tag = choices.count
        choices.append(button)
        palette.addSubview(button)
    }

    private func refreshChoices() {
        guard let editor, editor.tool.hasStylePalette else { return }
        let isText = editor.tool == .text
        let sizes = isText ? PinEditor.fontSizes : PinEditor.widths
        for button in choices {
            let index = button.tag
            let isColor = index < PinEditor.colors.count
            let color = isColor ? PinEditor.colors[index].1 : NSColor.labelColor
            let width = isColor ? 0 : CGFloat(sizes[index - PinEditor.colors.count])
            let selected = isColor ? editor.color == index : (isText ? editor.fontSize : editor.width) == width
            if !isColor {
                let label = (isText ? "字号" : "线宽") + " \(Int(width)) px"
                button.toolTip = label
                button.setAccessibilityLabel(label)
            }
            button.setAccessibilityValue(selected ? 1 : 0)
            button.image = NSImage(size: CGSize(width: 24, height: 24), flipped: false) { rect in
                if selected {
                    let border = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1),
                                              xRadius: isColor ? 11 : 6, yRadius: isColor ? 11 : 6)
                    NSColor.controlAccentColor.setStroke()
                    border.lineWidth = 1.5
                    border.stroke()
                }
                color.setFill()
                if isColor {
                    let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 4, dy: 4))
                    dot.fill()
                    NSColor.gray.withAlphaComponent(0.4).setStroke()
                    dot.stroke()
                } else if isText {
                    let number = NSAttributedString(string: String(Int(width)), attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                        .foregroundColor: color
                    ])
                    number.draw(at: CGPoint(x: (24 - number.size().width)/2, y: (24 - number.size().height)/2))
                } else {
                    NSBezierPath(roundedRect: CGRect(x: 4, y: 12 - width/2, width: 16, height: width),
                                 xRadius: width/2, yRadius: width/2).fill()
                }
                return true
            }
        }
    }

    @objc private func applyChoice(_ button: NSButton) {
        guard let editor, editor.tool.hasStylePalette else { return }
        if button.tag < PinEditor.colors.count {
            editor.color = button.tag
        } else if editor.tool == .text {
            editor.fontSize = CGFloat(PinEditor.fontSizes[button.tag - PinEditor.colors.count])
        } else {
            editor.width = CGFloat(PinEditor.widths[button.tag - PinEditor.colors.count])
        }
        refreshChoices()
        if editor.tool == .text && editor.anchor != nil {
            editor.canvas?.updateCaptionStyle()
        } else {
            window?.makeFirstResponder(editor.canvas)
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    func select(_ model: PinEditor?) {
        editor = model
        let tool = model?.tool
        paletteOpen = tool?.hasStylePalette == true
        refreshChoices()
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
        installPalette()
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
            var buttons = tools
            if editor?.tool.hasStylePalette == true && palette.isHidden { buttons += choices }
            buttons += [undoButton, detailButton, doneButton]
            for button in buttons where !button.isHidden {
                if button === choices.first || button === undoButton { menu.addItem(.separator()) }
                let item = menu.addItem(withTitle: button.toolTip ?? "", action: #selector(chooseMenu(_:)), keyEquivalent: "")
                item.target = self
                item.image = button.image
                item.representedObject = button
            }
            menu.popUp(positioning: nil, at: .zero, in: compact)
        case undoButton: undo?()
        case doneButton: done?()
        case detailButton: edit?(nil)
        default:
            let tool = PinTool.allCases[sender.tag]
            if tool.hasStylePalette && editor?.tool == tool {
                paletteOpen.toggle()
                superview?.needsLayout = true
            } else {
                edit?(tool)
            }
        }
    }

    @objc private func chooseMenu(_ item: NSMenuItem) {
        guard let button = item.representedObject as? NSButton else { return }
        if button.superview === palette { applyChoice(button) } else { choose(button) }
    }

    func position(in area: CGRect) {
        let showLabel = area.width >= 400
        let labelWidth: CGFloat = showLabel ? 84 : 28
        if detailWidth.constant != labelWidth {
            detailWidth.constant = labelWidth
            detailButton.imagePosition = showLabel ? .imageLeading : .imageOnly
        }
        let width = row.fittingSize.width + 12
        let fitsPalette = area.width >= palette.frame.width + 12 && area.height >= 116
        palette.isHidden = !paletteOpen || !fitsPalette
        let narrow = area.width < width + 16 || (editor?.tool.hasStylePalette == true && !fitsPalette)
        row.isHidden = narrow
        compact.isHidden = !narrow
        let mainWidth = narrow ? 38 : width
        let totalWidth = palette.isHidden ? mainWidth : max(mainWidth, palette.frame.width)
        frame = CGRect(x: floor(area.midX - totalWidth / 2), y: 8,
                       width: totalWidth, height: palette.isHidden ? 38 : 80)
        material.frame = CGRect(x: floor((totalWidth - mainWidth)/2), y: 0, width: mainWidth, height: 38)
        row.frame = material.frame.insetBy(dx: 6, dy: 4)
        compact.frame = material.frame.insetBy(dx: 4, dy: 4)
        palette.frame.origin = CGPoint(x: floor((totalWidth - palette.frame.width)/2), y: 44)
    }
}
