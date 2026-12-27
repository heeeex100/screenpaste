import Combine
import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class ImageParagraphTests: XCTestCase {
    private let first = "Morning light"
    private let second = "Evening stars"
    private var reply: String {
        """
        <<<CAPIN_P1>>>
        Morning light

        <<<CAPIN_P2>>>
        Evening stars
        <<<CAPIN_UI>>>
        Home
        <<<TRANSLATION>>>
        <<<CAPIN_P1>>>
        晨光 🌿

        <<<CAPIN_P2>>>
        晚星
        <<<CAPIN_UI>>>
        首页
        """
    }

    func testParagraphLabelsNeverReachTheReader() throws {
        let parsed = try PluginCatalog.parse(reply)
        XCTAssertEqual(parsed.source, first + "\n\n" + second)
        XCTAssertEqual(parsed.translation, "晨光 🌿\n\n晚星")
        XCTAssertEqual(parsed.includingInterface.translation, "晨光 🌿\n\n晚星\n\n首页")
        XCTAssertEqual(PluginCatalog.streamedBody(reply), parsed.translation)
    }

    func testReorderedAndBrokenReplies() throws {
        let raw = reply.replacingOccurrences(of: "<<<CAPIN_P1>>>\n晨光 🌿\n\n<<<CAPIN_P2>>>\n晚星",
                                             with: "<<<CAPIN_P2>>>\n晚星\n<<<CAPIN_P1>>>\n晨光 🌿")
        let result = try PluginCatalog.parse(raw.replacingOccurrences(of: "\n", with: "\r\n"))
        XCTAssertEqual(result.pairs.count, 2)
        XCTAssertEqual(result.includingInterface.pairs, result.pairs)
        XCTAssertEqual(result.pairs.map { (result.translation as NSString).substring(with: $0.translation) },
                       ["晨光 🌿", "晚星"])
        for broken in [reply.replacingOccurrences(of: "P2>>>", with: "P1>>>"),
                       reply.replacingOccurrences(of: "P1>>>\n晨", with: "P3>>>\n晨"),
                       reply.replacingOccurrences(of: "<<<CAPIN_P2>>>\n晚", with: "晚"),
                       reply.replacingOccurrences(of: "<<<CAPIN_UI>>>\nHome", with: "Home"),
                       "a\n\nb\n<<<TRANSLATION>>>\nc\n\nd"] {
            let fallback = try PluginCatalog.parse(broken)
            XCTAssertTrue(fallback.pairs.isEmpty)
            XCTAssertFalse(fallback.translation.contains("CAPIN_P"))
        }
        XCTAssertThrowsError(try PluginCatalog.parse("Text<<<TRANSLATION>>>\n<<<CAPIN_P1>>>"))
        let inline = "Use <<<CAPIN_P1>>> in code"
        XCTAssertEqual(TranslationParagraphs(inline).text, inline)
    }

    func testEveryStreamingPrefix() {
        for end in reply.indices {
            guard let visible = PluginCatalog.streamedBody(String(reply[..<end])) else { continue }
            XCTAssertTrue("晨光 🌿\n\n晚星".hasPrefix(visible), visible)
        }
    }

    func testUniqueAdjacentBoxesAndZoom() throws {
        let result = try PluginCatalog.parse(reply)
        typealias Row = OCRTextFormatter.Item
        let a = Row(text: "Morning", box: CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.1))
        let b = Row(text: "light", box: CGRect(x: 0.1, y: 0.68, width: 0.3, height: 0.1))
        let c = Row(text: second, box: CGRect(x: 0.1, y: 0.25, width: 0.5, height: 0.1))
        let map = ImageParagraphMap(result, items: [c, a, b])
        XCTAssertEqual(map.matches.map(\.pair), result.pairs)
        guard map.matches.count == 2 else { return }
        for factor: CGFloat in [0.25, 1, 4] {
            let size = CGSize(width: 400 * factor, height: 200 * factor)
            let rects = map.rectangles(0, size: size)
            XCTAssertEqual(rects.count, 2)
            XCTAssertEqual(rects.first?.minY ?? -1, 20 * factor, accuracy: 0.01)
            XCTAssertEqual(map.index(at: CGPoint(x: 60 * factor, y: 50 * factor), size: size), 0)
            XCTAssertNil(map.index(at: CGPoint(x: 60 * factor, y: 80 * factor), size: size))
        }
        let duplicate = Row(text: first, box: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.1))
        XCTAssertTrue(ImageParagraphMap(result, items: [a, b, duplicate, c, c]).matches.isEmpty)
        let otherColumn = Row(text: "light", box: CGRect(x: 0.7, y: 0.68, width: 0.2, height: 0.1))
        XCTAssertTrue(ImageParagraphMap(result, items: [a, otherColumn]).matches.isEmpty)
        let repeated = try PluginCatalog.parse(reply.replacingOccurrences(of: second, with: first))
        XCTAssertTrue(ImageParagraphMap(repeated, items: [duplicate]).matches.isEmpty)
    }

    private func linkedReader(_ root: NSView) -> (NSTextView, SegmentComparison)? {
        if let view = root as? NSTextView,
           let links = view.trackingAreas.compactMap({ $0.owner as? SegmentComparison }).first {
            return (view, links)
        }
        for child in root.subviews {
            if let linked = linkedReader(child) { return linked }
        }
        return nil
    }

    func testExpandPinAndHoverRecognizedParagraph() async throws {
        guard ProcessInfo.processInfo.environment["MAC_TRANSLATOR_LIVE_OCR_TEST"] == "1" else {
            throw XCTSkip("Enable local Vision to verify image alignment")
        }
        _ = NSApplication.shared
        let board = PinBoard()
        let pasteboard = NSPasteboard.withUniqueName()
        board.pasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }
        let sample = NSImage(size: NSSize(width: 512, height: 300), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 32), .foregroundColor: NSColor.black]
            for (text, y) in [("Morning light", 200), ("Evening stars", 60)] {
                (text as NSString).draw(at: CGPoint(x: 52, y: y), withAttributes: attributes)
            }
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pin = try board.pinImage(image)
        let response = reply
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _, mode in
            guard case .model(let settings) = mode else { throw TranslationError.message("需要图片模型") }
            XCTAssertTrue(settings.instruction?.contains("<<<CAPIN_P1>>>") == true)
            calls += 1
            ChatCompletion.progress?(response)
            return response
        })
        let confirm = store.confirmImageUpload, language = store.recognitionLanguage
        defer {
            board.close(pin)
            store.confirmImageUpload = confirm
            store.recognitionLanguage = language
        }
        store.confirmImageUpload = true
        store.recognitionLanguage = "English"
        board.imageTranslationEnabled = true
        board.makeTranslation = { image, _ in ImageTranslationSession(image, store: store) }
        let area = try XCTUnwrap(NSScreen.main).visibleFrame
        board.reveal(pin, at: CGRect(x: area.midX - 256, y: area.midY - 150, width: 512, height: 300))
        let root = try XCTUnwrap(pin.panel.contentView)
        let menu = try XCTUnwrap(root.menu)
        let item = try XCTUnwrap(menu.item(withTitle: "图片翻译…"))
        menu.performActionForItem(at: menu.index(of: item))
        let session = try XCTUnwrap(pin.panel.translationFace?.session)
        let request = try XCTUnwrap(session.send(.init(store)))
        await request.value
        try await Task.sleep(for: .milliseconds(450))
        pin.panel.translationFace?.copy()
        XCTAssertEqual(pasteboard.string(forType: .string), "晨光 🌿\n\n晚星")
        XCTAssertNil(linkedReader(root))
        try await clickWindow(pin.panel, at: NSPoint(x: pin.panel.frame.width - 136, y: pin.panel.frame.height - 22))
        for _ in 0..<100 where linkedReader(root) == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(pin.panel.translationFace?.isReading == true)
        let (view, comparison) = try XCTUnwrap(linkedReader(root))
        XCTAssertEqual(comparison.pairs.count, 2)
        let selection = (view.string as NSString).range(of: "晚星")
        view.setSelectedRange(selection)
        let origin = view.visibleRect.origin
        let layout = try XCTUnwrap(view.layoutManager)
        let rect = layout.boundingRect(forGlyphRange: NSRange(location: 0, length: 1),
                                       in: try XCTUnwrap(view.textContainer))
        let point = view.convert(NSPoint(x: view.textContainerOrigin.x + rect.midX,
                                         y: view.textContainerOrigin.y + rect.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        var painted: Int?
        let subscription = comparison.imageHighlights.sink { painted = $0 }
        defer { subscription.cancel() }
        comparison.mouseMoved(with: event)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(painted, 0)
        XCTAssertEqual(comparison.highlighted, 0)
        XCTAssertNotNil(layout.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil))
        comparison.highlight(1)
        XCTAssertNil(layout.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil))
        XCTAssertNotNil(layout.temporaryAttribute(.backgroundColor, atCharacterIndex: selection.location, effectiveRange: nil))
        XCTAssertEqual(view.selectedRange(), selection)
        XCTAssertEqual(view.visibleRect.origin, origin)
        session.editSource()
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertNil(linkedReader(root))
        XCTAssertNil(painted)
        XCTAssertEqual(session.draft, first + "\n\n" + second)
        XCTAssertEqual(calls, 1)
    }
}
