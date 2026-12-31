import AppKit
import XCTest
@testable import MacScreenTranslator

@MainActor
final class SmartCaptureTests: XCTestCase {
    private let card = CGRect(x: 160, y: 200, width: 160, height: 90)
    private let window = CGRect(x: 100, y: 150, width: 320, height: 200)
    private let button = CGRect(x: 190, y: 226, width: 96, height: 32)

    private func picture(size: CGSize, scale: CGFloat, dark: Bool = false, open: Bool = false,
                         nested: Bool = false) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: scale, y: scale)
        let background = CGColor(gray: dark ? 0.13 : 0.90, alpha: 1)
        context.setFillColor(background)
        context.fill(CGRect(origin: .zero, size: size))
        context.setFillColor(CGColor(gray: dark ? 0.24 : 1, alpha: 1))
        context.fill(card)
        if open { context.fill(CGRect(x: card.maxX, y: card.minY, width: 100, height: card.height)) }
        context.setFillColor(CGColor(gray: dark ? 1 : 0, alpha: 1))
        context.fill(CGRect(x: 180, y: 240, width: 80, height: 4))
        if nested {
            context.setFillColor(CGColor(red: 0.10, green: 0.38, blue: 0.88, alpha: 1))
            context.addPath(CGPath(roundedRect: button, cornerWidth: 5, cornerHeight: 5, transform: nil))
            context.fillPath()
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testPaneTitleIsIntactBeforeRoundedPinDisplay() async throws {
        let size = CGSize(width: 520, height: 400)
        let pane = CGRect(x: 170, y: 150, width: 250, height: 178)
        let safe = CGRect(x: 170, y: 150, width: 250, height: 186)
        for scale: CGFloat in [1, 2] {
            for dark in [false, true] {
                let context = try XCTUnwrap(CGContext(data: nil, width: Int(size.width * scale),
                    height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.scaleBy(x: scale, y: scale)
                context.setFillColor(CGColor(gray: dark ? 0.1 : 1, alpha: 1))
                context.fill(CGRect(origin: .zero, size: size))
                context.setFillColor(CGColor(gray: dark ? 1 : 0, alpha: 1))
                for x in stride(from: 190, to: 260, by: 7) {
                    context.fill(CGRect(x: x, y: 316, width: 3, height: 14))
                }
                let image = try XCTUnwrap(context.makeImage())
                let regions = FrozenRegions(image)
                let frames = await regions.protectingTitles([button, pane], in: window, screen: size)
                XCTAssertEqual(frames, [button, safe])
                let actual = try XCTUnwrap(ScreenCapture.crop(displayImage: image, selection: XCTUnwrap(frames.last), screenSize: size))
                let reference = try XCTUnwrap(ScreenCapture.crop(displayImage: image, selection: safe, screenSize: size))
                XCTAssertEqual(actual.height, reference.height)
                XCTAssertEqual(try PinImages.copy(actual).dataProvider?.data as Data?,
                               try PinImages.copy(reference).dataProvider?.data as Data?)
                let clean = await regions.protectingTitles([safe], in: window, screen: size)
                XCTAssertEqual(clean, [safe])
                let parent = CGRect(x: 150, y: 150, width: 270, height: 183)
                let nested = await regions.protectingTitles([pane, parent], in: window, screen: size)
                XCTAssertEqual(nested, [CGRect(x: 170, y: 150, width: 250, height: 183), parent])
                let small = CGRect(x: 180, y: 310, width: 100, height: 18)
                let control = await regions.protectingTitles([small], in: window, screen: size)
                XCTAssertEqual(control, [small])
            }
        }
    }

    func testClickFrozenCardWithoutAccessibility() async throws {
        try await checkClick(expected: card)
    }

    func testNestedLevelsAndQueuedTabSurviveMouseJitter() async throws {
        try await checkClick(nested: true, expected: button)
        try await checkClick(nested: true, earlyTab: true, expected: card)
        try await checkClick(nested: true, tabs: [.shift], expected: window)
        try await checkClick(nested: true, tabs: [[], .shift], expected: button)
    }

    func testTabKeepsCardAfterAnotherHoverLookup() async throws {
        try await checkClick(nested: true, tabs: [[]], moveAgain: true, expected: card)
    }

    func testDarkLightClippingAndIncompleteEdges() async throws {
        let size = CGSize(width: 520, height: 400)
        for scale: CGFloat in [1, 2] {
            for dark in [false, true] {
                let point = CGPoint(x: 230, y: 242)
                let image = try picture(size: size, scale: scale, dark: dark, nested: true)
                let regions = FrozenRegions(image)
                let result = await regions.regions(at: point, in: window, screen: size)
                XCTAssertEqual(result, [button, card])
                let blank = await regions.regions(at: CGPoint(x: 120, y: 210), in: window, screen: size)
                XCTAssertTrue(blank.isEmpty)
                let clipped = await regions.regions(at: point, in: CGRect(x: 120, y: 160, width: 140, height: 200), screen: size)
                XCTAssertTrue(clipped.isEmpty)
                let incomplete = try picture(size: size, scale: scale, dark: dark, open: true)
                let open = await FrozenRegions(incomplete).regions(at: point, in: window, screen: size)
                XCTAssertTrue(open.isEmpty)
            }
        }
    }

    func testLateHoverCannotReplaceDragOrNewWindow() async throws {
        try await checkClick(switchWindow: true, expected: CGRect(x: 240, y: 155, width: 48, height: 170))
        try await checkClick(drag: true, expected: CGRect(x: 230, y: 242, width: 64, height: 40))
    }

    private func checkClick(nested: Bool = false, earlyTab: Bool = false, tabs: [NSEvent.ModifierFlags] = [],
                            moveAgain: Bool = false, switchWindow: Bool = false, drag: Bool = false, expected: CGRect) async throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let desktop = screen.frame
        let image = try picture(size: desktop.size, scale: screen.backingScaleFactor, nested: nested)
        let smart = SmartCapture(screen: desktop, desktopTop: desktop.maxY, windows: [
            .init(frame: CGRect(x: desktop.minX + (switchWindow ? 240 : 450), y: desktop.height - 325,
                                width: 48, height: 170), pid: -2),
            .init(frame: CGRect(x: desktop.minX + window.minX, y: desktop.height - window.maxY,
                                width: window.width, height: window.height), pid: -1)
        ])
        var selected: [CGRect] = []
        var pixels: CGImage?
        let panel = SelectionOverlay(screen: screen, snapshot: image, action: .pinImage, smart: smart) { result, frame in
            if let result {
                selected.append(frame.offsetBy(dx: -desktop.minX, dy: -desktop.minY))
                pixels = result.image
            }
        }
        defer { panel.cancelOperation(nil) }
        let view = try XCTUnwrap(panel.contentView)
        var point = CGPoint(x: 230, y: 242)
        func tab(_ flags: NSEvent.ModifierFlags) throws {
            panel.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: point, modifierFlags: flags,
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, characters: "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48)))
        }
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        view.mouseMoved(with: try event(.mouseMoved))
        if earlyTab { try tab([]) }
        if switchWindow {
            point.x = 250
            view.mouseMoved(with: try event(.mouseMoved))
        }
        if !drag {
            try await Task.sleep(for: .milliseconds(400))
            for flags in tabs { try tab(flags) }
            point.x += moveAgain ? 12 : 2
            view.mouseMoved(with: try event(.mouseMoved))
            if moveAgain { try await Task.sleep(for: .milliseconds(400)) }
        }
        view.mouseDown(with: try event(.leftMouseDown))
        if drag {
            point = CGPoint(x: 294, y: 282)
            view.mouseDragged(with: try event(.leftMouseDragged))
            try await Task.sleep(for: .milliseconds(200))
        }
        view.mouseUp(with: try event(.leftMouseUp))
        XCTAssertEqual(selected, [expected])
        let crop = try XCTUnwrap(ScreenCapture.crop(displayImage: image, selection: expected, screenSize: desktop.size))
        XCTAssertEqual(pixels?.dataProvider?.data as Data?, try PinImages.copy(crop).dataProvider?.data as Data?)
    }
}
