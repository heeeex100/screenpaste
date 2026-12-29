import AppKit

/// One hit map drives the visible handles, cursor rectangles and mouse gestures.
struct SelectionGrip: Equatable {
    enum Axis { case low, middle, high }
    let x: Axis
    let y: Axis
    static let move = Self(x: .middle, y: .middle)

    static let handles = [Axis.low, .middle, .high].flatMap { x in
        [Axis.low, .middle, .high].map { Self(x: x, y: $0) }
    }.filter { $0 != .move }

    func hitBox(in rect: CGRect) -> CGRect {
        func span(_ axis: Axis, _ minValue: CGFloat, _ length: CGFloat) -> (CGFloat, CGFloat) {
            let inside = min(5, floor(length / 4))
            switch axis {
            case .low: return (minValue - 6, 6 + inside)
            case .middle: return (minValue + inside, length - 2 * inside)
            case .high: return (minValue + length - inside, 6 + inside)
            }
        }
        let (left, width) = span(x, rect.minX, rect.width)
        let (bottom, height) = span(y, rect.minY, rect.height)
        return CGRect(x: left, y: bottom, width: width, height: height)
    }

    func focus(in rect: CGRect, near point: CGPoint) -> CGPoint {
        func position(_ axis: Axis, _ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            switch axis {
            case .low: return low
            case .middle: return min(high, max(low, value))
            case .high: return high
            }
        }
        return CGPoint(x: position(x, point.x, rect.minX, rect.maxX),
                       y: position(y, point.y, rect.minY, rect.maxY))
    }

    /// Always measure from the original grip, even after reaching a screen edge.
    func applying(to rect: CGRect, dx: CGFloat, dy: CGFloat, scale: CGFloat, bounds: CGRect) -> CGRect {
        func axis(_ edge: Axis, _ delta: CGFloat, _ low: CGFloat, _ high: CGFloat,
                  _ lower: CGFloat, _ upper: CGFloat) -> (CGFloat, CGFloat) {
            let d = (delta * scale).rounded() / scale
            let minimum = min(9, high - low)
            switch edge {
            case .low: return (min(high - minimum, max(lower, low + d)), high)
            case .high: return (low, max(low + minimum, min(upper, high + d)))
            case .middle:
                let shift = self == .move ? min(upper - high, max(lower - low, d)) : 0
                return (low + shift, high + shift)
            }
        }
        let (left, right) = axis(x, dx, rect.minX, rect.maxX, bounds.minX, bounds.maxX)
        let (bottom, top) = axis(y, dy, rect.minY, rect.maxY, bounds.minY, bounds.maxY)
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    @MainActor var cursor: NSCursor {
        if self == .move { return .openHand }
        if #available(macOS 15, *) {
            let position: NSCursor.FrameResizePosition = switch (x, y) {
            case (.low, .high): .topLeft
            case (.high, .high): .topRight
            case (.low, .low): .bottomLeft
            case (.high, .low): .bottomRight
            case (.low, .middle): .left
            case (.high, .middle): .right
            case (.middle, .high): .top
            default: .bottom
            }
            return .frameResize(position: position, directions: .all)
        }
        return x == .middle ? .resizeUpDown : (y == .middle ? .resizeLeftRight : .crosshair)
    }
}

/// The snapshot has a top-left pixel origin. Keep the sampled pixel centered
/// when the sample is clipped, without stretching the last rows or columns.
struct CaptureLoupe {
    let frame: CGRect
    let sample: CGRect
    let destination: CGRect
    let pixel: CGRect

    init?(point: CGPoint, selection: CGRect, bounds: CGRect, imageSize: CGSize) {
        let size = CGSize(width: 135, height: 117)
        let gap: CGFloat = 22
        guard bounds.width >= size.width + 2 * gap, bounds.height >= size.height + 2 * gap,
              imageSize.width > 0, imageSize.height > 0 else { return nil }
        func origin(_ value: CGFloat, _ mid: CGFloat, _ length: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
            let before = value - gap - length
            let after = value + gap
            let fitsBefore = before >= low + 6
            let fitsAfter = after + length <= high - 6
            let preferBefore = value < mid ? fitsBefore : !fitsAfter
            let proposed = preferBefore ? before : after
            return min(high - length - 6, max(low + 6, proposed.rounded()))
        }
        frame = CGRect(x: origin(point.x, selection.midX, size.width, bounds.minX, bounds.maxX),
                       y: origin(point.y, selection.midY, size.height, bounds.minY, bounds.maxY),
                       width: size.width, height: size.height)
        // At the right and bottom edges, the first excluded pixel is just
        // beyond the crop. Mark the last included pixel instead.
        let scale = imageSize.width / bounds.width
        let px = (point.x - bounds.minX) * scale
        let py = (bounds.maxY - point.y) * scale
        let column = min(imageSize.width - 1, max(0, point.x == selection.maxX ? ceil(px) - 1 : floor(px)))
        let row = min(imageSize.height - 1, max(0, point.y == selection.minY ? ceil(py) - 1 : floor(py)))
        let region = CGRect(x: column - 12, y: row - 8, width: 25, height: 17)
        sample = region.intersection(CGRect(origin: .zero, size: imageSize))
        let cell: CGFloat = 5
        pixel = CGRect(x: frame.minX + 65, y: frame.minY + 67, width: cell, height: cell)
        destination = CGRect(x: pixel.minX + (sample.minX - column) * cell,
                             y: pixel.minY - (sample.maxY - row - 1) * cell,
                             width: sample.width * cell, height: sample.height * cell)
    }

    @MainActor func draw(image: CGImage, caption: String) {
        guard let context = NSGraphicsContext.current?.cgContext, let crop = image.cropping(to: sample) else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let body = NSBezierPath(roundedRect: frame, xRadius: 13, yRadius: 13)
        context.setShadow(offset: CGSize(width: 0, height: -2), blur: 9, color: NSColor.black.withAlphaComponent(0.4).cgColor)
        NSColor(white: 0.09, alpha: 0.96).setFill()
        body.fill()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        NSColor.white.withAlphaComponent(0.38).setStroke()
        body.stroke()
        let label = NSAttributedString(string: caption, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white
        ])
        label.draw(at: CGPoint(x: frame.midX - label.size().width / 2, y: frame.minY + 6))
        let viewport = CGRect(x: frame.minX + 5, y: frame.minY + 27, width: 125, height: 85)
        NSBezierPath(roundedRect: viewport, xRadius: 8, yRadius: 8).addClip()
        context.interpolationQuality = .none
        context.draw(crop, in: destination)
        let cross = NSBezierPath()
        cross.appendRect(pixel.insetBy(dx: -1, dy: -1))
        for sign: CGFloat in [-1, 1] {
            cross.move(to: CGPoint(x: pixel.midX + sign * 4, y: pixel.midY))
            cross.line(to: CGPoint(x: pixel.midX + sign * 19, y: pixel.midY))
            cross.move(to: CGPoint(x: pixel.midX, y: pixel.midY + sign * 4))
            cross.line(to: CGPoint(x: pixel.midX, y: pixel.midY + sign * 19))
        }
        NSColor.black.withAlphaComponent(0.8).setStroke()
        cross.lineWidth = 3
        cross.stroke()
        NSColor.white.setStroke()
        cross.lineWidth = 1
        cross.stroke()
    }
}
