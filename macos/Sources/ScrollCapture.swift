import AppKit

/// Manual by default. Automatic sampling is limited to the selected viewport and the current session.
@MainActor
final class ScrollCapture: NSObject {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .titled],
                                backing: .buffered, defer: false)
    private let outline = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
    private let status = NSTextField(wrappingLabelWithString: "向下滚动，保留至少 20% 重叠，停稳后点「接下一段」。")
    private let automatic = NSButton(checkboxWithTitle: "自动接图", target: nil, action: nil)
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
        let stack = NSStackView(views: [automatic, status, buttons])
        stack.wantsLayer = true
        stack.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        status.preferredMaxLayoutWidth = 320
        status.maximumNumberOfLines = 2
        panel.contentView = stack
        panel.setContentSize(NSSize(width: max(364, buttons.fittingSize.width + 32), height: 122))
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
        automatic.isEnabled = !busy
        next.isEnabled = !busy && sampling == nil
        done.isEnabled = !busy
        undo.isEnabled = !busy && stitcher.count > 1
    }

    private func updateTitle() {
        let note = stitcher.outputWidth < stitcher.width ? " · 已去滚动条" : ""
        panel.title = "滚动长截图 · \(stitcher.count) 段 · \(stitcher.outputWidth) × \(stitcher.height)\(note)"
    }

    @objc private func toggleAutomatic() {
        guard pending == nil, completion != nil else { return }
        guard automatic.state == .on else {
            stopSampling()
            status.stringValue = "已暂停。停稳后可手动接下一段。"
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
        status.stringValue = "自动截取框内画面。向下滚动后停稳，保留至少 20% 重叠。"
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
                    status.stringValue = "已自动接入。继续向下滚动，或完成钉住。"
                case .same:
                    status.stringValue = "自动接图中。向下滚动，保留至少 20% 重叠。"
                case .unmatched:
                    status.stringValue = "未匹配。向上回滚一点，停稳后会自动重试。"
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
        if step == .added {
            stitcher = updated
            updateTitle()
            undo.isEnabled = !finishRequested
        }
        return step
    }

    @objc private func undoLastPart() {
        guard pending == nil, completion != nil, stitcher.count > 1 else { return }
        stopSampling()
        stitcher.undoLastPart()
        updateTitle()
        undo.isEnabled = stitcher.count > 1
        status.stringValue = "已撤回。保留至少 20% 重叠后再接，必要时向上回滚。"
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
                updateTitle()
                switch step {
                case .added: status.stringValue = "已拼接。继续向下滚动，或完成钉住。"
                case .same: status.stringValue = "画面未变化，请先向下滚动。"
                case .unmatched: status.stringValue = "未匹配。请回滚一点，或重新框选以避开动态内容。"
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
        panel.orderOut(nil)
        outline.orderOut(nil)
        let callback = completion
        completion = nil
        callback?(image)
    }
}
