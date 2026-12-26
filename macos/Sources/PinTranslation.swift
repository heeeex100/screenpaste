import SwiftUI
import QuartzCore

/// Both faces live in one floating panel. Never replace the pinned pixels with
/// rendered text: copying, exporting and restoring the image must stay lossless.
@MainActor
final class PinTranslation {
    let session: ImageTranslationSession
    private weak var panel: PinPanel?
    private weak var front: NSView?
    private var host: NSHostingView<TranslationFace>?
    private let initial: CGRect
    private let expanded: CGRect
    private let pasteboard: NSPasteboard

    init(panel: PinPanel, front: NSView, session: ImageTranslationSession, pasteboard: NSPasteboard) {
        self.panel = panel
        self.front = front
        self.session = session
        self.pasteboard = pasteboard
        initial = panel.frame
        expanded = Self.fitting(panel.frame, in: panel.screen?.visibleFrame ?? panel.frame)
    }

    static func fitting(_ frame: CGRect, in area: CGRect) -> CGRect {
        guard frame.width < 318 || frame.height < 166 else { return frame }
        let w = min(area.width, max(318, frame.width))
        let h = min(area.height, max(166, frame.height))
        return CGRect(x: min(area.maxX - w, max(area.minX, floor(frame.midX - w / 2))),
                      y: min(area.maxY - h, max(area.minY, floor(frame.midY - h / 2))), width: w, height: h)
    }

    func present(close: @escaping () -> Void, details: @escaping (TranslationHistory.Entry) -> Void) {
        guard let panel, let front, let surface = panel.contentView else { return }
        panel.contextPopover.close()
        panel.translationFace = self
        if expanded != initial { panel.setFrame(expanded, display: false) }
        let back = NSHostingView(rootView: TranslationFace(session: session, store: session.store,
            original: { [weak self] in self?.turnBack() }, close: close,
            details: { [weak self] in
                guard let entry = self?.session.readerEntry else { return }
                details(entry)
            }))
        back.sizingOptions = []
        back.frame = surface.bounds
        back.autoresizingMask = [.width, .height]
        host = back
        surface.addSubview(back)
        session.close = { [weak self] in self?.turnBack() }
        session.start()
        back.layoutSubtreeIfNeeded()
        Self.turn(from: front, to: back, reverse: false, animated: panel.isVisible)
        panel.makeKey()
    }

    func turnBack(animated: Bool = true) {
        guard let panel, panel.translationFace === self, let front, let host else { return }
        session.shutdown()
        panel.translationFace = nil
        if expanded != initial {
            let moved = initial.offsetBy(dx: panel.frame.minX - expanded.minX, dy: panel.frame.minY - expanded.minY)
            panel.setFrame(moved, display: false)
        }
        panel.makeFirstResponder(nil)
        Self.turn(from: host, to: front, reverse: true, animated: animated && panel.isVisible)
        panel.restorePinControls?()
    }

    func copy() {
        if let text = panel?.firstResponder as? NSTextView, text.selectedRange().length > 0 {
            text.copy(nil)
        } else if let result = session.result, !session.confirming {
            pasteboard.clearContents()
            pasteboard.setString(result.translation, forType: .string)
        }
    }

    private static func turn(from outgoing: NSView, to incoming: NSView, reverse: Bool, animated: Bool) {
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration = 0.38
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if reverse {
            if animate { CATransaction.setCompletionBlock { outgoing.removeFromSuperview() } }
            else { outgoing.removeFromSuperview() }
        }
        for (view, entering) in [(outgoing, false), (incoming, true)] {
            view.wantsLayer = true
            view.alphaValue = entering ? 1 : 0
            guard let layer = view.layer else { continue }
            layer.removeAnimation(forKey: "capin.turn")
            guard animate else { continue }
            let pivot = (0.5 - layer.anchorPoint.x) * layer.bounds.width
            let midY = (0.5 - layer.anchorPoint.y) * layer.bounds.height
            let rotation = CAKeyframeAnimation(keyPath: "transform")
            let opacity = CAKeyframeAnimation(keyPath: "opacity")
            var transforms: [NSValue] = []
            var alphas: [Double] = []
            for index in 0...30 {
                let t = Double(index) / 30
                let progress = (1 - cos(.pi * t)) / 2
                let angle = (reverse ? -1.0 : 1.0) * (entering ? 1 - progress : -progress) * .pi
                var perspective = CATransform3DIdentity
                perspective.m34 = -1 / max(900, layer.bounds.width * 2.8)
                var pose = CATransform3DRotate(perspective, angle, 0, 1, 0)
                let scale = 1 - 0.12 * sin(.pi * t)
                pose = CATransform3DScale(pose, scale, scale, 1)
                pose = CATransform3DConcat(CATransform3DMakeTranslation(-pivot, -midY, 0), pose)
                pose = CATransform3DConcat(pose, CATransform3DMakeTranslation(pivot, midY, 0))
                transforms.append(NSValue(caTransform3D: pose))
                alphas.append(abs(angle) < .pi / 2 ? 1 - 0.25 * sin(.pi * t) : 0)
            }
            rotation.values = transforms
            opacity.values = alphas
            let group = CAAnimationGroup()
            group.animations = [rotation, opacity]
            group.duration = duration
            layer.add(group, forKey: "capin.turn")
        }
        CATransaction.commit()
    }
}

private struct TranslationFace: View {
    @ObservedObject var session: ImageTranslationSession
    @ObservedObject var store: TranslationStore
    let original: () -> Void
    let close: () -> Void
    let details: () -> Void
    @AppStorage("imageTranslationTextSize") private var fontSize = 17.0
    @State private var find = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var streaming: Bool { !session.partial.isEmpty }
    private var ready: Bool { !session.confirming && session.result != nil }

    var body: some View {
        GeometryReader { bounds in
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .help("关闭贴图").accessibilityLabel("关闭贴图")
                    Button(action: original) { Label("原图", systemImage: "arrow.left.arrow.right") }
                        .help("翻回原图  Esc").padding(.leading, 3)
                    if bounds.size.width > 490 {
                        Divider().frame(height: 13).padding(.horizontal, 4)
                        Text(ready ? session.translatedLanguage : session.language)
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    PinDragRegion().frame(minWidth: 8, maxWidth: .infinity, maxHeight: 36)
                    if ready, let result = session.result {
                        if bounds.size.width > 430 {
                            FindTranslationButton(request: $find)
                            Menu("Aa") {
                                ForEach([14, 16, 17, 19, 22, 26], id: \.self) { value in
                                    Button("\(value) 点" + (fontSize == Double(value) ? " ✓" : "")) { fontSize = Double(value) }
                                }
                            }.menuStyle(.borderlessButton).fixedSize().help("译文字号")
                        }
                        Button(action: details) { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                            .readingIcon("详细阅读与调整原文")
                        CopyTextButton(text: result.translation, label: "复制译文", glass: true)
                    } else if session.sending {
                        if streaming { TranslationActivity() }
                        Button("取消", action: original)
                    }
                }
                .buttonStyle(.borderless).font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 14).frame(height: 44)
                .background(.ultraThinMaterial)
                Divider().opacity(0.38)
                if streaming || ready {
                    TranslationReader(text: streaming ? session.partial : session.result?.translation ?? "",
                                      size: fontSize, findRequest: find, streaming: streaming)
                        .frame(maxWidth: 810).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if session.sending {
                    TranslationWaiting(title: "正在翻译图片")
                } else {
                    prompt
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: session.sending && !streaming)
            .background(LinearGradient(colors: [
                AppTheme.adaptive(light: 0xF3F7FD, dark: 0x262B36),
                AppTheme.adaptive(light: 0xFFFFFF, dark: 0x1B1D24)
            ], startPoint: .topLeading, endPoint: .bottomTrailing))
            .clipShape(RoundedRectangle(cornerRadius: PinGlass.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: PinGlass.radius, style: .continuous)
                .strokeBorder(.primary.opacity(0.13), lineWidth: 1).allowsHitTesting(false))
        }.foregroundStyle(Reader.ink).tint(Reader.accent)
    }

    @ViewBuilder private var prompt: some View {
        let profile = ImageTranslationSession.Profile(store)
        let issue = store.imageServiceProblem ?? session.error
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Group {
                    switch session.reply {
                    case .noText:
                        Text("图片中没有识别到可翻译的文字。")
                    case .unstructured(let message):
                        Text("模型回复\n" + message).textSelection(.enabled)
                    case nil:
                        Text(issue ?? "整张图片将发送至 \(profile.provider.title)（\(profile.model)）。请确认图片中没有敏感信息。")
                    }
                }.font(.system(size: 13)).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
            }.scrollBounceBehavior(.basedOnSize).frame(maxHeight: 68)
            HStack {
                Spacer()
                Button("取消", action: original).capinButton()
                if store.imageServiceProblem != nil {
                    Button("模型服务…") { session.configure?() }.capinButton(prominent: true)
                } else {
                    Button(issue == nil && session.reply == nil ? "发送并翻译" : "重新发送") {
                        session.send(profile)
                    }.capinButton(prominent: true)
                }
            }
        }.padding(.horizontal, 18).padding(.vertical, 14).frame(maxWidth: 430, maxHeight: 150)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PinDragRegion: NSViewRepresentable {
    final class Handle: NSView {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ nsView: Handle, context: Context) {}
}
