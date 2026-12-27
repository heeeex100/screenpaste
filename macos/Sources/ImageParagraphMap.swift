import SwiftUI

/// Vision supplies geometry only. Require a unique full match across adjacent lines.
struct ImageParagraphMap {
    struct Match {
        let pair: TextSegments.Pair
        let boxes: [CGRect] // normalized, bottom-left origin
    }
    let matches: [Match]

    static func locate(_ result: TranslationDisplayResult, in image: CGImage, languages: [String]) async throws -> Self {
        try Task.checkCancellation()
        let items = try ImageRecognition.textBoxes(image, languages: languages)
        try Task.checkCancellation()
        return Self(result, items: items)
    }

    init(_ result: TranslationDisplayResult, items: [OCRTextFormatter.Item]) {
        func key(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let rows = items.filter { !$0.box.isEmpty && CGRect(x: 0, y: 0, width: 1, height: 1).contains($0.box) }
            .sorted { $0.box.midY > $1.box.midY }
        let lines = rows.map { key($0.text) }
        let keys = result.pairs.map { pair in
            Range(pair.source, in: result.source).map { key(String(result.source[$0])) } ?? ""
        }
        let counts = Dictionary(grouping: keys, by: { $0 })
        var candidates = [(TextSegments.Pair, Range<Int>)]()
        var used = Set<Int>(), shared = Set<Int>()
        for (pair, text) in zip(result.pairs, keys) where text.count >= 3 && counts[text]?.count == 1 {
            var found: Range<Int>?
            for i in lines.indices where !lines[i].isEmpty && text.hasPrefix(lines[i]) {
                var end = i + 1, value = lines[i]
                while value != text && end < lines.count {
                    let a = rows[end - 1].box, b = rows[end].box
                    guard a.minY - b.maxY <= max(a.height, b.height) * 1.5,
                          a.midY - b.midY > min(a.height, b.height) * 0.5,
                          a.minX < b.maxX, b.minX < a.maxX, !lines[end].isEmpty else { break }
                    let spaced = value + " " + lines[end]
                    value = text.hasPrefix(spaced) ? spaced : value + lines[end]
                    guard text.hasPrefix(value) else { break }
                    end += 1
                }
                guard value == text else { continue }
                if found != nil { found = nil; break }
                found = i..<end
            }
            if let found {
                shared.formUnion(used.intersection(found))
                used.formUnion(found)
                candidates.append((pair, found))
            }
        }
        matches = candidates.compactMap { pair, indices in
            guard shared.isDisjoint(with: indices) else { return nil }
            return Match(pair: pair, boxes: rows[indices].map(\.box))
        }
    }

    func rectangles(_ index: Int, size: CGSize) -> [CGRect] {
        matches[index].boxes.map {
            CGRect(x: $0.minX * size.width, y: (1 - $0.maxY) * size.height,
                   width: $0.width * size.width, height: $0.height * size.height)
        }
    }

    func index(at point: CGPoint, size: CGSize) -> Int? {
        guard size.width > 0, size.height > 0 else { return nil }
        let p = CGPoint(x: point.x / size.width, y: 1 - point.y / size.height)
        let hits = matches.indices.filter { matches[$0].boxes.contains { $0.contains(p) } }
        return hits.count == 1 ? hits.first : nil
    }
}

struct ImageParagraphOverlay: View {
    let map: ImageParagraphMap
    let comparison: SegmentComparison
    @State private var highlighted: Int?

    var body: some View {
        GeometryReader { geo in
            Canvas { context, size in
                guard let index = highlighted, map.matches.indices.contains(index) else { return }
                for rect in map.rectangles(index, size: size) {
                    let outline = Path(roundedRect: rect.insetBy(dx: -2, dy: -1), cornerRadius: 3)
                    context.fill(outline, with: .color(.accentColor.opacity(0.17)))
                    context.stroke(outline, with: .color(.accentColor.opacity(0.8)), lineWidth: 1)
                }
            }
            .onReceive(comparison.imageHighlights) { highlighted = $0 }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case let .active(point) = phase, let index = map.index(at: point, size: geo.size) {
                    comparison.highlight(index)
                } else { comparison.clearHighlight() }
            }
            .onDisappear { comparison.clearHighlight() }
        }
    }
}
