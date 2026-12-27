import SwiftUI

/// History is scoped to this process. Never persist screenshots or retain account credentials.
@MainActor
final class TranslationHistory: ObservableObject {
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date()
        let result: TranslationDisplayResult
        let provider: APIProvider
        let model: String
        let language: String
        let image: CGImage?
        let style: TranslationStyle?
        let scene: Bool
        var bytes: Int {
            let extra = result.peripheral.map { $0.source.utf8.count + $0.translation.utf8.count } ?? 0
            return (image.map { $0.bytesPerRow * $0.height } ?? 0) + result.source.utf8.count + result.translation.utf8.count + extra
        }
        func matches(_ query: String) -> Bool {
            query.isEmpty || [result.source, result.translation, model, language].contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    @Published private(set) var entries: [Entry] = []
    func clear() { entries.removeAll() }
    func remove(_ id: UUID) { entries.removeAll { $0.id == id } }

    func remember(_ result: TranslationDisplayResult, profile: TranslationStore.Profile, language: String,
                  image: CGImage? = nil, style: TranslationStyle? = nil, scene: Bool = false) {
        let entry = Entry(result: result, provider: profile.provider, model: profile.model,
                          language: language, image: image, style: style, scene: scene)
        let limit = 64 * 1024 * 1024
        guard entry.bytes <= limit else { return }
        var next = entries.filter {
            !($0.model == entry.model && $0.provider == entry.provider && $0.language == language &&
              $0.style == style && $0.scene == scene && $0.image === image && $0.result.source == result.source)
        }
        next.insert(entry, at: 0)
        while next.count > 20 || next.reduce(0, { $0 + $1.bytes }) > limit { next.removeLast() }
        entries = next
    }

    func cached(_ image: CGImage, store: TranslationStore) -> Entry? {
        entries.first {
            $0.image === image && $0.style == store.style && $0.scene == store.plugins.enabled(.scene) &&
            $0.model == store.model && $0.provider == store.provider && $0.language == store.targetLanguage
        }
    }
}

struct HistoryView: View {
    @ObservedObject var history: TranslationHistory
    @State private var query = ""
    @State private var selected: UUID?
    @State private var confirmClear = false
    let open: (TranslationHistory.Entry) -> Void

    var body: some View {
        let items = history.entries.filter { $0.matches(query) }
        let current = items.first { $0.id == selected } ?? items.first
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("搜索原文、译文或模型", text: $query).textFieldStyle(.plain)
                Button("清空记录") { confirmClear = true }.disabled(history.entries.isEmpty)
            }.padding(14)
            Divider()
            HStack(spacing: 0) {
                List(items, selection: Binding(get: { current?.id }, set: { selected = $0 })) { entry in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.result.translation).lineLimit(2)
                        HStack {
                            Image(systemName: entry.image == nil ? "text.alignleft" : "photo")
                            Text(entry.language)
                            Spacer()
                            Text(entry.date, style: .time)
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 5).tag(entry.id)
                }.listStyle(.sidebar).frame(width: 244)
                Divider()
                if let entry = current {
                    VStack(spacing: 0) {
                        HStack {
                            Text(entry.model).lineLimit(1).foregroundStyle(Reader.muted)
                            Spacer()
                            CopyTextButton(text: entry.result.translation)
                            Button { history.remove(entry.id) } label: { Image(systemName: "trash") }.help("删除这条记录")
                        }.paneHeader()
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Text(entry.result.translation).font(.system(size: 17))
                                Divider()
                                Text(entry.result.source).foregroundStyle(Reader.muted)
                            }.lineSpacing(5).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(20)
                        }.id(entry.id)
                        if entry.image != nil {
                            Button("查看原图与译文") { open(entry) }.padding(12)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Reader.paper)
                } else {
                    ContentUnavailableView(query.isEmpty ? "暂无翻译记录" : "未找到匹配的翻译", systemImage: "clock")
                }
            }
            Divider()
            Text("仅保留本次运行的最近 20 条记录，退出后清空。").font(.caption).foregroundStyle(Reader.muted).padding(9)
        }.background(Reader.canvas)
            .confirmationDialog("清空本次运行的全部翻译记录？", isPresented: $confirmClear) {
                Button("清空记录", role: .destructive) { history.clear() }
            }
    }
}
