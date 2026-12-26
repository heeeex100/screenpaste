import AppKit
import Vision

/// Used only if VisionKit hands a text press back to its parent. Keep the system
/// highlight, selection and copy semantics; Vision supplies missing word positions.
struct LiveTextMap: Sendable {
    struct Word: Sendable {
        let range: Range<String.Index>
        let box: CGRect
    }
    let text: String
    let words: [Word]

    static func read(_ image: CGImage, text: String) throws -> Self {
        let request = VNRecognizeTextRequest()
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        var words: [Word] = []
        var cursor = text.startIndex
        for result in request.results ?? [] {
            try Task.checkCancellation()
            guard let line = result.topCandidates(1).first else { continue }
            let string = line.string
            string.enumerateSubstrings(in: string.startIndex..., options: .byWords) { token, range, _, _ in
                guard let token, let match = text.range(of: token, options: [.caseInsensitive, .widthInsensitive],
                    range: cursor..<text.endIndex),
                    let box = try? line.boundingBox(for: range)?.boundingBox else { return }
                words.append(Word(range: match, box: box))
                cursor = match.upperBound
            }
        }
        return Self(text: text, words: words)
    }

    func selection(from start: CGPoint, to end: CGPoint, size: CGSize) -> Range<String.Index>? {
        func nearest(_ point: CGPoint) -> Word? {
            var distance = CGFloat.infinity
            var closest: Word?
            for word in words {
                let rect = VNImageRectForNormalizedRect(word.box, Int(size.width), Int(size.height))
                let dx = max(rect.minX - point.x, point.x - rect.maxX, 0)
                let dy = max(rect.minY - point.y, point.y - rect.maxY, 0)
                let score = dx * dx + 4 * dy * dy
                if score < distance { distance = score; closest = word }
            }
            return closest
        }
        guard let a = nearest(start), let b = nearest(end) else { return nil }
        let rect = VNImageRectForNormalizedRect(a.box, Int(size.width), Int(size.height))
        guard rect.insetBy(dx: -5, dy: -5).contains(start) else { return nil }
        return min(a.range.lowerBound, b.range.lowerBound)..<max(a.range.upperBound, b.range.upperBound)
    }
}
