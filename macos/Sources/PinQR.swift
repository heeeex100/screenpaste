import AppKit
import Vision

enum PinQR {
    static func read(_ image: CGImage) throws -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: image).perform([request])
        var seen = Set<String>()
        return (request.results ?? []).compactMap { result in
            guard let value = result.payloadStringValue, !value.isEmpty, seen.insert(value).inserted else { return nil }
            return value
        }
    }

    @MainActor
    static func present(_ values: [String]?, pasteboard: NSPasteboard) {
        let alert = NSAlert()
        NSApp.activate()
        guard let values, !values.isEmpty else {
            alert.messageText = values == nil ? "二维码识别失败" : "未发现可读取的二维码"
            alert.informativeText = "请保留完整的二维码和周围白边，再试一次。"
            alert.runModal()
            return
        }
        alert.messageText = "识别到 \(values.count) 个二维码"
        alert.informativeText = "仅在本机识别。请核对内容，谨慎访问陌生链接。"
        let text = values.joined(separator: "\n\n")
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 360, height: 140))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let view = NSTextView(frame: scroll.contentView.bounds)
        view.isEditable = false
        view.isRichText = false
        view.isAutomaticLinkDetectionEnabled = false
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.font = .systemFont(ofSize: 14)
        view.string = text
        scroll.documentView = view
        alert.accessoryView = scroll
        alert.addButton(withTitle: "关闭")
        alert.addButton(withTitle: values.count == 1 ? "复制内容" : "复制全部")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
