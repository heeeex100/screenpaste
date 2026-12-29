import CoreGraphics
import Foundation

/// Match complete content rows. Keep original pixels so undo can restore the full first frame.
struct ScrollStitcher {
    enum Step: Equatable { case same, added, unmatched, limit }
    let width: Int
    let frameHeight: Int
    private(set) var height: Int
    // Store the slider position per step, but share its pixel template.
    private struct Part {
        let rows: Data
        let thumbTop: Int
    }
    private var scrollbar: Scrollbar?
    private var overlay: ScrollOverlay?
    private var compactHeader: Data?
    private(set) var shortOverlap: Int?
    private var headerRows = 0
    private var footerRows = 0
    private var parts: [Part]
    var outputWidth: Int { width - (scrollbar?.width ?? overlay?.width ?? 0) }
    private var previous: Data?
    var count: Int { parts.count }

    static func fits(width: Int, height: Int) -> Bool {
        height > 0 && height <= 32_000 && width > 0 && width <= 32_000_000 / height
    }

    init(_ first: CGImage) throws {
        guard first.height >= 30, Self.fits(width: first.width, height: first.height) else {
            throw TranslationError.message("请框选高度至少 30 像素、总计不超过 3200 万像素的区域。")
        }
        width = first.width
        height = first.height
        frameHeight = first.height
        let pixels = try Self.pixels(first)
        previous = pixels
        parts = [Part(rows: pixels, thumbTop: 0)]
    }

    private static func pixels(_ image: CGImage) throws -> Data {
        let copy = try PinImages.copy(image)
        guard let data = copy.dataProvider?.data else { throw PinContentError.copyFailed }
        return data as Data
    }

    mutating func undoLastPart() {
        guard parts.count > 1 else { return }
        shortOverlap = nil
        height -= parts.removeLast().rows.count / (width * 4)
        if count == 1 {
            headerRows = 0
            footerRows = 0
            scrollbar = nil
            overlay = nil
            compactHeader = nil
        }
        previous = nil
    }

    // Only the first part includes the fixed bars. All later parts store new body rows.
    private var header: Data { parts[0].rows.prefix(headerRows * width * 4) }
    private var footer: Data { parts[0].rows.suffix(footerRows * width * 4) }

    private func body(_ index: Int) -> Data {
        if index != 0 { return parts[index].rows }
        return parts[0].rows.dropFirst(headerRows * width * 4).dropLast(footerRows * width * 4)
    }

    // After an undo the last viewport may span several parts. Rebuild only that
    // suffix on the append worker, even when multiple steps were undone.
    private func lastFrame() -> Data {
        if parts.count == 1 { return parts[0].rows }
        let size = frameHeight * width * 4
        var start = parts.endIndex
        var remaining = size - header.count - footer.count
        while remaining > 0 {
            start -= 1
            remaining -= body(start).count
        }
        var pixels = Data(capacity: size)
        pixels.append(compactHeader ?? header)
        pixels.append(body(start).dropFirst(-remaining))
        for part in parts[(start + 1)...] { pixels.append(part.rows) }
        pixels.append(footer)
        return pixels
    }

    mutating func append(_ image: CGImage) throws -> Step {
        shortOverlap = nil
        guard image.width == width, image.height == frameHeight else { return .unmatched }
        return try append(pixels: Self.pixels(image))
    }

    private var minimumOverlap: Int { max(24, frameHeight / 5) }

    /// Pixel rows measured from the top of the viewport, not the stitched image.
    struct Guide: Equatable {
        let origin: Int
        let target: Int
        let height: Int
    }

    var guide: Guide {
        let body = frameHeight - headerRows - footerRows
        // Leave room for unknown fixed bars on the first scroll.
        let travel = min(body / (count == 1 ? 3 : 2), max(0, body - minimumOverlap) * 3 / 4)
        let target = headerRows + (body - travel) / 2
        return Guide(origin: target + travel, target: target, height: frameHeight)
    }

    // The guide is advisory. Follow a unique, detailed strip near the dot
    // without changing the stitcher or running seam detection on moving frames.
    private func trackedRow(in pixels: Data) -> Int? {
        guard let previous else { return nil }
        let anchor = guide.origin
        let radius = min(64, (guide.target - headerRows) * 3 / 4, frameHeight - footerRows - anchor)
        guard radius >= 6 else { return nil }
        let stride = width * 4
        let compared = (width - min(32, width / 12)) * 4
        return previous.withUnsafeBytes { (old: UnsafeRawBufferPointer) -> Int? in
            let source = old.baseAddress! + (anchor - radius) * stride
            // Probe a changing row first. The anchor itself often falls on a blank line.
            let changes = (1..<(radius * 2)).filter { i in
                memcmp(source + (i - 1) * stride, source + i * stride, compared) != 0
            }
            guard changes.count >= 6 else { return nil }
            let probe = changes[changes.count / 2] * stride
            func locate(_ buffer: UnsafeRawBufferPointer) -> Int? {
                var match: Int?
                for row in (headerRows + radius)...(frameHeight - footerRows - radius) {
                    let candidate = buffer.baseAddress! + (row - radius) * stride
                    guard memcmp(source + probe, candidate + probe, compared) == 0,
                          (0..<(radius * 2)).allSatisfy({
                              memcmp(source + $0 * stride, candidate + $0 * stride, compared) == 0
                          }) else { continue }
                    guard match == nil else { return nil }
                    match = row
                }
                return match
            }
            guard locate(old) == anchor,
                  let row = pixels.withUnsafeBytes({ locate($0) }), row < anchor else { return nil }
            return row
        }
    }

    // Keep only one candidate. Never compare a moving frame against the seam.
    struct Sampler {
        private var candidate: Data?
        private(set) var settled = false
        private(set) var trackedRow: Int?

        mutating func observe(_ image: CGImage, into stitcher: inout ScrollStitcher) throws -> Step? {
            guard image.width == stitcher.width, image.height == stitcher.frameHeight else {
                throw PinContentError.copyFailed
            }
            let pixels = try ScrollStitcher.pixels(image)
            guard pixels == candidate else {
                trackedRow = stitcher.trackedRow(in: pixels)
                candidate = pixels
                settled = false
                return nil
            }
            guard !settled else { return nil }
            trackedRow = nil
            settled = true
            return stitcher.append(pixels: pixels)
        }
    }

    // Only remove a narrow solid track if the very same thumb moves down.
    // Compare the entire shape, including antialiased corners and right padding.
    private struct Scrollbar: Equatable {
        let width: Int
        let background: UInt32
        let thumb: Data

        static func detect(_ data: Data, width: Int, height: Int) -> (bar: Self, top: Int)? {
            let limit = min(32, width / 12)
            guard limit >= 3 else { return nil }
            return data.withUnsafeBytes { raw -> (Self, Int)? in
                let pixels = raw.bindMemory(to: UInt32.self)
                func pixel(_ x: Int, _ y: Int) -> UInt32 { pixels[y * width + x] }
                let right = width - 1
                // A thumb shorter than half the viewport covers at most one sample.
                let bg = pixel(right, 0) == pixel(right, height / 2) ? pixel(right, 0) : pixel(right, height - 1)
                var padding = 0, columns = 0, top = height, bottom = 0
                for x in stride(from: right, through: right - limit, by: -1) {
                    guard let start = (0..<height).first(where: { pixel(x, $0) != bg }) else {
                        if columns > 0 { break }
                        padding += 1
                        continue
                    }
                    let end = (start..<height).first(where: { pixel(x, $0) == bg }) ?? height
                    guard end - start >= 6, (end - start) * 2 < height,
                          (end..<height).allSatisfy({ pixel(x, $0) == bg }) else { break }
                    top = min(top, start)
                    bottom = max(bottom, end)
                    columns += 1
                }
                let inset = columns + padding
                guard columns >= 3, inset <= limit, bottom - top >= columns,
                      (bottom - top) * 2 < height else { return nil }
                let left = width - inset
                let middle = (top + bottom) / 2
                let fill = pixel(left, middle)
                guard fill != bg, (left..<(width - padding)).allSatisfy({ pixel($0, middle) == fill })
                else { return nil }
                var thumb = Data(capacity: inset * (bottom - top) * 4)
                for y in top..<bottom {
                    thumb.append(data[((y * width + left) * 4)..<((y + 1) * width * 4)])
                }
                return (Self(width: inset, background: bg, thumb: thumb), top)
            }
        }
    }

    private struct Seam {
        let added: Range<Int>
        let header: Int
        let footer: Int
        var collapsed = false
    }

    private mutating func append(pixels next: Data) -> Step {
        shortOverlap = nil
        let previous = self.previous ?? lastFrame()
        guard previous != next else { return .same }

        // Lock the content width at the first seam. A later change must never
        // silently trim previously accepted content.
        var rail = scrollbar
        var floating = overlay
        var thumbTop = 0
        if let rail {
            guard let current = Scrollbar.detect(next, width: width, height: frameHeight),
                  current.bar == rail, current.top >= parts[parts.count - 1].thumbTop else { return .unmatched }
            thumbTop = current.top
        } else if count == 1,
                  let current = Scrollbar.detect(next, width: width, height: frameHeight),
                  let old = Scrollbar.detect(previous, width: width, height: frameHeight),
                  current.bar == old.bar, current.top > old.top {
            rail = current.bar
            thumbTop = current.top
        } else if let floating {
            thumbTop = parts[parts.count - 1].thumbTop
            switch ScrollOverlay.detect(next, width: width, height: frameHeight) {
            case .clear: break
            case let .visible(bar, top) where bar == floating && top >= thumbTop: thumbTop = top
            default: return .unmatched
            }
        } else if count == 1,
                  case let .visible(bar, top) = ScrollOverlay.detect(next, width: width, height: frameHeight),
                  case let .visible(old, origin) = ScrollOverlay.detect(previous, width: width, height: frameHeight),
                  bar == old, top > origin {
            floating = bar
            thumbTop = top
        }

        var insufficient: Int?
        let stride = width * 4
        let compared = (width - (rail?.width ?? floating?.width ?? 0)) * 4
        let seam = previous.withUnsafeBytes { (old: UnsafeRawBufferPointer) in
            next.withUnsafeBytes { (new: UnsafeRawBufferPointer) -> Seam? in
                func equal(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ index: Int) -> Bool {
                    memcmp(buffer.baseAddress! + row * stride, new.baseAddress! + index * stride, compared) == 0
                }
                var top = 0
                while top < frameHeight && equal(old, top, top) { top += 1 }
                if top == frameHeight { return Seam(added: 0..<0, header: 0, footer: 0) }

                func find(header: Int, footer: Int, removed: Int = 0) -> Seam? {
                    var end = frameHeight - footer
                    guard let overlap = match(rows: header..<end, old: old, new: new, removed: removed, insufficient: &insufficient, equal: equal)
                    else { return nil }
                    let offset = end - header - overlap
                    var start = header
                    if count == 1 && removed == 0 {
                        // Extend the alignment across shared whitespace at either edge.
                        while start > 0 && equal(old, start + offset - 1, start - 1) { start -= 1 }
                        while end < frameHeight && equal(old, end, end - offset) { end += 1 }
                    }
                    return Seam(added: (end - offset)..<end, header: start, footer: frameHeight - end, collapsed: removed > 0)
                }

                if count == 1, let full = find(header: 0, footer: 0) { return full }
                var bottom = 0
                while bottom < frameHeight - top {
                    let row = frameHeight - bottom - 1
                    guard equal(old, row, row) else { break }
                    bottom += 1
                }
                if count > 1 {
                    guard top >= headerRows, bottom >= footerRows else { return nil }
                    return find(header: headerRows, footer: footerRows)
                }
                let fixed = 6...frameHeight / 3
                if fixed.contains(top), let upper = find(header: top, footer: 0) { return upper }
                if fixed.contains(bottom) {
                    if let lower = find(header: 0, footer: bottom) { return lower }
                    if fixed.contains(top), let both = find(header: top, footer: bottom) { return both }
                }
                // A compact navbar can remove uniform padding immediately
                // above its divider. Never search arbitrary offsets in the body.
                guard fixed.contains(top), width >= 32 else { return nil }
                func solid(_ buffer: UnsafeRawBufferPointer, _ y: Int) -> Bool {
                    let row = buffer.baseAddress! + y * stride
                    return memcmp(row, row + 4, compared - 4) == 0
                }
                guard solid(new, top), solid(new, top - 1),
                      (1...4).allSatisfy({ equal(old, top - $0, top - 1) }) else { return nil }
                var divider = top
                while divider < fixed.upperBound && equal(old, divider, top - 1) { divider += 1 }
                let removed = divider - top
                guard removed >= 4, equal(old, divider, top) else { return nil }
                var bar = top + 1
                while bar < top + 3 && equal(new, bar, top) && equal(old, bar + removed, top) { bar += 1 }
                guard fixed.contains(bar + removed) else { return nil }
                if let upper = find(header: bar, footer: 0, removed: removed) { return upper }
                return fixed.contains(bottom) ? find(header: bar, footer: bottom, removed: removed) : nil
            }
        }
        guard let seam else { shortOverlap = insufficient; return .unmatched }
        guard !seam.added.isEmpty else { return .same }
        let total = height + seam.added.count
        guard Self.fits(width: width, height: total) else { return .limit }
        headerRows = seam.header
        footerRows = seam.footer
        if count == 1 && seam.collapsed { compactHeader = next.prefix(seam.header * stride) }
        overlay = floating
        scrollbar = rail
        let range = (seam.added.lowerBound * stride)..<(seam.added.upperBound * stride)
        parts.append(Part(rows: next.subdata(in: range), thumbTop: thumbTop))
        self.previous = next
        height = total
        return .added
    }

    // KMP on every body row. Fixed rows never count toward the minimum overlap.
    private func match(rows: Range<Int>, old: UnsafeRawBufferPointer, new: UnsafeRawBufferPointer,
                       removed: Int, insufficient: inout Int?,
                       equal: (UnsafeRawBufferPointer, Int, Int) -> Bool) -> Int? {
        let start = rows.lowerBound
        let minimum = minimumOverlap
        guard rows.count > minimum else { return nil }
        var prefix = [Int](repeating: 0, count: rows.count)
        func advance(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ length: Int) -> Int {
            var n = length
            while n > 0 && !equal(buffer, row, start + n) { n = prefix[n - 1] }
            return equal(buffer, row, start + n) ? n + 1 : 0
        }
        for i in 1..<rows.count { prefix[i] = advance(new, start + i, prefix[i - 1]) }
        var matched = 0
        for i in rows.dropFirst(removed) { matched = advance(old, i, matched) }
        guard matched >= 8, prefix[matched - 1] < (matched < minimum ? 8 : minimum) else { return nil }
        var changes = 0
        for i in 1..<matched where !equal(new, start + i, start + i - 1) {
            changes += 1
            if changes == 6 {
                if matched >= minimum { return matched }
                insufficient = max(insufficient ?? 0, matched)
                return nil
            }
        }
        return nil
    }

    struct Preview {
        let image: CGImage
        /// Fraction measured from the top, before adding any view padding.
        let seam: CGFloat?
    }

    var addedRows: Int { count > 1 ? parts[count - 1].rows.count / (width * 4) : 0 }

    func preview() throws -> Preview {
        // Show the bottom on the first frame, then center on the newest join.
        // Bound the intermediate crop even for very wide Retina captures.
        let targetWidth = 624 // 312 points between the markers at 2×
        let visible = min(height, max(48, outputWidth * 288 / targetWidth), max(2, 4_000_000 / outputWidth))
        let join = height - footerRows - addedRows
        let start = min(height - visible, max(0, join - visible / 2))
        let seam = count > 1 ? CGFloat(join - start) / CGFloat(visible) : nil
        let crop = try render(start..<(start + visible))
        guard crop.width > targetWidth else { return Preview(image: crop, seam: seam) }
        let scaledHeight = max(1, Int((CGFloat(visible * targetWidth) / CGFloat(outputWidth)).rounded()))
        guard let context = CGContext(data: nil, width: targetWidth, height: scaledHeight,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PinContentError.copyFailed
        }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: targetWidth, height: scaledHeight))
        guard let image = context.makeImage() else { throw PinContentError.copyFailed }
        return Preview(image: image, seam: seam)
    }

    func finish() throws -> CGImage { try render(0..<height) }

    private func render(_ range: Range<Int>) throws -> CGImage {
        let sourceStride = width * 4
        var bytes = Data(capacity: outputWidth * range.count * 4)
        var offset = 0
        func append(_ part: Data) {
            let end = offset + part.count / sourceStride
            defer { offset = end }
            guard end > range.lowerBound, offset < range.upperBound else { return }
            let lower = part.startIndex + max(0, range.lowerBound - offset) * sourceStride
            let upper = part.startIndex + (min(end, range.upperBound) - offset) * sourceStride
            let rows = part[lower..<upper]
            if outputWidth == width {
                bytes.append(rows)
            } else {
                for offset in stride(from: rows.startIndex, to: rows.endIndex, by: sourceStride) {
                    bytes.append(rows[offset..<(offset + outputWidth * 4)])
                }
            }
        }
        append(header)
        for index in parts.indices { append(body(index)) }
        append(footer)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: outputWidth, height: range.count, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: outputWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PinContentError.copyFailed }
        return image
    }
}
