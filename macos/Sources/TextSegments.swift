import Foundation

/// Split text only. Keep whitespace between requests locally because completion
/// providers trim the beginning and end of each reply.
enum TextSegments {
    // Pairs use NSTextView's UTF-16 coordinates, from either explicit
    // paragraph identifiers or independent translation requests.
    struct Pair: Equatable {
        let source: NSRange
        let translation: NSRange
    }

    struct Output {
        let text: String
        let pairs: [Pair]
    }

    struct Part {
        let separator: String
        let text: String
    }

    static let limit = 3000
    @TaskLocal static var usesParagraphIDs = false

    static func split(_ text: String) -> [Part] {
        var rest = text[...]
        var separator = ""
        var parts = [Part]()
        while !rest.isEmpty {
            let window = rest.prefix(limit)
            guard window.endIndex < rest.endIndex else {
                parts.append(Part(separator: separator, text: String(rest)))
                break
            }

            // Prefer breaks in the latter half of the window to avoid sending
            // headings alone. Swift Character indices keep CRLF and emoji intact.
            var paragraph: String.Index?
            var line: String.Index?
            var sentence: String.Index?
            var space: String.Index?
            let halfway = window.dropFirst(limit / 2).startIndex
            let candidates = rest[rest.index(after: rest.startIndex)...window.endIndex]
            for i in candidates.indices {
                let c = rest[i]
                let previous = rest.index(before: i)
                if c.isNewline {
                    line = i
                    if rest[previous].isNewline { paragraph = i }
                }
                if c.isWhitespace { space = i }
                if "。！？!?".contains(rest[previous]) || (rest[previous] == "." && c.isWhitespace) {
                    sentence = i
                }
            }
            let breaks = [paragraph, line, sentence, space].compactMap { $0 }
            var end = breaks.first(where: { $0 >= halfway }) ?? breaks.max() ?? window.endIndex
            while end > rest.startIndex && rest[rest.index(before: end)].isWhitespace {
                end = rest.index(before: end)
            }
            if end > rest.startIndex {
                parts.append(Part(separator: separator, text: String(rest[..<end])))
            }
            rest = rest[end...]
            let next = rest.drop(while: { $0.isWhitespace })
            separator = String(rest[..<next.startIndex])
            rest = next
        }
        return parts
    }

    // Large clipboard payloads should not stall the workbench's cancel button.
    private static func prepareParts(_ text: String) async -> [Part] {
        split(text)
    }

    @MainActor
    static func translate(_ text: String, profile: TranslationStore.Profile, target: String,
                          operation: TranslationStore.TranslationOperation,
                          compareParagraphs: Bool = false,
                          prepare: (String?) throws -> Void) async throws -> Output {
        let parts = await prepareParts(text)
        let marked = compareParagraphs && parts.count == 1 ? TranslationParagraphs(marking: text) : nil
        let publish = ChatCompletion.progress
        var result = ""
        var pairs = [Pair]()
        var sourceOffset = 0
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let label = parts.count > 1 ? "翻译中 · \(index + 1)/\(parts.count)" : nil
            try prepare(label)
            let prefix = result + part.separator
            if index > 0 { publish?(result) }
            let reply: String
            do {
                let raw = try await ChatCompletion.$progress.withValue({ partial in
                    let clean = marked == nil ? partial : TranslationParagraphs.textReply(partial, streaming: true).text
                    if !clean.isEmpty { publish?(prefix + clean) }
                }) {
                    try await $usesParagraphIDs.withValue(marked != nil) {
                        try await operation(marked?.text ?? part.text, profile.key, profile.model, target, profile.provider)
                    }
                }
                try Task.checkCancellation()
                if let marked {
                    let translated = TranslationParagraphs.textReply(raw)
                    reply = translated.text
                    pairs = marked.pairs(with: translated)
                } else { reply = raw }
                guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TranslationError.message("没有收到译文，请重试。")
                }
            } catch let error as TranslationError where parts.count > 1 {
                throw TranslationError.message("第 \(index + 1)/\(parts.count) 段未完成。\(error.localizedDescription)")
            }
            if parts.count > 1 {
                sourceOffset += part.separator.utf16.count
                let source = NSRange(location: sourceOffset, length: part.text.utf16.count)
                let translation = NSRange(location: prefix.utf16.count, length: reply.utf16.count)
                pairs.append(Pair(source: source, translation: translation))
                sourceOffset = NSMaxRange(source)
            }
            result = prefix + reply
        }
        return Output(text: result, pairs: pairs)
    }
}
