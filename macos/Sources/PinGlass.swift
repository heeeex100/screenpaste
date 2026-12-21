import AppKit

/// Keep the image above the system material so it never blurs the captured pixels.
final class PinGlass: NSView {
    static let margin: CGFloat = 8
    static let radius: CGFloat = 15
    let picture = NSImageView()

    init(image: NSImage, frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        let material = Self.material(in: bounds)
        material.autoresizingMask = [.width, .height]
        material.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : 0.6
        addSubview(material)
        addSubview(PinBevel(image: image, frame: bounds))
        picture.wantsLayer = true
        picture.layer?.cornerRadius = Self.radius - Self.margin
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.image = image
        picture.imageScaling = .scaleAxesIndependently
        picture.frame = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
    }

    private static func material(in bounds: CGRect) -> NSView {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.style = .clear
            glass.cornerRadius = radius
            return glass
        }
        #endif
        let blur = NSVisualEffectView(frame: bounds)
        blur.material = .popover
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = radius
        blur.layer?.masksToBounds = true
        return blur
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Optical highlights and a narrow reflection of the inner edge, confined to the glass.
/// No backdrop pixels are read back or kept when the pin moves.
private final class PinBevel: NSView {
    let image: NSImage
    init(image: NSImage, frame: CGRect) {
        self.image = image
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let margin = PinGlass.margin
        let inner = bounds.insetBy(dx: margin, dy: margin)
        guard !inner.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let radius = min(PinGlass.radius, bounds.width/2, bounds.height/2)
        let outer = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)
        outer.addClip()

        // Compress a mirrored slice of the pin along the inner lip.
        let depth = min(4, inner.width/3, inner.height/3)
        if depth > 0 {
            for edge in [CGRectEdge.minXEdge, .maxXEdge, .minYEdge, .maxYEdge] {
                let horizontal = edge == .minYEdge || edge == .maxYEdge
                let high = edge == .maxYEdge || edge == .maxXEdge
                let axis = horizontal ? (high ? inner.maxY : inner.minY) : (high ? inner.maxX : inner.minX)
                let strip = CGRect(x: horizontal ? inner.minX : axis - (high ? 0 : depth),
                                   y: horizontal ? axis - (high ? 0 : depth) : inner.minY,
                                   width: horizontal ? inner.width : depth,
                                   height: horizontal ? depth : inner.height)
                context.saveGState()
                context.addPath(CGPath(roundedRect: strip, cornerWidth: depth/2, cornerHeight: depth/2, transform: nil))
                context.clip()
                context.translateBy(x: horizontal ? 0 : axis, y: horizontal ? axis : 0)
                context.scaleBy(x: horizontal ? 1 : -0.36, y: horizontal ? -0.36 : 1)
                context.translateBy(x: horizontal ? 0 : -axis, y: horizontal ? -axis : 0)
                image.draw(in: inner, from: .zero, operation: .sourceOver, fraction: 0.16)
                context.restoreGState()
            }
        }

        // The two faces catch light from opposite directions. Ramps are in points,
        // independent of the backing display's pixel density.
        let steps = Int(margin * 2)
        for step in 0..<steps {
            let inset = (CGFloat(step) + 0.5) / 2
            let t = inset / margin
            let r = radius - inset
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: r, yRadius: r)
            let highlight = 0.79 * exp(-pow((t-0.11)/0.105, 2)) + 0.035
            let shade = 0.29 * exp(-pow((t-0.88)/0.18, 2))
            let top = NSColor.white.withAlphaComponent(highlight)
            let bottom = NSColor.black.withAlphaComponent(0.23 * exp(-pow((t-0.21)/0.21, 2)))
            context.saveGState()
            context.addPath(path.cgPath)
            context.setLineWidth(0.55)
            context.replacePathWithStrokedPath()
            context.clip()
            NSGradient(colors: [top, .white.withAlphaComponent(highlight * 0.6), .clear, bottom])?
                .draw(in: bounds, angle: -64)
            if shade > 0.002 {
                NSGradient(starting: .black.withAlphaComponent(shade), ending: .white.withAlphaComponent(shade))?
                    .draw(in: bounds, angle: -68)
            }
            context.restoreGState()
        }
    }
}
