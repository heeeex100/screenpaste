import AppKit

/// Keep the image above the system material so it never blurs the captured pixels.
final class PinGlass: NSView {
    static let margin: CGFloat = 4
    static let radius: CGFloat = 12
    let picture = NSImageView()

    init(image: NSImage, frame: CGRect) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        let material = Self.material(in: bounds)
        material.autoresizingMask = [.width, .height]
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        material.alphaValue = reduceTransparency ? 1 : 0.8
        addSubview(material)
        if !reduceTransparency {
            let glint = PinEdgeHighlight(frame: bounds)
            glint.autoresizingMask = [.width, .height]
            addSubview(glint)
        }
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
        blur.layer?.cornerCurve = .continuous
        blur.layer?.masksToBounds = true
        return blur
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// One soft reflection on the outside of the material. Never sample the screenshot.
private final class PinEdgeHighlight: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let width: CGFloat = 0.8
        let rect = bounds.insetBy(dx: width / 2, dy: width / 2)
        let radius = min(PinGlass.radius - width / 2, rect.width / 2, rect.height / 2)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setLineWidth(width)
        context.replacePathWithStrokedPath()
        context.clip()
        let white = NSColor.white
        NSGradient(colors: [white.withAlphaComponent(0.40), white.withAlphaComponent(0.08),
                            white.withAlphaComponent(0.02), white.withAlphaComponent(0.22)])?
            .draw(in: bounds, angle: -55)
    }
}
