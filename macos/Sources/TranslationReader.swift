import SwiftUI

/// Native selection, search and keyboard navigation without splitting paragraphs into rows.
struct TranslationReader: NSViewRepresentable {
    let text: String
    let size: CGFloat
    let findRequest: Int

    final class Coordinator {
        var lastFind: Int
        var size: CGFloat = 0
        init(_ request: Int) { lastFind = request }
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
        view.setAccessibilityLabel("译文")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        let changed = view.string != text
        if changed || context.coordinator.size != size {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 6
            let value = NSMutableAttributedString(string: text, attributes: [
                .font: NSFont.systemFont(ofSize: size), .paragraphStyle: paragraph,
                .foregroundColor: NSColor(Reader.ink)
            ])
            if let end = text.range(of: "\n\n")?.lowerBound {
                let title = text[..<end]
                if title.count <= 32 && !title.contains("\n") {
                    value.addAttribute(.font, value: NSFont.systemFont(ofSize: size + 3, weight: .semibold),
                                       range: NSRange(text.startIndex..<end, in: text))
                }
            }
            let selection = view.selectedRange()
            view.textStorage?.setAttributedString(value)
            if changed {
                view.setSelectedRange(NSRange(location: 0, length: 0))
                view.scrollToBeginningOfDocument(nil)
            } else { view.setSelectedRange(selection) }
            context.coordinator.size = size
        }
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
