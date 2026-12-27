import SwiftUI

/// Search does not touch the pasteboard or the translation provider.
struct PinSearch: View {
    @ObservedObject var board: PinBoard
    let close: () -> Void
    @State private var query = ""
    @State private var favorites = false
    @State private var scanning = false
    @State private var found: [UUID: String] = [:]
    @FocusState private var focused: Bool

    var body: some View {
        let phrase = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let pins = board.pins.reversed().filter { pin in
            (!favorites || pin.favorite) && (phrase.isEmpty || pin.name.localizedCaseInsensitiveContains(phrase)
             || (pin.content.text ?? found[pin.id] ?? "").localizedCaseInsensitiveContains(phrase))
        }
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass")
                TextField("搜索贴图名称或图中文字", text: $query).textFieldStyle(.plain).focused($focused)
                    .onSubmit { if let pin = pins.first { select(pin) } }
                if scanning { ProgressView().controlSize(.small) }
                Toggle("仅收藏", isOn: $favorites).toggleStyle(.button)
            }.padding(14)
            Divider()
            if pins.isEmpty {
                ContentUnavailableView(scanning ? "正在本地识别…" : "没有匹配的贴图", systemImage: "photo.on.rectangle")
            } else {
                List(pins, id: \.id) { pin in
                    Button { select(pin) } label: {
                        HStack(spacing: 14) {
                            if let image = pin.content.image {
                                Image(decorative: image, scale: 2).resizable().scaledToFit().frame(width: 74, height: 52)
                            } else {
                                Image(systemName: "text.alignleft").frame(width: 74, height: 52)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Text(pin.name.isEmpty ? (pin.content.image == nil ? "文字贴图" : "图片贴图") : pin.name)
                                    .font(.headline).lineLimit(1)
                                Text(pin.content.text ?? found[pin.id] ?? (pin.isVisible ? (pin.panel.shelf == nil ? "正在显示" : "已贴边") : "已隐藏"))
                                    .lineLimit(2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if pin.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                            Image(systemName: "arrow.up.forward")
                        }.padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Divider()
            Text("输入关键词时仅在本机取字 · 回车定位第一张").font(.caption).foregroundStyle(.secondary).padding(10)
        }.background(Reader.canvas)
            .onAppear { focused = true }
            .task(id: SearchRun(query: phrase, changes: board.searchRevision)) {
                found = [:]
                scanning = !phrase.isEmpty
                guard scanning else { return }
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                for pin in board.pins.reversed() {
                    guard !Task.isCancelled else { return }
                    if let text = await board.searchText(for: pin), !Task.isCancelled { found[pin.id] = text }
                }
                if !Task.isCancelled { scanning = false }
            }
    }

    private struct SearchRun: Equatable {
        let query: String
        let changes: Int
    }

    private func select(_ pin: ScreenPin) {
        close()
        board.locatePin(pin.id)
    }
}
