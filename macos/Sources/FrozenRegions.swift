import CoreGraphics

/// Normalize the frozen display once, off the UI thread. Never sample the overlay.
actor FrozenRegions {
    private let image: CGImage
    private var bitmap: CGContext?

    init(_ image: CGImage) { self.image = image }

    private func normalizedBitmap() -> CGContext? {
        if bitmap == nil {
            guard let context = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            bitmap = context
        }
        return bitmap
    }

    // A pane can start partway through a title drawn over it. Work outside-in
    // so the repaired bounds never extend beyond the enclosing Tab level.
    func protectingTitles(_ frames: [CGRect], in window: CGRect, screen: CGSize) -> [CGRect] {
        var outer = window
        var result: [CGRect] = []
        for frame in frames.reversed() {
            var pane = frame
            if frame.width >= max(180, window.width * 0.45), frame.height >= window.height * 0.55,
               window.maxY - frame.maxY <= 48, outer.maxY > frame.maxY,
               let top = titleTop(frame, limit: outer.maxY, screen: screen) {
                pane.size.height = top - frame.minY
            }
            if pane != outer { result.append(pane) }
            outer = pane
        }
        return result.reversed()
    }

    private func titleTop(_ pane: CGRect, limit: CGFloat, screen: CGSize) -> CGFloat? {
        guard !Task.isCancelled,
              let clip = ScreenshotGeometry.cropRect(selection: pane, screenSize: screen,
                  imageSize: CGSize(width: image.width, height: image.height)),
              let bitmap = normalizedBitmap(), let data = bitmap.data else { return nil }
        let scale = CGFloat(image.width) / screen.width
        let edge = Int(clip.minY)
        let first = max(0, Int(ceil((screen.height - limit) * scale)), edge - Int(24 * scale))
        let padding = max(1, Int(6 * scale))
        guard edge > first else { return nil }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        // Ignore the rounded sides. Look for sparse horizontal changes across
        // the cut, followed by a clear band above. Reject solid rules and noise.
        let inset = Int(8 * scale)
        guard Int(clip.width) > 2 * inset + 1 else { return nil }
        func transitions(_ y: Int) -> Int {
            let row = pixels.advanced(by: y * bitmap.bytesPerRow)
            var count = 0
            for x in (Int(clip.minX) + inset + 1)..<(Int(clip.maxX) - inset) {
                let i = x * 4
                if abs(Int(row[i + 1]) - Int(row[i - 3])) >= 45 { count += 1 }
            }
            return count
        }
        var clear = 0
        for y in stride(from: edge, through: first, by: -1) {
            let count = transitions(y)
            if y == edge && count < 4 { return nil }
            guard count < Int(clip.width) / 4 else { return nil }
            clear = count < 2 ? clear + 1 : 0
            if clear == padding || (y == first && clear >= Int(ceil(2 * scale))) {
                return screen.height - CGFloat(y) / scale
            }
        }
        return nil
    }

    func regions(at point: CGPoint, in window: CGRect, screen: CGSize) -> [CGRect] {
        guard !Task.isCancelled, window.contains(point),
              let clip = ScreenshotGeometry.cropRect(selection: window, screenSize: screen,
                  imageSize: CGSize(width: image.width, height: image.height)) else { return [] }
        let scale = CGFloat(image.width) / screen.width
        let x = Int((point.x * scale).rounded(.down))
        let y = Int(((screen.height - point.y) * scale).rounded(.down))
        guard clip.contains(CGPoint(x: x, y: y)) else { return [] }
        guard !Task.isCancelled, let bitmap = normalizedBitmap(), let data = bitmap.data else { return [] }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let stride = bitmap.bytesPerRow

        // The boundary belongs to the pixel on the right or below. Compare the
        // direction as well as the strength of contrast to reject textured areas.
        func contrast(vertical: Bool, boundary: Int, along: Int) -> Int {
            let i = vertical ? along * stride + boundary * 4 : boundary * stride + along * 4
            let j = i - (vertical ? 4 : stride)
            let r = Int(pixels[i]) - Int(pixels[j])
            let g = Int(pixels[i + 1]) - Int(pixels[j + 1])
            let b = Int(pixels[i + 2]) - Int(pixels[j + 2])
            guard abs(r) + abs(g) + abs(b) >= 30 else { return 0 }
            return r + g + b >= 0 ? 1 : -1
        }

        func continuous(vertical: Bool, boundary: Int, from: Int, to: Int, probe: Bool = false) -> Bool {
            // Allow rounded corners and a short stretch obscured by text.
            let inset = probe ? 0 : min(Int(6 * scale), (to - from) / 8)
            let count = probe ? 16 : 32
            let required = probe ? 10 : 26
            var lighter = 0, darker = 0
            for k in 0..<count {
                let along = from + inset + (to - from - 2 * inset) * (2 * k + 1) / (2 * count)
                let change = contrast(vertical: vertical, boundary: boundary, along: along)
                if change > 0 { lighter += 1 }
                if change < 0 { darker += 1 }
                if max(lighter, darker) >= required { return true }
                if max(lighter, darker) + count - k - 1 < required { return false }
            }
            return false
        }

        // Retain a few alternatives so a line of text through the cursor
        // doesn't prevent finding the enclosing card. Merge thin border strokes.
        func edges(vertical: Bool, direction: Int) -> [Int] {
            let start = vertical ? x : y
            let across = vertical ? y : x
            let low = Int(vertical ? clip.minX : clip.minY)
            let high = Int(vertical ? clip.maxX : clip.maxY)
            let radius = Int(14 * scale)
            let from = max(Int(vertical ? clip.minY : clip.minX), across - radius)
            let to = min(Int(vertical ? clip.maxY : clip.maxX), across + radius + 1)
            var result: [Int] = []
            var pos = start + (direction == 1 ? 1 : 0)
            while pos > low && pos < high && abs(pos - start) <= Int(1600 * scale) {
                defer { pos += direction }
                guard contrast(vertical: vertical, boundary: pos, along: across) != 0 else { continue }
                guard continuous(vertical: vertical, boundary: pos, from: from, to: to, probe: true) else { continue }
                if let last = result.last, abs(pos - last) <= Int(2 * scale) {
                    result[result.count - 1] = pos
                } else if result.count < 4 {
                    result.append(pos)
                } else { break }
            }
            return result
        }

        let left = edges(vertical: true, direction: -1)
        let right = edges(vertical: true, direction: 1)
        guard !left.isEmpty, !right.isEmpty else { return [] }
        let top = edges(vertical: false, direction: -1)
        let bottom = edges(vertical: false, direction: 1)
        var matches: [CGRect] = []
        for l in left {
            for r in right where CGFloat(r - l) >= 32 * scale {
                for t in top where continuous(vertical: false, boundary: t, from: l, to: r) {
                    for b in bottom where CGFloat(b - t) >= 18 * scale {
                        let area = CGFloat(r - l) * CGFloat(b - t)
                        guard area <= clip.width * clip.height * 0.8,
                              continuous(vertical: false, boundary: b, from: l, to: r),
                              continuous(vertical: true, boundary: l, from: t, to: b),
                              continuous(vertical: true, boundary: r, from: t, to: b) else { continue }
                        let rect = CGRect(x: CGFloat(l) / scale, y: screen.height - CGFloat(b) / scale,
                                          width: CGFloat(r - l) / scale, height: CGFloat(b - t) / scale)
                        if window.contains(rect), rect.contains(point) { matches.append(rect) }
                    }
                }
            }
        }
        // Don't promote adjacent table cells or nearly identical outlines.
        let sorted = matches.sorted { $0.width * $0.height < $1.width * $1.height }
        var levels: [CGRect] = []
        for rect in sorted {
            if let inner = levels.last, !rect.insetBy(dx: 4, dy: 4).contains(inner) { continue }
            levels.append(rect)
        }
        return levels
    }
}
