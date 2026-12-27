import Combine
import SwiftUI

/// One workbench owns both readers. Hover is paint only. Navigation is explicit.
@MainActor
final class SegmentComparison: NSResponder, ObservableObject {
    let pairs: [TextSegments.Pair]
    @Published private(set) var current = 0
    // Detaching an NSTextView can clear its highlight during a SwiftUI update.
    // Keep that signal separate from the workbench's navigation state.
    private let hover = CurrentValueSubject<Int?, Never>(nil)
    var highlighted: Int? { hover.value }
    private(set) lazy var imageHighlights = hover.receive(on: RunLoop.main).eraseToAnyPublisher()

    private weak var source: NSTextView?
    private weak var translation: NSTextView?

    init(_ pairs: [TextSegments.Pair]) {
        self.pairs = pairs
        super.init()
    }

    required init?(coder: NSCoder) { nil }

    func attach(_ view: NSTextView, original: Bool) {
        if original { source = view } else { translation = view }
        view.addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect,
            .mouseMoved, .mouseEnteredAndExited], owner: self, userInfo: nil))
        if let clip = view.enclosingScrollView?.contentView {
            NotificationCenter.default.addObserver(self, selector: #selector(clearHighlight),
                name: NSView.boundsDidChangeNotification, object: clip)
        }
    }

    func detach(_ view: NSTextView) {
        clearHighlight()
        for area in view.trackingAreas where area.owner === self { view.removeTrackingArea(area) }
        if let clip = view.enclosingScrollView?.contentView {
            NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip)
        }
        if source === view { source = nil }
        if translation === view { translation = nil }
    }

    override func mouseExited(with event: NSEvent) { clearHighlight() }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }

    override func mouseMoved(with event: NSEvent) {
        for case let view? in [source, translation] {
            let point = view.convert(event.locationInWindow, from: nil)
            guard view.visibleRect.contains(point), let layout = view.layoutManager,
                  let container = view.textContainer else { continue }
            let local = NSPoint(x: point.x - view.textContainerOrigin.x, y: point.y - view.textContainerOrigin.y)
            let glyph = layout.glyphIndex(for: local, in: container)
            guard glyph < layout.numberOfGlyphs,
                  layout.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil).contains(local) else { break }
            let character = layout.characterIndexForGlyph(at: glyph)
            if let index = pairs.firstIndex(where: {
                NSLocationInRange(character, view === source ? $0.source : $0.translation)
            }) {
                highlight(index)
                return
            }
        }
        clearHighlight()
    }

    private func eachReader(at index: Int, _ action: (NSTextView, NSRange) -> Void) {
        guard pairs.indices.contains(index) else { return }
        let pair = pairs[index]
        for (view, range) in [(source, pair.source), (translation, pair.translation)] {
            guard let view, NSMaxRange(range) <= (view.textStorage?.length ?? 0) else { continue }
            action(view, range)
        }
    }

    @objc func clearHighlight() {
        guard let highlighted else { return }
        eachReader(at: highlighted) { view, range in
            view.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
        hover.send(nil)
    }

    func highlight(_ index: Int) {
        guard pairs.indices.contains(index), highlighted != index else { return }
        clearHighlight()
        if current != index { current = index }
        hover.send(index)
        eachReader(at: index) { view, range in
            view.layoutManager?.addTemporaryAttribute(.backgroundColor,
                value: NSColor.controlAccentColor.withAlphaComponent(0.14), forCharacterRange: range)
        }
    }

    func navigate(to index: Int) {
        guard pairs.indices.contains(index) else { return }
        eachReader(at: index) { view, range in
            guard let layout = view.layoutManager, let clip = view.enclosingScrollView?.contentView else { return }
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let line = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            clip.scroll(to: NSPoint(x: 0, y: line.minY))
            view.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        highlight(index)
    }
}

struct SegmentNavigation: View {
    @ObservedObject var comparison: SegmentComparison
    var body: some View {
        HStack(spacing: 6) {
            Button { comparison.navigate(to: comparison.current - 1) } label: { Image(systemName: "chevron.left") }
                .disabled(comparison.current == 0).readingIcon("上一段")
            Button("\(comparison.current + 1) / \(comparison.pairs.count)") {
                comparison.navigate(to: comparison.current)
            }.monospacedDigit().help("同时定位到这一段的原文和译文")
            Button { comparison.navigate(to: comparison.current + 1) } label: { Image(systemName: "chevron.right") }
                .disabled(comparison.current + 1 >= comparison.pairs.count).readingIcon("下一段")
        }.buttonStyle(.borderless)
    }
}
