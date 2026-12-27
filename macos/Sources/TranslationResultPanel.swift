import AppKit
import SwiftUI

/// 从翻译流程传递给悬浮窗口的不可变结果。
struct TranslationDisplayResult {
    let source: String
    let translation: String
    var peripheral: (source: String, translation: String)?

    var pairs: [TextSegments.Pair] = []

    static let regionBreak = "\n\n"

    var includingInterface: Self {
        guard let peripheral else { return self }
        return Self(source: source + Self.regionBreak + peripheral.source,
                    translation: translation + Self.regionBreak + peripheral.translation, pairs: pairs)
    }
}

/// 复用单个置顶窗口展示最新译文，避免每次翻译都创建一个新窗口。
final class TranslationResultPanelController: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var manuallyResized = false

    func windowDidEndLiveResize(_ notification: Notification) { manuallyResized = true }

    func show(_ result: TranslationDisplayResult, store: TranslationStore, pinText: @escaping (String) -> Void) {
        let panel = panel ?? makePanel()
        if !manuallyResized {
            let height = CGFloat(min(520, 244 + (result.translation.count / 21 + result.source.count / 26) * 26))
            panel.setContentSize(NSSize(width: 490, height: height))
        }
        panel.contentView = NSHostingView(rootView: FloatingTranslationView(result: result, store: store, pinText: pinText))
        position(panel)
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() { panel?.orderOut(nil) }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 490, height: 350),
            styleMask: [.titled, .closable, .resizable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.title = "Capin"
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // 在所有桌面空间及全屏应用上都允许显示结果。
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.minSize = NSSize(width: 380, height: 270)
        panel.delegate = self
        return panel
    }

    private func position(_ panel: NSPanel) {
        // 优先显示在鼠标所在屏幕，方便多显示器场景下直接查看。
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main
        guard let visibleFrame = screen?.visibleFrame else {
            panel.center()
            return
        }
        let origin = NSPoint(
            x: visibleFrame.midX - panel.frame.width / 2,
            y: visibleFrame.maxY - panel.frame.height - 24
        )
        panel.setFrameOrigin(origin)
    }
}

struct FloatingTranslationView: View {
    let result: TranslationDisplayResult
    @ObservedObject var store: TranslationStore
    let pinText: (String) -> Void
    @State private var learningExpanded = false
    @State private var showSource = true
    @AppStorage("readerSize") private var fontSize = 18.0

    private var canLearn: Bool {
        !store.isTranslating && store.hasCurrentTranslation && store.canLearnCurrentText &&
        result.source == store.source && result.translation == store.translation
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ReaderHeading(symbol: "character.bubble", title: "译文", accent: true)
                Spacer()
                Button { pinText(result.translation) } label: { Image(systemName: "pin") }.readingIcon("钉住译文")
                CopyTextButton(text: result.translation, iconOnly: true)
            }.padding(.horizontal, 23).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    Text(result.translation).font(.system(size: fontSize+2, weight: .medium))
                        .lineSpacing(6).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if learningExpanded && canLearn {
                        LearningDetails(store: store).padding(16).readingPaper()
                    }
                    if showSource {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("原文").font(.caption.bold())
                            Text(result.source).lineSpacing(4).font(.system(size: fontSize-2))
                                .textSelection(.enabled)
                        }.foregroundStyle(Reader.muted)
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) { Capsule().fill(Reader.accent.opacity(0.32)).frame(width: 3) }
                    }
                }.padding(.horizontal, 24).padding(.bottom, 18)
            }
            HStack {
                Button {
                    showSource.toggle()
                } label: {
                    Label(showSource ? "收起原文" : "查看原文", systemImage: showSource ? "chevron.up" : "chevron.down")
                }.buttonStyle(.plain).foregroundStyle(Reader.muted)
                Spacer()
                if canLearn {
                    Button {
                        learningExpanded.toggle()
                        if learningExpanded && store.learningNote == nil { store.loadLearningNote() }
                    } label: {
                        Label(learningExpanded ? "收起笔记" : "深入理解", systemImage: "sparkles")
                    }.capinButton().controlSize(.large)
                }
            }.frame(height: 36).padding(.horizontal, 22).padding(.vertical, 10)
                .background(.regularMaterial)
        }
        .frame(minWidth: 360, idealWidth: 490, minHeight: 230, idealHeight: 350)
        .foregroundStyle(Reader.ink).tint(Reader.accent)
        .background(LinearGradient(colors: [Reader.accent.opacity(0.08),Reader.result],
                                   startPoint: .topLeading, endPoint: .center).background(Reader.result))
        .onChange(of: canLearn) { _, available in if !available { learningExpanded = false } }
    }
}

struct ReaderHeading: View {
    let symbol: String
    let title: String
    var accent = false
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
            Text(title).font(.system(size: 14, weight: .semibold))
        }.foregroundStyle(accent ? Reader.accent : Reader.muted)
    }
}

struct LearningDetails: View {
    @ObservedObject var store: TranslationStore
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if store.isLoadingLearningNote {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("正在整理笔记…").foregroundStyle(Reader.muted)
                }
            } else if let note = store.learningNote {
                section("句意", "text.quote", note.summary)
                section("表达", "text.book.closed", note.keyPoints)
                section("词汇", "bookmark", note.words)
            } else {
                Text(store.learningError ?? store.status).foregroundStyle(Reader.muted)
                Button("重试") { store.loadLearningNote() }.capinButton()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func section(_ title: String, _ icon: String, _ value: String) -> some View {
        if !value.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Label(title, systemImage: icon).font(.callout.bold()).foregroundStyle(Reader.accent)
                Text(value).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
            }
        }
    }
}
