import SwiftUI

/// Native selection, search and keyboard navigation without splitting paragraphs into rows.
struct TranslationReader: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let findRequest: Int

    var streaming = false
    var imageLayout = false
    var interfaceStart: Int?
    var comparison: SegmentComparison?
    var original = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @MainActor final class Coordinator {
        var comparison: SegmentComparison?
        var lastFind: Int
        var interfaceStart: Int?
        fileprivate var bodyPosition: ReadingPosition?
        var bodySelection: NSRange?
        var size: CGFloat = 0
        init(_ request: Int) { lastFind = request }
        var streaming = false
        private var highlights: [(range: NSRange, start: TimeInterval)] = []
        private var animation: Task<Void, Never>?

        // Text is available for selection immediately. Only its temporary ink
        // changes; grouped graphemes settle in order without a typing backlog.
        func reveal(_ addition: Substring, at offset: Int, in view: NSTextView) {
            let tail = addition.suffix(48)
            var position = offset + addition.utf16.count - tail.utf16.count
            let now = ProcessInfo.processInfo.systemUptime
            var delay = 0.0
            let stride = max(1, (tail.count + 7) / 8)
            var rest = tail
            while !rest.isEmpty {
                let group = rest.prefix(stride)
                let length = group.utf16.count
                highlights.append((NSRange(location: position, length: length), now + delay))
                delay += 0.012
                position += length
                rest = rest.dropFirst(stride)
            }
            guard animation == nil else { return }
            animation = Task { [weak self, weak view] in
                while let self, let view, !Task.isCancelled {
                    self.paint(view)
                    if self.highlights.isEmpty { self.animation = nil; return }
                    do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
                }
            }
        }

        private func paint(_ view: NSTextView) {
            guard let layout = view.layoutManager else { highlights.removeAll(); return }
            let now = ProcessInfo.processInfo.systemUptime
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                let accent = NSColor(Reader.accent)
                let ink = NSColor(Reader.ink)
                highlights.removeAll { item in
                    let t = max(0, (now - item.start) / 0.32)
                    if t >= 1 {
                        layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: item.range)
                        return true
                    }
                    let color = accent.blended(withFraction: 1 - (1 - t) * (1 - t), of: ink) ?? ink
                    layout.addTemporaryAttribute(.foregroundColor, value: color.withAlphaComponent(0.48 + 0.52 * min(1, t * 2)),
                                                 forCharacterRange: item.range)
                    return false
                }
            }
        }

        func clear(_ view: NSTextView) {
            animation?.cancel()
            animation = nil
            for item in highlights {
                view.layoutManager?.removeTemporaryAttribute(.foregroundColor, forCharacterRange: item.range)
            }
            highlights.removeAll()
        }
    }

    // Keep a character on the same screen line across reflow. A pixel offset
    // or scroll percentage drifts as earlier paragraphs wrap at a new size.
    fileprivate struct ReadingPosition {
        let character: Int
        let offset: CGFloat

        init?(_ view: NSTextView) {
            guard let layout = view.layoutManager, let container = view.textContainer,
                  !view.visibleRect.isEmpty, view.visibleRect.minY > 0 else { return nil }
            let top = view.visibleRect.minY - view.textContainerOrigin.y
            let glyph = layout.glyphIndex(for: CGPoint(x: 0, y: max(0, top)), in: container)
            guard glyph < layout.numberOfGlyphs else { return nil }
            character = layout.characterIndexForGlyph(at: glyph)
            offset = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY - top
        }

        func restore(in view: NSTextView, scroll: NSScrollView) {
            guard let layout = view.layoutManager, let container = view.textContainer,
                  character < (view.textStorage?.length ?? 0) else { return }
            layout.ensureLayout(for: container)
            let glyph = layout.glyphIndexForCharacter(at: character)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let y = view.textContainerOrigin.y + line.minY - offset
            scroll.contentView.scroll(to: CGPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    // Only explicit tab-separated rectangular blocks are unambiguous.
    // Ordinary spaces, indented code and incomplete rows keep native layout.
    private static func alignTables(in storage: NSTextStorage, size: CGFloat, paragraph: NSParagraphStyle) {
        var start = 0
        let font = NSFont.systemFont(ofSize: size)
        for block in storage.string.components(separatedBy: "\n\n") {
            let range = NSRange(location: start, length: block.utf16.count)
            start = NSMaxRange(range) + 2
            guard block.contains("\t") else { continue }
            let rows = block.components(separatedBy: "\n").map { $0.components(separatedBy: "\t") }
            guard rows.count >= 2, let count = rows.first?.count, (2...4).contains(count),
                  rows.allSatisfy({ row in
                      row.count == count && row.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                          && row[0].first?.isWhitespace == false
                  }) else { continue }
            var stops: [NSTextTab] = []
            var x: CGFloat = 0
            for column in 0..<(count - 1) {
                let longest = rows.map { ($0[column] as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
                x += ceil(longest + size * 1.4)
                stops.append(NSTextTab(textAlignment: .left, location: x))
            }
            guard x < size * 34, let style = paragraph.mutableCopy() as? NSMutableParagraphStyle else { continue }
            style.tabStops = stops
            style.paragraphSpacing = 5
            storage.addAttribute(.paragraphStyle, value: style, range: range)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(findRequest) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.textContainerInset = CGSize(width: 16, height: 18)
        view.textContainer?.widthTracksTextView = true
        view.setAccessibilityLabel(original ? "对照原文" : "译文")
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        if let view = scroll.documentView as? NSTextView {
            coordinator.comparison?.detach(view)
            coordinator.clear(view)
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        guard let storage = view.textStorage else { return }
        let state = context.coordinator
        if state.comparison !== comparison {
            state.comparison?.detach(view)
            state.comparison = comparison
            comparison?.attach(view, original: original)
        }
        let old = view.string
        let changed = old != text
        let resized = state.size != size
        let gap = TranslationDisplayResult.regionBreak.utf16.count
        let revealing = changed && interfaceStart == storage.length + gap && !old.isEmpty && text.hasPrefix(old)
        let returning = changed && state.interfaceStart == text.utf16.count + gap && old.hasPrefix(text)
        if revealing {
            state.bodyPosition = ReadingPosition(view)
            state.bodySelection = view.selectedRange()
        }
        state.interfaceStart = interfaceStart
        let continuing = state.streaming && text.utf8.starts(with: old.utf8)
        if reduceMotion || resized || (changed && !continuing) { state.clear(view) }
        // Align only complete tables. Never split the selectable text into
        // separate views or change its content to create visual padding.
        let alignTables = imageLayout && !streaming && (changed || resized || state.streaming) && text.contains("\t")
        if changed || resized || alignTables {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 6
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph,
                .foregroundColor: NSColor(Reader.ink)
            ]
            let selection = view.selectedRange()
            let follow = continuing && selection.length == 0 &&
                view.bounds.height - view.visibleRect.maxY < max(24, size * 2)
            let position = (resized || alignTables) && !follow && (!changed || continuing) ? ReadingPosition(view) : nil
            let append = continuing && !resized
            let offset = append ? storage.length : 0
            let addition = text.utf16.index(text.utf16.startIndex, offsetBy: offset)
            let suffix = text[addition...]
            storage.beginEditing()
            let value = NSAttributedString(string: String(suffix), attributes: attributes)
            if append { storage.append(value) } else { storage.setAttributedString(value) }
            // A heading can be recognized once its paragraph separator arrives.
            let prefix = text.prefix(34)
            if let end = prefix.range(of: "\n\n")?.lowerBound {
                let title = prefix[..<end]
                if title.count <= 32 && !title.contains("\n") && !title.contains("\t") && offset < title.utf16.count + 2 {
                    storage.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 3, weight: .semibold),
                                         range: NSRange(text.startIndex..<end, in: text))
                }
            }
            if alignTables { Self.alignTables(in: storage, size: size, paragraph: paragraph) }
            if let interfaceStart, interfaceStart < storage.length {
                storage.addAttribute(.foregroundColor, value: NSColor(Reader.muted),
                                     range: NSRange(location: interfaceStart, length: storage.length - interfaceStart))
            }
            storage.endEditing()
            if changed && !continuing {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                view.scrollToBeginningOfDocument(nil)
                if revealing, let interfaceStart, interfaceStart < storage.length {
                    view.scrollRangeToVisible(NSRange(location: interfaceStart, length: 1))
                } else if returning {
                    if let saved = state.bodySelection, NSMaxRange(saved) <= storage.length {
                        view.setSelectedRange(saved)
                    }
                    state.bodyPosition?.restore(in: view, scroll: scroll)
                }
                if !revealing {
                    state.bodyPosition = nil
                    state.bodySelection = nil
                }
            } else {
                view.setSelectedRange(selection)
                if follow { view.scrollToEndOfDocument(nil) }
                else { position?.restore(in: view, scroll: scroll) }
            }
            if changed && !reduceMotion && (streaming || append) && (!resized || old.isEmpty) {
                state.reveal(suffix, at: offset, in: view)
            }
            state.size = size
        }
        state.streaming = streaming
        if context.coordinator.lastFind != findRequest {
            context.coordinator.lastFind = findRequest
            view.window?.makeFirstResponder(view)
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            view.performTextFinderAction(item)
        }
    }
}

struct FindTranslationButton: View {
    @Binding var request: Int
    var body: some View {
        Button { request += 1 } label: { Image(systemName: "magnifyingglass") }
            .keyboardShortcut("f", modifiers: .command).help("查找译文 ⌘F")
            .accessibilityLabel("查找译文").buttonStyle(.borderless)
    }
}
