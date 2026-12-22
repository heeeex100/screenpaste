import AppKit

final class PinCanvas: NSView {
    let model: PinEditor
    let inline: Bool
    let toolBadge = PinToolBadge()
    private var textField: NSTextField?
    var finish: (() -> Void)?
    var cancel: (() -> Void)?
    var strokeEnded: ((CGPoint) -> Void)?
    private(set) var draft: PinMark?
    private var manual: CGFloat?
    private var offset = CGPoint.zero
    private var pan: CGPoint? {
        didSet { if (pan == nil) != (oldValue == nil) { invalidateToolCursor() } }
    }
    var spaceHeld = false
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var scale: CGFloat { window?.backingScaleFactor ?? 1 }
    private var pixels: CGSize { CGSize(width: model.document.base.width, height: model.document.base.height) }
    private var fit: CGFloat {
        if inline { return min(bounds.width * scale / pixels.width, bounds.height * scale / pixels.height) }
        return min(2, max(1, bounds.width-28)*scale/pixels.width, max(1, bounds.height-28)*scale/pixels.height)
    }
    private var factor: CGFloat { (manual ?? fit) / scale }
    var picture: CGRect {
        let w = pixels.width*factor, h = pixels.height*factor
        return CGRect(x: (bounds.width-w)/2 + offset.x, y: (bounds.height-h)/2 + offset.y, width: w, height: h)
    }

    init(_ model: PinEditor, inline: Bool = false) {
        self.inline = inline
        self.model = model
        super.init(frame: .zero)
        model.canvas = self
        if inline {
            autoresizingMask = [.width, .height]
            wantsLayer = true
            layer?.cornerRadius = PinGlass.radius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = true
            addSubview(toolBadge)
        }
    }
    required init?(coder: NSCoder) { nil }

    private var brush: (color: Int, width: CGFloat, cursor: NSCursor)?

    var toolCursor: NSCursor {
        if pan != nil { return .closedHand }
        if spaceHeld { return .openHand }
        switch model.tool {
        case .text: return .iBeam
        case .pen:
            if let brush, brush.color == model.color, brush.width == model.width { return brush.cursor }
            // Contrast rings keep the exact centre readable over light and dark pixels.
            let color = PinEditor.colors[model.color].1
            let diameter = model.width + 2
            let image = NSImage(size: CGSize(width: 20, height: 20), flipped: false) { rect in
                for (size, fill) in [(diameter + 4, NSColor.white), (diameter + 2, NSColor.black), (diameter, color)] {
                    fill.setFill()
                    let inset = (rect.width - size) / 2
                    NSBezierPath(ovalIn: rect.insetBy(dx: inset, dy: inset)).fill()
                }
                return true
            }
            let cursor = NSCursor(image: image, hotSpot: CGPoint(x: 10, y: 10))
            brush = (model.color, model.width, cursor)
            return cursor
        case .rectangle, .arrow, .crop, .mosaic, .blackout: return .crosshair
        }
    }

    func invalidateToolCursor() {
        if !inline { window?.invalidateCursorRects(for: self) }
    }

    override func resetCursorRects() {
        // The pin surface owns the inline cursor, including its overlapping controls.
        guard !inline else { return }
        addCursorRect(spaceHeld || pan != nil ? bounds : picture.intersection(bounds), cursor: toolCursor)
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        refresh()
    }

    private func refresh() {
        let x = max(0, (picture.width-bounds.width)/2), y = max(0, (picture.height-bounds.height)/2)
        offset.x = max(-x, min(x, offset.x))
        offset.y = max(-y, min(y, offset.y))
        needsDisplay = true
        invalidateToolCursor()
        if !inline, model.zoom != (manual ?? fit) {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.canvas === self else { return }
                let next = self.manual ?? self.fit
                if self.model.zoom != next { self.model.zoom = next }
            }
        }
    }

    func setZoom(_ value: CGFloat?, around point: CGPoint? = nil) {
        guard !inline, draft == nil else { return }
        let center = point ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let old = picture
        manual = value.map { min(8, max(min(fit, 1), $0)) }
        if value == nil { offset = .zero }
        else {
            offset.x = center.x - bounds.midX - (center.x-old.midX)*picture.width/old.width
            offset.y = center.y - bounds.midY - (center.y-old.midY)*picture.height/old.height
        }
        refresh()
    }

    func zoomBy(_ ratio: CGFloat, around point: CGPoint? = nil) {
        setZoom((manual ?? fit)*ratio, around: point)
    }

    override func scrollWheel(with event: NSEvent) {
        guard !inline, draft == nil else { return }
        if !event.modifierFlags.intersection([.command, .control]).isEmpty {
            zoomBy(event.scrollingDeltaY > 0 ? 1.12 : 1/1.12, around: local(event))
        } else {
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 24
            offset.x += event.scrollingDeltaX*step
            offset.y += event.scrollingDeltaY*step
            refresh()
        }
    }
    override func magnify(with event: NSEvent) { zoomBy(1+event.magnification, around: local(event)) }
    private func local(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    func pixel(_ point: CGPoint) -> CGPoint {
        CGPoint(x: max(0, min(pixels.width, ((point.x-picture.minX)/factor).rounded())),
                y: max(0, min(pixels.height, ((point.y-picture.minY)/factor).rounded())))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { inline }

    // Keep AppKit's field editor for input methods and text selection.
    private func beginCaption(at point: CGPoint) {
        let field = NSTextField()
        field.placeholderString = "输入文字，回车确认"
        field.isBordered = false
        field.focusRingType = .none
        field.drawsBackground = true
        field.target = self
        field.action = #selector(acceptCaption)
        (field.cell as? NSTextFieldCell)?.sendsActionOnEndEditing = false
        textField = field
        addSubview(field)
        updateCaptionStyle()
        window?.makeFirstResponder(field)
    }

    func updateCaptionStyle() {
        guard let field = textField, let anchor = model.anchor else { return }
        let point = CGPoint(x: picture.minX + anchor.x * factor, y: picture.minY + anchor.y * factor)
        let input = field.currentEditor()
        let selection = input?.selectedRange
        let font = NSFont.systemFont(ofSize: max(12, model.fontSize * factor), weight: .semibold)
        let color = PinEditor.colors[model.color].1
        field.font = font
        // White and black captions must stay visible in either system appearance.
        field.backgroundColor = color == .white ? .black : .white
        field.textColor = color
        input?.font = font
        input?.textColor = color
        let width = min(bounds.width, max(150, bounds.width - point.x))
        let height = min(bounds.height, field.fittingSize.height + 4)
        field.frame = CGRect(x: min(point.x, bounds.width - width), y: min(point.y, bounds.height - height),
                             width: width, height: height)
        if let selection { input?.selectedRange = selection }
    }

    @objc private func acceptCaption() { _ = commitCaption() }

    @discardableResult
    func commitCaption() -> Bool {
        guard let field = textField else { return true }
        model.caption = String((field.currentEditor()?.string ?? field.stringValue).prefix(256))
        guard model.commitText() else { return false }
        field.removeFromSuperview()
        textField = nil
        needsDisplay = true
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        guard inline else { super.cancelOperation(sender); return }
        if draft != nil { cancelStroke() }
        else if let field = textField {
            textField = nil
            field.removeFromSuperview()
            model.cancelText()
            needsDisplay = true
        } else { cancel?() }
    }

    override func keyDown(with event: NSEvent) {
        if inline && event.keyCode == 36 { finish?(); return }
        super.keyDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard draft == nil else { return }
        let point = local(event)
        if spaceHeld { pan = point; return }
        guard picture.contains(point) else { return }
        if inline {
            toolBadge.isHidden = true
            NSApp.activate()
            window?.makeKey()
            toolCursor.set()
        }
        if model.tool == .text {
            guard commitCaption() else { return }
            model.anchor = pixel(point)
            model.status = "回车确认 · Esc 取消"
            if inline { beginCaption(at: point) }
        } else {
            window?.makeFirstResponder(self)
            draft = model.mark(at: pixel(point))
            model.status = ""
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        let point = local(event)
        if let pan {
            offset.x += point.x-pan.x
            offset.y += point.y-pan.y
            self.pan = point
            refresh()
            return
        }
        guard let start = draft?.start else { return }
        let p = pixel(point)
        if draft?.tool == .pen {
            if p != draft?.end { draft?.path.append(p) }
        } else {
            let end = event.modifierFlags.contains(.shift) ? model.tool.constrain(p, from: start) : p
            draft?.path = [end]
            if let rect = draft?.rect, model.tool == .crop { model.status = "\(Int(rect.width)) × \(Int(rect.height)) px" }
        }
        needsDisplay = true
    }
    override func mouseUp(with event: NSEvent) {
        if pan != nil { pan = nil; return }
        mouseDragged(with: event)
        guard let mark = draft else { return }
        draft = nil
        _ = model.edit { try $0.add(mark) }
        strokeEnded?(event.locationInWindow)
    }
    override func otherMouseDown(with event: NSEvent) { if !inline, event.buttonNumber == 2 { pan = local(event) } }
    override func otherMouseDragged(with event: NSEvent) { if pan != nil { mouseDragged(with: event) } }
    override func otherMouseUp(with event: NSEvent) { pan = nil }

    func cancelStroke() {
        draft = nil
        pan = nil
        model.status = ""
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let box = picture
        if inline {
            NSColor.windowBackgroundColor.setFill()
            bounds.fill()
        }
        c.saveGState()
        c.setShadow(offset: .zero, blur: 8, color: CGColor(gray: 0, alpha: 0.18))
        c.setFillColor(CGColor(gray: 1, alpha: 1))
        c.fill(box)
        c.restoreGState()
        c.saveGState()
        defer { c.restoreGState() }
        c.clip(to: box)
        c.translateBy(x: box.minX, y: box.minY)
        c.scaleBy(x: factor, y: factor)
        c.saveGState()
        c.interpolationQuality = factor*scale >= 1 ? .none : .high
        c.translateBy(x: 0, y: pixels.height)
        c.scaleBy(x: 1, y: -1)
        c.draw(model.document.base, in: CGRect(origin: .zero, size: pixels))
        c.restoreGState()
        for item in model.document.annotations { item.draw(in: c) }
        if let mark = draft {
            if mark.tool == .crop || mark.tool == .mosaic {
                c.setFillColor(CGColor(gray: 0, alpha: 0.42))
                if mark.tool == .crop { c.addRect(CGRect(origin: .zero, size: pixels)) }
                c.addRect(mark.rect)
                c.fillPath(using: .evenOdd)
                c.setStrokeColor(NSColor.systemCyan.cgColor)
                c.stroke(mark.rect, width: 1.5/factor)
            } else { mark.draw(in: c) }
        } else if !inline, let anchor = model.anchor {
            let mark = model.mark(at: anchor)
            if model.hasText { mark.draw(in: c) }
            else {
                c.setFillColor(mark.color.cgColor)
                c.fill(CGRect(origin: anchor, size: CGSize(width: 2/factor, height: mark.fontSize)))
            }
        }
    }
}
