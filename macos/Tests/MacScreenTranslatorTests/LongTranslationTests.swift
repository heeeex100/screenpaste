import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class LongTranslationTests: XCTestCase {
    private let paragraphs = ["春", "夏", "秋"].map { String(repeating: $0, count: 1800) }
    private var article: String { paragraphs.joined(separator: "\n\n") }

    func testLongClipboardTranslationKeepsParagraphsAndOneHistoryEntry() async throws {
        var requests: [String] = []
        let store = TranslationStore(apiKey: "fixture", translationOperation: { text, _, _, _, _ in
            requests.append(text)
            guard text.count <= 3000 else { throw TranslationError.message("输入过长") }
            return ["春": "Spring", "夏": "Summer", "秋": "Fall"][String(text.prefix(1))] ?? "?"
        })
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString(article, forType: .string)
        await store.translateClipboard(from: board)?.value
        XCTAssertEqual(requests.map(\.count), [1800, 1800, 1800])
        XCTAssertEqual(store.state, .succeeded)
        XCTAssertEqual(store.translation, "Spring\n\nSummer\n\nFall")
        XCTAssertEqual(store.history.entries.count, 1)
    }

    func testNaturalBoundariesAndGraphemes() {
        let joint = "👩🏽‍💻"
        let pre = String(repeating: "甲", count: 1890)
        let tail = String(repeating: "乙", count: 1600)
        let intro = String(repeating: "甲", count: 1200)
        let testCases = [
            (intro + "\n\n" + pre, intro),
            (pre + "\r\n\r\n" + tail, pre),
            (pre + "。后面" + tail, pre + "。"),
            (pre + "  " + tail, pre),
            (pre + "\n" + tail, pre),
            (String(repeating: joint, count: 3001), String(repeating: joint, count: 3000)),
            (pre + "\n\n" + String(repeating: "丁。", count: 400) + tail, pre),
            (pre + " " + String(repeating: " ", count: 3500) + tail, pre)
        ]
        for (text, first) in testCases {
            let parts = TextSegments.split(text)
            XCTAssertEqual(parts.first?.text, first)
            XCTAssertEqual(parts.map { $0.separator + $0.text }.joined(), text)
            XCTAssertTrue(parts.allSatisfy { (1...3000).contains($0.text.count) })
        }
        XCTAssertEqual(TextSegments.split(String(repeating: joint, count: 3000)).count, 1)
    }

    func testWorkbenchButtonStreamsInOrder() async throws {
        _ = NSApplication.shared
        var calls = 0
        var progress = [String]()
        var displayed = [String]()
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), translationOperation: { _, _, _, _, _ in
            calls += 1
            ChatCompletion.progress?("段\(calls)")
            try await Task.sleep(for: .milliseconds(40))
            return "段\(calls)完"
        })
        let changes = store.$segmentProgress.compactMap { $0 }.sink { progress.append($0) }
        let partial = store.$partialTranslation.sink { displayed.append($0) }
        defer { changes.cancel(); partial.cancel() }
        store.source = article
        let content = ContentView(capture: {}, recognize: {}, pin: {}, pinClipboard: {}, pinImage: { _ in },
                                  pinText: { _ in }, setHotkeyEnabled: { _ in })
            .environmentObject(store).environmentObject(AppVisibilityController()).environmentObject(AppearanceController())
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 900, height: 510),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        AppVisibilityController.styleWorkbench(window)
        window.contentView = NSHostingView(rootView: content)
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        func clickFooter() async throws {
            for kind in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: NSPoint(x: 42, y: 26),
                    modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                window.sendEvent(event)
                try await Task.sleep(for: .milliseconds(30))
            }
        }
        try await clickFooter()
        for _ in 0..<100 where store.state != .succeeded { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(progress, ["翻译中 · 1/3", "翻译中 · 2/3", "翻译中 · 3/3"])
        XCTAssertTrue(displayed.contains("段1完\n\n段2"))
        XCTAssertEqual(store.translation, "段1完\n\n段2完\n\n段3完")
        XCTAssertNil(store.segmentProgress)
        XCTAssertEqual(store.history.entries.first?.result.source, article)
        XCTAssertEqual(store.history.entries.first?.result.translation, store.translation)
        try await clickFooter()
        func readers(_ view: NSView) -> [NSTextView] {
            if let text = view as? NSTextView, !text.isEditable { return [text] }
            return view.subviews.flatMap(readers)
        }
        let panes = readers(try XCTUnwrap(window.contentView))
        let source = try XCTUnwrap(panes.first { $0.string == article })
        let result = try XCTUnwrap(panes.first { $0.string == store.translation })
        let link = try XCTUnwrap(source.trackingAreas.compactMap { $0.owner as? SegmentComparison }.first)
        let pairs = try XCTUnwrap(link.pairs.count == 3 ? link.pairs : nil)
        let selected = pairs[1].translation
        result.setSelectedRange(selected)
        let originalTop = source.visibleRect.minY
        func highlighted(_ view: NSTextView, _ range: NSRange) -> Bool {
            view.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: range.location,
                                                   effectiveRange: nil) != nil
        }
        func hover(_ view: NSTextView, _ range: NSRange) async throws {
            let layout = try XCTUnwrap(view.layoutManager)
            let container = try XCTUnwrap(view.textContainer)
            layout.ensureLayout(for: container)
            let glyph = layout.glyphIndexForCharacter(at: range.location)
            let rect = layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            let origin = view.textContainerOrigin
            let point = view.convert(NSPoint(x: origin.x + rect.midX, y: origin.y + rect.midY), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 0, pressure: 0))
            // A test process has no active app. Deliver to the receiver
            // installed on this actual reader, using window coordinates.
            let receiver = try XCTUnwrap(view.trackingAreas.compactMap { $0.owner as? SegmentComparison }.first)
            receiver.mouseMoved(with: event)
            try await Task.sleep(for: .milliseconds(50))
        }
        try await hover(result, selected)
        XCTAssertEqual(link.current, 1)
        XCTAssertTrue(highlighted(source, pairs[1].source))
        XCTAssertTrue(highlighted(result, selected))
        XCTAssertFalse(highlighted(source, pairs[0].source))
        XCTAssertEqual(source.visibleRect.minY, originalTop)
        XCTAssertEqual(result.selectedRange(), selected)
        let paste = NSPasteboard.withUniqueName()
        defer { paste.releaseGlobally() }
        XCTAssertTrue(result.writeSelection(to: paste, types: result.writablePasteboardTypes))
        XCTAssertEqual(paste.string(forType: .string), "段2完")
        try await hover(source, pairs[0].source)
        XCTAssertEqual(link.current, 0)
        XCTAssertTrue(highlighted(result, pairs[0].translation))
        XCTAssertFalse(highlighted(result, selected))
        link.navigate(to: 2)
        XCTAssertGreaterThan(source.visibleRect.minY, originalTop)
        XCTAssertEqual(result.selectedRange(), selected)
        try await clickFooter()
        XCTAssertFalse(result.trackingAreas.contains { $0.owner === link })
        XCTAssertFalse(highlighted(result, pairs[2].translation))
        XCTAssertEqual(calls, 3)
    }

    func testMatchingUsesRequestRangesAcrossDuplicateAndReflowedReplies() async throws {
        let repeated = String(repeating: "👩🏽‍💻", count: 1700)
        let paragraphs = [repeated, repeated, String(repeating: "界", count: 1700)]
        let outputs = ["same", "same", "🌿 first\n\nsecond"]
        var n = 0
        let store = TranslationStore(apiKey: "fixture", translationOperation: { _, _, _, _, _ in
            defer { n += 1 }
            return outputs[n % 3]
        })
        let original = paragraphs.joined(separator: "\r\n\r\n")
        await store.translateInput(original)?.value
        XCTAssertEqual(store.segmentPairs.count, 3)
        for (index, pair) in store.segmentPairs.enumerated() {
            XCTAssertEqual((store.source as NSString).substring(with: pair.source), paragraphs[index])
            XCTAssertEqual((store.translation as NSString).substring(with: pair.translation), outputs[index])
        }
        let pairs = try XCTUnwrap(store.segmentPairs.count == 3 ? store.segmentPairs : nil)
        XCTAssertNotEqual(pairs[0].translation, pairs[1].translation)
        store.source += "!"
        XCTAssertTrue(store.segmentPairs.isEmpty)
        await store.translateInput("short")?.value
        XCTAssertTrue(store.segmentPairs.isEmpty)
    }

    func testInterruptionsNeverDispatchAnotherSegmentOrSavePartialResults() async {
        enum Action { case cancel, edit, key, replace, failure, empty }
        for action in [Action.cancel, .edit, .key, .replace, .failure, .empty] {
            var interrupted: (() -> Void)?
            var calls = 0
            var replacement: Task<Void, Never>?
            let store = TranslationStore(apiKey: "fixture", translationOperation: { text, _, _, _, _ in
                if text == "next" { return "新任务" }
                calls += 1
                ChatCompletion.progress?("部分")
                if calls == 2 {
                    interrupted?()
                    if action == .failure { throw TranslationError.message("请求中断") }
                    if action == .empty { return " " }
                }
                return "完整"
            })
            interrupted = { [weak store] in
                switch action {
                case .cancel: store?.cancelTranslation()
                case .edit: store?.source = "modified"
                case .key: store?.apiKey = "new-fixture"
                case .replace: replacement = store?.translateInput("next")
                case .failure, .empty: break
                }
            }
            await store.translateInput(article)?.value
            await replacement?.value
            XCTAssertEqual(calls, 2)
            XCTAssertFalse(store.isTranslating)
            XCTAssertNil(store.segmentProgress)
            XCTAssertEqual(store.partialTranslation, "")
            XCTAssertEqual(store.history.entries.count, action == .replace ? 1 : 0)
            XCTAssertEqual(store.translation, action == .replace ? "新任务" : "")
            switch action {
            case .failure, .empty:
                XCTAssertEqual(store.state, .failed)
                XCTAssertTrue(store.status.contains("2/3"))
            case .replace: XCTAssertEqual(store.state, .succeeded)
            default: XCTAssertEqual(store.state, .cancelled)
            }
        }
    }

    func testImageDraftRetryOnlySendsText() async throws {
        var images = 0
        var texts = [String]()
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), translationOperation: { text, _, _, _, _ in
            texts.append(text)
            if texts.count == 2 { throw TranslationError.message("中断") }
            return "译"
        }, imageRecognitionOperation: { _, _ in
            images += 1
            return "Title<<<TRANSLATION>>>标题"
        })
        let image = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let session = ImageTranslationSession(image, store: store)
        let profile = TranslationStore.Profile(store)
        await session.send(profile)?.value
        session.editSource()
        session.draft = article
        await session.translateDraft(profile)?.value
        XCTAssertEqual(session.result?.translation, "标题")
        XCTAssertTrue(session.error?.contains("2/3") == true)
        XCTAssertEqual(session.draft, article)
        XCTAssertEqual(store.history.entries.count, 1)
        await session.translateDraft(profile)?.value
        XCTAssertEqual(texts, Array(paragraphs.prefix(2)) + paragraphs)
        XCTAssertEqual(session.result?.translation, "译\n\n译\n\n译")
        XCTAssertEqual(store.history.entries.count, 2)
        XCTAssertNil(store.history.entries.first?.image)
        XCTAssertEqual(images, 1)
    }
}
