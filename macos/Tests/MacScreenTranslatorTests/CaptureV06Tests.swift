import AppKit
import CoreImage
import XCTest
@testable import MacScreenTranslator

final class CaptureV06Tests: XCTestCase {
    private func rows(_ values: [UInt8], width: Int = 48) throws -> CGImage {
        let bytes = Data(values.flatMap { value in
            Array(repeating: [value, UInt8(72), UInt8(99), UInt8(255)], count: width).flatMap { $0 }
        })
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(width: width, height: values.count, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    @MainActor
    func testLocalPinSearchDoesNotTranslateOrUnhideOtherPins() async throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let image = try board.pinImage(rows(Array(0..<80)))
        let text = try board.pinText("草稿")
        defer { board.close(image); board.close(text) }
        var count = 0
        board.services = {
            PinServices(recognize: { _ in count += 1; return "Forest" }, translate: { _ in XCTFail(); return "" })
        }
        let a = await board.searchText(for: image)
        let b = await board.searchText(for: image)
        let c = await board.searchText(for: text)
        XCTAssertEqual(a, "Forest")
        XCTAssertEqual(b, a)
        XCTAssertEqual(c, "草稿")
        XCTAssertEqual(count, 1)
        board.hideAll()
        board.locatePin(image.id)
        XCTAssertTrue(image.panel.isVisible)
        XCTAssertFalse(text.panel.isVisible)
    }

    private func page(start: Int, header: Int = 16, footer: Int = 0, rail: Int = 0, thumb: Int = 0,
                      bodyRows: Int = 84, rounded: Bool = false, changed: (x: Int, y: Int)? = nil) throws -> CGImage {
        let width = 100 + rail, height = header + bodyRows + footer
        var pixels = Data(capacity: width * height * 4)
        for y in 0..<height {
            let row: Int
            if y < header { row = 230 + y % 20 }
            else if y >= height - footer { row = 210 + (y - height + footer) % 20 }
            else { row = (start + y - header) % 230 }
            for x in 0..<width {
                let padding = rounded ? 2 : 0
                let inset = rounded && (x == 100 || x == width - padding - 1) ? 2 : 0
                let inThumb = x < width - padding && ((thumb + inset)..<(thumb + 22 - inset)).contains(y)
                let value = x < 100 ? row : (inThumb ? 55 : 255)
                let green = x == changed?.x && y == changed?.y ? 0 : 72
                pixels.append(contentsOf: [UInt8(value), UInt8(green), 99, 255])
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    func testFixedFooterFollowsLastBodyRowAfterUndoAndRejoin() throws {
        for (header, rail) in [(0, 0), (16, 0), (16, 8)] {
            func frame(_ step: Int) throws -> CGImage {
                try page(start: step * 40, header: header, footer: 12, rail: rail, thumb: step * 15, rounded: true)
            }
            let first = try frame(0)
            var stitcher = try ScrollStitcher(first)
            XCTAssertEqual(try stitcher.append(frame(1)), .added)
            var sampler = ScrollStitcher.Sampler()
            XCTAssertNil(try sampler.observe(frame(2), into: &stitcher))
            XCTAssertEqual(try sampler.observe(frame(2), into: &stitcher), .added)
            let expected = try page(start: 0, header: header, footer: 12, bodyRows: 164)
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
            XCTAssertEqual(try stitcher.append(frame(3)), .added)
            stitcher.undoLastPart()
            XCTAssertEqual(try stitcher.append(frame(2)), .same)
            stitcher.undoLastPart()
            XCTAssertEqual(try stitcher.append(frame(1)), .same)
            XCTAssertEqual(try stitcher.append(frame(2)), .added)
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
            stitcher.undoLastPart()
            stitcher.undoLastPart()
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, first.dataProvider?.data as Data?)
        }
    }

    func testFixedFooterKeepsSharedBlankRowsInTheScrollingBody() throws {
        let footer = [UInt8](repeating: 245, count: 12)
        let body = (0..<164).map { i in
            (78..<84).contains(i) || (118..<124).contains(i) ? UInt8(255) : UInt8(i)
        }
        var stitcher = try ScrollStitcher(rows(Array(body.prefix(84)) + footer))
        XCTAssertEqual(try stitcher.append(rows(Array(body[40..<124]) + footer)), .added)
        XCTAssertEqual(try stitcher.append(rows(Array(body.suffix(84)) + footer)), .added)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try rows(body + footer).dataProvider?.data as Data?)
    }

    func testFixedFooterRejectsPeriodicBodyAndResetsOnUndo() throws {
        let footer = [UInt8](repeating: 245, count: 12)
        let repeated = (0..<100).map { UInt8($0 % 12) }
        var pattern = try ScrollStitcher(rows(Array(repeated.prefix(84)) + footer))
        XCTAssertEqual(try pattern.append(rows(Array(repeated[5..<89]) + footer)), .unmatched)

        var stitcher = try ScrollStitcher(rows(Array(0..<84) + footer))
        XCTAssertEqual(try stitcher.append(rows(Array(40..<124) + footer)), .added)
        stitcher.undoLastPart()
        let next = Array(UInt8(40)..<84) + footer + Array(UInt8(124)..<164)
        XCTAssertEqual(try stitcher.append(rows(next)), .added)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try rows(Array(0..<40) + next).dataProvider?.data as Data?)
    }

    func testFixedFooterCannotHideChangesOrCountTowardOverlap() throws {
        var stitcher = try ScrollStitcher(page(start: 0, footer: 12))
        XCTAssertEqual(try stitcher.append(page(start: 61, footer: 12)), .unmatched)
        XCTAssertEqual(try stitcher.append(page(start: 40, footer: 12, changed: (99, 103))), .unmatched)
        XCTAssertEqual(try stitcher.append(page(start: 40, footer: 12, changed: (99, 57))), .unmatched)
        XCTAssertEqual(try stitcher.append(page(start: 60, footer: 12)), .added)
        XCTAssertEqual(try stitcher.append(page(start: 80, footer: 12, changed: (0, 111))), .unmatched)
        XCTAssertEqual(stitcher.count, 2)
        let expected = try page(start: 0, footer: 12, bodyRows: 144)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
    }

    func testStickyHeaderAndScrollbarJoinExactBodyAndUndo() throws {
        for (header, rail) in [(16, 0), (0, 6), (16, 6)] {
            let first = try page(start: 0, header: header, rail: rail)
            let second = try page(start: 40, header: header, rail: rail, thumb: 14)
            let third = try page(start: 80, header: header, rail: rail, thumb: 32)
            var stitcher = try ScrollStitcher(first)
            XCTAssertEqual(try stitcher.append(second), .added)
            var sampler = ScrollStitcher.Sampler()
            XCTAssertNil(try sampler.observe(third, into: &stitcher))
            XCTAssertEqual(try sampler.observe(third, into: &stitcher), .added)
            XCTAssertEqual(try stitcher.append(second), .unmatched)
            let expected = try page(start: 0, header: header, bodyRows: 164)
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
            stitcher.undoLastPart()
            XCTAssertEqual(try stitcher.append(second), .same)
            XCTAssertEqual(try stitcher.append(third), .added)
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
            stitcher.undoLastPart()
            stitcher.undoLastPart()
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, first.dataProvider?.data as Data?)
        }
    }

    func testStickyHeaderNeverExcusesChangedBodyOrShortOverlap() throws {
        let first = try page(start: 0, rail: 6)
        var stitcher = try ScrollStitcher(first)
        for change in [(99, 35), (98, 9), (60, 40), (104, 52)] {
            XCTAssertEqual(try stitcher.append(page(start: 40, rail: 6, thumb: 20, changed: change)), .unmatched)
        }
        XCTAssertEqual(try stitcher.append(page(start: 61, rail: 6, thumb: 30)), .unmatched)
        XCTAssertEqual(stitcher.count, 1)
        XCTAssertEqual(try stitcher.append(page(start: 60, rail: 6, thumb: 28)), .added)
    }

    func testStripMustRemainIdenticalAndNeverBeCutFromARejectedFrame() throws {
        let first = try page(start: 0, rail: 8, rounded: true)
        var stitcher = try ScrollStitcher(first)
        XCTAssertEqual(try stitcher.append(page(start: 40, rail: 8, thumb: 12)), .unmatched)
        XCTAssertEqual(stitcher.outputWidth, 108)
        XCTAssertEqual(try stitcher.append(page(start: 40, rail: 8, thumb: 12, rounded: true)), .added)
        XCTAssertEqual(stitcher.outputWidth, 100)
        XCTAssertEqual(try stitcher.append(page(start: 80, rail: 8, thumb: 8, rounded: true)), .unmatched)
        XCTAssertEqual(try stitcher.append(page(start: 80, rail: 8, thumb: 26, rounded: true,
                                               changed: (104, 35))), .unmatched)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try page(start: 0, bodyRows: 124).dataProvider?.data as Data?)
        stitcher.undoLastPart()
        XCTAssertEqual(stitcher.outputWidth, 108)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, first.dataProvider?.data as Data?)
    }

    func testStickyHeaderCannotMakeRepetitionUnique() throws {
        let header = [UInt8](repeating: 244, count: 16)
        let pattern = (0..<160).map { UInt8($0 % 12) }
        var stitcher = try ScrollStitcher(rows(header + pattern[0..<84]))
        XCTAssertEqual(try stitcher.append(rows(header + pattern[5..<89])), .unmatched)
        XCTAssertEqual(stitcher.count, 1)
    }

    @MainActor
    func testPanelReportsCroppedWidthAndRestoresItOnUndo() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try page(start: 0, rail: 6)
        let next = try page(start: 40, rail: 6, thumb: 14)
        let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 106, height: 100),
                                        capture: { next }) { _ in }
        defer { session.cancelCapture() }
        let (panel, _, undo, done) = try scrollControls()
        let stack = try XCTUnwrap(panel.contentView as? NSStackView)
        let buttons = try XCTUnwrap(stack.arrangedSubviews.last as? NSStackView)
        let append = try XCTUnwrap(buttons.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "接下一段" })
        append.performClick(nil)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(panel.title.contains("2 段 · 100 × 140 · 已去滚动条"))
        undo.performClick(nil)
        XCTAssertTrue(panel.title.contains("1 段 · 106 × 100"))
        XCTAssertFalse(panel.title.contains("已去滚动条"))
    }

    func testStitchRecoversAfterMissAndPreservesExactPixels() throws {
        let original = try rows(Array(0..<100))
        var session = try ScrollStitcher(original)
        XCTAssertEqual(try session.append(original), .same)
        XCTAssertEqual(try session.append(rows(Array(77..<177))), .unmatched)
        XCTAssertEqual(try session.append(rows(Array(50..<150), width: 47)), .unmatched)
        XCTAssertEqual(session.count, 1)
        XCTAssertEqual(try session.append(rows(Array(76..<176))), .added)
        XCTAssertEqual(try session.append(rows(Array(120..<220))), .added)
        let result = try session.finish()
        XCTAssertEqual(result.height, 220)
        let expected = try rows(Array(0..<220))
        XCTAssertEqual(result.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
    }

    func testUndoRebuildsViewportAcrossPartsAndStopsAtFirstFrame() throws {
        let first = try rows(Array(0..<100))
        var stitcher = try ScrollStitcher(first)
        for start in [20, 40, 60, 80] {
            XCTAssertEqual(try stitcher.append(rows((start..<(start + 100)).map(UInt8.init))), .added)
        }
        XCTAssertEqual(try stitcher.append(rows(Array(80..<180))), .same)
        XCTAssertEqual(try stitcher.append(first), .unmatched)
        stitcher.undoLastPart()
        stitcher.undoLastPart()
        XCTAssertEqual(stitcher.count, 3)
        XCTAssertEqual(stitcher.height, 140)
        XCTAssertEqual(try stitcher.append(rows(Array(40..<140))), .same)
        XCTAssertEqual(try stitcher.append(rows(Array(50..<150))), .added)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try rows(Array(0..<150)).dataProvider?.data as Data?)
        for _ in 0..<4 { stitcher.undoLastPart() }
        XCTAssertEqual(stitcher.count, 1)
        XCTAssertEqual(stitcher.height, 100)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, first.dataProvider?.data as Data?)
        XCTAssertEqual(try stitcher.append(rows(Array(60..<160))), .added)
    }

    func testStitchRejectsBlankAndRepeatingOverlaps() throws {
        let blank = [UInt8](repeating: 0, count: 100)
        var first = try ScrollStitcher(rows(blank))
        XCTAssertEqual(try first.append(rows(Array(blank.prefix(80)) + Array(1...20))), .unmatched)
        let repeated = (0..<100).map { UInt8($0 % 10) }
        var second = try ScrollStitcher(rows(repeated))
        XCTAssertEqual(try second.append(rows(Array(repeated.prefix(80)) + Array(100..<120))), .unmatched)
        XCTAssertTrue(ScrollStitcher.fits(width: 1000, height: 32_000))
        XCTAssertFalse(ScrollStitcher.fits(width: 1001, height: 32_000))
        XCTAssertFalse(ScrollStitcher.fits(width: 10, height: 32_001))
    }

    func testLocalQRAndBlankImage() throws {
        let payload = "https://example.invalid/capin?item=6"
        let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        filter.setValue(Data(payload.utf8), forKey: "inputMessage")
        let qr = try XCTUnwrap(filter.outputImage).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let extent = qr.extent.insetBy(dx: -40, dy: -40)
        let image = qr.composited(over: CIImage(color: .white))
        let bitmap = try XCTUnwrap(CIContext(options: [.useSoftwareRenderer: true]).createCGImage(image, from: extent))
        XCTAssertEqual(try PinQR.read(bitmap), [payload])
        var document = PinEditDocument(bitmap)
        try document.add(PinMark(tool: .blackout, start: .zero,
                                 path: [CGPoint(x: bitmap.width, y: bitmap.height)], color: .black))
        XCTAssertEqual(try PinQR.read(document.flatten()), [])
        XCTAssertEqual(try PinQR.read(rows([UInt8](repeating: 0, count: 256), width: 256)), [])
    }

    @MainActor
    func testQuickScrollFromStandardCapture() throws {
        _ = NSApplication.shared
        XCTAssertFalse(NSScreen.screens.isEmpty)
        for screen in NSScreen.screens { try checkQuickScroll(on: screen) }
    }

    @MainActor
    private func checkQuickScroll(on screen: NSScreen) throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("unchanged", forType: .string)
        let scale = screen.backingScaleFactor
        let snapshot = try rows(Array(0..<200), width: Int(screen.frame.width * scale))
        let smart = SmartCapture(screen: screen.frame, desktopTop: screen.frame.maxY, windows: [
            .init(frame: CGRect(x: screen.frame.minX, y: 0, width: screen.frame.width, height: screen.frame.height), pid: -1)
        ])
        var outputs = [CaptureCommit]()
        var cropFrame = CGRect.zero
        let panel = SelectionOverlay(screen: screen, snapshot: snapshot, action: .pinImage, smart: smart,
                                     previous: CGRect(x: 40, y: 40, width: 90, height: 90), pasteboard: board) { commit, frame in
            if let commit { outputs.append(commit); cropFrame = frame }
        }
        defer { panel.orderOut(nil) }
        panel.present()
        let view = try XCTUnwrap(panel.contentView)
        let a = CGPoint(x: 50 / scale, y: view.bounds.height - 150 / scale)
        let b = CGPoint(x: 98 / scale, y: view.bounds.height - 50 / scale)
        func mouse(_ kind: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseMoved(with: try mouse(.mouseMoved, a))
        try press(panel, 1)
        try press(panel, 1, repeating: true)
        view.mouseMoved(with: try mouse(.mouseMoved, a))
        view.mouseDown(with: try mouse(.leftMouseDown, a))
        view.mouseUp(with: try mouse(.leftMouseUp, a))
        XCTAssertTrue(outputs.isEmpty)
        view.mouseDown(with: try mouse(.leftMouseDown, a))
        view.mouseDragged(with: try mouse(.leftMouseDragged, b))
        try press(panel, 1)
        view.mouseUp(with: try mouse(.leftMouseUp, b))
        XCTAssertEqual(outputs.map(\.kind), [.scroll])
        XCTAssertEqual(cropFrame, CGRect(x: screen.frame.minX + 50 / scale, y: screen.frame.maxY - 150 / scale,
                                         width: 48 / scale, height: 100 / scale))
        let first = try XCTUnwrap(outputs.first?.image)
        XCTAssertEqual(first.width, 48)
        XCTAssertEqual(first.height, 100)
        var stitcher = try ScrollStitcher(first)
        XCTAssertEqual(try stitcher.append(rows(Array(110..<210))), .added)
        let combined = try stitcher.finish()
        let expected = try rows(Array(50..<210))
        XCTAssertEqual(combined.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        XCTAssertEqual(board.string(forType: .string), "unchanged")
    }

    @MainActor
    func testQuickScrollToggleCancelAndReturnToPin() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let previous = CGRect(x: 20, y: screen.frame.height - 160, width: 180, height: 120)
        let smart = SmartCapture(screen: screen.frame, desktopTop: screen.frame.maxY, windows: [])
        let snapshot = try rows(Array(0..<200), width: 320)
        for (mode, keys, expected) in [(OutputKind.pinImage, [1, 53], nil as OutputKind?),
                                       (.pinImage, [], .pinImage), (.pinImage, [99], .scroll),
                                       (.pinImage, [1, 1, 15], .pinImage), (.translate, [1], .translate)] {
            var results = [OutputKind?]()
            var frame = NSRect.zero
            let overlay = SelectionOverlay(screen: screen, snapshot: snapshot, action: mode, smart: smart,
                                            previous: previous) { commit, bounds in
                results.append(commit?.kind)
                frame = bounds
            }
            defer { overlay.orderOut(nil) }
            overlay.present()
            for key in keys { try press(overlay, UInt16(key)) }
            if keys.last == 15 {
                XCTAssertEqual(frame, previous.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY))
            }
            if results.isEmpty {
                let view = try XCTUnwrap(overlay.contentView)
                for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let point = kind == .leftMouseDown ? CGPoint(x: 50, y: view.bounds.maxY - 180)
                                                       : CGPoint(x: 240, y: view.bounds.maxY - 40)
                    let mouse = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                        timestamp: 0, windowNumber: overlay.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                    if kind == .leftMouseDown { view.mouseDown(with: mouse) } else { view.mouseUp(with: mouse) }
                }
            }
            overlay.cancelOperation(nil)
            XCTAssertEqual(results, [expected], "keys \(keys)")
        }
    }

    @MainActor
    private func press(_ panel: SelectionOverlay, _ code: UInt16, repeating: Bool = false) throws {
        let character = [UInt16(1): "s", 15: "r", 53: "\u{1B}", 99: "\u{F706}"][code] ?? ""
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: code == 99 ? .function : [],
            timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: character,
            charactersIgnoringModifiers: character, isARepeat: repeating, keyCode: code))
        panel.sendEvent(event)
    }

    func testPreviewIsAnExactSliceAcrossTheLatestSeamAndUndo() throws {
        let first = try page(start: 0, footer: 12, rail: 6)
        var stitcher = try ScrollStitcher(first)
        let initial = try stitcher.preview()
        XCTAssertNil(initial.seam)
        XCTAssertEqual(initial.image.width, 106)
        XCTAssertEqual(initial.image.dataProvider?.data as Data?, (first.dataProvider!.data! as Data).suffix(106 * 48 * 4))
        for i in 1...5 {
            XCTAssertEqual(try stitcher.append(page(start: i * 8, footer: 12, rail: 6, thumb: i * 10)), .added)
        }
        for i in (1...5).reversed() {
            let preview = try stitcher.preview()
            XCTAssertEqual(stitcher.addedRows, 8)
            XCTAssertEqual(preview.image.width, 100)
            XCTAssertEqual(preview.image.height, 48)
            XCTAssertEqual(try XCTUnwrap(preview.seam), 28.0 / 48, accuracy: 0.001)
            let expected = try page(start: 0, footer: 12, bodyRows: 84 + i * 8)
            XCTAssertEqual(preview.image.dataProvider?.data as Data?, (expected.dataProvider!.data! as Data).suffix(100 * 48 * 4))
            XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
            stitcher.undoLastPart()
        }
        XCTAssertEqual(try stitcher.preview().image.dataProvider?.data as Data?, initial.image.dataProvider?.data as Data?)
    }

    func testWidePreviewIsBoundedAndSidePlacementAvoidsSelection() throws {
        let stitcher = try ScrollStitcher(rows(Array(0..<100), width: 1248))
        let image = try stitcher.preview().image
        XCTAssertEqual(image.width, 624)
        XCTAssertEqual(image.height, 50)
        let bounds = CGRect(x: -1440, y: -120, width: 1440, height: 800)
        let size = CGSize(width: 364, height: 308)
        for x in [-1440, -1000] {
            let frame = CGRect(x: x, y: -120, width: 1000, height: 800)
            let panel = try XCTUnwrap(ScrollCapture.placement(beside: frame, size: size, in: bounds))
            XCTAssertTrue(bounds.contains(panel))
            XCTAssertFalse(panel.intersects(frame))
        }
        XCTAssertNil(ScrollCapture.placement(beside: bounds, size: size, in: bounds))
    }

    @MainActor
    func testCrowdedPanelStartsCompactAndLeavesPreviewUnchangedOnMiss() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let miss = try rows(Array(95..<195))
        var calls = 0
        let session = try ScrollCapture(first: first, screen: screen, frame: screen.visibleFrame,
                                        capture: { calls += 1; return miss }) { _ in }
        defer { session.cancelCapture() }
        let (panel, _, _, done) = try scrollControls()
        let stack = try XCTUnwrap(panel.contentView as? NSStackView)
        let options = try XCTUnwrap(stack.arrangedSubviews.first as? NSStackView)
        let toggle = try XCTUnwrap(options.arrangedSubviews.last as? NSButton)
        let compact = panel.frame.height
        toggle.performClick(nil)
        XCTAssertGreaterThan(panel.frame.height, compact)
        let view = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? ScrollPreview }.first)
        for _ in 0..<200 where view.sample == nil { try await Task.sleep(for: .milliseconds(10)) }
        let original = try XCTUnwrap(view.sample?.image)
        let buttons = try XCTUnwrap(stack.arrangedSubviews.last as? NSStackView)
        let next = try XCTUnwrap(buttons.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "接下一段" })
        next.performClick(nil)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(view.sample?.image === original)
        XCTAssertTrue(panel.title.contains("1 段"))
        toggle.performClick(nil)
        toggle.performClick(nil)
        session.cancelCapture()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNil(view.sample)
    }

    @MainActor
    func testScrollPanelShowsAcceptedPreviewWithoutExtraCapture() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let second = try rows(Array(60..<160))
        var calls = 0
        let frame = CGRect(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20, width: 48, height: 100)
        let session = try ScrollCapture(first: first, screen: screen, frame: frame,
                                        capture: { calls += 1; return second }) { _ in }
        defer { session.cancelCapture() }
        let (panel, _, undo, done) = try scrollControls()
        let stack = try XCTUnwrap(panel.contentView as? NSStackView)
        let buttons = try XCTUnwrap(stack.arrangedSubviews.last as? NSStackView)
        let next = try XCTUnwrap(buttons.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "接下一段" })
        let options = try XCTUnwrap(stack.arrangedSubviews.first as? NSStackView)
        let toggle = try XCTUnwrap(options.arrangedSubviews.last as? NSButton)
        let preview = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? ScrollPreview }.first)
        let originalFrame = panel.frame
        XCTAssertFalse(frame.intersects(panel.frame))
        next.performClick(nil)
        for _ in 0..<200 where !done.isEnabled || preview.sample?.seam == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(panel.title.contains("2 段"))
        let expected = try rows(Array(76..<124))
        XCTAssertEqual(preview.sample?.image.dataProvider?.data as Data?, expected.dataProvider?.data as Data?)
        toggle.performClick(nil)
        XCTAssertNil(preview.sample)
        XCTAssertLessThan(panel.frame.height, originalFrame.height)
        toggle.performClick(nil)
        XCTAssertEqual(panel.frame, originalFrame)
        undo.performClick(nil)
        for _ in 0..<200 where preview.sample == nil || preview.sample?.seam != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(preview.sample?.image.dataProvider?.data as Data?, try rows(Array(52..<100)).dataProvider?.data as Data?)
        XCTAssertEqual(calls, 1)
        session.cancelCapture()
        XCTAssertNil(preview.sample)
    }

    @MainActor
    func testManualScrollCapturesOnlyOnDemandAndCompletesOnce() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let next = try rows(Array(60..<160))
        var calls = 0
        var heights: [Int] = []
        let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 48, height: 100),
                                        capture: { calls += 1; return next }) { heights.append($0?.height ?? 0) }
        defer { session.cancelCapture() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title.hasPrefix("滚动长截图 ·") })
        let view = try XCTUnwrap(panel.contentView as? NSStackView)
        view.layoutSubtreeIfNeeded()
        let buttons = try XCTUnwrap(view.arrangedSubviews.last as? NSStackView)
        let actions = buttons.arrangedSubviews.compactMap { $0 as? NSButton }
        let append = try XCTUnwrap(actions.first { $0.title == "接下一段" })
        let done = try XCTUnwrap(actions.first { $0.title == "完成钉住" })
        if let folder = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
            try await Task.sleep(nanoseconds: 250_000_000)
            panel.displayIfNeeded()
            let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(
                to: URL(fileURLWithPath: folder).appendingPathComponent("scroll-controls.png"))
        }
        XCTAssertTrue(view.bounds.contains(buttons.frame))
        XCTAssertTrue(append.frame.width > 30)
        XCTAssertEqual(calls, 0)
        append.performClick(nil)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(calls, 1)
        done.performClick(nil)
        for _ in 0..<200 where heights.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        session.cancelCapture()
        XCTAssertEqual(heights, [160])
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testUndoFromScrollPanelAndReplaceLastPartWithoutRecapture() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let wrong = try rows(Array(60..<100) + Array(repeating: UInt8(250), count: 60))
        let replacement = try rows(Array(40..<140))
        var calls = 0
        var result: CGImage?
        let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 48, height: 100),
                                        capture: { calls += 1; return calls == 1 ? wrong : replacement }) { result = $0 }
        defer { session.cancelCapture() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title.hasPrefix("滚动长截图 ·") })
        let view = try XCTUnwrap(panel.contentView as? NSStackView)
        let buttons = try XCTUnwrap(view.arrangedSubviews.last as? NSStackView)
        let actions = buttons.arrangedSubviews.compactMap { $0 as? NSButton }
        let undo = try XCTUnwrap(actions.first { $0.title == "撤回上一段" })
        let append = try XCTUnwrap(actions.first { $0.title == "接下一段" })
        let done = try XCTUnwrap(actions.first { $0.title == "完成钉住" })
        XCTAssertFalse(undo.isEnabled)
        append.performClick(nil)
        XCTAssertFalse(undo.isEnabled)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(undo.isEnabled)
        XCTAssertTrue(panel.title.contains("2 段 · 48 × 160"))
        append.performClick(nil)
        XCTAssertFalse(undo.isEnabled)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(panel.title.contains("2 段 · 48 × 160"))
        XCTAssertTrue(undo.isEnabled)
        undo.performClick(nil)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(panel.title.contains("1 段 · 48 × 100"))
        XCTAssertFalse(undo.isEnabled)
        XCTAssertEqual(calls, 2)
        append.performClick(nil)
        for _ in 0..<200 where !done.isEnabled { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(undo.isEnabled)
        done.performClick(nil)
        XCTAssertFalse(undo.isEnabled)
        for _ in 0..<200 where result == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(result?.dataProvider?.data as Data?, try rows(Array(0..<140)).dataProvider?.data as Data?)
    }

    func testGuideTracksUniqueContentWithoutAcceptingMovingFrames() throws {
        let first = try rows(Array(0..<100))
        var stitcher = try ScrollStitcher(first)
        let guide = stitcher.guide
        XCTAssertEqual(guide.origin - guide.target, 33)
        var sampler = ScrollStitcher.Sampler()
        for start in [12, 27, 33] {
            let moving = try rows((start..<(start + 100)).map(UInt8.init))
            XCTAssertNil(try sampler.observe(moving, into: &stitcher))
            XCTAssertEqual(sampler.trackedRow, guide.origin - start)
            XCTAssertEqual(stitcher.count, 1)
        }
        XCTAssertEqual(sampler.trackedRow, guide.target)
        XCTAssertEqual(try sampler.observe(rows(Array(33..<133)), into: &stitcher), .added)
        XCTAssertNil(sampler.trackedRow)
        XCTAssertEqual(stitcher.guide.origin - stitcher.guide.target, 50)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try rows(Array(0..<133)).dataProvider?.data as Data?)
        stitcher.undoLastPart()
        XCTAssertEqual(stitcher.guide, guide)
    }

    func testGuideIgnoresAmbiguousBlankAndReversedMotion() throws {
        let repeated = (0..<210).map { UInt8($0 % 12) }
        let blank = [UInt8](repeating: 128, count: 100)
        let unique = Array(UInt8(20)..<120)
        for (first, next) in [(Array(repeated.prefix(100)), Array(repeated[20..<120])),
                              (blank, blank), (unique, Array(0..<100))] {
            var stitcher = try ScrollStitcher(rows(first))
            var sampler = ScrollStitcher.Sampler()
            XCTAssertNil(try sampler.observe(rows(next), into: &stitcher))
            XCTAssertNil(sampler.trackedRow)
        }
    }

    func testGuideUsesBodyBetweenFixedBarsAndAllowsMinimumOverlap() throws {
        var stitcher = try ScrollStitcher(page(start: 0, footer: 12, rail: 6))
        let initial = stitcher.guide
        XCTAssertEqual(try stitcher.append(page(start: 30, footer: 12, rail: 6, thumb: 13)), .added)
        XCTAssertEqual(stitcher.guide.target, 16 + 21)
        XCTAssertEqual(stitcher.guide.origin, 16 + 63)
        var sampler = ScrollStitcher.Sampler()
        let next = try page(start: 72, footer: 12, rail: 6, thumb: 35)
        XCTAssertNil(try sampler.observe(next, into: &stitcher))
        XCTAssertEqual(sampler.trackedRow, stitcher.guide.target)
        XCTAssertEqual(try sampler.observe(next, into: &stitcher), .added)
        stitcher.undoLastPart()
        stitcher.undoLastPart()
        XCTAssertEqual(stitcher.guide, initial)
        let tiny = try ScrollStitcher(rows(Array(0..<30))).guide
        XCTAssertLessThanOrEqual(tiny.origin - tiny.target, 30 - 24)
    }

    @MainActor
    func testGuideIsVisibleWithoutExtraManualCapture() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let frame = CGRect(x: screen.frame.midX - 160, y: screen.frame.midY - 120, width: 320, height: 240)
        let first = try page(start: 0, header: 0, bodyRows: 240)
        let session = try ScrollCapture(first: first, screen: screen, frame: frame, capture: {
            XCTFail("手动模式下引导不应触发取屏")
            return first
        }) { _ in }
        defer { session.cancelCapture() }
        let outline = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.contentView?.identifier?.rawValue == "scroll.guide" })
        XCTAssertTrue(outline.ignoresMouseEvents)
        XCTAssertTrue(outline.frame.contains(frame))
        let ruler = try XCTUnwrap(outline.contentView as? ScrollGuideView)
        XCTAssertTrue(ruler.hasMarkers)
        let small = ScrollGuideView(selection: CGRect(x: 0, y: 0, width: 320, height: 32), screen: screen.frame)
        small.guide = try ScrollStitcher(rows(Array(0..<64))).guide
        XCTAssertFalse(small.hasMarkers)
        session.cancelCapture()
        XCTAssertFalse(outline.isVisible)
    }

    func testStableSamplesCanRecoverFromOverscroll() throws {
        var stitcher = try ScrollStitcher(rows(Array(0..<100)))
        var sampler = ScrollStitcher.Sampler()
        let beyond = try rows(Array(90..<190))
        let recovered = try rows(Array(50..<150))
        XCTAssertNil(try sampler.observe(beyond, into: &stitcher))
        XCTAssertEqual(try sampler.observe(beyond, into: &stitcher), .unmatched)
        XCTAssertNil(try sampler.observe(beyond, into: &stitcher))
        XCTAssertNil(try sampler.observe(recovered, into: &stitcher))
        XCTAssertEqual(try sampler.observe(recovered, into: &stitcher), .added)
        XCTAssertNil(try sampler.observe(recovered, into: &stitcher))
        XCTAssertEqual(stitcher.count, 2)
        XCTAssertEqual(try stitcher.finish().dataProvider?.data as Data?,
                       try rows(Array(0..<150)).dataProvider?.data as Data?)
    }

    @MainActor
    private func scrollControls() throws -> (panel: NSWindow, auto: NSButton, undo: NSButton, done: NSButton) {
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title.hasPrefix("滚动长截图 ·") })
        let stack = try XCTUnwrap(panel.contentView as? NSStackView)
        let options = try XCTUnwrap(stack.arrangedSubviews.first as? NSStackView)
        let auto = try XCTUnwrap(options.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.title == "自动接图" })
        let buttons = try XCTUnwrap(stack.arrangedSubviews.last as? NSStackView)
        let actions = buttons.arrangedSubviews.compactMap { $0 as? NSButton }
        return (panel, auto, try XCTUnwrap(actions.first { $0.title == "撤回上一段" }),
                try XCTUnwrap(actions.first { $0.title == "完成钉住" }))
    }

    @MainActor
    func testAutoScrollRefusesMovingOrUnmatchedEndAndKeepsFirstFrame() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let moving = try rows(Array(20..<120))
        let other = try rows(Array(110..<210))
        for frames in [[moving, first], [other, other], []] {
            var calls = 0
            var results: [CGImage?] = []
            let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 48, height: 100),
                                            capture: {
                defer { calls += 1 }
                guard !frames.isEmpty else { throw PinContentError.copyFailed }
                return frames[calls % frames.count]
            }) { results.append($0) }
            defer { session.cancelCapture() }
            let (panel, auto, undo, done) = try scrollControls()
            auto.performClick(nil)
            done.performClick(nil)
            for _ in 0..<200 where !done.isEnabled { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(auto.state, .off)
            XCTAssertTrue(panel.isVisible)
            XCTAssertFalse(undo.isEnabled)
            XCTAssertTrue(results.isEmpty)
            let stopped = calls
            done.performClick(nil)
            for _ in 0..<200 where results.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertEqual(calls, stopped)
            XCTAssertEqual(results.count, 1)
            let result = try XCTUnwrap(results.first ?? nil)
            XCTAssertEqual(result.dataProvider?.data as Data?, first.dataProvider?.data as Data?)
        }
    }

    @MainActor
    func testAutoScrollDiscardsCaptureAfterPauseSwitchAndCancel() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let next = try rows(Array(60..<160))
        var delayed: CheckedContinuation<CGImage, Never>?
        var calls = 0
        var results: [Int] = []
        let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 48, height: 100),
                                        capture: {
            calls += 1
            if calls % 2 == 1 { return next }
            return await withCheckedContinuation { delayed = $0 }
        }) { results.append($0?.height ?? 0) }
        defer { session.cancelCapture(); delayed?.resume(returning: next) }
        let (panel, auto, undo, _) = try scrollControls()
        for i in 0..<3 {
            auto.performClick(nil)
            for _ in 0..<200 where delayed == nil { try await Task.sleep(for: .milliseconds(10)) }
            let reply = try XCTUnwrap(delayed)
            switch i {
            case 0: auto.performClick(nil)
            case 1: NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil)
            default: session.cancelCapture()
            }
            delayed = nil
            reply.resume(returning: next)
            try await Task.sleep(for: .milliseconds(300))
            XCTAssertEqual(auto.state, .off)
            XCTAssertFalse(undo.isEnabled)
            XCTAssertTrue(panel.title.contains("1 段"))
            XCTAssertEqual(calls, 2 * (i + 1))
            XCTAssertEqual(results, i == 2 ? [0] : [])
        }
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor
    func testAutoScrollWaitsForStablePixelsAndStopsOnUndo() async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let first = try rows(Array(0..<100))
        let transient = try rows(Array(20..<120))
        let stable = try rows(Array(60..<160))
        var calls = 0
        var result: CGImage?
        let session = try ScrollCapture(first: first, screen: screen, frame: CGRect(x: 100, y: 100, width: 48, height: 100),
                                        capture: { calls += 1; return calls == 1 ? transient : stable }) { result = $0 }
        defer { session.cancelCapture() }
        let (panel, auto, undo, done) = try scrollControls()
        let stack = try XCTUnwrap(panel.contentView as? NSStackView)
        let preview = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? ScrollPreview }.first)
        XCTAssertEqual(auto.state, .off)
        XCTAssertEqual(calls, 0)
        auto.performClick(nil)
        for _ in 0..<300 where calls < 4 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(calls, 4)
        XCTAssertEqual(preview.sample?.image.dataProvider?.data as Data?, try rows(Array(76..<124)).dataProvider?.data as Data?)
        XCTAssertTrue(panel.title.contains("2 段 · 48 × 160"))
        undo.performClick(nil)
        XCTAssertEqual(auto.state, .off)
        let stopped = calls
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(calls, stopped)
        XCTAssertNil(preview.sample?.seam)
        XCTAssertTrue(panel.title.contains("1 段 · 48 × 100"))
        auto.performClick(nil)
        done.performClick(nil)
        for _ in 0..<200 where result == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(result?.dataProvider?.data as Data?, try rows(Array(0..<160)).dataProvider?.data as Data?)
    }

    @MainActor
    func testSinglePinRecoveryAndFavoriteSurviveReopen() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        defer { for pin in board.pins { board.close(pin) } }
        let other = try board.pinText("private fixture")
        let pin = try board.pinImage(rows(Array(0..<120)))
        pin.name = "Reference"
        let commands = try XCTUnwrap(pin.panel.contentView?.menu)
        XCTAssertNotNil(commands.item(withTitle: "识别二维码…"))
        XCTAssertNil(other.panel.contentView?.menu?.item(withTitle: "识别二维码…"))
        let star = try XCTUnwrap(commands.item(withTitle: "收藏贴图"))
        NSApp.sendAction(try XCTUnwrap(star.action), to: star.target, from: star)
        board.hideAll()
        let menu = NSMenu()
        board.menuNeedsUpdate(menu)
        XCTAssertFalse(menu.items.contains { $0.title.contains("private fixture") })
        let item = try XCTUnwrap(menu.items.first { $0.representedObject is UUID })
        XCTAssertEqual(item.title, "Reference")
        pin.panel.ignoresMouseEvents = true
        NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item)
        XCTAssertTrue(pin.panel.isVisible)
        XCTAssertFalse(pin.panel.ignoresMouseEvents)
        XCTAssertFalse(other.panel.isVisible)
        board.close(pin)
        let reopen = NSMenuItem()
        reopen.tag = 0
        board.reopen(reopen)
        XCTAssertEqual(board.pins.last?.name, "Reference")
        XCTAssertTrue(board.pins.last?.favorite == true)
    }
}
