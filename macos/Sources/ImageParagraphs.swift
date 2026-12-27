import Foundation

/// Optional, reply-local IDs. Never infer correspondence from order or paragraph count.
struct ImageParagraphs {
    private static let prefix = "<<<CAPIN_P"
    let text: String
    private let ranges: [Int: NSRange]

    private static func identifier(_ line: String) -> Int? {
        guard line.hasPrefix(prefix), line.hasSuffix(">>>") else { return nil }
        let digits = line.dropFirst(prefix.count).dropLast(3)
        guard (1...6).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(digits)
    }

    static func pending(_ line: String) -> Bool {
        if prefix.hasPrefix(line) { return true }
        guard line.hasPrefix(prefix) else { return false }
        let rest = line.dropFirst(prefix.count)
        let digits = rest.prefix { $0.isASCII && $0.isNumber }
        return digits.count <= 6 && ">>>".hasPrefix(rest.dropFirst(digits.count))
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
