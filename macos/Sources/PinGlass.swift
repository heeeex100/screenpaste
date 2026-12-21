import AppKit

/// Keep the image above the system material so it never blurs the captured pixels.
final class PinGlass: NSView {
    static let radius: CGFloat = 10
    let picture: NSImageView = RefractingPicture()

    init(image: NSImage, frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        let material = Self.material(in: bounds)
        material.autoresizingMask = [.width, .height]
        addSubview(material)
        picture.wantsLayer = true
        picture.layer?.cornerRadius = Self.radius
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.image = image
        picture.imageScaling = .scaleAxesIndependently
        picture.frame = bounds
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
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        return blur
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Keep the source image intact for Live Text. Only the display bends near the edge.
private final class RefractingPicture: NSImageView {
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let source = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = NSGraphicsContext.current?.cgContext,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
              min(bounds.width, bounds.height) >= 24 else {
            super.draw(dirtyRect)
            return
        }
        let scale = window?.backingScaleFactor ?? 1
        let depth: CGFloat = 6
        let steps = Int(depth * scale)
        // Disjoint pixel-aligned bands avoid seams and keep the centre at its original scale.
        context.saveGState()
        context.setShouldAntialias(false)
        let reflection = NSGradient(colors: [.white, .white.withAlphaComponent(0), .white.withAlphaComponent(0),
                                              .white.withAlphaComponent(0.6)])
        for i in 0...steps {
            let inset = CGFloat(i) / scale
            let outer = bounds.insetBy(dx: inset, dy: inset)
            guard outer.intersects(dirtyRect) else { continue }
            context.saveGState()
            context.addRect(outer)
            if i < steps { context.addRect(outer.insetBy(dx: 1 / scale, dy: 1 / scale)) }
            context.clip(using: .evenOdd)
            let t = max(0, 1 - (inset + 0.5 / scale) / depth)
            let bend = 2.6 * t * t
            context.interpolationQuality = i == steps ? .default : .low
            context.setAlpha(1 - 0.82 * t * t * t)
            context.draw(source, in: bounds.insetBy(dx: -bend, dy: -bend))
            if i < steps {
                context.setAlpha(0.36 * pow(t, 5))
                reflection?.draw(in: bounds, angle: -55)
            }
            context.restoreGState()
        }
        context.restoreGState()
        drawSheen(in: context)
    }

    // A broad reflection on the surface, with no resampling of the text underneath.
    private func drawSheen(in context: CGContext) {
        let light = NSColor.white
        let shade = NSColor(srgbRed: 0.16, green: 0.34, blue: 0.54, alpha: 1)
        let reflection = NSGradient(colorsAndLocations:
            (light.withAlphaComponent(0.09), 0),
            (light.withAlphaComponent(0.025), 0.15),
            (light.withAlphaComponent(0.095), 0.32),
            (shade.withAlphaComponent(0.075), 0.41),
            (shade.withAlphaComponent(0.015), 0.66),
            (light.withAlphaComponent(0.055), 0.88),
            (shade.withAlphaComponent(0.08), 1))
        context.saveGState()
        context.setBlendMode(.sourceAtop)
        reflection?.draw(in: bounds, angle: -32)
        context.restoreGState()
    }
}
