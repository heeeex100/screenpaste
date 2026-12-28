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
    private var headerRows = 0
    private var parts: [Part]
    var outputWidth: Int { width - (scrollbar?.width ?? 0) }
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
        height -= parts.removeLast().rows.count / (width * 4)
        if count == 1 {
            headerRows = 0
            scrollbar = nil
        }
        previous = nil
    }

    // After an undo the last viewport may span several parts. Rebuild only that
    // suffix on the append worker, even when multiple steps were undone.
    private func lastFrame() -> Data {
        if parts.count == 1 { return parts[0].rows }
        let size = frameHeight * width * 4
        var start = parts.endIndex
        var remaining = size
        while remaining > 0 {
            start -= 1
            remaining -= parts[start].rows.count
        }
        var pixels = Data(capacity: size)
        pixels.append(parts[start].rows.dropFirst(-remaining))
        for part in parts[(start + 1)...] { pixels.append(part.rows) }
        // The suffix contains body rows where a fixed header would have been.
        // Scrollbar pixels are excluded from comparisons once a track is verified.
        if headerRows > 0 {
            let end = headerRows * width * 4
            pixels.replaceSubrange(0..<end, with: parts[0].rows.prefix(end))
        }
        return pixels
    }

    mutating func append(_ image: CGImage) throws -> Step {
        guard image.width == width, image.height == frameHeight else { return .unmatched }
        return try append(pixels: Self.pixels(image))
    }

    // Keep only one candidate. Never compare a moving frame against the seam.
    struct Sampler {
        private var candidate: Data?
        private var settled = false

        mutating func observe(_ image: CGImage, into stitcher: inout ScrollStitcher) throws -> Step? {
            guard image.width == stitcher.width, image.height == stitcher.frameHeight else {
                throw PinContentError.copyFailed
            }
            let pixels = try ScrollStitcher.pixels(image)
            guard pixels == candidate else {
                candidate = pixels
                settled = false
                return nil
            }
            guard !settled else { return nil }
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

    private mutating func append(pixels next: Data) -> Step {
        let previous = self.previous ?? lastFrame()
        guard previous != next else { return .same }

        // Lock the content width at the first seam. A later change must never
        // silently trim previously accepted content.
        var rail = scrollbar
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
        }

        let stride = width * 4
        let compared = (width - (rail?.width ?? 0)) * 4
        let seam = previous.withUnsafeBytes { (old: UnsafeRawBufferPointer) in
            next.withUnsafeBytes { (new: UnsafeRawBufferPointer) -> (skip: Int, header: Int)? in
                func equal(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ index: Int) -> Bool {
                    memcmp(buffer.baseAddress! + row * stride, new.baseAddress! + index * stride, compared) == 0
                }
                var top = 0
                while top < frameHeight && equal(old, top, top) { top += 1 }
                if top == frameHeight { return (frameHeight, 0) }
                if count == 1, let overlap = match(start: 0, old: old, new: new, equal: equal) {
                    return (overlap, 0)
                }
                if count == 1 && !(6...frameHeight / 3).contains(top) { return nil }
                let header = count == 1 ? top : headerRows
                guard top >= header,
                      let overlap = match(start: header, old: old, new: new, equal: equal) else { return nil }
                // Shared whitespace at the start of the body is still scrolling content.
                var fixed = header
                let offset = frameHeight - header - overlap
                while count == 1 && fixed > 0 && equal(old, fixed + offset - 1, fixed - 1) { fixed -= 1 }
                return (header + overlap, fixed)
            }
        }
        guard let seam else { return .unmatched }
        guard seam.skip < frameHeight else { return .same }
        let total = height + frameHeight - seam.skip
        guard Self.fits(width: width, height: total) else { return .limit }
        headerRows = seam.header
        scrollbar = rail
        parts.append(Part(rows: next.subdata(in: seam.skip * stride..<next.count), thumbTop: thumbTop))
        self.previous = next
        height = total
        return .added
    }

    // KMP on every body row. Fixed rows never count toward the minimum overlap.
    private func match(start: Int, old: UnsafeRawBufferPointer, new: UnsafeRawBufferPointer,
                       equal: (UnsafeRawBufferPointer, Int, Int) -> Bool) -> Int? {
        let rows = frameHeight - start
        let minimum = max(24, frameHeight / 5)
        var prefix = [Int](repeating: 0, count: rows)
        func advance(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ length: Int) -> Int {
            var n = length
            while n > 0 && !equal(buffer, row, start + n) { n = prefix[n - 1] }
            return equal(buffer, row, start + n) ? n + 1 : 0
        }
        for i in 1..<rows { prefix[i] = advance(new, start + i, prefix[i - 1]) }
        var matched = 0
        for i in start..<frameHeight { matched = advance(old, i, matched) }
        guard matched >= minimum, prefix[matched - 1] < minimum else { return nil }
        var changes = 0
        for i in 1..<matched where !equal(new, start + i, start + i - 1) {
            changes += 1
            if changes == 6 { return matched }
        }
        return nil
    }

    func finish() throws -> CGImage {
        let sourceStride = width * 4
        var bytes = Data(capacity: outputWidth * height * 4)
        for part in parts {
            if scrollbar == nil {
                bytes.append(part.rows)
            } else {
                for offset in stride(from: 0, to: part.rows.count, by: sourceStride) {
                    bytes.append(part.rows[offset..<(offset + outputWidth * 4)])
                }
            }
        }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: outputWidth, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: outputWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PinContentError.copyFailed }
        return image
    }
}
