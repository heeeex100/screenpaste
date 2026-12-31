import AppKit
import Combine
import SwiftUI
import VisionKit

enum PinPlacement {
    static func beside(_ anchor: CGRect, size: CGSize, in bounds: CGRect) -> CGRect {
        let ratio = min(1, bounds.width / max(1, size.width), bounds.height / max(1, size.height))
        let w = size.width * ratio, h = size.height * ratio
        let x = min(max(anchor.minX, bounds.minX), bounds.maxX - w)
        let below = anchor.minY - h - 8
        let y = below >= bounds.minY ? below : min(bounds.maxY - h, anchor.maxY + 8)
        return CGRect(x: x, y: max(bounds.minY, y), width: w, height: h)
    }
}

extension PinContent {
    static func writeImage(_ image: CGImage, to pasteboard: NSPasteboard) -> Bool {
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { return false }
        pasteboard.clearContents()
        return pasteboard.setData(png, forType: .png)
    }

    func copy(to pasteboard: NSPasteboard) -> Bool {
        if let image { return Self.writeImage(image, to: pasteboard) }
        guard let text else { return false }
        pasteboard.clearContents()
        return pasteboard.setString(text, forType: .string)
    }
}

/// 贴图板只保存每张贴图自己的像素或文字，以及那张贴图的任务。
/// 不调用 `TranslationStore`。新建时窗口保持隐藏，`reveal` 之后才显示。
@MainActor
final class PinBoard: NSObject, NSMenuDelegate, ObservableObject {
    @Published private(set) var searchRevision = 0
    var showOverview: (() -> Void)?
    @objc private func openOverview() { showOverview?() }

    func searchText(for pin: ScreenPin) async -> String? {
        guard !pin.isEditing else { return nil }
        if let text = pin.content.text ?? pin.indexedText { return text }
        guard let image = pin.content.image, let services = services?() else { return nil }
        let text = try? await services.recognize(image)
        guard !Task.isCancelled, !pin.isEditing, pin.content.image === image, !pin.lifetime.isCancellationRequested else { return nil }
        pin.indexedText = text
        return text
    }

    var snapEnabled = { UserDefaults.standard.object(forKey: PinSnap.preference) as? Bool ?? true }
    private let preferences: PinEditPreferences

    init(preferences: PinEditPreferences? = nil) {
        self.preferences = preferences ?? .shared
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func screensChanged() {
        for pin in pins {
            pin.panel.snap.clear()
            guard let shelf = pin.panel.shelf,
                  !NSScreen.screens.contains(where: { $0.visibleFrame == shelf.area }) else { continue }
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(shelf.slot) }),
               shelf.refit(in: screen.visibleFrame) { continue }
            shelf.detach(show: shelf.tab.isVisible)
            pin.panel.center()
        }
    }

    var arrangementUndo: [PinPlacementSnapshot] = []

    func shelve(_ pin: ScreenPin, at point: CGPoint) {
        let panel = pin.panel
        guard panel.isVisible, panel.shelf == nil, panel.inlineCanvas == nil,
              !panel.ignoresMouseEvents, panel.translationFace?.isReading != true,
              let area = NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame,
              let edge = PinEdge.near(point, in: area) else { return }
        let occupied = pins.compactMap { $0.panel.shelf?.slot }
        guard let slot = edge.slot(near: point, in: area, occupied: occupied) else {
            let bounds = panel.groupBounds
            panel.moveTogether(to: CGPoint(x: panel.frame.minX + area.midX - bounds.midX,
                                           y: panel.frame.minY + area.midY - bounds.midY))
            NSSound.beep()
            return
        }
        guard panel.companions.allSatisfy({ $0.inlineCanvas == nil && $0.translationFace?.isReading != true }) else { return }
        let symbol = panel.translationFace != nil ? "translate" : (pin.content.image == nil ? "text.alignleft" : "photo")
        let shelf = PinShelf(board: self, panel: panel, slot: slot, edge: edge, area: area,
                             symbol: panel.groupNumber == nil ? symbol : "square.stack.3d.up",
                             title: panel.groupNumber.map { "第 " + String($0) + " 组" } ?? (pin.name.isEmpty ? "贴图" : pin.name))
        for member in members(of: panel) { member.panel.shelf = shelf }
        searchRevision += 1
    }

    struct ClosedPin {
        let content: PinContent
        let frame: CGRect
        let style: PinStyle
        let name: String
        let favorite: Bool
        let date = Date()

        var bytes: Int {
            if let image = content.image { return image.bytesPerRow * image.height }
            return content.text?.utf8.count ?? 0
        }
    }

    private(set) var recent: [ClosedPin] = []

    private func remember(_ pin: ScreenPin) {
        let entry = ClosedPin(content: pin.content, frame: pin.contentFrame, style: pin.style,
                              name: pin.name, favorite: pin.favorite)
        guard entry.bytes <= 160 * 1024 * 1024 else { return }
        recent.insert(entry, at: 0)
        while recent.count > 10 || recent.reduce(0, { $0 + $1.bytes }) > 512 * 1024 * 1024 {
            recent.removeLast()
        }
    }

    @objc func clearHistory() { recent.removeAll() }

    @objc func reopen(_ item: NSMenuItem) {
        guard recent.indices.contains(item.tag) else { return }
        let entry = recent.remove(at: item.tag)
        let pin = add(entry.content)
        pin.style = entry.style
        pin.name = entry.name
        pin.favorite = entry.favorite
        installMenu(on: pin.panel, pin: pin)
        let screen = NSScreen.screens.max {
            $0.visibleFrame.overlap(entry.frame) < $1.visibleFrame.overlap(entry.frame)
        }
        var frame = entry.frame
        if let bounds = screen?.visibleFrame, !bounds.contains(frame) {
            let scale = min(1, bounds.width / frame.width, bounds.height / frame.height)
            frame.size = CGSize(width: frame.width * scale, height: frame.height * scale)
            frame.origin.x = min(max(bounds.minX, frame.minX), bounds.maxX - frame.width)
            frame.origin.y = min(max(bounds.minY, frame.minY), bounds.maxY - frame.height)
        }
        reveal(pin, at: frame)
    }

    @objc func restoreClicks() {
        for pin in pins {
            pin.panel.setLookingThrough(false)
            pin.panel.ignoresMouseEvents = false
            (pin.panel.contentView as? PinSurface)?.updateToolbar()
        }
    }

    @objc private func enablePassThrough(_ item: NSMenuItem) {
        guard let pin = item.representedObject as? ScreenPin else { return }
        (pin.panel.contentView as? PinSurface)?.hideControls()
        pin.panel.ignoresMouseEvents = true
    }

    @objc func hideAll() {
        for pin in pins { hidePin(pin) }
    }

    func hidePin(_ pin: ScreenPin) {
        pin.restoreEditor = pin.editor?.isVisible == true
        pin.editor?.orderOut(nil)
        pin.restoreDetail = pin.detail?.isVisible == true
        pin.detail?.orderOut(nil)
        (pin.panel.contentView as? PinSurface)?.hideControls()
        if let shelf = pin.panel.shelf { shelf.hide() } else { pin.panel.orderOut(nil) }
    }

    private func showPanel(_ pin: ScreenPin) {
        if let shelf = pin.panel.shelf { shelf.tab.orderFrontRegardless(); return }
        pin.panel.orderFrontRegardless()
        (pin.panel.contentView as? PinSurface)?.updateToolbar()
    }

    private func restore(_ pin: ScreenPin) {
        showPanel(pin)
        if pin.restoreDetail { pin.detail?.orderFrontRegardless() }
        if pin.restoreEditor { pin.editor?.orderFrontRegardless() }
        pin.restoreDetail = false
        pin.restoreEditor = false
    }

    @objc func showAll() {
        for pin in pins where !pin.isVisible { restore(pin) }
    }

    @objc private func locate(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        locatePin(id)
    }

    func locatePin(_ id: UUID) {
        guard let pin = pins.first(where: { $0.id == id }) else { return }
        pin.panel.shelf?.detach(show: false)
        for member in members(of: pin.panel) {
            member.panel.setLookingThrough(false)
            member.panel.ignoresMouseEvents = false
            if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(member.contentFrame) }) {
                member.panel.center()
            }
            restore(member)
        }
        pin.panel.orderFrontRegardless()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.autoenablesItems = false
        func action(_ title: String, _ selector: Selector, enabled: Bool = true) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            return item
        }
        _ = action("贴图总览…", #selector(openOverview), enabled: !pins.isEmpty)
        _ = action("隐藏全部贴图", #selector(hideAll), enabled: pins.contains { $0.isVisible })
        _ = action("显示全部贴图", #selector(showAll), enabled: pins.contains { !$0.isVisible })
        _ = action("恢复鼠标点击", #selector(restoreClicks), enabled: pins.contains { $0.panel.ignoresMouseEvents })
        menu.addItem(.separator())
        if !pins.isEmpty {
            menu.addItem(.sectionHeader(title: "显示单张 · \(pins.count) 张"))
            for (index, pin) in pins.enumerated().sorted(by: { $0.element.favorite && !$1.element.favorite }) {
                let kind = pin.content.image.map { "图片  \($0.width) × \($0.height)" } ?? "文字"
                let title = pin.name.isEmpty ? "\(kind) · \(index + 1)" : pin.name
                let item = action(title, #selector(locate(_:)))
                item.representedObject = pin.id
                let symbol = pin.favorite ? "star.fill" : (pin.isVisible ? "eye" : "eye.slash")
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                item.toolTip = "显示这张贴图并恢复鼠标点击"
            }
            menu.addItem(.separator())
        }
        menu.addItem(.sectionHeader(title: "最近关闭 · 退出后清空"))
        for (index, entry) in recent.enumerated() {
            let kind = entry.content.image.map { "图片  \($0.width) × \($0.height)" } ?? "文字"
            let time = entry.date.formatted(date: .omitted, time: .standard)
            action("\(index + 1).  \(entry.name.isEmpty ? kind : entry.name)    \(time)", #selector(reopen(_:))).tag = index
        }
        _ = action("清空记录", #selector(clearHistory), enabled: !recent.isEmpty)
    }

    var pasteboard: NSPasteboard = .general
    var services: (() -> PinServices)?
    var previewImage: ((CGImage) -> Void)?
    var makeTranslation: ((CGImage, PinPanel) -> ImageTranslationSession?)?
    var imageTranslationEnabled = false {
        didSet {
            guard imageTranslationEnabled != oldValue else { return }
            for pin in pins {
                if !imageTranslationEnabled {
                    pin.panel.translationFace?.turnBack(animated: false)
                }
                installMenu(on: pin.panel, pin: pin)
            }
        }
    }

    @objc private func previewPinned(_ item: NSMenuItem) {
        guard let pin = item.representedObject as? ScreenPin else { return }
        translate(pin)
    }

    func translate(_ pin: ScreenPin) {
        guard imageTranslationEnabled, pins.contains(where: { $0 === pin }), pin.panel.translationFace == nil,
              finishInline(pin), let image = pin.content.image,
              let surface = pin.panel.contentView as? PinSurface, let glass = surface.glass else { return }
        guard let makeTranslation else { previewImage?(image); return }
        guard let session = makeTranslation(image, pin.panel) else { return }
        surface.stopInteraction()
        let face = PinTranslation(panel: pin.panel, front: glass, session: session, pasteboard: pasteboard)
        face.present { [weak self, weak pin] in
            if let pin { self?.close(pin) }
        }
    }

    var pinTranslation: ((String) -> Void)?
    private(set) var pins: [ScreenPin] = [] { didSet { searchRevision += 1 } }

    @discardableResult
    func pinImage(_ image: CGImage) throws -> ScreenPin {
        try add(.fromImage(image))
    }

    @discardableResult
    func pinText(_ text: String) throws -> ScreenPin {
        try add(.fromText(text))
    }

    /// 把已钉的内容显示在给定的屏幕坐标。不在板上的贴图会被忽略。
    func reveal(_ pin: ScreenPin, at frame: NSRect) {
        guard pins.contains(where: { $0 === pin }) else { return }
        pin.panel.shelf?.detach(show: false)
        pin.panel.setFrame(frame, display: true)
        showPanel(pin)
    }

    /// 截下一张图之前先藏起已经显示的贴图，避免把它们拍进去。
    func suspendVisiblePins() -> [ScreenPin] {
        let visible = pins.filter { $0.isVisible }
        for pin in visible {
            (pin.panel.contentView as? PinSurface)?.hideControls()
            if let shelf = pin.panel.shelf { shelf.hide() } else { pin.panel.orderOut(nil) }
        }
        return visible
    }

    func restoreSuspended(_ suspended: [ScreenPin]) {
        for pin in suspended where pins.contains(where: { $0 === pin }) {
            showPanel(pin)
        }
    }

    /// 只取消这一张的生存期。其他贴图的任务继续。
    func close(_ pin: ScreenPin) {
        guard let index = pins.firstIndex(where: { $0 === pin }) else { return }
        if let editor = pin.editor {
            guard editor.windowShouldClose(editor) else { return }
            editor.close()
        }
        guard finishInline(pin) else { return }
        let remaining = members(of: pin.panel).filter { $0 !== pin }
        let anchor = pin.panel.shelf?.anchor
        let wasVisible = pin.isVisible
        pin.panel.shelf?.detach(show: false)
        pin.panel.translationFace?.turnBack(animated: false)
        remember(pin)
        arrangementUndo.removeAll { $0.id == pin.id }
        pins.remove(at: index)
        if let survivor = remaining.first {
            if remaining.count == 1 { ungroup(survivor) }
            if let anchor {
                survivor.panel.orderFrontRegardless()
                shelve(survivor, at: anchor)
                if !wasVisible { hidePin(survivor) }
            }
        }
        pin.inspector.cancel()
        pin.detail?.close()
        pin.detail = nil
        (pin.panel.contentView as? PinSurface)?.stopInteraction()
        pin.panel.contentView?.menu = nil
        pin.qrTask?.cancel()
        pin.lifetime.cancel()
        pin.panel.orderOut(nil)
        pin.panel.close()
    }

    @objc private func closePinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        close(pin)
    }

    private func add(_ content: PinContent) -> ScreenPin {
        let panel = Self.makePanel(for: content)
        let pin = ScreenPin(content: content, panel: panel, style: preferences.style)
        let surface = panel.contentView as? PinSurface
        if content.image != nil { surface?.observeToolbar(preferences) }
        panel.snap.board = self
        panel.finishMove = { [weak self, weak pin] point in
            if let pin { self?.shelve(pin, at: point) }
        }
        panel.hidePinControls = { [weak surface] in surface?.hideControls() }
        panel.restorePinControls = { [weak surface] in surface?.restoreControls() }
        surface?.onTranslate = { [weak self, weak pin] in
            if let pin { self?.translate(pin) }
        }
        surface?.onClose = { [weak self, weak pin] in
            if let pin { self?.close(pin) }
        }
        surface?.copyImage = { [weak self, weak pin] in
            guard let self, let pin else { return }
            if !pin.content.copy(to: self.pasteboard) { NSSound.beep() }
        }
        surface?.toolbar?.undo = { [weak panel] in
            guard let canvas = panel?.inlineCanvas, canvas.commitCaption() else { return }
            canvas.model.history(redo: false)
        }
        surface?.toolbar?.done = { [weak self, weak pin] in
            if let pin { _ = self?.finishInline(pin) }
        }
        surface?.toolbar?.edit = { [weak self, weak pin] tool in
            if let pin {
                NSApp.activate()
                self?.edit(pin, tool: tool)
            }
        }
        panel.acceptsImageShortcuts = content.image != nil
        panel.endInterruptedDrag = { [weak surface] in
            surface?.endInterruptedDrag()
            surface?.cancelTextDrag()
        }
        panel.trackTextDrag = { [weak surface] event in surface?.trackTextDrag(event) }
        panel.copySelection = { [weak self, weak panel] in
            guard let self, let surface = panel?.contentView as? PinSurface,
                  let text = surface.selectedText else { return false }
            self.pasteboard.clearContents()
            if !self.pasteboard.setString(text, forType: .string) { NSSound.beep() }
            else if content.image != nil { self.pasteboard.setData(Data(), forType: ClipboardInput.imageText) }
            return true
        }
        installMenu(on: panel, pin: pin)
        pins.append(pin)
        return pin
    }

    func installMenu(on panel: PinPanel, pin: ScreenPin) {
        panel.contextPopover.close()
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, key: String = "") {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.target = self
            item.representedObject = pin
        }
        add(pin.content.image == nil ? "复制文字" : "复制图片", #selector(copyPinned(_:)), key: pin.content.image == nil ? "" : "c")
        if pin.content.image != nil {
            add("识别二维码…", #selector(readQR(_:)))
            add("保存图片…", #selector(savePinned(_:)), key: "s")
            add("编辑图片…", #selector(editPinned(_:)), key: "e")
        }
        if imageTranslationEnabled && pin.content.image != nil {
            add("图片翻译…", #selector(previewPinned(_:)))
        }
        add(pin.content.image == nil ? "打开翻译…" : "本地取字…", #selector(inspectPinned(_:)))
        menu.addItem(.separator())
        if let number = panel.groupNumber {
            add("隐藏整组（第 " + String(number) + " 组）", #selector(hideGroup(_:)))
            add("解散分组", #selector(dissolveGroup(_:)))
            menu.addItem(.separator())
        }
        add("重命名…", #selector(renamePin(_:)))
        add(pin.favorite ? "取消收藏" : "收藏贴图", #selector(toggleFavorite(_:)))
        add("鼠标穿透（在菜单栏「贴图管理」恢复）", #selector(enablePassThrough(_:)))
        add("关闭贴图", #selector(closePinned(_:)))
        panel.contentView?.menu = menu
        (panel.contentView as? PinSurface)?.canTranslate = imageTranslationEnabled && pin.content.image != nil
    }

    @objc private func readQR(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, pin.qrTask == nil,
              finishInline(pin), let image = pin.content.image else { return }
        pin.qrTask = Task { [weak self, weak pin] in
            let values = await Task.detached(priority: .userInitiated) { try? PinQR.read(image) }.value
            guard let self, let pin, !Task.isCancelled else { return }
            pin.qrTask = nil
            guard pin.content.image === image, pin.panel.inlineCanvas == nil, pin.panel.isVisible else { return }
            PinQR.present(values, pasteboard: self.pasteboard)
        }
    }

    @objc private func toggleFavorite(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        changeFavorite(pin)
    }

    func changeFavorite(_ pin: ScreenPin) {
        guard pins.contains(where: { $0 === pin }) else { return }
        pin.favorite.toggle()
        searchRevision += 1
        installMenu(on: pin.panel, pin: pin)
    }

    @objc private func renamePin(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        let alert = NSAlert()
        alert.messageText = "重命名贴图"
        alert.informativeText = "名称仅在本次使用期间保留，留空恢复默认名称。"
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = pin.name
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "确定")
        alert.addButton(withTitle: "取消")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            pin.name = String(field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
            searchRevision += 1
        }
    }

    @objc private func editPinned(_ sender: NSMenuItem) {
        if let pin = sender.representedObject as? ScreenPin { edit(pin) }
    }

    func edit(_ pin: ScreenPin, tool: PinTool? = nil) {
        guard pins.contains(where: { $0 === pin }), let image = pin.content.image,
              let surface = pin.panel.contentView as? PinSurface else { return }
        if let tool {
            if let canvas = pin.panel.inlineCanvas {
                guard canvas.commitCaption() else { return }
                canvas.model.select(tool)
                surface.toolbar?.select(canvas.model)
                pin.panel.makeFirstResponder(canvas)
                return
            }
            let model = makeEditor(pin, image: image)
            // Keep the detailed session intact until the inline edits are applied.
            let previousEditor = pin.editor
            if let editor = previousEditor {
                let previous = editor.model
                guard previous.canvas?.draft == nil, previous.commitText() else { return }
                model.document = previous.document
                model.color = previous.color
                model.width = previous.width
                model.fontSize = previous.fontSize
                editor.close()
            }
            model.tool = tool
            let canvas = PinCanvas(model, inline: true)
            canvas.finish = surface.toolbar?.done
            canvas.cancel = { [weak surface, weak pin] in
                surface?.endInline()
                if let previousEditor, let pin {
                    pin.editor = previousEditor
                    previousEditor.showEditor()
                }
            }
            pin.panel.inlineCanvas = canvas
            surface.beginInline(canvas)
            pin.panel.makeKey()
            pin.panel.makeFirstResponder(canvas)
            return
        }
        if let editor = pin.editor { editor.showEditor(); return }
        guard finishInline(pin), let current = pin.content.image else { return }
        let editor = PinEditorWindow(model: makeEditor(pin, image: current))
        editor.onClose = { [weak pin] in pin?.editor = nil }
        pin.editor = editor
        editor.showEditor()
    }

    private func makeEditor(_ pin: ScreenPin, image: CGImage) -> PinEditor {
        let model = PinEditor(image) { [weak self, weak pin] output, result in
            guard let self, let pin, !pin.lifetime.isCancellationRequested else { return false }
            switch output {
            case .copy: return PinContent.writeImage(result, to: self.pasteboard)
            case .save: return ImageExport.save(result)
            case .pin:
                guard let copy = try? self.pinImage(result) else { return false }
                let bounds = pin.panel.screen?.visibleFrame ?? pin.panel.frame
                let size = CGSize(width: CGFloat(result.width) * pin.contentFrame.width / CGFloat(image.width),
                                  height: CGFloat(result.height) * pin.contentFrame.height / CGFloat(image.height))
                self.reveal(copy, at: PinPlacement.beside(pin.panel.frame, size: size, in: bounds))
                return true
            }
        }
        model.color = pin.style.color
        model.width = pin.style.width
        model.fontSize = pin.style.fontSize
        if let saved = pin.savedDocument { model.document = saved }
        return model
    }

    // Publish one snapshot to all pin actions, including OCR, upload, history and copy.
    private func finishInline(_ pin: ScreenPin) -> Bool {
        guard let canvas = pin.panel.inlineCanvas else { return true }
        guard canvas.draft == nil, canvas.commitCaption(), let previous = pin.content.image,
              let surface = pin.panel.contentView as? PinSurface else { return false }
        var document = canvas.model.document
        do {
            let image = try document.flatten()
            let old = pin.contentFrame
            let scaleX = old.width / CGFloat(previous.width), scaleY = old.height / CGFloat(previous.height)
            let prior = pin.savedDocument?.cropOrigin ?? .zero
            let origin = document.cropOrigin
            let size = CGSize(width: CGFloat(image.width) * scaleX, height: CGFloat(image.height) * scaleY)
            let frame = CGRect(x: old.minX + (origin.x - prior.x) * scaleX,
                               y: old.maxY - (origin.y - prior.y) * scaleY - size.height,
                               width: size.width, height: size.height)
            document.markExported()
            pin.style.color = canvas.model.color
            pin.style.width = canvas.model.width
            pin.style.fontSize = canvas.model.fontSize
            pin.savedDocument = document
            pin.content = PinContent(image: image, text: nil)
            pin.indexedText = nil
            searchRevision += 1
            pin.inspector.cancel()
            pin.inspector.source = ""
            pin.detail?.close()
            surface.endInline(image: image)
            if old != frame { pin.panel.setFrame(frame, display: true) }
            return true
        } catch {
            NSSound.beep()
            return false
        }
    }

    @objc private func savePinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, finishInline(pin), let image = pin.content.image else { return }
        NSApp.activate(ignoringOtherApps: true)
        ImageExport.save(image)
    }

    @objc private func copyPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin else { return }
        guard finishInline(pin) else { return }
        if !pin.content.copy(to: pasteboard) { NSSound.beep() }
    }

    @objc private func inspectPinned(_ sender: NSMenuItem) {
        guard let pin = sender.representedObject as? ScreenPin, finishInline(pin), let services else { return }
        let model = pin.inspector
        if pin.detail == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 430, height: 450),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.minSize = NSSize(width: 340, height: 360)
            window.title = model.isImage ? "Capin · 本地取字" : "Capin · 贴图翻译"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.level = .floating
            window.hidesOnDeactivate = false
            window.delegate = pin
            window.contentView = NSHostingView(rootView: PinInspectorView(model: model, services: services,
                pinText: { [weak self] in self?.pinTranslation?($0) }))
            if let bounds = pin.panel.screen?.visibleFrame {
                window.setFrame(PinPlacement.beside(pin.panel.frame, size: window.frame.size, in: bounds), display: false)
            }
            pin.detail = window
        }
        NSApp.activate(ignoringOtherApps: true)
        pin.detail?.makeKeyAndOrderFront(nil)
        if pin.content.image != nil && model.source.isEmpty && !model.busy {
            model.run(services())
        }
    }

    private static func makePanel(for content: PinContent) -> PinPanel {
        let size = panelSize(for: content)
        let panel = PinPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "贴图"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let surface = PinSurface(frame: NSRect(origin: .zero, size: size))
        surface.autoresizingMask = [.width, .height]
        if let image = content.image {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.acceptsMouseMovedEvents = true
            surface.installGlass(image, size: size)
            surface.toolTip = "拖动图片移动 · 拖选文字 · 按住 Option 临时透视 · ⌘E 编辑"
        } else {
            surface.text = content.text
        }
        surface.addSubview(surface.closeButton)
        panel.contentView = surface
        panel.orderOut(nil)
        return panel
    }

    private static func panelSize(for content: PinContent) -> NSSize {
        if let image = content.image {
            return NSSize(width: max(image.width, 1), height: max(image.height, 1))
        }
        return NSSize(width: 240, height: 80)
    }
}

@MainActor
final class ScreenPin: NSObject, NSWindowDelegate {
    let id = UUID()
    var name = ""
    fileprivate(set) var favorite = false
    fileprivate var indexedText: String?
    fileprivate var qrTask: Task<Void, Never>?
    private(set) lazy var inspector = PinInspector(pin: self)
    fileprivate var restoreEditor = false
    fileprivate(set) var editor: PinEditorWindow?
    fileprivate var restoreDetail = false
    fileprivate var detail: NSPanel?

    func windowWillClose(_ notification: Notification) { inspector.cancel() }

    fileprivate(set) var content: PinContent
    fileprivate var style: PinStyle
    fileprivate var savedDocument: PinEditDocument?
    let lifetime: PinLifetime
    private(set) var job: TranslationJob
    let panel: PinPanel
    var isEditing: Bool { panel.inlineCanvas != nil || editor != nil }
    var isVisible: Bool { panel.shelf?.tab.isVisible ?? panel.isVisible }
    var contentFrame: CGRect { panel.frame }

    fileprivate init(content: PinContent, panel: PinPanel, style: PinStyle) {
        self.style = style
        self.content = content
        let lifetime = PinLifetime()
        self.lifetime = lifetime
        self.job = TranslationJob.start(lifetime: lifetime)
        self.panel = panel
        super.init()
    }

    /// 换一次新尝试，不取消换下去的那一次。调用方要丢掉旧结果时先 `cancel()`。
    @discardableResult
    func nextAttempt() -> TranslationJob {
        let next = job.nextAttempt()
        job = next
        return next
    }
}

private final class PinSurface: NSView {
    var onClose: (() -> Void)?
    var onTranslate: (() -> Void)?
    var canTranslate = false {
        didSet {
            guard canTranslate != oldValue else { return }
            if canTranslate { addSubview(translateButton) } else { translateButton.removeFromSuperview() }
            needsLayout = true
            updateToolbar()
        }
    }
    private var showingOverlay: Bool {
        guard let panel = window as? PinPanel else { return false }
        return panel.translationFace != nil
    }
    private lazy var translateButton: NSButton = {
        let button = NSButton(title: "", target: self, action: #selector(translatePin))
        button.image = NSImage(systemSymbolName: "translate", accessibilityDescription: "图片翻译")
        button.imagePosition = .imageOnly
        button.setAccessibilityLabel("图片翻译")
        button.isHidden = true
        button.toolTip = "翻译整张图片"
        button.controlSize = .small
        button.bezelStyle = .circular
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            button.bezelStyle = .glass
            button.borderShape = .circle
        }
        #endif
        return button
    }()
    @objc private func translatePin() { onTranslate?() }

    func restoreControls() {
        if showingOverlay { hideControls(); return }
        bypassToolbar = false
        if let window, window.isVisible, bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) {
            closeButton.isHidden = window.ignoresMouseEvents
            if !closeButton.isHidden { prepareTextSelection() }
        }
        updateToolbar()
    }
    lazy var closeButton: NSButton = {
        let button = PinCloseButton(frame: .zero)
        button.target = self
        button.action = #selector(closePin)
        button.toolTip = "关闭贴图，可从「贴图管理」恢复"
        button.setAccessibilityLabel("关闭贴图")
        button.isHidden = true
        return button
    }()

    @objc private func closePin() { onClose?() }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
            owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func mouseEntered(with event: NSEvent) {
        (window as? PinPanel)?.trackOption()
        guard !showingOverlay else { return }
        bypassToolbar = event.modifierFlags.contains(.option)
        closeButton.isHidden = window?.ignoresMouseEvents != false
        updateToolbar()
        if !closeButton.isHidden { prepareTextSelection() }
        updatePointer(at: event.locationInWindow, force: true)
        trackBackgroundHover()
    }

    private var bypassToolbar = false

    override func mouseMoved(with event: NSEvent) {
        (window as? PinPanel)?.trackOption()
        guard !showingOverlay else { super.mouseMoved(with: event); return }
        // AppKit sends mouseDragged, not mouseMoved, while a drag is held.
        endInterruptedDrag()
        let bypass = event.modifierFlags.contains(.option)
        if bypass != bypassToolbar {
            bypassToolbar = bypass
            updateToolbar()
        }
        super.mouseMoved(with: event)
        updatePointer(at: event.locationInWindow)
    }

    override func cursorUpdate(with event: NSEvent) {
        updatePointer(at: event.locationInWindow, force: true)
    }

    private var appliedCursor: NSCursor?
    private var backgroundHover: Task<Void, Never>?

    // Inactive panels can receive a window enter/exit without any moves between
    // the canvas and its controls. Only sample while hovering an inactive pin.
    private func trackBackgroundHover() {
        guard inline != nil, !NSApp.isActive, !closeButton.isHidden, backgroundHover == nil else { return }
        backgroundHover = Task { [weak self] in
            var last: CGPoint?
            while !Task.isCancelled, !NSApp.isActive {
                try? await Task.sleep(for: .milliseconds(16))
                guard !Task.isCancelled, !NSApp.isActive, let self, self.inline != nil, let window = self.window,
                      window.isVisible, !window.ignoresMouseEvents, !self.closeButton.isHidden else { break }
                let point = window.mouseLocationOutsideOfEventStream
                guard self.bounds.contains(self.convert(point, from: nil)) else { break }
                if point != last {
                    self.updatePointer(at: point)
                    last = point
                }
            }
            if !Task.isCancelled {
                self?.backgroundHover = nil
                self?.inline?.toolBadge.isHidden = true
            }
        }
    }

    private func updatePointer(at location: CGPoint, force: Bool = false) {
        guard !showingOverlay, glass != nil, let window, !window.ignoresMouseEvents,
              let hit = hitTest(superview?.convert(location, from: nil) ?? location) else { return }
        let cursor: NSCursor
        if dragOrigin != nil {
            cursor = .closedHand
        } else if let inline, inline.draft != nil || hit === inline {
            cursor = inline.toolCursor
        } else if hit === self {
            cursor = .openHand
        } else if let liveText, hit === liveText || hit.isDescendant(of: liveText) {
            cursor = .iBeam
        } else if let inline, hit.isDescendant(of: inline) {
            cursor = .iBeam
        } else {
            cursor = .arrow
        }
        if let inline, !NSApp.isActive, hit === inline, inline.draft == nil {
            inline.toolBadge.show(inline.model, at: inline.convert(location, from: nil), in: inline.bounds)
        } else {
            inline?.toolBadge.isHidden = true
        }
        if force || NSCursor.current !== cursor { cursor.set() }
        appliedCursor = cursor
    }

    @objc private func activationChanged() {
        guard inline != nil, let window, window.isVisible, !closeButton.isHidden else { return }
        updatePointer(at: window.mouseLocationOutsideOfEventStream, force: true)
        trackBackgroundHover()
    }

    private func refreshPointer() {
        guard let window, !closeButton.isHidden, window.isVisible else { return }
        updatePointer(at: window.mouseLocationOutsideOfEventStream)
    }

    override func mouseExited(with event: NSEvent) {
        hideControls()
        bypassToolbar = false
        updateToolbar()
    }
    override func viewDidHide() { super.viewDidHide(); hideControls() }

    private(set) var toolbar: PinEditToolbar?

    func hideControls() {
        inline?.toolBadge.isHidden = true
        backgroundHover?.cancel()
        backgroundHover = nil
        if let appliedCursor, NSCursor.current === appliedCursor { NSCursor.arrow.set() }
        appliedCursor = nil
        closeButton.isHidden = true
        translateButton.isHidden = true
        toolbar?.isHidden = true
    }

    private var toolbarObservation: AnyCancellable?
    private var visibility = PinToolbarOptions.Visibility.hover

    func observeToolbar(_ preferences: PinEditPreferences) {
        toolbarObservation = preferences.$toolbar.removeDuplicates().sink { [weak self] options in
            guard let self else { return }
            self.visibility = options.visibility
            self.toolbar?.autoExpand = options.autoExpand
            self.updateToolbar()
        }
    }

    func updateToolbar() {
        if showingOverlay { hideControls(); return }
        translateButton.isHidden = !canTranslate || closeButton.isHidden || inline != nil || bypassToolbar
            || bounds.width < 64 || bounds.height < 64
        // Keep the Done button reachable if the user hides the bar mid-edit.
        let hidden: Bool
        switch visibility {
        case .hover: hidden = closeButton.isHidden
        case .always: hidden = false
        case .hidden: hidden = inline == nil || closeButton.isHidden
        }
        toolbar?.isHidden = hidden || bypassToolbar || dragOrigin != nil || window?.ignoresMouseEvents != false
            || bounds.width < 56 || bounds.height < 80
    }

    private(set) var glass: PinGlass?

    private var sourceImage: CGImage?
    private var liveText: ImageAnalysisOverlayView?
    private var analysisTask: Task<Void, Never>?
    private var dragOrigin: (pointer: CGPoint, window: CGPoint)?

    var selectedText: String? {
        guard let liveText, liveText.hasActiveTextSelection, !liveText.selectedText.isEmpty else { return nil }
        return liveText.selectedText
    }

    func installGlass(_ image: CGImage, size: CGSize) {
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(activationChanged), name: name, object: NSApp)
        }
        // AppKit does not support cursorUpdate with activeAlways. Enter/move handle
        // inactive panels; the key-window area handles AppKit cursor resets.
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .cursorUpdate],
                                       owner: self, userInfo: nil))
        let overlay = PinGlass(image: NSImage(cgImage: image, size: size), frame: bounds)
        glass = overlay
        sourceImage = image
        addSubview(overlay)
        let bar = PinEditToolbar(frame: .zero)
        toolbar = bar
        addSubview(bar)
    }

    private var inline: PinCanvas?

    func beginInline(_ canvas: PinCanvas) {
        stopInteraction()
        inline = canvas
        canvas.strokeEnded = { [weak self] location in self?.updatePointer(at: location) }
        toolTip = "回车完成 · Esc 取消 · ⌘Z 撤销 · 按住 Option 移动鼠标隐藏工具栏"
        canvas.frame = bounds
        glass?.isHidden = true
        addSubview(canvas, positioned: .below, relativeTo: toolbar)
        toolbar?.select(canvas.model)
        closeButton.isHidden = false
        updateToolbar()
    }

    func endInline(image: CGImage? = nil) {
        (window as? PinPanel)?.inlineCanvas = nil
        inline?.removeFromSuperview()
        inline = nil
        toolTip = "拖动图片移动 · 拖选文字 · 按住 Option 临时透视 · ⌘E 详细编辑"
        if let image {
            sourceImage = image
            glass?.picture.image = NSImage(cgImage: image, size: bounds.size)
        }
        glass?.isHidden = false
        toolbar?.select(nil)
        updateToolbar()
        window?.makeFirstResponder(nil)
        if !closeButton.isHidden { prepareTextSelection() }
    }

    private func prepareTextSelection() {
        guard inline == nil else { return }
        guard analysisTask == nil, liveText == nil, let sourceImage, ImageAnalyzer.isSupported else { return }
        analysisTask = Task { [weak self] in
            // Allow another hover to retry a transient VisionKit failure. An old
            // task cancelled by editing must not clear its replacement.
            guard let analysis = try? await ImageAnalyzer().analyze(sourceImage, orientation: .up,
                    configuration: .init([.text])) else {
                if !Task.isCancelled { self?.analysisTask = nil }
                return
            }
            guard !Task.isCancelled, analysis.hasResults(for: .text),
                  let self, let glass = self.glass else { return }
            let overlay = ImageAnalysisOverlayView(frame: glass.picture.frame)
            overlay.autoresizingMask = [.width, .height]
            overlay.preferredInteractionTypes = .textSelection
            overlay.isSupplementaryInterfaceHidden = true
            self.addSubview(overlay, positioned: .below, relativeTo: self.toolbar)
            overlay.trackingImageView = glass.picture
            overlay.analysis = analysis
            // The transcript can become available before VisionKit lays out its hit regions.
            overlay.setContentsRectNeedsUpdate()
            overlay.layoutSubtreeIfNeeded()
            self.liveText = overlay
            self.refreshPointer()
        }
    }

    private var textStart: CGPoint?
    private var textEnd: CGPoint?
    private var wordMap: LiveTextMap?
    private var mapping: Task<Void, Never>?

    func cancelTextDrag() {
        textStart = nil
        textEnd = nil
    }

    func trackTextDrag(_ event: NSEvent) {
        guard let textStart, let liveText, let sourceImage else { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - textStart.x, point.y - textStart.y) >= 3 else { return }
        textEnd = point
        if wordMap != nil { updateTextSelection(); return }
        guard mapping == nil, !liveText.hasActiveTextSelection else { return }
        let text = liveText.text
        mapping = Task { [weak self, weak liveText] in
            let worker = Task.detached { try LiveTextMap.read(sourceImage, text: text) }
            let map = await withTaskCancellationHandler {
                try? await worker.value
            } onCancel: { worker.cancel() }
            guard !Task.isCancelled, let self, let liveText, self.liveText === liveText else { return }
            self.mapping = nil
            self.wordMap = map
            if !liveText.hasActiveTextSelection { self.updateTextSelection() }
        }
    }

    private func updateTextSelection() {
        guard let textStart, let textEnd, let liveText, let wordMap, liveText.text == wordMap.text,
              let range = wordMap.selection(from: textStart, to: textEnd, size: bounds.size) else { return }
        liveText.selectedRanges = [range]
    }

    func stopInteraction() {
        cancelTextDrag()
        mapping?.cancel()
        mapping = nil
        wordMap = nil
        hideControls()
        dragOrigin = nil
        analysisTask?.cancel()
        analysisTask = nil
        liveText?.analysis = nil
        liveText?.removeFromSuperview()
        liveText = nil
    }

    override func layout() {
        super.layout()
        let side = min(bounds.width, bounds.height)
        let size = min(side, max(14, min(24, floor(side * 0.5))))
        let inset = max(0, min(3, floor((side-size)/2)))
        let closeSize = min(side, max(24, min(32, floor(side * 0.6))))
        let closeInset = min(inset, floor((side - closeSize) / 2))
        closeButton.frame = NSRect(x: closeInset, y: bounds.maxY - closeSize - closeInset,
                                   width: closeSize, height: closeSize)
        translateButton.frame = NSRect(x: bounds.maxX - size - inset, y: bounds.maxY - size - inset,
                                       width: size, height: size)
        toolbar?.position(in: bounds)
        updateToolbar()
        refreshPointer()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        showingOverlay ? nil : super.menu(for: event)
    }

    // Keep the background material out of dragging, double-click and context menu handling.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if showingOverlay { return hit }
        if hit === translateButton || hit.isDescendant(of: translateButton) { return translateButton }
        if hit === closeButton || hit.isDescendant(of: closeButton) { return closeButton }
        if let toolbar, hit === toolbar || hit.isDescendant(of: toolbar) { return hit }
        if let inline { return hit.isDescendant(of: inline) ? hit : inline }
        // PinPanel routes context clicks before hit testing. NSApp.currentEvent can
        // belong to another window when this nonactivating panel receives a click.
        if dragOrigin == nil, let liveText {
            // VisionKit tests against the top-left of the image. AppKit hitTest receives
            // a point in the superview's coordinate system, normally bottom-left.
            var local = liveText.convert(point, from: superview)
            if !liveText.isFlipped { local.y = liveText.bounds.height - local.y }
            if liveText.bounds.contains(local), liveText.hasText(at: local) {
                return hit.isDescendant(of: liveText) ? hit : liveText
            }
        }
        return self
    }

    var text: String?
    private var offset: CGFloat = 0
    private var maxOffset: CGFloat = 0

    override func scrollWheel(with event: NSEvent) {
        offset = min(maxOffset, max(0, offset - event.scrollingDeltaY))
        needsDisplay = true
    }

    var copyImage: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard !showingOverlay, let window else { super.mouseDown(with: event); return }
        // VisionKit can forward a text press through the responder chain. Never
        // turn that same press into a panel drag or reset the user's selection.
        if let liveText, let hit = hitTest(superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
           hit === liveText || hit.isDescendant(of: liveText) {
            textStart = convert(event.locationInWindow, from: nil)
            return
        }
        window.makeKey()
        dragOrigin = nil
        liveText?.resetSelection()
        if glass != nil, event.clickCount == 2 { copyImage?(); return }
        dragOrigin = (window.convertPoint(toScreen: event.locationInWindow), window.frame.origin)
        updateToolbar()
        updatePointer(at: event.locationInWindow)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragOrigin, let window = window as? PinPanel else { super.mouseDragged(with: event); return }
        // Use screen coordinates: the window itself moves between successive events.
        let point = window.convertPoint(toScreen: event.locationInWindow)
        let origin = CGPoint(x: dragOrigin.window.x + point.x - dragOrigin.pointer.x,
                             y: dragOrigin.window.y + point.y - dragOrigin.pointer.y)
        window.snap.move(window, origin: origin, point: point, flags: event.modifierFlags)
    }

    func endInterruptedDrag() {
        guard dragOrigin != nil else { return }
        (window as? PinPanel)?.snap.clear()
        dragOrigin = nil
        updateToolbar()
    }

    override func mouseUp(with event: NSEvent) {
        if let dragOrigin, let panel = window as? PinPanel {
            let end = panel.convertPoint(toScreen: event.locationInWindow)
            if hypot(end.x - dragOrigin.pointer.x, end.y - dragOrigin.pointer.y) >= 8 {
                panel.finishMove?(end)
            }
        }
        endInterruptedDrag()
        updatePointer(at: event.locationInWindow)
    }

    override var mouseDownCanMoveWindow: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        if glass != nil { return }
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        let shown = text ?? ""
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16),
            .foregroundColor: NSColor.labelColor
        ]
        let body = NSAttributedString(string: shown, attributes: attributes)
        let area = CGRect(x: 23, y: 10, width: max(1, bounds.width-33), height: max(1, bounds.height-20))
        let height = ceil(body.boundingRect(with: NSSize(width: area.width, height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        maxOffset = max(0, height - area.height)
        offset = min(offset, maxOffset)
        NSBezierPath(rect: area).addClip()
        body.draw(in: NSRect(x: area.minX, y: area.maxY - height + offset, width: area.width, height: height))
    }
}

private extension CGRect {
    func overlap(_ other: CGRect) -> CGFloat {
        let rect = intersection(other)
        return rect.isNull ? 0 : rect.width * rect.height
    }
}
