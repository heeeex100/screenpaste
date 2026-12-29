import AppKit

private final class ScrollControls: NSStackView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
        super.draw(dirtyRect)
    }
}

/// The marks live in the gutters, never in the stitched pixels.
final class ScrollPreview: NSView {
    var sample: ScrollStitcher.Preview? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        guard let sample, let context = NSGraphicsContext.current?.cgContext else { return }
        let image = sample.image
        let scale = min((bounds.width - 20) / CGFloat(image.width), bounds.height / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let rect = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                          width: size.width, height: size.height)
        context.draw(image, in: rect)
        guard let seam = sample.seam else { return }
        let y = rect.maxY - seam * rect.height
        NSColor.controlAccentColor.setFill()
        for (x, direction) in [(rect.minX - 1, CGFloat(-1)), (rect.maxX + 1, CGFloat(1))] {
            let marker = NSBezierPath()
            marker.move(to: CGPoint(x: x, y: y))
            marker.line(to: CGPoint(x: x + direction * 7, y: y + 5))
            marker.line(to: CGPoint(x: x + direction * 7, y: y - 5))
            marker.close()
            marker.fill()
        }
    }
}

/// A non-interactive ruler on the existing outline. Prefer the outside gutters.
final class ScrollGuideView: NSView {
    override var isFlipped: Bool { true }
    var guide: ScrollStitcher.Guide? { didSet { trackedRow = nil; needsDisplay = true } }
    var trackedRow: Int? { didSet { if oldValue != trackedRow { needsDisplay = true } } }
    private let inset: CGFloat
    var hasMarkers: Bool {
        guard let guide else { return false }
        return CGFloat(guide.origin - guide.target) * (bounds.height - 4) / CGFloat(guide.height) >= 24
    }

    init(selection: CGRect, screen: CGRect) {
        inset = selection.minX >= screen.minX + 16 || selection.maxX <= screen.maxX - 16 ? 16 : 2
        super.init(frame: selection.insetBy(dx: -inset, dy: -2))
        identifier = NSUserInterfaceItemIdentifier("scroll.guide")
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: bounds.insetBy(dx: inset - 1, dy: 1))
        border.lineWidth = 2
        border.stroke()
        guard let guide, hasMarkers else { return }
        let scale = (bounds.height - 4) / CGFloat(guide.height)
        let target = 2 + CGFloat(guide.target) * scale
        let origin = 2 + CGFloat(guide.origin) * scale
        let current = 2 + CGFloat(trackedRow ?? guide.origin) * scale
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.55)
        shadow.shadowBlurRadius = 2
        shadow.shadowOffset = CGSize(width: 0, height: -1)
        shadow.set()
        for (x, direction) in [(CGFloat(7), CGFloat(1)), (bounds.width - 7, CGFloat(-1))] {
            let arrow = NSBezierPath()
            arrow.move(to: CGPoint(x: x + direction * 6, y: target))
            arrow.line(to: CGPoint(x: x - direction * 4, y: target - 6))
            arrow.line(to: CGPoint(x: x - direction * 4, y: target + 6))
            arrow.close()
            let arrived = abs(current - target) <= 9
            NSColor.white.setStroke()
            if !arrived {
                NSColor.systemGreen.setFill()
                arrow.fill()
                arrow.stroke()
            }
            let dot = NSBezierPath(ovalIn: CGRect(x: x - 4.5, y: current - 4.5, width: 9, height: 9))
            (arrived ? NSColor.systemGreen : .systemBlue).setFill()
            dot.fill()
            dot.lineWidth = 1.5
            dot.stroke()
            if abs(current - origin) > 11 {
                NSBezierPath(ovalIn: CGRect(x: x - 3, y: origin - 3, width: 6, height: 6)).stroke()
            }
        }
    }
}

/// Manual by default. Automatic sampling is limited to the selected viewport and the current session.
@MainActor
final class ScrollCapture: NSObject {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled],
                                backing: .buffered, defer: false)
    private let outline = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
    private let ruler: ScrollGuideView
    private let status = NSTextField(wrappingLabelWithString: "")
    private let automatic = NSButton(checkboxWithTitle: "自动接图", target: nil, action: nil)
    private let preview = ScrollPreview()
    private static let compactHeight: CGFloat = 122
    private static let expandedHeight = compactHeight + 10 + 144
    private let disclosure = NSButton(title: "拼接预览", target: nil, action: nil)
    private let delta = NSTextField(labelWithString: "")
    private var rendering: Task<Void, Never>?
    private var sampling: Task<Void, Never>?
    private var finishRequested = false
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
        ruler = ScrollGuideView(selection: frame, screen: originalFrame)
        let originalScale = screen.backingScaleFactor
        let selection = frame.offsetBy(dx: -originalFrame.minX, dy: -originalFrame.minY)
        self.capture = capture ?? {
            guard screen.frame == originalFrame, screen.backingScaleFactor == originalScale else {
                throw PinContentError.copyFailed
            }
            let crop = try await ScreenCapture.freeze(screen, selection: selection)
            guard screen.frame == originalFrame, screen.backingScaleFactor == originalScale else {
                throw PinContentError.copyFailed
            }
            return crop
        }
        self.completion = completion
        super.init()
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelCapture))
        automatic.target = self
        automatic.action = #selector(toggleAutomatic)
        automatic.toolTip = "仅本次定时截取框内画面，停稳后拼接。15 秒没有新增内容时暂停。"
        undo.target = self
        undo.action = #selector(undoLastPart)
        undo.isEnabled = false
        next.target = self
        next.action = #selector(appendFrame)
        done.target = self
        done.action = #selector(finish)
        let buttons = NSStackView(views: [cancel, undo, next, done])
        let width = max(364, buttons.fittingSize.width + 32)
        disclosure.target = self
        disclosure.action = #selector(togglePreview)
        disclosure.isBordered = false
        disclosure.imagePosition = .imageTrailing
        disclosure.toolTip = "展开或收起预览。两侧箭头指向最新接缝。"
        delta.textColor = .secondaryLabelColor
        delta.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let options = NSStackView(views: [automatic, NSView(), delta, disclosure])
        options.widthAnchor.constraint(equalToConstant: width - 32).isActive = true
        preview.widthAnchor.constraint(equalToConstant: width - 32).isActive = true
        preview.heightAnchor.constraint(equalToConstant: 144).isActive = true
        preview.setAccessibilityElement(true)
        preview.setAccessibilityRole(.image)
        preview.setAccessibilityLabel("拼接预览")
        // Reserve two lines so a longer status never moves the action buttons.
        let message = NSStackView(views: [status])
        message.heightAnchor.constraint(equalToConstant: 36).isActive = true
        let stack = ScrollControls(views: [options, preview, message, buttons])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        status.alignment = .center
        status.preferredMaxLayoutWidth = 320
        status.maximumNumberOfLines = 2
        panel.contentView = stack
        panel.isMovableByWindowBackground = true
        let bounds = screen.visibleFrame
        panel.setContentSize(NSSize(width: width, height: Self.expandedHeight))
        let expanded = Self.placement(beside: frame, size: panel.frame.size, in: bounds)
        if expanded == nil {
            preview.isHidden = true
            panel.setContentSize(NSSize(width: width, height: Self.compactHeight))
        }
        let location = expanded ?? Self.placement(beside: frame, size: panel.frame.size, in: bounds)
            ?? PinPlacement.beside(frame, size: panel.frame.size, in: bounds)
        panel.setFrame(location, display: true)
        refreshPreview()
        outline.isOpaque = false
        outline.backgroundColor = .clear
        outline.ignoresMouseEvents = true
        outline.hasShadow = false
        outline.setFrame(ruler.frame, display: true)
        outline.contentView = ruler
        ruler.guide = stitcher.guide
        status.stringValue = scrollHint
        for window in [outline, panel] {
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            window.orderFrontRegardless()
        }
    }

    nonisolated static func placement(beside frame: CGRect, size: CGSize, in bounds: CGRect) -> CGRect? {
        let x = min(max(frame.minX, bounds.minX), bounds.maxX - size.width)
        let y = min(max(frame.maxY - size.height, bounds.minY), bounds.maxY - size.height)
        let origins = [
            CGPoint(x: x, y: frame.minY - size.height - 8),
            CGPoint(x: x, y: frame.maxY + 8),
            CGPoint(x: frame.maxX + 18, y: y),
            CGPoint(x: frame.minX - size.width - 18, y: y)
        ]
        return origins.map { CGRect(origin: $0, size: size) }.first { bounds.contains($0) }
    }

    @objc private func togglePreview() {
        let bounds = panel.screen?.visibleFrame ?? panel.frame
        let old = panel.frame
        preview.isHidden.toggle()
        let height = preview.isHidden ? Self.compactHeight : Self.expandedHeight
        panel.setContentSize(CGSize(width: old.width, height: height))
        // Anchor the disclosure button while the preview expands beneath it.
        let y = max(bounds.minY, min(old.maxY, bounds.maxY) - panel.frame.height)
        panel.setFrameOrigin(CGPoint(x: old.minX, y: y))
        refreshPreview()
    }

    private func refreshPreview() {
        rendering?.cancel()
        updateTitle()
        disclosure.image = NSImage(systemSymbolName: preview.isHidden ? "chevron.down" : "chevron.up",
                                   accessibilityDescription: preview.isHidden ? "展开" : "收起")
        guard !preview.isHidden else {
            preview.sample = nil
            return
        }
        rendering = Task.detached(priority: .userInitiated) { [weak self, stitcher] in
            guard !Task.isCancelled else { return }
            let sample = try? stitcher.preview()
            await self?.showPreview(sample)
        }
    }

    private func showPreview(_ sample: ScrollStitcher.Preview?) {
        guard !Task.isCancelled, completion != nil else { return }
        preview.sample = sample
        if sample == nil { delta.stringValue = "暂时无法预览" }
        preview.setAccessibilityValue(sample == nil ? "暂时无法预览" : panel.title)
    }

    func show() {
        outline.orderFrontRegardless()
        panel.orderFrontRegardless()
    }

    private func setBusy(_ busy: Bool) {
        automatic.isEnabled = !busy
        next.isEnabled = !busy && sampling == nil
        done.isEnabled = !busy
        undo.isEnabled = !busy && stitcher.count > 1
    }

    private func updateTitle() {
        delta.stringValue = stitcher.count > 1 ? "新增 \(stitcher.addedRows) px" : ""
        let note = stitcher.outputWidth < stitcher.width ? " · 已去滚动条" : ""
        panel.title = "滚动长截图 · \(stitcher.count) 段 · \(stitcher.outputWidth) × \(stitcher.height)\(note)"
    }

    private var overlapHint: String? {
        stitcher.shortOverlap.map { "重叠仅 \($0) 像素。请向上回滚一点，停稳后再接。" }
    }

    private var scrollHint: String {
        let motion = ruler.hasMarkers ? "向下滚动，让蓝点旁的内容移到绿箭头处。" : "选区较矮，请小幅向下滚动。"
        return motion + "\n" + (automatic.state == .on ? "停稳后自动接图。" : "停稳后点「接下一段」。")
    }

    @objc private func toggleAutomatic() {
        guard pending == nil, completion != nil else { return }
        guard automatic.state == .on else {
            stopSampling()
            status.stringValue = scrollHint
            return
        }
        guard sampling == nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            center.addObserver(self, selector: #selector(contextChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(contextChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        status.stringValue = scrollHint
        next.isEnabled = false
        sampling = Task { [weak self] in await self?.sampleFrames() }
    }

    @objc private func contextChanged(_ notification: Notification) {
        guard sampling != nil else { return }
        stopSampling()
        status.stringValue = "桌面环境已变化，自动接图已暂停。"
    }

    private func stopSampling() {
        guard let sampling else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        ruler.trackedRow = nil
        sampling.cancel()
        self.sampling = nil
        finishRequested = false
        automatic.state = .off
        setBusy(false)
    }

    private func sampleFrames() async {
        var sampler = ScrollStitcher.Sampler()
        var deadline = ContinuousClock.now + .seconds(15)
        do {
            while !finishRequested {
                try await Task.sleep(for: .milliseconds(250))
                if finishRequested { break }
                guard ContinuousClock.now < deadline else {
                    stopSampling()
                    status.stringValue = "15 秒没有新增内容，自动接图已暂停。"
                    return
                }
                guard let step = try await sample(using: &sampler) else { continue }
                switch step {
                case .added:
                    deadline = .now + .seconds(15)
                    status.stringValue = scrollHint
                case .same:
                    status.stringValue = scrollHint
                case .unmatched:
                    status.stringValue = overlapHint ?? "未匹配。向上回滚一点，停稳后会自动重试。"
                case .limit:
                    stopSampling()
                    status.stringValue = "已达到尺寸上限，请完成当前长截图。"
                    return
                }
            }

            // Verify a fresh pair even if the user clicked during a capture.
            var last = ScrollStitcher.Sampler()
            _ = try await sample(using: &last)
            try await Task.sleep(for: .milliseconds(250))
            let step = try await sample(using: &last)
            stopSampling()
            switch step {
            case .added, .same: finish()
            case .unmatched: status.stringValue = "末段未匹配，已暂停。向上回滚后再接，或完成已有内容。"
            case .limit: status.stringValue = "已达到尺寸上限，请完成当前长截图。"
            case nil: status.stringValue = "末段仍在变化，已暂停。停稳后再接，或完成已有内容。"
            }
        } catch {
            guard !Task.isCancelled else { return }
            stopSampling()
            status.stringValue = "取屏中断，自动接图已暂停。已保留拼接内容。"
        }
    }

    private func sample(using sampler: inout ScrollStitcher.Sampler) async throws -> ScrollStitcher.Step? {
        try Task.checkCancellation()
        let crop = try await capture()
        try Task.checkCancellation()
        let (updated, sample, step) = try await Task.detached(priority: .userInitiated) { [stitcher, sampler] in
            var updated = stitcher
            var sample = sampler
            let step = try sample.observe(crop, into: &updated)
            return (updated, sample, step)
        }.value
        try Task.checkCancellation()
        sampler = sample
        ruler.trackedRow = sample.trackedRow
        if !finishRequested, ruler.hasMarkers, !sample.settled {
            if let row = sample.trackedRow, row <= stitcher.guide.target {
                status.stringValue = "可以停下了，等画面稳定后自动接图。"
            } else {
                status.stringValue = scrollHint
            }
        }
        if step != nil { stitcher = updated }
        if step == .added {
            ruler.guide = stitcher.guide
            refreshPreview()
            undo.isEnabled = !finishRequested
        }
        return step
    }

    @objc private func undoLastPart() {
        guard pending == nil, completion != nil, stitcher.count > 1 else { return }
        stopSampling()
        stitcher.undoLastPart()
        ruler.guide = stitcher.guide
        refreshPreview()
        undo.isEnabled = stitcher.count > 1
        status.stringValue = "已撤回。网页位置未改变，请先回滚到上段内容附近。"
    }

    @objc private func appendFrame() {
        guard sampling == nil, pending == nil, completion != nil else { return }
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
                switch step {
                case .added:
                    ruler.guide = stitcher.guide
                    refreshPreview()
                    status.stringValue = scrollHint
                case .same: status.stringValue = "画面未变化，请先向下滚动。"
                case .unmatched: status.stringValue = overlapHint ?? "未匹配。请回滚一点，或重新框选以避开动态内容。"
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
        if sampling != nil {
            finishRequested = true
            status.stringValue = "正在核对最后一段…"
            return
        }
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
        stopSampling()
        pending?.cancel()
        end(nil)
    }

    private func end(_ image: CGImage?) {
        rendering?.cancel()
        preview.sample = nil
        panel.orderOut(nil)
        outline.orderOut(nil)
        let callback = completion
        completion = nil
        callback?(image)
    }
}
