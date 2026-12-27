import SwiftUI

struct PinServices {
    let recognize: (CGImage) async throws -> String
    let translate: (String) async throws -> String
}

@MainActor
final class PinInspector: ObservableObject {
    @Published var source: String {
        didSet {
            if oldValue != source {
                cancel()
                translation = ""
                message = ""
            }
        }
    }
    @Published private(set) var translation = ""
    @Published private(set) var message = ""
    @Published private(set) var busy = false
    private var task: Task<Void, Never>?
    private weak var pin: ScreenPin?
    let isImage: Bool

    init(pin: ScreenPin) {
        self.pin = pin
        isImage = pin.content.image != nil
        source = pin.content.text ?? ""
    }

    func cancel() {
        guard let task else { return }
        task.cancel()
        pin?.job.cancel()
        self.task = nil
        busy = false
        message = "已取消"
    }

    @discardableResult
    func run(_ services: PinServices) -> Task<Void, Never>? {
        guard let pin, !pin.lifetime.isCancellationRequested else { return nil }
        let image = pin.content.image
        let recognize = image != nil
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recognize || !text.isEmpty else { return nil }
        cancel()
        pin.job.dispose()
        let job = pin.nextAttempt()
        busy = true
        message = recognize ? "正在本地识别…" : "正在翻译…"
        let work = Task { [weak self, weak pin] in
            let result: Result<String, Error>
            do {
                try Task.checkCancellation()
                let value: String
                if let image { value = try await services.recognize(image) }
                else { value = try await services.translate(text) }
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TranslationError.message(recognize ? "未识别到文字。" : "未收到译文。")
                }
                result = .success(value)
            } catch { result = .failure(error) }
            guard let self, let pin, !Task.isCancelled, pin.job.accepts(job.attemptID) else { return }
            self.task = nil
            self.busy = false
            switch result {
            case .success(let value):
                if recognize { self.source = value } else { self.translation = value }
                self.message = recognize ? "已在本机识别，可编辑原文" : "翻译完成"
            case .failure(let error): self.message = error.localizedDescription
            }
        }
        task = work
        return work
    }
}

struct PinInspectorView: View {
    @ObservedObject var model: PinInspector
    let services: () -> PinServices
    let pinText: (String) -> Void

    @AppStorage("readerSize") private var fontSize = 18.0

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 9) {
                HStack {
                    ReaderHeading(symbol: "text.viewfinder", title: model.isImage ? "本地取字" : "原文")
                    Spacer()
                    if !model.source.isEmpty {
                        CopyTextButton(text: model.source, label: "复制原文", iconOnly: true, imageText: model.isImage)
                    }
                }.frame(height: 30)
                TextEditor(text: $model.source)
                    .accessibilityLabel("贴图原文")
                    .font(.system(size: fontSize-1)).lineSpacing(4)
                    .scrollContentBackground(.hidden).padding(.horizontal, -5)
                    .onKeyPress(.return, phases: .down) { press in
                        guard !model.isImage, press.modifiers.contains(.command) else { return .ignored }
                        if !model.busy { model.run(services()) }
                        return .handled
                    }
            }.padding(.horizontal, 17).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity).readingPaper()
            HStack {
                Text(model.message).font(.callout).foregroundStyle(Reader.muted)
                    .lineLimit(2).help(model.message)
                Spacer()
                if model.busy {
                    ProgressView().controlSize(.small)
                    Button("取消") { model.cancel() }.capinButton()
                } else if model.isImage {
                    Button("重新识别") { model.run(services()) }.capinButton()
                } else {
                    Button("翻译  ⌘ ↩") { model.run(services()) }
                        .buttonStyle(ReaderPrimary())
                        .disabled(model.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }.padding(.horizontal, 3)
            if !model.isImage {
                VStack(spacing: 9) {
                    HStack(spacing: 6) {
                        ReaderHeading(symbol: "character.bubble", title: "译文", accent: true)
                        Spacer()
                        if !model.translation.isEmpty {
                            Button { pinText(model.translation) } label: { Image(systemName: "pin") }.readingIcon("钉住译文")
                            CopyTextButton(text: model.translation, iconOnly: true)
                        }
                    }.frame(height: 30)
                    ScrollView {
                        Text(model.translation.isEmpty ? "译文将在这里显示" : model.translation)
                            .foregroundStyle(model.translation.isEmpty ? Reader.muted : Reader.ink)
                            .font(.system(size: fontSize,weight: .medium)).lineSpacing(5)
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.padding(.horizontal, 17).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).readingPaper(Reader.result)
            }
        }
        .padding(15).foregroundStyle(Reader.ink).background(Reader.canvas).tint(Reader.accent)
    }
}
