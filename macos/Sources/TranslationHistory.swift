import SwiftUI

/// By default all history is scoped to this process. Only explicitly eligible text may be restored.
@MainActor
final class TranslationHistory: ObservableObject {
    struct Entry: Identifiable {
        var id = UUID()
        var date = Date()
        var saved = false
        var imageText = false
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
    private let archive: TextHistoryArchive?
    @Published private(set) var savingSession: UUID?
    @Published private(set) var storageError: String?
    @Published private(set) var unreadable = false
    var saving: Bool { savingSession != nil }

    init(archive: TextHistoryArchive? = nil) {
        self.archive = archive
        do {
            guard let records = try archive?.read() else { return }
            entries = try records.prefix(20).map { item in
                guard let provider = APIProvider(rawValue: item.provider) else { throw CocoaError(.fileReadCorruptFile) }
                return Entry(id: item.id, date: item.date, saved: true,
                             result: TranslationDisplayResult(source: item.source, translation: item.translation),
                             provider: provider, model: item.model, language: item.language,
                             image: nil, style: nil, scene: false)
            }
            savingSession = UUID()
        } catch {
            unreadable = true
            storageError = "无法读取本地历史，已暂停保存。原文件未覆盖。"
        }
    }

    func setSaving(_ enabled: Bool) {
        guard let archive else { return }
        do {
            if enabled {
                guard !saving, !unreadable else { return }
                try archive.write([], creating: true)
                savingSession = UUID()
            } else {
                try archive.delete()
                savingSession = nil
                unreadable = false
                entries = entries.map { var item = $0; item.saved = false; return item }
            }
            storageError = nil
        } catch {
            storageError = enabled ? "无法开启保存，请检查钥匙串与文件权限。" : "本地历史未删除，请检查权限后重试。"
        }
    }

    private func replace(_ next: [Entry]) {
        if saving, let archive {
            let saved = next.filter(\.saved)
            if saved.map(\.id) != entries.filter(\.saved).map(\.id) {
                do {
                    try archive.write(saved.map {
                        .init(id: $0.id, date: $0.date, source: $0.result.source, translation: $0.result.translation,
                              provider: $0.provider.rawValue, model: $0.model, language: $0.language)
                    })
                    storageError = nil
                } catch {
                    storageError = "本地历史更新失败，原文件未修改。"
                    return
                }
            }
        }
        entries = next
    }

    func clear() {
        replace([])
        if saving { savingSession = UUID() }
    }
    func clearSession() { entries.removeAll { !$0.saved } }
    func remove(_ id: UUID) { replace(entries.filter { $0.id != id }) }

    func remember(_ result: TranslationDisplayResult, profile: TranslationStore.Profile, language: String,
                  image: CGImage? = nil, style: TranslationStyle? = nil, scene: Bool = false,
                  textSession: UUID? = nil, imageText: Bool = false) {
        let save = textSession != nil && textSession == savingSession && !imageText
            && image == nil && style == nil && result.peripheral == nil
        let entry = Entry(saved: save, imageText: imageText, result: result, provider: profile.provider, model: profile.model,
                          language: language, image: image, style: style, scene: scene)
        let limit = 64 * 1024 * 1024
        guard entry.bytes <= limit else { return }
        var next = entries.filter {
            !($0.saved == save && $0.model == entry.model && $0.provider == entry.provider && $0.language == language &&
              $0.style == style && $0.scene == scene && $0.image === image && $0.result.source == result.source)
        }
        next.insert(entry, at: 0)
        while next.count > 20 || next.reduce(0, { $0 + $1.bytes }) > limit { next.removeLast() }
        replace(next)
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
    @State private var confirmDisable = false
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
                            if entry.saved {
                                Image(systemName: "lock.fill").help("已加密保存在本机")
                            }
                            if Calendar.current.isDateInToday(entry.date) { Text(entry.date, style: .time) }
                            else { Text(entry.date, format: .dateTime.month().day()) }
                        }.font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 5).tag(entry.id)
                }.listStyle(.sidebar).frame(width: 244)
                Divider()
                if let entry = current {
                    VStack(spacing: 0) {
                        HStack {
                            Text(entry.model).lineLimit(1).foregroundStyle(Reader.muted)
                            Spacer()
                            CopyTextButton(text: entry.result.translation, imageText: entry.imageText)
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
            HStack(spacing: 12) {
                if history.unreadable {
                    Button("移除无法读取的存档…") { confirmDisable = true }
                } else {
                    Toggle("保留新文字翻译", isOn: Binding(get: { history.saving }, set: { enabled in
                        if enabled { history.setSaving(true) } else { confirmDisable = true }
                    })).toggleStyle(.switch).controlSize(.small)
                }
                Spacer(minLength: 0)
                if let error = history.storageError {
                    Text(error).foregroundStyle(.red)
                } else {
                    Text(history.saving ? "仅新文字翻译加密保存在本机。图片和识别内容退出即清空。"
                         : "最近 20 条，退出即清空。开启后只在本机保存新的文字翻译。")
                        .foregroundStyle(Reader.muted)
                }
            }.font(.callout).padding(.horizontal, 14).padding(.vertical, 10)
                .confirmationDialog("关闭保存并删除本机的文字历史？", isPresented: $confirmDisable,
                                    titleVisibility: .visible) {
                    Button("关闭并删除存档", role: .destructive) { history.setSaving(false) }
                    Button("取消", role: .cancel) {}
                } message: {
                    Text("本次运行的记录仍可查看，退出后清空。")
                }
        }.background(Reader.canvas)
            .confirmationDialog(history.saving ? "清空全部记录，包括本机保存的文字历史？" : "清空本次运行的全部翻译记录？",
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空记录", role: .destructive) { history.clear() }
            }
    }
}
