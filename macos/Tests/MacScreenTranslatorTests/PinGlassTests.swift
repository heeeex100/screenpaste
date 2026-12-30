import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class PinGlassTests: XCTestCase {
    /// Use a controlled pattern, never the user's desktop, to judge edge distortion.
    private func previewGlass(_ image: NSImage, dark: Bool, path: String) throws {
        let size = CGSize(width: 510, height: 260)
        let backdrop = NSImage(size: size, flipped: false) { rect in
            let colors: [NSColor] = dark
                ? [.init(srgbRed: 0.06, green: 0.08, blue: 0.16, alpha: 1),
                   .init(srgbRed: 0.24, green: 0.34, blue: 0.64, alpha: 1)]
                : [.init(srgbRed: 0.40, green: 0.69, blue: 0.87, alpha: 1),
                   .init(srgbRed: 0.91, green: 0.93, blue: 1, alpha: 1)]
            NSGradient(colors: colors)?.draw(in: rect, angle: 15)
            for x in stride(from: -180, through: 510, by: 42) {
                let stripe = NSBezierPath()
                stripe.move(to: CGPoint(x: x, y: 0))
                stripe.line(to: CGPoint(x: x+168, y: 260))
                stripe.lineWidth = 2
                NSColor.white.withAlphaComponent(0.38).setStroke()
                stripe.stroke()
            }
            return true
        }
        let window = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless,.nonactivatingPanel],
                             backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let root = NSImageView(frame: CGRect(origin: .zero, size: size))
        root.image = backdrop
        root.wantsLayer = true
        window.contentView = root
        let content = CGRect(x: (size.width - image.size.width) / 2, y: (size.height - image.size.height) / 2,
                             width: image.size.width, height: image.size.height)
        let glass = PinGlass(image: image, frame: content)
        root.addSubview(glass)
        window.center()
        window.orderFrontRegardless()
        defer { window.close() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        let name = dark ? "glass-night.png" : "glass-day.png"
        if ProcessInfo.processInfo.environment["CAPIN_GLASS_OFFSCREEN"] == "1" {
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(name))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l", String(window.windowNumber),
                             URL(fileURLWithPath: path).appendingPathComponent(name).path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }

    func testSheenKeepsSinglePixelStrokesSharp() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 160, height: 48)
        // Explicit 1x input avoids downsampling a Retina NSImage into the 1x test bitmap.
        let pixels = Data((0..<(160 * 48)).map { UInt8($0.isMultiple(of: 2) ? 0 : 255) })
        let provider = try XCTUnwrap(CGDataProvider(data: pixels as CFData))
        let source = try XCTUnwrap(CGImage(width: 160, height: 48, bitsPerComponent: 8, bitsPerPixel: 8,
            bytesPerRow: 160, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let image = NSImage(cgImage: source, size: size)
        let glass = PinGlass(image: image, frame: CGRect(origin: .zero, size: size))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        glass.picture.draw(glass.picture.bounds)
        func green(_ x: Int) throws -> CGFloat {
            try XCTUnwrap(bitmap.colorAt(x: x, y: 24)?.usingColorSpace(.sRGB)).greenComponent
        }
        var minimumContrast: CGFloat = 1
        for x in stride(from: 8, to: 152, by: 2) {
            minimumContrast = try min(minimumContrast, green(x + 1) - green(x))
        }
        XCTAssertGreaterThanOrEqual(minimumContrast, 0.90)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            XCTAssertLessThan(minimumContrast, 0.96)
        }
    }

    func testCloseButtonAndBorderPreservePinGeometry() throws {
        _ = NSApplication.shared
        let board = PinBoard()
        defer { for pin in board.pins { board.close(pin) } }
        let text = try board.pinText("文字样例")
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        for dark in [false, true] {
            let size = CGSize(width: 400, height: 178)
            let image = NSImage(size: size, flipped: false) { bounds in
                (dark ? NSColor(srgbRed: 0.11, green: 0.13, blue: 0.17, alpha: 1) : .white).setFill()
                bounds.fill()
                for x in stride(from: 24, through: 380, by: 24) {
                    NSColor.systemTeal.withAlphaComponent(0.65).setFill()
                    CGRect(x: x, y: 0, width: 4, height: 14).fill()
                }
                let color: NSColor = dark ? .white : .black
                ("清晨的光线 · Morning light  08:30" as NSString).draw(
                    at: CGPoint(x: 24, y: 72), withAttributes: [.font: NSFont.systemFont(ofSize: 10),
                                                               .foregroundColor: color])
                ("A quiet morning" as NSString).draw(at: CGPoint(x: 23, y: 130), withAttributes: [
                    .font: NSFont.boldSystemFont(ofSize: 19), .foregroundColor: color])
                ("The first light fell across the valley,\nturning the mist a pale blue." as NSString).draw(
                    at: CGPoint(x: 23, y: 89), withAttributes: [.font: NSFont.systemFont(ofSize: 15), .foregroundColor: color])
                return true
            }
            if let path = ProcessInfo.processInfo.environment["CAPIN_GLASS_PREVIEW_DIR"] {
                try previewGlass(image, dark: dark, path: path)
            }
            let source = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let pin = try board.pinImage(source)
            pin.panel.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let frame = CGRect(origin: CGPoint(x: screen.minX+60, y: screen.minY+60), size: size)
            board.reveal(pin, at: frame)
            let surface = try XCTUnwrap(pin.panel.contentView)
            surface.layoutSubtreeIfNeeded()
            XCTAssertEqual(pin.contentFrame, frame)
            let glass = try XCTUnwrap(surface.subviews.compactMap { $0 as? PinGlass }.first)
            XCTAssertEqual(glass.picture.frame, glass.bounds)
            XCTAssertEqual(glass.picture.frame.size, size)
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let material = try XCTUnwrap(glass.subviews.first as? NSGlassEffectView)
                XCTAssertEqual(material.style, .clear)
                XCTAssertEqual(material.alphaValue, 1)
            }
            #endif
            let button = try XCTUnwrap(surface.subviews.compactMap { $0 as? NSButton }.first)
            XCTAssertEqual(button.frame.maxY, surface.bounds.maxY - 3)
            XCTAssertEqual(button.frame.minX, 3)
            let target = CGPoint(x: button.frame.midX, y: button.frame.midY)
            surface.mouseExited(with: event)
            XCTAssertTrue(button.isHidden)
            XCTAssertTrue(surface.hitTest(target) === surface)
            pin.panel.ignoresMouseEvents = true
            surface.mouseEntered(with: event)
            XCTAssertTrue(button.isHidden)
            pin.panel.ignoresMouseEvents = false
            surface.mouseEntered(with: event)
            XCTAssertFalse(button.isHidden)
            button.layoutSubtreeIfNeeded()
            let backdrop = try XCTUnwrap(button.subviews.compactMap { $0 as? NSVisualEffectView }.first)
            XCTAssertEqual(backdrop.blendingMode, .withinWindow)
            XCTAssertEqual(backdrop.state, .active)
            XCTAssertEqual(backdrop.frame, button.bounds.insetBy(dx: 1, dy: 1))
            XCTAssertEqual(backdrop.frame.width, backdrop.frame.height)
            XCTAssertEqual(backdrop.layer?.cornerRadius, backdrop.frame.width / 2)
            XCTAssertTrue(backdrop.layer?.masksToBounds == true)
            let mark = try XCTUnwrap(button.subviews.last as? NSImageView)
            XCTAssertNotNil(mark.image)
            XCTAssertEqual(mark.frame, button.bounds)
            XCTAssertTrue(surface.hitTest(CGPoint(x: button.frame.midX, y: button.frame.midY)) === button)
            XCTAssertTrue(surface.hitTest(CGPoint(x: 20, y: 35)) === surface)
            if let path = ProcessInfo.processInfo.environment["CAPIN_PIN_WINDOW_DIR"] {
                for hovering in [false,true] {
                    if hovering { surface.mouseEntered(with: event) } else { surface.mouseExited(with: event) }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                    let name = (dark ? "pin-night" : "pin-day") + (hovering ? "-hover.png" : ".png")
                    let capture = Process()
                    capture.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    capture.arguments = ["-x", "-o", "-l", String(pin.panel.windowNumber),
                                         URL(fileURLWithPath: path).appendingPathComponent(name).path]
                    try capture.run()
                    capture.waitUntilExit()
                    XCTAssertEqual(capture.terminationStatus, 0)
                }
            }
            if let path = ProcessInfo.processInfo.environment["CAPIN_PREVIEW_DIR"] {
                RunLoop.current.run(until: Date().addingTimeInterval(0.12))
                let rep = try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in: surface.bounds))
                surface.cacheDisplay(in: surface.bounds, to: rep)
                let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
                try data.write(to: URL(fileURLWithPath: path).appendingPathComponent(dark ? "pin-night.png" : "pin-day.png"))
            }
            pin.panel.setFrameOrigin(CGPoint(x: frame.minX+19, y: frame.minY+22))
            let moved = pin.contentFrame
            surface.mouseEntered(with: event)
            button.performClick(nil)
            XCTAssertTrue(pin.lifetime.isCancellationRequested)
            XCTAssertEqual(board.pins.count, 1)
            XCTAssertEqual(board.recent.first?.frame, moved)
            let item = NSMenuItem()
            item.tag = 0
            board.reopen(item)
            let restored = try XCTUnwrap(board.pins.last)
            XCTAssertEqual(restored.contentFrame, moved)
            XCTAssertEqual(restored.content.image?.width, source.width)
            board.close(restored)
        }
        let view = try XCTUnwrap(text.panel.contentView)
        view.layoutSubtreeIfNeeded()
        view.mouseEntered(with: event)
        try XCTUnwrap(view.subviews.compactMap { $0 as? NSButton }.first).performClick(nil)
        XCTAssertTrue(board.pins.isEmpty)
    }
}
