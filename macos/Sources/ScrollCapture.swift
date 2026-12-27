import AppKit

/// Each press captures just one new viewport. No event taps or synthetic scrolling.
@MainActor
final class ScrollCapture: NSObject {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled],
                                backing: .buffered, defer: false)
    private let outline = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
    private let status = NSTextField(wrappingLabelWithString: "向下滚动，保留至少 20% 重叠，停稳后点「接下一段」。")
    private let undo = NSButton(title: "撤回上一段", target: nil, action: nil)
    private let next = NSButton(title: "接下一段", target: nil, action: nil)
    private let done = NSButton(title: "完成钉住", target: nil, action: nil)
    private let capture: @MainActor () async throws -> CGImage
    private var stitcher: ScrollStitcher
    private var pending: Task<Void, Never>?
    private var completion: ((CGImage?) -> Void)?

    init(first: CGImage, screen: NSScreen, frame: CGRect,
         capture: (@MainActor () async throws -> CGImage)? = nil,
         completion: @escaping (CGImage?) -> Void) throws {
        stitcher = try ScrollStitcher(first)
        let originalFrame = screen.frame
        let selection = frame.offsetBy(dx: -originalFrame.minX, dy: -originalFrame.minY)
        self.capture = capture ?? {
            guard screen.frame == originalFrame else { throw PinContentError.copyFailed }
            let snapshot = try await ScreenCapture.freeze(screen)
            guard screen.frame == originalFrame,
                  let crop = ScreenCapture.crop(displayImage: snapshot, selection: selection, screenSize: originalFrame.size)
            else { throw PinContentError.copyFailed }
            return crop
        }
        self.completion = completion
        super.init()
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelCapture))
        undo.target = self
        undo.action = #selector(undoLastPart)
        undo.isEnabled = false
        next.target = self
        next.action = #selector(appendFrame)
        done.target = self
        done.action = #selector(finish)
        let buttons = NSStackView(views: [cancel, undo, next, done])
        let stack = NSStackView(views: [status, buttons])
        stack.wantsLayer = true
        stack.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        status.preferredMaxLayoutWidth = 320
        status.maximumNumberOfLines = 2
        panel.contentView = stack
        panel.setContentSize(NSSize(width: max(364, buttons.fittingSize.width + 32), height: 92))
        panel.title = "滚动长截图 · 1 段"
        panel.isMovableByWindowBackground = true
        panel.setFrame(PinPlacement.beside(frame, size: panel.frame.size, in: screen.visibleFrame), display: true)
        outline.isOpaque = false
        outline.backgroundColor = .clear
        outline.ignoresMouseEvents = true
        outline.hasShadow = false
        outline.setFrame(frame.insetBy(dx: -2, dy: -2), display: true)
        outline.contentView?.wantsLayer = true
        outline.contentView?.layer?.borderColor = NSColor.controlAccentColor.cgColor
        outline.contentView?.layer?.borderWidth = 2
        for window in [outline, panel] {
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            window.orderFrontRegardless()
        }
    }

    func show() {
        outline.orderFrontRegardless()
        panel.orderFrontRegardless()
    }

    private func setBusy(_ busy: Bool) {
        next.isEnabled = !busy
        done.isEnabled = !busy
        undo.isEnabled = !busy && stitcher.count > 1
    }

    private func updateTitle() {
        panel.title = "滚动长截图 · \(stitcher.count) 段 · \(stitcher.width) × \(stitcher.height)"
    }

    @objc private func undoLastPart() {
        guard pending == nil, completion != nil, stitcher.count > 1 else { return }
        stitcher.undoLastPart()
        updateTitle()
        undo.isEnabled = stitcher.count > 1
        status.stringValue = "已撤回。保留至少 20% 重叠后再接，必要时向上回滚。"
    }

    @objc private func appendFrame() {
        guard pending == nil, completion != nil else { return }
        setBusy(true)
        status.stringValue = "正在核对重叠区域…"
        pending = Task { [self] in
            defer {
                pending = nil
                setBusy(false)
            }
            do {
                try Task.checkCancellation()
                let crop = try await capture()
                try Task.checkCancellation()
                let (updated, step) = try await Task.detached(priority: .userInitiated) { [stitcher] in
                    var updated = stitcher
                    let step = try updated.append(crop)
                    return (updated, step)
                }.value
                try Task.checkCancellation()
                stitcher = updated
                updateTitle()
                switch step {
                case .added: status.stringValue = "已拼接。继续向下滚动，或完成钉住。"
                case .same: status.stringValue = "画面未变化，请先向下滚动。"
                case .unmatched: status.stringValue = "未拼接。请回滚一点，避开固定标题和滚动条。"
                case .limit: status.stringValue = "已达到尺寸上限，请完成当前长截图。"
                }
            } catch {
                if !Task.isCancelled { status.stringValue = "截图失败，请检查显示器和录屏权限。已有内容已保留。" }
            }
        }
    }

    @objc private func finish() {
        guard pending == nil, completion != nil else { return }
        setBusy(true)
        pending = Task { [self] in
            defer { pending = nil }
            do {
                let image = try await Task.detached(priority: .userInitiated) { [stitcher] in try stitcher.finish() }.value
                try Task.checkCancellation()
                end(image)
            } catch {
                status.stringValue = "无法生成长截图，请重试。"
                setBusy(false)
            }
        }
    }

    @objc func cancelCapture() {
        pending?.cancel()
        end(nil)
    }

    private func end(_ image: CGImage?) {
        panel.orderOut(nil)
        outline.orderOut(nil)
        let callback = completion
        completion = nil
        callback?(image)
    }
}
