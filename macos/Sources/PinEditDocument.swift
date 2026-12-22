import AppKit

enum PinTool: String, CaseIterable {
    case crop = "裁剪", rectangle = "矩形", arrow = "箭头", pen = "画笔"
    case text = "文字", mosaic = "马赛克", blackout = "遮挡"

    var hasStylePalette: Bool { [.pen, .arrow, .rectangle, .text].contains(self) }

    var icon: String {
        switch self {
        case .crop: "crop"
        case .rectangle: "rectangle"
        case .arrow: "arrow.up.right"
        case .pen: "pencil.tip"
        case .text: "textformat.alt"
        case .mosaic: "square.grid.3x3.fill"
        case .blackout: "shield.fill"
        }
    }

    var hint: String {
        switch self {
        case .crop: "拖出保留区域，松开裁剪。按住 Shift 裁正方形"
        case .rectangle: "按住 Shift 画正方形"
        case .arrow: "按住 Shift 锁定方向"
        case .pen: "Esc 取消当前笔画"
        case .text: "点击图片定位，输入后按回车"
        case .mosaic: "敏感信息请用纯黑遮挡"
        case .blackout: "拖动选择区域，导出后该区域为纯黑像素"
        }
    }

    func constrain(_ end: CGPoint, from start: CGPoint) -> CGPoint {
        let x = end.x - start.x, y = end.y - start.y
        if self == .arrow {
            if abs(x) < abs(y) * 0.4142 { return CGPoint(x: start.x, y: end.y) }
            if abs(y) < abs(x) * 0.4142 { return CGPoint(x: end.x, y: start.y) }
        }
        guard self == .arrow || self == .rectangle || self == .crop else { return end }
        let side = min(abs(x), abs(y))
        return CGPoint(x: start.x + (x < 0 ? -side : side), y: start.y + (y < 0 ? -side : side))
    }
}

// Coordinates stay in source pixels with a top-left origin, including after each crop.
struct PinMark {
    let id = UUID()
    let tool: PinTool
    let start: CGPoint
    var path: [CGPoint] = []
    var color: NSColor = .systemRed
    var width: CGFloat = 4
    var fontSize: CGFloat = 27
    var caption = ""
    var end: CGPoint { path.last ?? start }
    var rect: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x-start.x), height: abs(end.y-start.y)).integral
    }
    var valid: Bool {
        switch tool {
        case .pen: true
        case .arrow: start != end
        case .text: !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default: !rect.isEmpty
        }
    }

    func draw(in c: CGContext) {
        c.saveGState()
        defer { c.restoreGState() }
        c.setStrokeColor(color.cgColor)
        c.setFillColor(color.cgColor)
        c.setLineWidth(width)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        switch tool {
        case .rectangle: c.stroke(rect)
        case .arrow:
            let x = end.x-start.x, y = end.y-start.y, distance = hypot(x,y)
            guard distance > 0 else { return }
            let ratio = min(0.45, (10 + width * 3) / distance)
            c.move(to: start)
            c.addLine(to: end)
            for k: CGFloat in [-0.47, 0.47] {
                c.move(to: end)
                c.addLine(to: CGPoint(x: end.x - ratio * (x + k*y), y: end.y - ratio * (y - k*x)))
            }
            c.strokePath()
        case .pen:
            if path.isEmpty {
                c.fillEllipse(in: CGRect(x: start.x-width/2, y: start.y-width/2, width: width, height: width))
            } else {
                c.move(to: start)
                for p in path { c.addLine(to: p) }
                c.strokePath()
            }
        case .text:
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
            (caption as NSString).draw(at: start, withAttributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold), .foregroundColor: color
            ])
            NSGraphicsContext.restoreGraphicsState()
        case .blackout:
            c.setShouldAntialias(false)
            c.setFillColor(CGColor(gray: 0, alpha: 1))
            c.fill(rect)
        case .crop, .mosaic: break
        }
    }

    fileprivate func applying(to image: CGImage, following: ArraySlice<PinMark> = []) throws -> CGImage {
        let w = image.width, h = image.height
        let region = rect.intersection(CGRect(x: 0, y: 0, width: w, height: h))
        let error = TranslationError.message("无法处理图片，请减小图片后再试。")
        if tool == .crop {
            guard !region.isEmpty, let cropped = image.cropping(to: region) else { throw error }
            return cropped
        }
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw error }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        if tool == .mosaic {
            guard !region.isEmpty, let bytes = c.data?.assumingMemoryBound(to: UInt8.self) else { throw error }
            let step = max(6, Int(width) * 4)
            let right = Int(region.maxX), bottom = Int(region.maxY)
            for y in stride(from: Int(region.minY), to: bottom, by: step) {
                for x in stride(from: Int(region.minX), to: right, by: step) {
                    let rows = y..<min(y+step, bottom), cols = x..<min(x+step, right)
                    let count = rows.count * cols.count
                    var sum = SIMD4<Int32>.zero
                    for j in rows {
                        for i in cols {
                            let p = bytes + (j*w+i)*4
                            sum &+= SIMD4(Int32(p[0]), Int32(p[1]), Int32(p[2]), Int32(p[3]))
                        }
                    }
                    let average = SIMD4<UInt8>(truncatingIfNeeded: sum / Int32(count))
                    for j in rows {
                        for i in cols { UnsafeMutableRawPointer(bytes + (j*w+i)*4).storeBytes(of: average, as: SIMD4<UInt8>.self) }
                    }
                }
            }
        } else {
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: 1, y: -1)
            draw(in: c)
            for item in following { item.draw(in: c) }
        }
        guard let result = c.makeImage() else { throw error }
        return result
    }
}

// Retain commands, not one full-screen bitmap for each undo step.
struct PinEditDocument {
    let original: CGImage
    private(set) var base: CGImage
    private var rasterCount = 0
    var annotations: ArraySlice<PinMark> { marks.dropFirst(rasterCount) }

    func flatten() throws -> CGImage {
        guard let first = annotations.first else { return base }
        return try first.applying(to: base, following: annotations.dropFirst())
    }
    private var marks: [PinMark] = []
    private var future: [PinMark] = []
    private var exported: UUID?
    var cropOrigin: CGPoint {
        marks.filter { $0.tool == .crop }.reduce(.zero) { offset, crop in
            CGPoint(x: offset.x + max(0, crop.rect.minX), y: offset.y + max(0, crop.rect.minY))
        }
    }
    var canUndo: Bool { !marks.isEmpty }
    var canRedo: Bool { !future.isEmpty }
    var dirty: Bool { canUndo && marks.last?.id != exported }

    init(_ image: CGImage) { original = image; base = image }
    mutating func markExported() { exported = marks.last?.id }

    private mutating func apply(_ mark: PinMark) throws {
        if [.crop, .blackout, .mosaic].contains(mark.tool) {
            base = try mark.applying(to: flatten())
            rasterCount = marks.count + 1
        }
        marks.append(mark)
    }

    mutating func add(_ mark: PinMark) throws {
        guard mark.valid else { return }
        try apply(mark)
        future.removeAll()
    }

    mutating func undo() throws {
        guard let last = marks.last else { return }
        if marks.count == rasterCount {
            // Replay only when crossing a crop, mosaic or blackout boundary.
            var replay = PinEditDocument(original)
            for prior in marks.dropLast() { try replay.apply(prior) }
            base = replay.base
            rasterCount = replay.rasterCount
        }
        future.append(last)
        marks.removeLast()
    }

    mutating func redo() throws {
        guard let mark = future.last else { return }
        try apply(mark)
        future.removeLast()
    }
}
