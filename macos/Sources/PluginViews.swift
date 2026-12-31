import SwiftUI
import UniformTypeIdentifiers

struct PluginSettings: View {
    @EnvironmentObject var store: TranslationStore
    let configure: () -> Void
    @State private var removing: CapinPlugin?
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let catalog = store.plugins
            let count = CapinPlugin.allCases.filter { catalog.enabled($0) }.count
            Text("已安装 \(catalog.installed.count)   ·   已启用 \(count)")
                .font(.callout).foregroundStyle(AppTheme.secondary)
            if !problem.isEmpty { Text(problem).foregroundStyle(.red) }
            VStack(spacing: 14) {
                ForEach(CapinPlugin.allCases) { plugin in
                    if plugin != .image { Divider() }
                    row(plugin)
                }
            }.padding(16).capinCard()
            if catalog.enabled(.image) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("翻译风格").font(.headline)
                        Spacer()
                        Button("配置模型服务", action: configure).buttonStyle(.bordered)
                    }
                    Picker("翻译风格", selection: $store.style) {
                        ForEach(TranslationStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden()
                    Text("本地示例 · 不调用模型").font(.caption).foregroundStyle(AppTheme.secondary)
                    Text("You're all set. Hit Apply to save your changes.")
                    Text(store.style.example).foregroundStyle(AppTheme.accent)
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).capinCard()
            }
        }
        .onAppear { store.refreshPlugins() }
        .alert("卸载插件？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { plugin in
            Button("卸载", role: .destructive) { change(plugin, .uninstall) }
            Button("取消", role: .cancel) {}
        } message: { plugin in
            Text("将移除「\(plugin.title)」，保留设置和密钥。" + (plugin == .image ? "场景识别和深入理解将暂停。" : ""))
        }
    }

    private func row(_ plugin: CapinPlugin) -> some View {
        let catalog = store.plugins
        let installed = catalog.installed.contains(plugin)
        let missing = plugin != .image && !catalog.installed.contains(.image)
        let paused = plugin != .image && !catalog.enabled(.image)
        let damaged = catalog.damaged.contains(plugin)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(plugin.title).font(.headline)
                Text(missing ? "需先安装图片翻译。" : damaged ? "文件损坏或不匹配，请修复。" :
                     paused ? "需先开启图片翻译，已保留你的选择。" : plugin.detail)
                    .font(.callout).foregroundStyle(AppTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if installed {
                Toggle("启用" + plugin.title, isOn: Binding(
                    get: { store.plugins.selected(plugin) }, set: { change(plugin, .enable($0)) }))
                    .labelsHidden().toggleStyle(.switch).disabled(paused)
                Button("卸载") { removing = plugin }.buttonStyle(.bordered)
            } else {
                Button(damaged ? "修复" : "安装") { change(plugin, .install()) }
                    .capinButton(prominent: true).disabled(missing)
                Button { choose(plugin) } label: { Image(systemName: "folder") }
                    .help("选择同版本 Mac 插件包").disabled(missing)
            }
        }
    }

    private func choose(_ plugin: CapinPlugin) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "capinplugin") ?? .data]
        if panel.runModal() == .OK, let url = panel.url { change(plugin, .install(url)) }
    }

    private func change(_ plugin: CapinPlugin, _ change: PluginCatalog.Change) {
        do { try store.changePlugin(plugin, change); problem = "" }
        catch { problem = error.localizedDescription }
    }
}

struct ImageUploadPreview: View {
    @EnvironmentObject var store: TranslationStore
    let pending: TranslationStore.Preview
    let configure: () -> Void
    var cancel: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text("原图").font(.headline)
                    Spacer()
                    Text("\(pending.image.width) × \(pending.image.height)").monospacedDigit()
                        .font(.caption).foregroundStyle(Reader.muted)
                }.padding(.leading, 70).paneHeader()
                PicturePane(image: pending.image)
            }
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                Text("图片翻译").font(.headline).paneHeader()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Picker("翻译为", selection: $store.targetLanguage) {
                            ForEach(Reader.languages, id: \.self) { Text($0).tag($0) }
                        }
                        Picker("翻译风格", selection: $store.style) {
                            ForEach(TranslationStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.segmented).labelsHidden()
                        Divider()
                        HStack {
                            Label("发送至", systemImage: "hand.raised").font(.headline)
                            Spacer()
                            if store.imageServiceProblem == nil {
                                Button("模型服务…", action: configure).buttonStyle(.borderless)
                            }
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(store.imageService.model).font(.headline).textSelection(.enabled)
                            Text(store.imageService.baseURL).textSelection(.enabled)
                                .font(.callout).foregroundStyle(Reader.muted)
                        }
                        if let problem = store.imageServiceProblem ?? store.previewError {
                            Text(problem).foregroundStyle(.red)
                        } else {
                            Text(store.uploading ? "正在翻译图片…" : "确认后会发送整张图片，请检查敏感信息。")
                                .foregroundStyle(Reader.muted)
                        }
                    }.padding(18).disabled(store.uploading)
                }
                HStack(spacing: 12) {
                    if store.uploading { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("取消") {
                        if let cancel { cancel() } else { store.dismissPreview() }
                    }.keyboardShortcut(.cancelAction).buttonStyle(.bordered)
                    if !store.uploading {
                        if store.imageServiceProblem != nil {
                            Button("配置模型服务", action: configure).buttonStyle(.borderedProminent)
                        } else {
                            Button("确认发送并翻译") { store.confirmImage(pending.id) }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                }.paneFooter()
            }.frame(width: 330).background(Reader.paper)
        }.foregroundStyle(Reader.ink).tint(Reader.accent).background(Reader.canvas)
    }
}
