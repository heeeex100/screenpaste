import Foundation

/// Optional, reply-local IDs. Never infer correspondence from order or paragraph count.
struct TranslationParagraphs {
    private static let prefix = "<<<CAPIN_P"
    private static let maxDigits = 6
    let text: String
    private let ranges: [Int: NSRange]

    // Keep ranges in the original text (including CRLF and indentation). Only
    // the service sees the numbered copy. Don't spend another request on IDs.
    init?(marking source: String) {
        guard !source.contains("<<<CAPIN_"), !source.contains("\t"),
              !source.contains("~~~"), !source.contains("```") else { return nil }
        let breaks = source.matches(of: #/\R(?:[ \t]*\R)+/#)
        guard !breaks.isEmpty else { return nil }
        var marked = "", start = source.startIndex, offsets = [Int: NSRange]()
        for (i, end) in (breaks.map { $0.range.lowerBound } + [source.endIndex]).enumerated() {
            let block = source[start..<end]
            guard !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            offsets[i + 1] = NSRange(start..<end, in: source)
            marked += "\(Self.prefix)\(i + 1)>>>\n" + block
            if i < breaks.count {
                marked += source[breaks[i].range]
                start = breaks[i].range.upperBound
            }
        }
        guard marked.count <= TextSegments.limit else { return nil }
        text = marked
        ranges = offsets
    }

    static func textReply(_ raw: String, streaming: Bool = false) -> Self {
        var value = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        // Models may put a marker inline. Suppress even a fragmented suffix
        // while streaming, but only standalone lines can establish a link.
        if streaming {
            for i in value.suffix(prefix.count + maxDigits + 3).indices where value[i] == "<" {
                if pending(String(value[i...])) {
                    value.removeSubrange(i...)
                    break
                }
            }
        }
        let parsed = Self(value.trimmingCharacters(in: .newlines))
        guard parsed.text.contains(prefix) else { return parsed }
        let clean = parsed.text.replacing(#/<<<CAPIN_P[0-9]{1,6}>>>/#, with: " ")
        return Self(clean.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func identifier(_ line: String) -> Int? {
        guard line.hasPrefix(prefix), line.hasSuffix(">>>") else { return nil }
        let digits = line.dropFirst(prefix.count).dropLast(3)
        guard (1...maxDigits).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    static func pending(_ line: String) -> Bool {
        if prefix.hasPrefix(line) { return true }
        guard line.hasPrefix(prefix) else { return false }
        let rest = line.dropFirst(prefix.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        return digits.count <= maxDigits && ">>>".hasPrefix(rest.dropFirst(digits.count))
    }

    init(_ raw: String) {
        guard raw.contains(Self.prefix) else { text = raw; ranges = [:]; return }
        var offsets = [Int: NSRange](), length = 0
        var output = "", lines = [String](), current: Int?
        var valid = true
        func flush() {
            let block = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            lines.removeAll(keepingCapacity: true)
            guard !block.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                if current != nil { valid = false }
                return
            }
            if !output.isEmpty { output += "\n\n"; length += 2 }
            let count = block.utf16.count
            if let current, offsets[current] == nil {
                offsets[current] = NSRange(location: length, length: count)
            } else { valid = false }
            output += block
            length += count
        }
        for line in raw.components(separatedBy: "\n") {
            if let id = Self.identifier(line.trimmingCharacters(in: .whitespaces)) {
                flush()
                current = id
            } else { lines.append(line) }
        }
        flush()
        ranges = valid ? offsets : [:]
        text = output
    }

    func pairs(with other: Self) -> [TextSegments.Pair] {
        guard ranges.count >= 2, ranges.keys == other.ranges.keys else { return [] }
        return ranges.compactMap { id, source in
            other.ranges[id].map { TextSegments.Pair(source: source, translation: $0) }
        }.sorted { $0.source.location < $1.source.location }
    }
}
