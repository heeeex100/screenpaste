import SwiftUI

@MainActor
final class PinEditor: ObservableObject {
    static let fontSizes = [18, 27, 36]
    static let widths = [2, 4, 7]
    static let colors: [(String, NSColor)] = [
        ("红色", .init(srgbRed: 228/255, green: 53/255, blue: 70/255, alpha: 1)),
        ("橙色", .init(srgbRed: 249/255, green: 139/255, blue: 23/255, alpha: 1)),
        ("蓝色", .init(srgbRed: 24/255, green: 111/255, blue: 232/255, alpha: 1)),
        ("绿色", .init(srgbRed: 0, green: 148/255, blue: 116/255, alpha: 1)),
        ("黑色", .black), ("白色", .white)
    ]
    enum Output { case copy, save, pin }
    @Published var document: PinEditDocument
    @Published var tool: PinTool = .rectangle { didSet { canvas?.invalidateToolCursor() } }
    @Published var color = 0 { didSet { canvas?.invalidateToolCursor() } }
    @Published var width: CGFloat = 4 { didSet { canvas?.invalidateToolCursor() } }
    @Published var fontSize: CGFloat = 27
    @Published var caption = ""
    @Published var anchor: CGPoint?
    @Published var status = ""
    @Published var zoom: CGFloat = 1
    weak var canvas: PinCanvas?
    let output: (Output, CGImage) -> Bool

    init(_ image: CGImage, output: @escaping (Output, CGImage) -> Bool) {
        document = PinEditDocument(image)
        self.output = output
    }

    func select(_ next: PinTool) {
        guard next != tool, canvas?.draft == nil, commitText() else { return }
        tool = next
    }

    func mark(at point: CGPoint) -> PinMark {
        PinMark(tool: tool, start: point, color: Self.colors[color].1, width: width, fontSize: fontSize, caption: caption)
    }

    func edit(_ operation: (inout PinEditDocument) throws -> Void) -> Bool {
        let before = document.base
        do {
            try operation(&document)
            status = ""
            if before.width != document.base.width || before.height != document.base.height { canvas?.setZoom(nil) }
            canvas?.needsDisplay = true
            return true
        } catch {
            status = error.localizedDescription
            return false
        }
    }

    var hasText: Bool { !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @discardableResult
    func commitText() -> Bool {
        if hasText {
            guard let anchor else { status = "请点击图片放置文字"; return false }
            let text = mark(at: anchor)
            guard edit({ try $0.add(text) }) else { return false }
        }
        cancelText()
        return true
    }

    func cancelText() {
        caption = ""
        anchor = nil
        status = ""
        canvas?.window?.makeFirstResponder(canvas)
    }

    func history(redo: Bool) {
        guard canvas?.draft == nil, !hasText else { return }
        if anchor != nil { cancelText() }
        _ = edit { if redo { try $0.redo() } else { try $0.undo() } }
    }

    func export(_ action: Output) {
        guard canvas?.draft == nil, commitText() else { return }
        let image: CGImage
        do { image = try document.flatten() }
        catch { status = error.localizedDescription; return }
        guard output(action, image) else {
            status = action == .save ? "未保存" : "操作失败，请重试"
            return
        }
        document.markExported()
        status = switch action {
        case .copy: "已复制编辑结果"
        case .pin: "已钉住副本"
        case .save: "已保存 PNG"
        }
    }
}

struct PinEditorView: View {
    @ObservedObject var model: PinEditor
    @FocusState private var typing: Bool
    private var colorsVisible: Bool { model.tool.hasStylePalette }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(PinTool.allCases, id: \.self) { tool in
                        let selected = model.tool == tool
                        Button {
                            model.select(tool)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tool.icon).font(.system(size: 15))
                                if geo.size.width >= 718 { Text(tool.rawValue) }
                            }
                            .frame(minWidth: 24, minHeight: 32).padding(.horizontal, 6)
                            .background(selected ? Reader.accent.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .foregroundStyle(selected ? Reader.accent : Reader.ink)
                            .contentShape(Rectangle())
                        }.help(tool.rawValue).accessibilityLabel(tool.rawValue)
                    }
                    Spacer()
                    Button { model.history(redo: false) } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(!model.document.canUndo || model.hasText).help("撤销  ⌘Z")
                    Button { model.history(redo: true) } label: { Image(systemName: "arrow.uturn.forward") }
                        .disabled(!model.document.canRedo || model.hasText).help("重做  ⇧⌘Z").padding(.leading, 9)
                }.buttonStyle(.plain).padding(.horizontal, 16).frame(height: 48)
                properties
                Divider()
                EditorSurface(model: model).background(Reader.canvas)
                Divider()
                HStack(spacing: 11) {
                    Button { model.canvas?.zoomBy(0.8) } label: { Image(systemName: "minus") }.help("缩小")
                    Button("\(Int((model.zoom*100).rounded()))%") { model.canvas?.setZoom(1) }
                        .monospacedDigit().frame(minWidth: 44).help("原始像素  ⌘1")
                    Button { model.canvas?.zoomBy(1.25) } label: { Image(systemName: "plus") }.help("放大")
                    Button("适应") { model.canvas?.setZoom(nil) }.help("适应窗口  ⌘0")
                    Spacer(minLength: 0)
                    if !model.status.isEmpty || geo.size.width > 635 {
                        Text(model.status.isEmpty ? "\(model.document.base.width) × \(model.document.base.height) px" : model.status)
                            .font(.caption).lineLimit(1).foregroundStyle(Reader.muted)
                    }
                    Spacer(minLength: 0)
                    Button("另存为…") { model.export(.save) }.help("另存为 PNG  ⌘S")
                    Button("钉住副本") { model.export(.pin) }.buttonStyle(.bordered)
                    Button("复制") { model.export(.copy) }.buttonStyle(.borderedProminent).help("复制编辑结果  ⌘C")
                }.buttonStyle(.borderless).padding(.horizontal, 16).frame(height: 54)
            }
        }
        .foregroundStyle(Reader.ink).background(.regularMaterial)
        .onChange(of: model.anchor) { _, value in typing = value != nil }
    }

    private var properties: some View {
        HStack(spacing: 9) {
            if colorsVisible {
                ForEach(PinEditor.colors.indices, id: \.self) { i in
                    Button { model.color = i } label: {
                        Circle().fill(Color(nsColor: PinEditor.colors[i].1))
                            .frame(width: 16, height: 16).overlay(Circle().stroke(.gray.opacity(0.32)))
                            .padding(3).overlay(Circle().stroke(model.color == i ? Reader.accent : .clear, lineWidth: 1.5))
                    }.help(PinEditor.colors[i].0).accessibilityLabel(PinEditor.colors[i].0)
                }
                Divider().frame(height: 18)
            }
            if model.tool == .text {
                Picker("字号", selection: $model.fontSize) {
                    ForEach(PinEditor.fontSizes, id: \.self) { size in
                        Text("\(size)").tag(CGFloat(size))
                    }
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize().help("字号（像素）")
            } else if colorsVisible || model.tool == .mosaic {
                ForEach(PinEditor.widths, id: \.self) { w in
                    Button { model.width = CGFloat(w) } label: {
                        Capsule().frame(width: 20, height: CGFloat(w)).frame(width: 30, height: 24)
                            .background(model.width == CGFloat(w) ? Reader.accent.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                    }.help("\(w) px").accessibilityLabel("线宽 \(w)")
                }
            }
            if model.tool == .text {
                TextField("点击图片定位，回车确认", text: $model.caption)
                    .textFieldStyle(.roundedBorder).focused($typing)
                    .onSubmit { model.commitText() }
                    .onExitCommand { model.cancelText() }
                    .onChange(of: model.caption) { _, value in
                        if value.count > 256 { model.caption = String(value.prefix(256)) }
                    }
            } else {
                Text(model.tool.hint).font(.callout).foregroundStyle(Reader.muted).lineLimit(1)
            }
            Spacer(minLength: 0)
        }.buttonStyle(.plain).padding(.horizontal, 19).frame(height: 36).padding(.bottom, 6)
    }
}

private struct EditorSurface: NSViewRepresentable {
    @ObservedObject var model: PinEditor
    func makeNSView(context: Context) -> PinCanvas { PinCanvas(model) }
    func updateNSView(_ view: PinCanvas, context: Context) { view.needsDisplay = true }
}
