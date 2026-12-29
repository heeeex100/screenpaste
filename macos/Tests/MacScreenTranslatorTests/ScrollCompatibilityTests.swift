import AppKit
import XCTest
@testable import MacScreenTranslator

final class ScrollCompatibilityTests: XCTestCase {
    private func frame(_ start: Int, header: Int = 16, thumb: Int? = nil, width: Int = 240,
                       height: Int = 180, changed: (Int, Int)? = nil) throws -> CGImage {
        var bytes = Data()
        for y in 0..<height {
            let row = start + y - header
            for x in 0..<width {
                var v = 90 + (row * 17) % 151
                if y < header { v = y == header - 1 ? 30 : (x == 25 && y < 10 ? 50 : 220) }
                if y >= height - 10 { v = 40 }
                if let thumb, (thumb..<thumb + 32).contains(y) {
                    let inset = max(0, 2 - min(y - thumb, thumb + 31 - y))
                    if (230 + inset..<238 - inset).contains(x) { v = v / 2 + (inset == 2 ? 4 : 0) }
                }
                if changed?.0 == x && changed?.1 == y { v = 0 }
                bytes.append(contentsOf: [UInt8(v), UInt8(v), UInt8(v), 255])
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func compare(_ s: ScrollStitcher, _ reference: CGImage) throws {
        XCTAssertEqual(s.outputWidth, reference.width)
        XCTAssertEqual(s.height, reference.height)
        XCTAssertEqual(try s.finish().dataProvider?.data as Data?, try PinImages.copy(reference).dataProvider?.data as Data?)
    }

    func testCollapsingHeaderAndUndo() throws {
        var s = try ScrollStitcher(frame(0, header: 32))
        XCTAssertEqual(try s.append(frame(40)), .added)
        XCTAssertEqual(try s.append(frame(90)), .added)
        s.undoLastPart()
        XCTAssertEqual(try s.append(frame(85)), .added)
        try compare(s, frame(0, header: 32, height: 281))
    }

    func testMovingOverlayAndFade() throws {
        let first = try frame(0, thumb: 27)
        var s = try ScrollStitcher(first)
        XCTAssertEqual(try s.append(frame(50, thumb: 52)), .added)
        XCTAssertEqual(try s.append(frame(100)), .added)
        try compare(s, frame(0, width: 230, height: 280))
        s.undoLastPart()
        s.undoLastPart()
        try compare(s, first)
    }

    func testRefusesChangedPixelsAndReversedOverlay() throws {
        let first = try frame(0, header: 32, thumb: 40)
        var s = try ScrollStitcher(first)
        for pixel in [(40, 5), (44, 15), (31, 51), (232, 81), (239, 39), (23, 175)] {
            XCTAssertEqual(try s.append(frame(40, thumb: 70, changed: pixel)), .unmatched)
        }
        XCTAssertEqual(try s.append(frame(40, thumb: 25)), .unmatched)
        try compare(s, first)
        XCTAssertEqual(try s.append(frame(40, thumb: 70)), .added)
        XCTAssertEqual(try s.append(frame(80, thumb: 66)), .unmatched)
        XCTAssertEqual(try s.append(frame(80, thumb: 98, changed: (235, 142))), .unmatched)
        XCTAssertEqual(try s.append(frame(80, thumb: 98)), .added)
        s.undoLastPart()
        XCTAssertEqual(try s.append(frame(90)), .added)
        try compare(s, frame(0, header: 32, width: 230, height: 286))
    }

    func testStableOverscrollHintThenRecovery() throws {
        var s = try ScrollStitcher(frame(0))
        var sampler = ScrollStitcher.Sampler()
        let far = try frame(138)
        XCTAssertNil(try sampler.observe(far, into: &s))
        XCTAssertEqual(try sampler.observe(far, into: &s), .unmatched)
        XCTAssertEqual(s.shortOverlap, 16)
        try compare(s, frame(0))
        let recovered = try frame(74)
        XCTAssertNil(try sampler.observe(recovered, into: &s))
        XCTAssertEqual(try sampler.observe(recovered, into: &s), .added)
        XCTAssertNil(s.shortOverlap)
        try compare(s, frame(0, height: 254))
    }
}
