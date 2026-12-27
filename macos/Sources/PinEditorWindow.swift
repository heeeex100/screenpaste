import SwiftUI

final class PinPanel: NSPanel {
    var acceptsImageShortcuts = false
    weak var inlineCanvas: PinCanvas?

    private(set) lazy var contextPopover = NSPopover()

    var shelf: PinShelf?
    var finishMove: ((CGPoint) -> Void)?
    private var hoverTask: Task<Void, Never>?
    private(set) var lookingThrough = false
    var hidePinControls: (() -> Void)?

    // A nonactivating panel won't receive flagsChanged while another app has
    // focus. Sample only during hover, through the release even after a click.
    func trackOption() {
        guard hoverTask == nil, !ignoresMouseEvents else { return }
        hoverTask = Task { [weak self] in
            var held = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(40)) } catch { return }
                guard let self, self.isVisible else { break }
                let point = NSEvent.mouseLocation
                if !self.lookingThrough && !self.frame.contains(point) { break }
                let modifiers = NSEvent.modifierFlags.intersection([.shift, .control, .option, .command])
                if modifiers != .option {
                    held = 0
                    self.setLookingThrough(false)
                } else if !self.lookingThrough, NSEvent.pressedMouseButtons == 0 {
                    held += 1
                    if held >= 3, NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == self.windowNumber {
                        self.setLookingThrough(true)
                    }
                }
            }
            self?.hoverTask = nil
            self?.setLookingThrough(false)
        }
    }

    func setLookingThrough(_ enabled: Bool, animated: Bool = true) {
        guard enabled != lookingThrough else { return }
        if enabled {
            guard isVisible, shelf == nil, !ignoresMouseEvents, inlineCanvas == nil, region == nil,
                  !contextPopover.isShown, translationFace?.session.editing != true,
                  (firstResponder as? NSTextView)?.isEditable != true else { return }
            hidePinControls?()
        }
        lookingThrough = enabled
        ignoresMouseEvents = enabled
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.12
                animator().alphaValue = enabled ? 0.18 : 1
            }
        } else { alphaValue = enabled ? 0.18 : 1 }
        if !enabled { restorePinControls?() }
    }

    var region: PinRegion?
    var selectRegion: (() -> Void)?
    var translationFace: PinTranslation?
    var restorePinControls: (() -> Void)?
    var endInterruptedDrag: (() -> Void)?
    var trackTextDrag: ((NSEvent) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            shelf?.detach(show: true)
        }
        if let translationFace {
            if event.type == .keyUp && event.keyCode == 49 && translationFace.isPeeking {
                translationFace.endPeek()
                return
            }
            if event.type == .keyDown, (firstResponder as? NSTextView)?.isFieldEditor != true {
                if event.keyCode == 53 {
                    if !event.isARepeat { translationFace.escape() }
                    return
                }
                if event.keyCode == 49, !translationFace.isReading,
                   event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty {
                    if !event.isARepeat { translationFace.beginPeek() }
                    if translationFace.isPeeking { return }
                }
            }
            super.sendEvent(event)
            return
        }
        if region == nil, event.type == .leftMouseDown, inlineCanvas == nil,
           event.modifierFlags.intersection([.command, .option, .control, .shift]) == .shift {
            selectRegion?()
        }
        if let region {
            if event.type == .rightMouseDown || (event.type == .keyDown && event.keyCode == 53) {
                region.cancel()
            } else if event.type == .keyDown && event.keyCode == 36 {
                region.commit(translate: true)
            } else { super.sendEvent(event) }
            return
        }
        // A different window may have received mouseUp. Reset before AppKit
        // chooses a target, so the new press can still reach Live Text.
        if event.type == .leftMouseDown || event.type == .rightMouseDown { endInterruptedDrag?() }
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)),
           !ignoresMouseEvents, let view = contentView, let menu = view.menu {
            let point = view.convert(event.locationInWindow, from: nil)
            if view.bounds.contains(point) {
                // 保留正在输入的文字标注自身的系统菜单。
                if let editor = firstResponder as? NSTextView,
                   editor.bounds.contains(editor.convert(event.locationInWindow, from: nil)) {
                    super.sendEvent(event)
                    return
                }
                contextPopover.close()
                PinContextMenu(menu: menu).show(contextPopover, at: point, in: view)
                makeKey()
                return
            }
        }
        if event.type == .keyDown, contextPopover.isShown,
           let menu = contextPopover.contentViewController as? PinContextMenu, menu.handleKey(event) { return }
        if event.type == .keyDown, event.keyCode == 53, let inlineCanvas {
            inlineCanvas.cancelOperation(nil)
            return
        }
        super.sendEvent(event)
        if event.type == .leftMouseDragged || event.type == .leftMouseUp { trackTextDrag?(event) }
    }

    override func resignKey() {
        translationFace?.endPeek()
        super.resignKey()
    }

    override func orderOut(_ sender: Any?) {
        hoverTask?.cancel()
        hoverTask = nil
        setLookingThrough(false, animated: false)
        translationFace?.endPeek()
        region?.cancel()
        contextPopover.close()
        super.orderOut(sender)
    }

    var copySelection: (() -> Bool)?
    override var canBecomeKey: Bool { acceptsImageShortcuts || contextPopover.isShown }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let region {
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "c" {
                region.commit(translate: false)
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        if let translationFace {
            if (firstResponder as? NSTextView)?.isEditable == true {
                return super.performKeyEquivalent(with: event)
            }
            if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "c" {
                translationFace.copy()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        if let inlineCanvas {
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            let key = event.charactersIgnoringModifiers?.lowercased()
            if firstResponder is NSTextView && ["z", "y", "c", "x", "v", "a"].contains(key ?? "") {
                return super.performKeyEquivalent(with: event)
            }
            if (flags == .command && (key == "z" || key == "y")) || (flags == [.command, .shift] && key == "z") {
                inlineCanvas.model.history(redo: key == "y" || flags.contains(.shift))
                return true
            }
        }
        if acceptsImageShortcuts, event.modifierFlags.intersection([.control,.option,.command,.shift]) == .command,
           let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty,
           let item = contentView?.menu?.items.first(where: { $0.keyEquivalent == key }),
           let action = item.action {
            contextPopover.close()
            if !event.isARepeat {
                if key == "c", copySelection?() == true { return true }
                NSApp.sendAction(action, to: item.target, from: item)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

final class PinEditorWindow: NSWindow, NSWindowDelegate {
    let model: PinEditor
    var onClose: (() -> Void)?
    var confirmDiscard: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "放弃尚未导出的编辑？"
        alert.informativeText = "原贴图会保留。"
        alert.addButton(withTitle: "继续编辑")
        alert.addButton(withTitle: "放弃编辑")
        return alert.runModal() == .alertSecondButtonReturn
    }

    init(model: PinEditor) {
        self.model = model
        super.init(contentRect: CGRect(x: 0, y: 0, width: 860, height: 575),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "编辑图片"
        contentMinSize = CGSize(width: 520, height: 338)
        level = .floating
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        delegate = self
        contentView = NSHostingView(rootView: PinEditorView(model: model))
        center()
    }

    func showEditor() {
        NSApp.activate(ignoringOtherApps: true)
        if isMiniaturized { deminiaturize(nil) }
        makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.document.dirty || model.hasText else { return true }
        showEditor()
        return confirmDiscard()
    }
    func windowWillClose(_ notification: Notification) { onClose?() }
    func windowDidResignKey(_ notification: Notification) {
        model.canvas?.spaceHeld = false
        model.canvas?.cancelStroke()
        model.canvas?.invalidateToolCursor()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command,.option,.control,.shift])
        guard flags == .command || flags == [.command,.shift],
              let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        if firstResponder is NSTextView && ["c","z","y"].contains(key) { return super.performKeyEquivalent(with: event) }
        if flags.contains(.shift) && key != "z" { return super.performKeyEquivalent(with: event) }
        switch key {
        case "z", "y": model.history(redo: key == "y" || flags.contains(.shift))
        case "0": model.canvas?.setZoom(nil)
        case "1": model.canvas?.setZoom(1)
        case "c": if !event.isARepeat { model.export(.copy) }
        case "s": if !event.isARepeat { model.export(.save) }
        case "w": performClose(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        if model.canvas?.draft != nil { model.canvas?.cancelStroke() }
        else if model.anchor != nil || model.hasText { model.cancelText() }
        else { performClose(nil) }
    }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .keyDown || event.type == .keyUp), event.keyCode == 49,
           !(firstResponder is NSTextView), event.modifierFlags.intersection([.command,.option,.control]).isEmpty {
            model.canvas?.spaceHeld = event.type == .keyDown
            if let canvas = model.canvas { invalidateCursorRects(for: canvas) }
            return
        }
        if event.type == .keyDown, event.keyCode == 53, !(firstResponder is NSTextView) {
            cancelOperation(nil)
            return
        }
        super.sendEvent(event)
    }
}
