import CryptoKit
import SwiftUI
import XCTest
@testable import MacScreenTranslator

@MainActor
final class TextHistoryArchiveTests: XCTestCase {
    private func fixture() -> TextHistoryArchive {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let key = SymmetricKey(size: .bits256)
        return TextHistoryArchive(file: directory.appendingPathComponent("history.data")) { _ in key }
    }

    private func store(_ archive: TextHistoryArchive) -> TranslationStore {
        TranslationStore(apiKey: "fixture-secret", archive: archive, translationOperation: { text, _, _, _, _ in
            "translated " + text
        })
    }

    func testOptInViaHistoryWindowNeverBackfills() async throws {
        _ = NSApplication.shared
        let archive = fixture()
        let workbench = store(archive)
        let history = workbench.history
        XCTAssertFalse(history.saving)
        await workbench.translateInput("before")?.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.file.path))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 520),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = NSHostingView(rootView: HistoryView(history: history) { _ in })
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(180))
        for kind in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: NSPoint(x: 112, y: 19),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertTrue(history.saving)
        await workbench.translateInput("after-opt-in")?.value
        let encrypted = try Data(contentsOf: archive.file)
        XCTAssertNil(encrypted.range(of: Data("after-opt-in".utf8)))
        XCTAssertNil(encrypted.range(of: Data("fixture-secret".utf8)))
        let restored = store(archive).history
        XCTAssertTrue(restored.saving)
        XCTAssertEqual(restored.entries.map(\.result.source), ["after-opt-in"])
        XCTAssertEqual(restored.entries.first?.result.translation, "translated after-opt-in")
        XCTAssertTrue(restored.entries.first?.matches("AFTER") == true)
        restored.setSaving(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.file.path))
        XCTAssertTrue(store(archive).history.entries.isEmpty)
        restored.setSaving(true)
        XCTAssertTrue(store(archive).history.entries.isEmpty)
    }

    func testImageDraftAndDirectOCRClipboardStayInMemory() async throws {
        let archive = fixture()
        let store = TranslationStore(apiKey: "fixture", plugins: try pluginFixture(), archive: archive,
            translationOperation: { text, _, _, _, _ in "T " + text },
            imageRecognitionOperation: { _, mode in
                if case .local = mode { return "local OCR" }
                return "image source<<<TRANSLATION>>>image translation"
            })
        store.history.setSaving(true)
        let image = try XCTUnwrap(CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        let session = ImageTranslationSession(image, store: store)
        await session.send(.init(store))?.value
        session.editSource()
        session.draft = "edited OCR"
        await session.translateDraft(.init(store))?.value
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        await store.processCapture(image, mode: .ocr, pasteboard: board)?.value
        await store.translateClipboard(from: board)?.value
        XCTAssertTrue(store.pasteSource(from: board))
        await store.translateInput(store.source + "!")?.value
        XCTAssertEqual(store.history.entries.count, 4)
        XCTAssertTrue(try XCTUnwrap(archive.read()).isEmpty)
        board.clearContents()
        board.setString("new clipboard", forType: .string)
        await store.translateClipboard(from: board)?.value
        XCTAssertEqual(try archive.read()?.map(\.source), ["new clipboard"])
    }

    func testRecordsAreBoundToOptInAtRequestStart() async throws {
        let archive = fixture()
        let store = store(archive)
        let first = store.translateInput("already in progress")
        store.history.setSaving(true)
        await first?.value
        let second = store.translateInput("previous consent")
        store.history.setSaving(false)
        store.history.setSaving(true)
        await second?.value
        let third = store.translateInput("cleared")
        store.history.clear()
        await third?.value
        XCTAssertTrue(try XCTUnwrap(archive.read()).isEmpty)
        for n in 1...21 { await store.translateInput("title \(n)")?.value }
        let restored = self.store(archive).history
        XCTAssertEqual(restored.entries.count, 20)
        XCTAssertEqual(restored.entries.last?.result.source, "title 2")
        restored.remove(try XCTUnwrap(restored.entries.first?.id))
        XCTAssertEqual(self.store(archive).history.entries.first?.result.source, "title 20")
        restored.clear()
        XCTAssertTrue(self.store(archive).history.entries.isEmpty)
    }

    func testFailedWriteDoesNotClaimDeletionOrOverwriteHistory() async throws {
        let archive = fixture()
        let store = store(archive)
        store.history.setSaving(true)
        await store.translateInput("kept")?.value
        var unavailable = false
        let reader = TextHistoryArchive(file: archive.file) { creating in
            if unavailable { throw CocoaError(.fileReadNoPermission) }
            return try archive.key(creating)
        }
        let history = self.store(reader).history
        unavailable = true
        history.remove(try XCTUnwrap(history.entries.first?.id))
        XCTAssertNotNil(history.storageError)
        XCTAssertEqual(history.entries.first?.result.source, "kept")
        XCTAssertEqual(try archive.read()?.map(\.source), ["kept"])
    }

    func testCorruptOrUnreadableFileIsNotSilentlyReplaced() throws {
        let archive = fixture()
        try archive.write([], creating: true)
        let bad = Data("corrupt".utf8)
        try bad.write(to: archive.file)
        let history = store(archive).history
        XCTAssertFalse(history.saving)
        XCTAssertTrue(history.unreadable)
        history.setSaving(true)
        history.clear()
        XCTAssertEqual(try Data(contentsOf: archive.file), bad)
        history.setSaving(false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.file.path))
        history.setSaving(true)
        XCTAssertTrue(history.saving)
    }
}
