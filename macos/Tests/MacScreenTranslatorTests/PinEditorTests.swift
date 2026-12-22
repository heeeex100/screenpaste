import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinEditorTests: XCTestCase {
    func testTextCommitCancelAndEditorPreview() throws {
        _ = NSApplication.shared
        let sampleImage = NSImage(size: CGSize(width: 640, height: 284), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            let ink = NSColor(srgbRed: 0.11, green: 0.19, blue: 0.28, alpha: 1)
            func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat, bold: Bool = false) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
                    .foregroundColor: ink
                ])
            }
            label("Release notes", x: 40, y: 202, size: 31, bold: true)
            label("Capin    /    1.3 Preview 4", x: 40, y: 169, size: 15)
            NSColor.lightGray.setFill()
            CGRect(x: 40, y: 148, width: 560, height: 1).fill()
            label("Edit a pinned screenshot", x: 40, y: 97, size: 20, bold: true)
            label("Save a copy and keep the original intact.", x: 40, y: 57, size: 18)
            return true
        }
        let image = try XCTUnwrap(sampleImage.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var exported: CGImage?
        let model = PinEditor(image) { _, result in exported = result; return true }
        let window = PinEditorWindow(model: model)
        defer { window.close() }
        let scale = CGFloat(image.width) / 640
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x*scale, y: y*scale) }
        model.width = scale * 2.5
        var box = model.mark(at: point(32, 153))
        box.path = [point(291, 195)]
        model.tool = .arrow
        var arrow = model.mark(at: point(425, 104))
        arrow.path = [point(301, 171)]
        XCTAssertTrue(model.edit { try $0.add(box); try $0.add(arrow) })
        model.tool = .text
        model.caption = "取消"
        model.anchor = point(425, 70)
        window.cancelOperation(nil)
        XCTAssertTrue(model.caption.isEmpty)
        XCTAssertNil(model.anchor)
        model.caption = "编辑贴图"
        XCTAssertFalse(model.commitText())
        model.anchor = point(428, 70)
        XCTAssertTrue(model.commitText())
        model.tool = .rectangle
        model.width = 4
        model.export(.copy)
        XCTAssertNotNil(exported)
        XCTAssertFalse(model.document.dirty)
        XCTAssertTrue(model.document.base === image)
        model.status = ""
        let host = try XCTUnwrap(window.contentView)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
            for dark in [false,true] {
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                RunLoop.current.run(until: Date().addingTimeInterval(0.12))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(dark ? "edit-night.png" : "edit-day.png"))
            }
            try ImageExport.write(try XCTUnwrap(exported), to: URL(fileURLWithPath: path).appendingPathComponent("edit-export.png"))
        }
    }

    private func sample(_ width: Int = 400, _ height: Int = 240) throws -> CGImage {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: height-16, width: 8, height: 16))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func mark(_ tool: PinTool, _ x: Int, _ y: Int, _ u: Int, _ v: Int) -> PinMark {
        PinMark(tool: tool, start: CGPoint(x: x, y: y), path: [CGPoint(x: u, y: v)], color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    }

    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) throws -> NSColor {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let sample = try XCTUnwrap(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        ctx.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = try XCTUnwrap(ctx.data?.assumingMemoryBound(to: UInt8.self))
        return NSColor(srgbRed: CGFloat(bytes[0])/255, green: CGFloat(bytes[1])/255,
                       blue: CGFloat(bytes[2])/255, alpha: CGFloat(bytes[3])/255)
    }

    func testOrderedPixelsAndExportState() throws {
        let original = try sample()
        var doc = PinEditDocument(original)
        try doc.add(mark(.mosaic, 0, 0, 16, 16))
        XCTAssertEqual(try pixel(doc.flatten(), 3, 5).redComponent, 0.5, accuracy: 0.02)
        XCTAssertEqual(try pixel(doc.flatten(), 14, 5).redComponent, 0.5, accuracy: 0.02)
        let mosaic = doc.base
        try doc.add(mark(.rectangle, 40, 40, 150, 140))
        try doc.add(mark(.pen, 20, 60, 180, 60))
        try doc.add(mark(.arrow, 90, 10, 90, 160))
        XCTAssertTrue(doc.base === mosaic)
        XCTAssertEqual(doc.annotations.count, 3)
        for (x,y) in [(40,50),(35,60),(90,23)] {
            XCTAssertLessThan(try pixel(doc.flatten(), x, y).greenComponent, 0.05)
        }
        try doc.add(mark(.blackout, 32, 30, 130, 90))
        try doc.add(mark(.crop, 220, 160, 30, 20))
        XCTAssertEqual(doc.base.width, 190)
        XCTAssertEqual(doc.base.height, 140)
        XCTAssertEqual(try pixel(doc.flatten(), 60, 40).redComponent, 0)
        XCTAssertEqual(try pixel(doc.flatten(), 60, 40).alphaComponent, 1)
        XCTAssertEqual(try pixel(original, 90, 60).greenComponent, 1)
        doc.markExported()
        try doc.undo()
        try doc.undo()
        XCTAssertTrue(doc.dirty)
        XCTAssertEqual(try pixel(doc.flatten(), 90, 60).redComponent, 1)
        try doc.redo()
        try doc.redo()
        XCTAssertFalse(doc.dirty)
        XCTAssertEqual(try pixel(doc.flatten(), 60, 40).redComponent, 0)
        try doc.undo()
        try doc.add(mark(.crop, 30, 20, 220, 160))
        XCTAssertFalse(doc.canRedo)
        XCTAssertTrue(doc.dirty)
    }

    func testTextPositionAndLongImage() throws {
        _ = NSApplication.shared
        var doc = PinEditDocument(try sample(320, 3600))
        try doc.add(PinMark(tool: .text, start: CGPoint(x: 16, y: 12), color: .black, caption: "Capin 文字"))
        let raster = NSBitmapImageRep(cgImage: try doc.flatten())
        XCTAssertTrue((12..<56).contains { y in
            (16..<140).contains { x in (raster.colorAt(x: x, y: y)?.redComponent ?? 1) < 0.5 }
        })
        try doc.add(mark(.blackout, 12, 3540, 310, 3600))
        XCTAssertEqual(try pixel(doc.flatten(), 40, 3599).redComponent, 0)
        XCTAssertEqual(try pixel(doc.flatten(), 40, 3539).redComponent, 1)
        let model = PinEditor(doc.base) { _,_ in false }
        let view = PinCanvas(model)
        view.setFrameSize(CGSize(width: 520, height: 330))
        XCTAssertEqual(view.pixel(CGPoint(x: view.picture.midX, y: view.picture.maxY)), CGPoint(x: 160, y: 3600))
        view.setZoom(1, around: CGPoint(x: view.picture.midX, y: view.picture.maxY))
        XCTAssertEqual(view.picture.width, 320)
        XCTAssertEqual(view.pixel(CGPoint(x: view.picture.midX, y: view.picture.maxY)), CGPoint(x: 160, y: 3600))
        XCTAssertEqual(PinTool.arrow.constrain(CGPoint(x: 100,y: 2), from: .zero), CGPoint(x: 100,y: 0))
        XCTAssertEqual(PinTool.crop.constrain(CGPoint(x: 28,y: 9), from: .zero), CGPoint(x: 9,y: 9))
    }

    // Opt-in: moves the system pointer and switches to a separate, running app.
    // NSCursor.current alone still passed when WindowServer showed an arrow.
    func testSystemCursorAcrossApplications() async throws {
        guard let targetID = ProcessInfo.processInfo.environment["CAPIN_CURSOR_TARGET_PID"] else { return }
        let target = try XCTUnwrap(NSRunningApplication(processIdentifier: try XCTUnwrap(Int32(targetID))))
        let app = NSApplication.shared
        let previous = NSWorkspace.shared.frontmostApplication
        let policy = app.activationPolicy()
        if policy == .prohibited { _ = app.setActivationPolicy(.accessory) }
        let desktop = try XCTUnwrap(NSScreen.screens.first).frame
        let origin = NSEvent.mouseLocation
        let frame = CGRect(x: desktop.midX - 200, y: desktop.midY - 120, width: 400, height: 240)
        let board = PinBoard()
        let pin = try board.pinImage(sample())
        func move(to point: CGPoint) {
            XCTAssertEqual(CGWarpMouseCursorPosition(CGPoint(x: point.x, y: desktop.maxY - point.y)), .success)
        }
        defer {
            board.close(pin)
            move(to: origin)
            if policy == .prohibited { _ = app.setActivationPolicy(policy) }
            previous?.activate(options: [])
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(250)) }
        func checkHover(_ tool: PinTool?, _ name: String) throws {
            let badge = try XCTUnwrap(pin.panel.inlineCanvas?.toolBadge)
            XCTAssertEqual(badge.isHidden, tool == nil, name)
            if let tool { XCTAssertEqual(badge.tool, tool, name) }
            XCTAssertFalse(pin.panel.isKeyWindow, name)
            XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, target.processIdentifier, name)
        }
        board.reveal(pin, at: frame)
        let canvas = CGPoint(x: frame.midX, y: frame.midY)
        let outside = CGPoint(x: frame.maxX + 30, y: frame.midY)
        for tool in [PinTool.pen, .text, .rectangle] {
            app.activate(ignoringOtherApps: true)
            try await settle()
            pin.panel.makeKeyAndOrderFront(nil)
            board.edit(pin, tool: tool)
            move(to: canvas)
            try await settle()
            let view = try XCTUnwrap(pin.panel.inlineCanvas)
            let expected = view.toolCursor
            XCTAssertTrue(view.toolBadge.isHidden)
            move(to: outside)
            XCTAssertTrue(target.activate(options: [.activateIgnoringOtherApps]))
            try await settle()
            move(to: canvas)
            try await settle()
            try checkHover(tool, tool.rawValue)
            move(to: CGPoint(x: frame.midX, y: frame.minY + 25))
            try await settle()
            try checkHover(nil, "工具栏")
            move(to: outside)
            try await settle()
            try checkHover(nil, "离开贴图")
            move(to: canvas)
            try await settle()
            try checkHover(tool, "返回画布")

            // Dispatch one click to our own panel. No system-wide click permission needed.
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                pin.panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type,
                    location: pin.panel.convertPoint(fromScreen: canvas), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pin.panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
            try await settle()
            XCTAssertTrue(view.toolBadge.isHidden)
            XCTAssertTrue(app.isActive)
            let system = try XCTUnwrap(NSCursor.currentSystem)
            XCTAssertEqual(system.image.size, expected.image.size, tool.rawValue)
            XCTAssertEqual(system.hotSpot, expected.hotSpot, tool.rawValue)
            if tool == .pen {
                XCTAssertEqual(view.model.document.annotations.count, 1)
                XCTAssertEqual(view.model.document.annotations.first?.start, CGPoint(x: 200, y: 120))
            }
            if tool == .text { XCTAssertNotNil(view.model.anchor) }
        }
    }

    func testBadgeAvoidsHotSpotAndDocument() throws {
        _ = NSApplication.shared
        let model = PinEditor(try sample()) { _,_ in false }
        let view = PinCanvas(model, inline: true)
        view.frame.size = CGSize(width: 130, height: 100)
        let badge = view.toolBadge
        for tool in PinTool.allCases {
            model.tool = tool
            for point in [CGPoint(x: 1, y: 1), CGPoint(x: 128, y: 99)] {
                badge.show(model, at: point, in: view.bounds)
                XCTAssertFalse(badge.isHidden)
                XCTAssertTrue(view.bounds.contains(badge.frame))
                XCTAssertFalse(badge.frame.contains(point))
                XCTAssertNil(badge.hitTest(CGPoint(x: badge.frame.midX, y: badge.frame.midY)))
                XCTAssertNotNil(badge.image)
            }
        }
        XCTAssertTrue(model.document.annotations.isEmpty)
        XCTAssertEqual(try pixel(model.document.flatten(), 100, 85).redComponent, 1)
        badge.show(model, at: .zero, in: CGRect(x: 0, y: 0, width: 12, height: 12))
        XCTAssertTrue(badge.isHidden)
    }

    func testToolCursorAfterPinLosesFocus() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let pin = try board.pinImage(sample())
        let other = NSWindow(contentRect: CGRect(x: 40, y: 70, width: 100, height: 80),
                             styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close(); board.close(pin) }
        board.reveal(pin, at: CGRect(x: 200, y: 120, width: 400, height: 240))
        let host = try XCTUnwrap(pin.panel.contentView)
        let point = CGPoint(x: 150, y: 135)
        func move(_ location: CGPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: location,
                modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            host.mouseMoved(with: event)
        }
        let enter = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        host.mouseEntered(with: enter)
        try move(point)
        XCTAssertTrue(NSCursor.current === NSCursor.openHand)
        board.edit(pin, tool: .pen)
        let canvas = try XCTUnwrap(pin.panel.inlineCanvas)
        host.layoutSubtreeIfNeeded()
        let tip = canvas.toolCursor
        XCTAssertEqual(tip.hotSpot, CGPoint(x: 10, y: 10))
        canvas.model.color = 2
        XCTAssertFalse(tip === canvas.toolCursor)
        let blue = canvas.toolCursor
        canvas.model.width = 7
        XCTAssertFalse(blue === canvas.toolCursor)
        host.mouseExited(with: enter)
        other.makeKeyAndOrderFront(nil)
        XCTAssertFalse(pin.panel.isKeyWindow)
        NSCursor.arrow.set()
        host.mouseEntered(with: enter)
        XCTAssertTrue(NSCursor.current === canvas.toolCursor)
        try move(CGPoint(x: 200, y: 25))
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
        try move(CGPoint(x: 200, y: 68))
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
        try move(point)
        XCTAssertTrue(NSCursor.current === canvas.toolCursor)
        XCTAssertFalse(pin.panel.isKeyWindow)
        for (type, location) in [(NSEvent.EventType.leftMouseDown, point), (.leftMouseUp, CGPoint(x: 200, y: 25))] {
            pin.panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location,
                modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
        }
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
        XCTAssertTrue(canvas.model.document.canUndo)
        for tool in [PinTool.text, .rectangle, .arrow, .blackout, .crop, .mosaic] {
            board.edit(pin, tool: tool)
            host.layoutSubtreeIfNeeded()
            try move(point)
            XCTAssertTrue(NSCursor.current === (tool == .text ? NSCursor.iBeam : NSCursor.crosshair), tool.rawValue)
        }
        host.mouseExited(with: enter)
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
        pin.panel.ignoresMouseEvents = true
        try move(point)
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
        pin.panel.ignoresMouseEvents = false
        canvas.cancelOperation(nil)
        host.mouseEntered(with: enter)
        try move(point)
        XCTAssertTrue(NSCursor.current === NSCursor.openHand)
    }

    func testPinContextMenuActionsAndDismissal() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let pasteboard = NSPasteboard.withUniqueName()
        board.pasteboard = pasteboard
        defer {
            for pin in board.pins { board.close(pin) }
            pasteboard.releaseGlobally()
        }
        let image = try board.pinImage(sample())
        let panel = image.panel
        let frame = CGRect(x: 120, y: 200, width: 400, height: 240)
        board.reveal(image, at: frame)
        func show(_ panel: PinPanel, control: Bool = false) throws -> [NSButton] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: control ? .leftMouseDown : .rightMouseDown,
                location: CGPoint(x: 54, y: 52), modifierFlags: control ? .control : [], timestamp: 0,
                windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            panel.sendEvent(event)
            XCTAssertTrue(panel.contextPopover.isShown)
            let content = try XCTUnwrap(panel.contextPopover.contentViewController?.view)
            XCTAssertTrue(content.window?.isVisible == true)
            return content.subviews.compactMap { $0 as? NSButton }
        }
        func key(_ code: UInt16) throws {
            panel.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)))
        }

        let rows = try show(panel)
        XCTAssertEqual(rows.map(\.title), panel.contentView?.menu?.items.filter { !$0.isSeparatorItem }.map(\.title))
        XCTAssertFalse(rows.contains { $0.title == "图片翻译…" })
        try key(125)
        try key(36)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertFalse(panel.contextPopover.isShown)
        XCTAssertEqual(panel.frame, frame)

        board.edit(image, tool: .pen)
        _ = try show(panel, control: true)
        try key(53)
        XCTAssertFalse(panel.contextPopover.isShown)
        XCTAssertNotNil(panel.inlineCanvas)
        panel.inlineCanvas?.cancelOperation(nil)

        board.imageTranslationEnabled = true
        var previews = 0
        board.previewImage = { _ in previews += 1 }
        let translated = try show(panel)
        try XCTUnwrap(translated.first { $0.title == "图片翻译…" }).performClick(nil)
        XCTAssertEqual(previews, 1)
        XCTAssertFalse(panel.contextPopover.isShown)
        _ = try show(panel)
        board.imageTranslationEnabled = false
        XCTAssertFalse(panel.contextPopover.isShown)
        _ = try show(panel)
        board.hideAll()
        XCTAssertFalse(panel.contextPopover.isShown)

        let text = try board.pinText("文字贴图")
        board.reveal(text, at: frame)
        let textRows = try show(text.panel)
        XCTAssertFalse(textRows.contains { $0.title == "编辑图片…" })
        try XCTUnwrap(textRows.first { $0.title == "复制文字" }).performClick(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), "文字贴图")
        let close = try XCTUnwrap(show(text.panel).last)
        close.performClick(nil)
        XCTAssertFalse(text.panel.contextPopover.isShown)
        XCTAssertFalse(board.pins.contains { $0 === text })
    }

    func testPinStylePersistenceAndIsolation() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(999, forKey: "pinEdit.color")
        defaults.set(-5, forKey: "pinEdit.width")
        defaults.set(40, forKey: "pinEdit.fontSize")
        defaults.set("unknown", forKey: "pinEdit.visibility")
        defaults.set(true, forKey: "unrelated")
        let settings = PinEditPreferences(defaults: defaults)
        XCTAssertEqual(settings.style, PinStyle())
        XCTAssertEqual(settings.toolbar, PinToolbarOptions())
        let board = PinBoard(preferences: settings)
        defer { for pin in board.pins { board.close(pin) } }
        let before = try board.pinImage(sample())
        let chosen = PinStyle(color: 2, width: 7, fontSize: 36)
        settings.style = chosen
        settings.toolbar = PinToolbarOptions(visibility: .always, autoExpand: false)
        let after = try board.pinImage(sample())
        let restored = PinEditPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertEqual(restored.style, chosen)
        XCTAssertEqual(restored.toolbar, settings.toolbar)
        settings.reset()
        XCTAssertTrue(defaults.bool(forKey: "unrelated"))
        XCTAssertEqual(PinEditPreferences(defaults: defaults).toolbar, PinToolbarOptions())
        XCTAssertEqual(PinEditPreferences(defaults: defaults).style, PinStyle())
        for (pin, style) in [(before, PinStyle()), (after, chosen)] {
            board.edit(pin, tool: .pen)
            let canvas = try XCTUnwrap(pin.panel.inlineCanvas)
            XCTAssertEqual(canvas.model.color, style.color)
            XCTAssertEqual(canvas.model.width, style.width)
            XCTAssertEqual(canvas.model.fontSize, style.fontSize)
            canvas.cancelOperation(nil)
            board.edit(pin)
            let editor = try XCTUnwrap(pin.editor)
            XCTAssertEqual(editor.model.width, style.width)
            XCTAssertEqual(editor.model.color, style.color)
            XCTAssertEqual(editor.model.fontSize, style.fontSize)
            editor.close()
        }
        board.close(after)
        let item = NSMenuItem()
        item.tag = 0
        board.reopen(item)
        let reopened = try XCTUnwrap(board.pins.last)
        board.edit(reopened, tool: .pen)
        XCTAssertEqual(reopened.panel.inlineCanvas?.model.color, chosen.color)
    }

    func testLivePinToolbarOptions() throws {
        _ = NSApplication.shared
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PinEditPreferences(defaults: defaults)
        let board = PinBoard(preferences: settings)
        let pin = try board.pinImage(sample())
        defer { board.close(pin) }
        board.reveal(pin, at: CGRect(x: 100, y: 120, width: 400, height: 240))
        let host = try XCTUnwrap(pin.panel.contentView)
        host.layoutSubtreeIfNeeded()
        let bar = try XCTUnwrap(host.subviews.compactMap { $0 as? PinEditToolbar }.first)
        let enter = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        host.mouseExited(with: enter)
        settings.toolbar.visibility = .always
        XCTAssertFalse(bar.isHidden)
        board.hideAll()
        XCTAssertTrue(bar.isHidden)
        board.showAll()
        XCTAssertFalse(bar.isHidden)
        let suspended = board.suspendVisiblePins()
        XCTAssertTrue(bar.isHidden)
        board.restoreSuspended(suspended)
        XCTAssertFalse(bar.isHidden)
        let passThrough = try XCTUnwrap(host.menu?.items.first { $0.title.hasPrefix("鼠标穿透") })
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(passThrough.action), to: passThrough.target, from: passThrough))
        XCTAssertTrue(bar.isHidden)
        board.restoreClicks()
        XCTAssertFalse(bar.isHidden)
        settings.toolbar.autoExpand = false
        board.edit(pin, tool: .pen)
        host.layoutSubtreeIfNeeded()
        let palette = try XCTUnwrap(bar.subviews.first { view in
            view.subviews.contains { $0.toolTip == "蓝色" }
        })
        XCTAssertTrue(palette.isHidden)
        let stack = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSStackView }.first)
        let pen = try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.toolTip == "画笔" })
        pen.performClick(nil)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(palette.isHidden)
        settings.toolbar.visibility = .hidden
        host.mouseEntered(with: enter)
        XCTAssertFalse(bar.isHidden)
        pin.panel.inlineCanvas?.cancelOperation(nil)
        XCTAssertTrue(bar.isHidden)
        host.mouseEntered(with: enter)
        XCTAssertTrue(bar.isHidden)
        XCTAssertEqual(host.menu?.item(withTitle: "编辑图片…")?.keyEquivalent, "e")
        settings.reset()
        XCTAssertFalse(bar.isHidden)
        host.mouseExited(with: enter)
        XCTAssertTrue(bar.isHidden)
    }

    func testHoverToolbarTargetsToolsAndPreservesEdits() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        defer { for pin in board.pins { pin.editor?.confirmDiscard = { true }; board.close(pin) } }
        let pin = try board.pinImage(sample())
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let frame = CGRect(x: screen.minX + 120, y: screen.minY + 120, width: 400, height: 240)
        board.reveal(pin, at: frame)
        let host = try XCTUnwrap(pin.panel.contentView)
        host.layoutSubtreeIfNeeded()
        let bar = try XCTUnwrap(host.subviews.compactMap { $0 as? PinEditToolbar }.first)
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        host.mouseExited(with: event)
        XCTAssertTrue(bar.isHidden)
        host.mouseEntered(with: event)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.frame.midX, host.bounds.midX, accuracy: 0.5)
        let stack = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSStackView }.first)
        func button(_ name: String) throws -> NSButton {
            try XCTUnwrap(stack.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.toolTip?.hasPrefix(name) == true })
        }
        let detail = try button("详细编辑")
        XCTAssertEqual(detail.imagePosition, .imageOnly)
        XCTAssertEqual(detail.title, "")
        XCTAssertNotNil(detail.image)
        XCTAssertEqual(detail.bounds.width, 28)
        let tools = try PinTool.allCases.map { try button($0.rawValue) }
        XCTAssertEqual(tools.count, PinTool.allCases.count)
        for (button, tool) in zip(tools, PinTool.allCases) {
            XCTAssertEqual(button.toolTip, tool.rawValue)
            XCTAssertNotNil(button.image)
            let centre = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: host)
            XCTAssertTrue(host.hitTest(centre) === button, tool.rawValue)
        }
        let optionMove = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: .option, timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0))
        host.mouseMoved(with: optionMove)
        XCTAssertTrue(bar.isHidden)
        host.mouseEntered(with: event)
        try button("画笔").performClick(nil)
        XCTAssertNil(pin.editor)
        let canvas = try XCTUnwrap(pin.panel.inlineCanvas)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.frame, host.bounds)
        XCTAssertEqual(canvas.picture, host.bounds)
        XCTAssertEqual(canvas.model.tool, .pen)
        func send(_ type: NSEvent.EventType, _ x: Int, _ y: Int) throws {
            let pt = canvas.convert(CGPoint(x: x, y: y), to: nil)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: pt, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: pin.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            pin.panel.sendEvent(event)
        }
        try send(.leftMouseDown, 45, 80)
        try send(.leftMouseDragged, 170, 80)
        try send(.leftMouseUp, 210, 80)
        XCTAssertEqual(canvas.model.document.annotations.first?.start, CGPoint(x: 45, y: 80))
        XCTAssertLessThan(try pixel(canvas.model.document.flatten(), 140, 80).greenComponent, 0.4)
        let choices = bar.subviews.flatMap { $0.subviews.compactMap { $0 as? NSButton } }
        let blue = try XCTUnwrap(choices.first { $0.toolTip == "蓝色" })
        let thick = try XCTUnwrap(choices.first { $0.toolTip == "线宽 7 px" })
        let palette = try XCTUnwrap(blue.superview)
        XCTAssertFalse(palette.isHidden)
        for control in [blue, thick] {
            let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: host)
            XCTAssertTrue(host.hitTest(point) === control)
            control.performClick(nil)
        }
        XCTAssertNil(pin.editor)
        try send(.leftMouseDown, 45, 105)
        try send(.leftMouseDragged, 170, 105)
        try send(.leftMouseUp, 210, 105)
        let strokes = canvas.model.document.annotations
        XCTAssertEqual(strokes.first?.width, 4)
        XCTAssertEqual(strokes.first?.color, PinEditor.colors[0].1)
        XCTAssertEqual(strokes.last?.width, 7)
        XCTAssertEqual(strokes.last?.color, PinEditor.colors[2].1)
        func preview(_ name: String) throws {
            guard let path = ProcessInfo.processInfo.environment["CAPIN_PIN_WINDOW_DIR"] else { return }
            host.mouseEntered(with: event)
            RunLoop.current.run(until: Date().addingTimeInterval(0.35))
            let capture = Process()
            capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            capture.arguments = ["-x", "-o", "-l", String(pin.panel.windowNumber), path + "/" + name + ".png"]
            try capture.run()
            capture.waitUntilExit()
            XCTAssertEqual(capture.terminationStatus, 0)
        }
        try preview("inline")
        try button("画笔").performClick(nil)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(palette.isHidden)
        XCTAssertTrue(pin.panel.inlineCanvas === canvas)
        try button("撤销").performClick(nil)
        try button("撤销").performClick(nil)
        XCTAssertFalse(canvas.model.document.canUndo)
        canvas.model.history(redo: true)
        func choice(_ label: String) throws -> NSButton {
            try XCTUnwrap(choices.first { $0.toolTip == label })
        }
        for (name, x, endX, width) in [("矩形", 38, 218, 2), ("箭头", 330, 230, 7)] {
            try button(name).performClick(nil)
            host.layoutSubtreeIfNeeded()
            XCTAssertFalse(palette.isHidden)
            try choice("线宽 \(width) px").performClick(nil)
            try send(.leftMouseDown, x, 35)
            try send(.leftMouseDragged, endX, 66)
            try send(.leftMouseUp, endX, 66)
            let shape = try XCTUnwrap(canvas.model.document.annotations.last)
            XCTAssertEqual(shape.tool.rawValue, name)
            XCTAssertEqual(shape.width, CGFloat(width))
            XCTAssertEqual(shape.color, PinEditor.colors[2].1)
        }
        try button("文字").performClick(nil)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(palette.isHidden)
        try send(.leftMouseDown, 40, 96)
        try send(.leftMouseUp, 40, 96)
        let field = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextField }.first)
        let input = try XCTUnwrap(field.currentEditor())
        input.string = "贴图文字"
        input.selectedRange = NSRange(location: 2, length: 0)
        try choice("白色").performClick(nil)
        XCTAssertEqual(field.backgroundColor, NSColor.black)
        try choice("绿色").performClick(nil)
        try choice("字号 36 px").performClick(nil)
        XCTAssertTrue(field.currentEditor() === input)
        XCTAssertEqual(input.selectedRange, NSRange(location: 2, length: 0))
        XCTAssertEqual(input.string, "贴图文字")
        XCTAssertEqual(input.font?.pointSize, 36)
        XCTAssertEqual(input.textColor, PinEditor.colors[3].1)
        XCTAssertEqual(canvas.model.width, 7)
        try button("矩形").performClick(nil)
        XCTAssertEqual(canvas.model.width, 7)
        try button("文字").performClick(nil)
        try preview("inline-text")
        try button("遮挡").performClick(nil)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(palette.isHidden)
        XCTAssertEqual(canvas.model.document.annotations.last?.fontSize, 36)
        XCTAssertEqual(canvas.model.document.annotations.last?.color, PinEditor.colors[3].1)
        XCTAssertEqual(canvas.model.document.annotations.last?.caption, "贴图文字")
        XCTAssertNil(pin.editor)
        let arrowPixel = try pixel(canvas.model.document.flatten(), 268, 56)
        try send(.leftMouseDown, 245, 25)
        try send(.leftMouseDragged, 300, 90)
        try send(.leftMouseUp, 300, 90)
        XCTAssertEqual(try pixel(canvas.model.document.flatten(), 268, 56).redComponent, 0)
        try button("完成").performClick(nil)
        XCTAssertNil(pin.panel.inlineCanvas)
        XCTAssertNil(pin.editor)
        XCTAssertEqual(try pixel(XCTUnwrap(pin.content.image), 268, 56).redComponent, 0)
        XCTAssertEqual(pin.contentFrame, frame)
        try button("矩形").performClick(nil)
        XCTAssertEqual(pin.panel.inlineCanvas?.model.width, 7)
        XCTAssertEqual(pin.panel.inlineCanvas?.model.color, 3)
        XCTAssertEqual(pin.panel.inlineCanvas?.model.fontSize, 36)
        try button("详细编辑").performClick(nil)
        XCTAssertNil(pin.panel.inlineCanvas)
        let editor = try XCTUnwrap(pin.editor)
        XCTAssertEqual(editor.model.fontSize, 36)
        XCTAssertTrue(editor.model.document.canUndo)
        editor.model.history(redo: false)
        XCTAssertEqual(try pixel(editor.model.document.flatten(), 268, 56), arrowPixel)
        editor.close()
        board.hideAll()
        XCTAssertTrue(bar.isHidden)
        board.showAll()
        pin.panel.setContentSize(CGSize(width: 130, height: 100))
        host.layoutSubtreeIfNeeded()
        host.mouseEntered(with: event)
        XCTAssertFalse(bar.isHidden)
        XCTAssertTrue(stack.isHidden)
        XCTAssertTrue(host.bounds.contains(bar.frame))
        let compact = try XCTUnwrap(bar.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertTrue(host.hitTest(CGPoint(x: bar.frame.midX, y: bar.frame.midY)) === compact)
        board.edit(pin, tool: .pen)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(palette.isHidden)
        XCTAssertTrue(host.bounds.contains(bar.frame))
        pin.panel.inlineCanvas?.cancelOperation(nil)
        pin.panel.setContentSize(frame.size)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(stack.isHidden)
        let text = try board.pinText("文字")
        let textView = try XCTUnwrap(text.panel.contentView)
        XCTAssertFalse(textView.subviews.contains { $0 is PinEditToolbar })
    }

    func testInlineCropCancelClipboardAndHistory() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let paste = NSPasteboard.withUniqueName()
        board.pasteboard = paste
        defer {
            for pin in board.pins { board.close(pin) }
            paste.releaseGlobally()
        }
        let pin = try board.pinImage(sample(800, 480))
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let frame = CGRect(x: screen.minX + 50, y: screen.minY + 100, width: 400, height: 240)
        board.reveal(pin, at: frame)
        board.edit(pin, tool: .pen)
        let initial = try XCTUnwrap(pin.panel.inlineCanvas)
        XCTAssertEqual(initial.pixel(CGPoint(x: 20, y: 25)), CGPoint(x: 40, y: 50))
        XCTAssertTrue(initial.model.edit { try $0.add(mark(.pen, 10, 70, 350, 70)) })
        initial.cancelOperation(nil)
        XCTAssertNil(pin.panel.inlineCanvas)
        XCTAssertEqual(try pixel(XCTUnwrap(pin.content.image), 80, 70).greenComponent, 1)
        board.edit(pin, tool: .crop)
        let canvas = try XCTUnwrap(pin.panel.inlineCanvas)
        XCTAssertTrue(canvas.model.edit { try $0.add(mark(.crop, 40, 50, 680, 410)) })
        XCTAssertTrue(canvas.model.edit { try $0.add(mark(.blackout, 20, 20, 180, 90)) })
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil, characters: "c",
            charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
        XCTAssertTrue(pin.panel.performKeyEquivalent(with: event))
        XCTAssertNil(pin.panel.inlineCanvas)
        let png = try XCTUnwrap(paste.data(forType: .png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: png)?.cgImage)
        XCTAssertEqual(image.width, 640)
        XCTAssertEqual(image.height, 360)
        XCTAssertEqual(try pixel(image, 30, 30).redComponent, 0)
        XCTAssertEqual(pin.contentFrame, CGRect(x: frame.minX + 20, y: frame.maxY - 205, width: 320, height: 180))
        board.edit(pin, tool: .pen)
        let undo = try XCTUnwrap(pin.panel.inlineCanvas)
        undo.model.history(redo: false)
        undo.model.history(redo: false)
        undo.finish?()
        XCTAssertEqual(pin.contentFrame, frame)
        XCTAssertEqual(pin.content.image?.width, 800)
        board.edit(pin, tool: .blackout)
        let last = try XCTUnwrap(pin.panel.inlineCanvas)
        XCTAssertTrue(last.model.edit { try $0.add(mark(.blackout, 90, 60, 190, 100)) })
        board.close(pin)
        XCTAssertEqual(try pixel(XCTUnwrap(board.recent.first?.content.image), 100, 80).redComponent, 0)
    }

    func testEditorReuseCopyDuplicateAndClose() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        let paste = NSPasteboard.withUniqueName()
        board.pasteboard = paste
        defer {
            for p in board.pins { p.editor?.confirmDiscard = { true }; board.close(p) }
            paste.releaseGlobally()
        }
        let text = try board.pinText("样例")
        XCTAssertNil(text.panel.contentView?.menu?.item(withTitle: "编辑图片…"))
        let pin = try board.pinImage(sample(42,24))
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        board.reveal(pin, at: CGRect(x: screen.midX, y: screen.midY, width: 42, height: 24))
        let host = try XCTUnwrap(pin.panel.contentView)
        host.layoutSubtreeIfNeeded()
        let close = try XCTUnwrap(host.subviews.compactMap { $0 as? NSButton }.first)
        XCTAssertTrue(host.hitTest(CGPoint(x: host.bounds.midX, y: host.bounds.midY)) === host)
        let item = try XCTUnwrap(pin.panel.contentView?.menu?.item(withTitle: "编辑图片…"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        let editor = try XCTUnwrap(pin.editor)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
            timestamp: 0, windowNumber: pin.panel.windowNumber, context: nil, characters: "e",
            charactersIgnoringModifiers: "e", isARepeat: false, keyCode: 14))
        XCTAssertTrue(pin.panel.performKeyEquivalent(with: event))
        XCTAssertTrue(pin.editor === editor)
        let model = editor.model
        XCTAssertTrue(model.edit { try $0.add(mark(.crop, 2, 2, 32, 22)) })
        board.edit(pin, tool: .pen)
        let inline = try XCTUnwrap(pin.panel.inlineCanvas)
        XCTAssertNil(pin.editor)
        XCTAssertTrue(inline.model.edit { try $0.add(mark(.pen, 2, 3, 15, 10)) })
        inline.cancelOperation(nil)
        XCTAssertTrue(pin.editor === editor)
        XCTAssertTrue(model.document.dirty)
        XCTAssertEqual(model.document.base.width, 30)
        XCTAssertTrue(model.document.annotations.isEmpty)
        editor.confirmDiscard = { false }
        host.mouseEntered(with: event)
        close.performClick(nil)
        XCTAssertTrue(pin.editor === editor)
        XCTAssertFalse(pin.lifetime.isCancellationRequested)
        model.export(.copy)
        let data = try XCTUnwrap(paste.data(forType: .png))
        XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, 30)
        model.export(.pin)
        XCTAssertEqual(board.pins.count, 3)
        XCTAssertEqual(board.pins.last?.content.image?.height, 20)
        XCTAssertEqual(board.pins.last?.contentFrame.size, CGSize(width: 30, height: 20))
        XCTAssertEqual(pin.content.image?.width, 42)
        board.close(pin)
        XCTAssertNil(pin.editor)
        XCTAssertEqual(board.pins.count, 2)
    }

    func testCanvasEventsAndLayout() throws {
        _ = NSApplication.shared
        let model = PinEditor(try sample()) { _, _ in false }
        let window = PinEditorWindow(model: model)
        defer { window.close() }
        let host = try XCTUnwrap(window.contentView)
        for width in [860,520] {
            window.setContentSize(CGSize(width: width, height: width == 520 ? 338 : 555))
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let canvas = try XCTUnwrap(model.canvas)
            XCTAssertGreaterThan(canvas.bounds.height, 150)
            let box = canvas.picture
            func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
                let point = CGPoint(x: box.minX+x*box.width, y: box.minY+y*box.height)
                return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: canvas.convert(point, to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1))
            }
            canvas.mouseDown(with: try event(.leftMouseDown,0.2,0.2))
            canvas.mouseDragged(with: try event(.leftMouseDragged,0.8,0.7))
            window.cancelOperation(nil)
            XCTAssertNil(canvas.draft)
            canvas.mouseDown(with: try event(.leftMouseDown,0.2,0.2))
            canvas.mouseUp(with: try event(.leftMouseUp,0.8,0.7))
            XCTAssertLessThan(try pixel(model.document.flatten(),80,90).greenComponent,0.5)
            model.export(.copy)
            XCTAssertTrue(model.document.dirty)
            model.status = ""
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent("editor-\(width).png"))
            }
        }
    }
}
