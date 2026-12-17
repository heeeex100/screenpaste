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

    init(pin: ScreenPin) {
        self.pin = pin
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
    func run(_ services: PinServices, recognize: Bool) -> Task<Void, Never>? {
        guard let pin, !pin.lifetime.isCancellationRequested else { return nil }
        let image = pin.content.image
        let text = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recognize ? image != nil : !text.isEmpty else { return nil }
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
                if recognize, let image { value = try await services.recognize(image) }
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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("原文").font(.headline)
                Spacer()
                if !model.source.isEmpty { CopyTextButton(text: model.source, label: "复制原文") }
            }
            TextEditor(text: $model.source).font(.body).padding(6)
                .scrollContentBackground(.hidden).background(AppTheme.input).frame(minHeight: 72)
            HStack {
                Text(model.message).font(.caption).foregroundStyle(AppTheme.secondary).lineLimit(3)
                Spacer()
                if model.busy {
                    Button("取消") { model.cancel() }
                } else {
                    Button("翻译原文") { model.run(services(), recognize: false) }
                        .buttonStyle(CapinButtonStyle(prominent: true))
                        .disabled(model.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Divider()
            HStack {
                Text("译文").font(.headline)
                Spacer()
                if !model.translation.isEmpty {
                    Button("钉住译文") { pinText(model.translation) }
                    CopyTextButton(text: model.translation)
                }
            }
            ScrollView {
                Text(model.translation).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(minHeight: 68)
        }
        .padding(16).background(AppTheme.background)
    }
}
