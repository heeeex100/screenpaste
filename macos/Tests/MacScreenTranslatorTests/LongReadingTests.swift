import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class LongReadingTests: XCTestCase {
    private let table = "观测点\t能见度\n山谷北侧步道入口\t良好\n桥头\t一般"

    private var text: String {
        "观测记录\n\n" + table + "\n\n" + (1...80).map { "第\($0)段 🌿  " + String(repeating: "晨光穿过树林，照亮通往山谷的小径。", count: 4) }
            .joined(separator: "\n\n")
    }

    private func reader(in root: NSView) -> NSTextView? {
        if let view = root as? NSTextView, view.string == text { return view }
        for child in root.subviews {
            if let view = reader(in: child) { return view }
        }
        return nil
    }

    private func lineY(_ range: NSRange, in view: NSTextView) throws -> CGFloat {
        let layout = try XCTUnwrap(view.layoutManager)
        let glyph = layout.glyphIndexForCharacter(at: range.location)
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerOrigin.y
    }

    func testOnlyCompletePairedInterfaceBlocksAreCollapsed() throws {
        let ui = PluginCatalog.interfaceMarker
        let divider = PluginCatalog.separator
        let source = "Notes\r\n\(ui)\r\nHome"
        let body = source + divider + "笔记"
        for n in 0...ui.count {
            XCTAssertEqual(PluginCatalog.streamedBody(body + "\r\n  " + ui.prefix(n)), "笔记")
        }
        let raw = body + "\r\n  \(ui)  \r\n首页"
        XCTAssertEqual(PluginCatalog.streamedBody(raw), "笔记")
        let paired = try PluginCatalog.parse(raw)
        XCTAssertEqual(paired.translation, "笔记")
        XCTAssertEqual(paired.includingInterface.translation, "笔记\n\n首页")
        XCTAssertEqual(paired.includingInterface.source, "Notes\n\nHome")
        for (input, expected) in [
            ("Settings" + divider + "设置\n通用\n通知", "设置\n通用\n通知"),
            (body, "笔记"),
            ("Notes" + divider + "笔记\n\(ui)\n首页", "笔记\n\n首页"),
            (source + divider + "\(ui)\n首页", "首页"),
            (raw + "\n\(ui)\n设置", "笔记\n\n首页\n\n设置"),
            (body + "中有 \(ui) 标记", "笔记中有 \(ui) 标记")
        ] {
            let reply = try PluginCatalog.parse(input)
            XCTAssertNil(reply.peripheral)
            XCTAssertEqual(reply.translation, expected)
        }
    }

    func testTableReflowDuringStreamingAndPlainTextFallback() throws {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: TranslationReader(text: text, size: 17, findRequest: 0,
                                                            streaming: true, imageLayout: true))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.layoutSubtreeIfNeeded()
        let view = try XCTUnwrap(reader(in: host))
        let scroll = try XCTUnwrap(view.enclosingScrollView)
        let layout = try XCTUnwrap(view.layoutManager)
        let container = try XCTUnwrap(view.textContainer)
        layout.ensureLayout(for: container)
        func update(_ body: String, streaming: Bool, image: Bool = true) {
            host.rootView = TranslationReader(text: body, size: 17, findRequest: 0, streaming: streaming, imageLayout: image)
            host.layoutSubtreeIfNeeded()
            layout.ensureLayout(for: container)
        }
        let marker = (text as NSString).range(of: "第41段 🌿")
        view.setSelectedRange(marker)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: try lineY(marker, in: view) - 4))
        scroll.reflectScrolledClipView(scroll.contentView)
        let final = text + "\n\n记录完毕"
        update(final, streaming: true)
        XCTAssertEqual(try lineY(marker, in: view) - view.visibleRect.minY, 4, accuracy: 1)
        update(final, streaming: false)
        XCTAssertEqual(try lineY(marker, in: view) - view.visibleRect.minY, 4, accuracy: 1)
        XCTAssertEqual(view.selectedRange(), marker)
        XCTAssertEqual(view.string, final)
        func spacing(at offset: Int) throws -> CGFloat {
            try XCTUnwrap(view.textStorage?.attribute(.paragraphStyle, at: offset, effectiveRange: nil)
                          as? NSParagraphStyle).paragraphSpacing
        }
        XCTAssertEqual(try spacing(at: (text as NSString).range(of: "桥头").location), 5)
        for plain in ["晴天  多云\n夜间  大风", "名称\t数量\n项目\t三\t四", "\tif a\n\treturn b", "只有一行\t信息"] {
            update(plain, streaming: false)
            XCTAssertEqual(view.string, plain)
            XCTAssertEqual(try spacing(at: 0), 0)
            XCTAssertEqual(view.visibleRect.minY, 0, accuracy: 1)
            XCTAssertEqual(view.selectedRange(), NSRange(location: 0, length: 0))
        }
        update(table, streaming: false, image: false)
        XCTAssertEqual(try spacing(at: 0), 0)
        update(text, streaming: true)
        view.scrollToEndOfDocument(nil)
        update(final, streaming: false)
        XCTAssertLessThanOrEqual(view.bounds.height - view.visibleRect.maxY, 2)
    }

    func testPinnedLongTranslationHoldsPlaceWhenResizingType() async throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let pasteboard = NSPasteboard.withUniqueName()
        board.pasteboard = pasteboard
        defer { pasteboard.releaseGlobally() }
        let sample = NSImage(size: NSSize(width: 512, height: 300), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 16), .foregroundColor: NSColor.black]
            for (label, x, y) in [("Home", 8, 241), ("Notes", 8, 200), ("Field notes", 135, 241),
                                  ("Station", 135, 190), ("Visibility", 380, 190),
                                  ("North valley trail", 135, 162), ("Clear", 380, 162),
                                  ("Bridge", 135, 134), ("Fair", 380, 134), ("Settings", 8, 10)] {
                (label as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: font)
            }
            return true
        }
        let image = try XCTUnwrap(sample.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pin = try board.pinImage(image)
        let body = text
        var calls = 0
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), imageRecognitionOperation: { _, mode in
            guard case .model(let settings) = mode else { throw TranslationError.message("需要图片模型") }
            let instruction = try XCTUnwrap(settings.instruction)
            XCTAssertTrue(instruction.contains("main content first"))
            XCTAssertTrue(instruction.contains("TAB"))
            XCTAssertTrue(instruction.contains("<<<CAPIN_UI>>>"))
            calls += 1
            let content = "Field notes\n<<<CAPIN_UI>>>\nHome · Notes · Settings\n<<<TRANSLATION>>>\n" + body
            ChatCompletion.progress?(content + "\n<<<CAPIN_")
            let final = content + "\n<<<CAPIN_UI>>>\n首页 · 资料 · 设置"
            ChatCompletion.progress?(final)
            return final
        })
        let defaults = UserDefaults.standard
        let key = "imageTranslationTextSize"
        let savedSize = defaults.object(forKey: key)
        let savedConfirm = store.confirmImageUpload
        defer {
            board.close(pin)
            store.confirmImageUpload = savedConfirm
            defaults.set(savedSize, forKey: key)
        }
        defaults.set(14.0, forKey: key)
        store.confirmImageUpload = true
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
        let view = try XCTUnwrap(reader(in: root))
        XCTAssertTrue(session.hasInterface)
        XCTAssertFalse(session.showingAll)
        pin.panel.translationFace?.copy()
        XCTAssertEqual(pasteboard.string(forType: .string), body)
        if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("body.png"))
        }
        func click(_ x: CGFloat = 120, fromTop: CGFloat = 22) async throws {
            let point = NSPoint(x: x, y: pin.panel.frame.height - fromTop)
            for kind in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pin.panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                pin.panel.sendEvent(event)
                try await Task.sleep(for: .milliseconds(40))
            }
        }
        try await click()
        XCTAssertTrue(session.showingAll)
        let full = body + "\n\n首页 · 资料 · 设置"
        XCTAssertEqual(view.string, full)
        pin.panel.translationFace?.copy()
        XCTAssertEqual(pasteboard.string(forType: .string), full)
        try await click()
        XCTAssertEqual(view.string, body)
        session.editSource()
        XCTAssertEqual(session.draft, "Field notes")
        XCTAssertEqual(session.originalSource, "Field notes\n\nHome · Notes · Settings")
        session.cancel()
        let marker = (text as NSString).range(of: "第41段 🌿")
        let layout = try XCTUnwrap(view.layoutManager)
        layout.ensureLayout(for: try XCTUnwrap(view.textContainer))
        let columns = ["能见度", "良好", "一般"].map { cell in
            layout.location(forGlyphAt: layout.glyphIndexForCharacter(at: (text as NSString).range(of: cell).location)).x
        }
        XCTAssertEqual(columns[0], columns[1], accuracy: 1)
        XCTAssertEqual(columns[1], columns[2], accuracy: 1)
        view.setSelectedRange(marker)
        let scroll = try XCTUnwrap(view.enclosingScrollView)
        scroll.contentView.scroll(to: CGPoint(x: 0, y: try lineY(marker, in: view) - 4))
        scroll.reflectScrolledClipView(scroll.contentView)
        let y = try lineY(marker, in: view) - view.visibleRect.minY
        XCTAssertEqual(y, 4, accuracy: 1)
        for size in [26.0, 14.0] {
            defaults.set(size, forKey: key)
            try await Task.sleep(for: .milliseconds(220))
            let font = try XCTUnwrap(view.textStorage?.attribute(.font, at: marker.location, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(font.pointSize, size)
            XCTAssertEqual(try lineY(marker, in: view) - view.visibleRect.minY, y, accuracy: size + 8)
            XCTAssertEqual(view.selectedRange(), marker)
            XCTAssertEqual(view.string, text)
            let paste = NSPasteboard.withUniqueName()
            defer { paste.releaseGlobally() }
            XCTAssertTrue(view.writeSelection(to: paste, types: view.writablePasteboardTypes))
            XCTAssertEqual(paste.string(forType: .string), "第41段 🌿")
        }
        try await click()
        let extra = (full as NSString).range(of: "首页")
        XCTAssertTrue(view.visibleRect.contains(CGPoint(x: 30, y: try lineY(extra, in: view))))
        try await click()
        XCTAssertEqual(view.selectedRange(), marker)
        XCTAssertEqual(try lineY(marker, in: view) - view.visibleRect.minY, y, accuracy: 22)
        try await click(pin.panel.frame.width - 136)
        try await Task.sleep(for: .milliseconds(420))
        XCTAssertTrue(pin.panel.translationFace?.isReading == true)
        try await click(pin.panel.frame.width - 183, fromTop: 66)
        XCTAssertTrue(session.showingAll)
        XCTAssertEqual(session.result?.translation, full)
        let restored = ImageTranslationSession(session.image, store: store)
        XCTAssertNil(restored.start())
        XCTAssertTrue(restored.restored)
        XCTAssertEqual(restored.result?.translation, body)
        restored.toggleInterface()
        XCTAssertEqual(restored.result?.translation, full)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(store.history.entries.count, 1)
    }
}
