import CoreGraphics
import Foundation

/// Match complete RGBA rows, never a sampled strip. Keep only the last frame and new rows.
struct ScrollStitcher {
    enum Step: Equatable { case same, added, unmatched, limit }
    let width: Int
    let frameHeight: Int
    private(set) var height: Int
    private var parts: [Data]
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
        parts = [pixels]
    }

    private static func pixels(_ image: CGImage) throws -> Data {
        let copy = try PinImages.copy(image)
        guard let data = copy.dataProvider?.data else { throw PinContentError.copyFailed }
        return data as Data
    }

    mutating func undoLastPart() {
        guard parts.count > 1 else { return }
        height -= parts.removeLast().count / (width * 4)
        previous = nil
    }

    // After an undo the last viewport may span several parts. Rebuild only that
    // suffix on the append worker, even when multiple steps were undone.
    private func lastFrame() -> Data {
        if parts.count == 1 { return parts[0] }
        let size = frameHeight * width * 4
        var start = parts.endIndex
        var remaining = size
        while remaining > 0 {
            start -= 1
            remaining -= parts[start].count
        }
        var pixels = Data(capacity: size)
        pixels.append(parts[start].dropFirst(-remaining))
        for part in parts[(start + 1)...] { pixels.append(part) }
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

    private mutating func append(pixels next: Data) -> Step {
        let previous = self.previous ?? lastFrame()
        guard previous != next else { return .same }
        let stride = width * 4, rows = frameHeight, minimum = max(24, rows / 5)
        let overlap = previous.withUnsafeBytes { (old: UnsafeRawBufferPointer) in
            next.withUnsafeBytes { (new: UnsafeRawBufferPointer) -> Int in
                func equal(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ index: Int) -> Bool {
                    memcmp(buffer.baseAddress! + row * stride, new.baseAddress! + index * stride, stride) == 0
                }
                // KMP prefix lengths also identify ambiguous matches in repeating content.
                var prefix = [Int](repeating: 0, count: rows)
                func advance(_ buffer: UnsafeRawBufferPointer, _ row: Int, _ length: Int) -> Int {
                    var n = length
                    while n > 0 && !equal(buffer, row, n) { n = prefix[n - 1] }
                    return equal(buffer, row, n) ? n + 1 : 0
                }
                for i in 1..<rows { prefix[i] = advance(new, i, prefix[i - 1]) }
                var matched = 0
                for i in 0..<rows { matched = advance(old, i, matched) }
                guard matched >= minimum, prefix[matched - 1] < minimum else { return 0 }
                var changes = 0
                for i in 1..<matched where !equal(new, i, i - 1) {
                    changes += 1
                    if changes == 6 { return matched }
                }
                return 0
            }
        }
        guard overlap > 0 else { return .unmatched }
        let total = height + rows - overlap
        guard Self.fits(width: width, height: total) else { return .limit }
        parts.append(next.subdata(in: overlap * stride..<next.count))
        self.previous = next
        height = total
        return .added
    }

    func finish() throws -> CGImage {
        var bytes = Data(capacity: width * height * 4)
        for part in parts { bytes.append(part) }
        guard let provider = CGDataProvider(data: bytes as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw PinContentError.copyFailed }
        return image
    }
}
