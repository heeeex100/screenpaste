import Foundation

/// A rounded, translucent dark thumb over a locally flat right margin.
/// Keep only its geometry. Background colors can change on every scanline.
struct ScrollOverlay: Equatable {
    let width: Int
    let spans: [Int]

    enum Sample {
        case clear
        case visible(ScrollOverlay, top: Int)
    }

    static func detect(_ data: Data, width: Int, height: Int) -> Sample? {
        let limit = min(32, width / 12)
        guard limit >= 5 else { return nil }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Sample? in
            let pixels = raw.bindMemory(to: UInt32.self)
            var spans = [Int]()
            var first = 0, center = 0, widest = 0
            var ratio: Double?
            var initialFill: UInt32?
            var varied = false
            for y in 0..<height {
                let end = (y + 1) * width
                let background = pixels[end - limit - 1]
                guard let left = (end - limit..<end).first(where: { pixels[$0] != background }) else { continue }
                let right = (left..<end).last(where: { pixels[$0] != background })!
                let span = right - left + 1
                if spans.isEmpty {
                    first = y
                    center = (end - left) + (end - right)
                }
                guard y == first + spans.count, right < end - 1,
                      (end - left) + (end - right) == center else { return nil }
                let fill = pixels[(left + right) / 2]
                if initialFill == nil { initialFill = fill }
                if initialFill != fill { varied = true }
                // The central fill must be a consistent blend with black.
                // Allow quantization, and lighter antialiasing at the corners.
                let bg = (end - limit - 1) * 4
                let mid = ((left + right) / 2) * 4
                if spans.count <= 1 {
                    // Sample again one row below the antialiased end cap.
                    let brightest = (0..<3).max { raw[bg + $0] < raw[bg + $1] }!
                    guard raw[bg + brightest] >= 64 else { return nil }
                    ratio = Double(raw[mid + brightest]) / Double(raw[bg + brightest])
                }
                guard let ratio, (0.15...0.9).contains(ratio) else { return nil }
                for channel in 0..<3 {
                    let base = Double(raw[bg + channel])
                    let value = Double(raw[mid + channel])
                    guard abs(value - ratio * base) <= (span < widest ? 7 : 3) else { return nil }
                    for x in left...right {
                        let component = Double(raw[4 * x + channel])
                        guard component >= value - 2, component <= base + 2,
                              pixels[x] != background else { return nil }
                    }
                }
                guard spans.count < height / 2 else { return nil }
                spans.append(span)
                widest = max(widest, span)
            }
            if spans.isEmpty { return .clear }
            let inset = (center + widest - 1) / 2
            let padding = inset - widest
            guard varied, widest >= 4, (1...8).contains(padding),
                  spans.count >= max(12, 2 * widest), spans.count * 2 < height,
                  spans.first! < widest, spans.last! < widest else { return nil }
            for i in 0..<(spans.count / 2) {
                guard abs(spans[i] - spans[spans.count - 1 - i]) <= 1,
                      spans[i] <= spans[i + 1], i < widest / 2 || spans[i] == widest else { return nil }
            }
            // Outside the caps the entire cross section must be one solid fill.
            for i in (widest / 2)..<(spans.count - widest / 2) {
                let left = (first + i + 1) * width - inset
                guard (left..<(left + widest)).allSatisfy({ pixels[$0] == pixels[left] }) else { return nil }
            }
            return .visible(Self(width: inset, spans: spans), top: first)
        }
    }
}
