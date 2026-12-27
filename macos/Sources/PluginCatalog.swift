import Foundation

enum CapinPlugin: String, CaseIterable, Identifiable {
    case image = "image-translation", scene, notes = "learning-notes"
    var id: String { rawValue }
    var file: String { rawValue + ".capinplugin" }
    var title: String {
        switch self {
        case .image: "图片翻译"
        case .scene: "智能场景识别"
        case .notes: "深入理解"
        }
    }
    var detail: String {
        switch self {
        case .image: "将图片发送至所选模型，一次获取原文和译文。"
        case .scene: "区分论文、代码、聊天和软件界面，不增加请求。"
        case .notes: "按需整理句意、表达和重点词汇。"
        }
    }
}

enum TranslationStyle: String, CaseIterable {
    case natural = "自然流畅", faithful = "忠实原文", software = "软件界面"
    var instruction: String {
        switch self {
        case .natural: "Use natural, idiomatic phrasing without changing meaning."
        case .faithful: "Stay close to the original wording and sentence structure."
        case .software: "Keep UI labels verbatim followed by their translation in parentheses."
        }
    }
    var example: String {
        switch self {
        case .natural: "一切就绪。点击“应用”即可保存更改。"
        case .faithful: "你已准备就绪。按下“应用”以保存所做的更改。"
        case .software: "设置完成。点击 Apply（应用）保存更改。"
        }
    }
}

// 包只包含指令文本。仅接受与当前应用资源逐字节一致的版本。
struct PluginCatalog {
    enum Change { case install(URL? = nil), uninstall, enable(Bool) }
    let directory: URL
    private let packages: URL
    private(set) var installed = Set<CapinPlugin>()
    private(set) var damaged = Set<CapinPlugin>()
    private var requested = Set<CapinPlugin>()

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Capin/Plugins")) {
        self.directory = directory
        if Bundle.main.bundleURL.pathExtension == "app" {
            packages = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/Packages")
        } else {
            packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Packaging/Packages")
        }
        refresh()
    }

    private func flag(_ plugin: CapinPlugin) -> URL {
        directory.appendingPathComponent("toggle-" + plugin.rawValue)
    }

    private func validated(_ plugin: CapinPlugin, from file: URL) throws -> Data {
        let expected = try Data(contentsOf: packages.appendingPathComponent(plugin.file))
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, info.fileSize == expected.count,
              !expected.isEmpty, try Data(contentsOf: file) == expected else {
            throw TranslationError.message("插件包损坏或与当前 Mac 版本不匹配。")
        }
        return expected
    }

    mutating func refresh() {
        installed = []
        requested = []
        damaged = []
        for plugin in CapinPlugin.allCases {
            let file = directory.appendingPathComponent(plugin.file)
            if FileManager.default.fileExists(atPath: file.path) {
                if (try? validated(plugin, from: file)) != nil { installed.insert(plugin) }
                else { damaged.insert(plugin) }
            }
            let overridden = FileManager.default.fileExists(atPath: flag(plugin).path)
            if overridden ? plugin == .scene : plugin != .scene {
                requested.insert(plugin)
            }
        }
    }

    func selected(_ plugin: CapinPlugin) -> Bool { requested.contains(plugin) }
    func enabled(_ plugin: CapinPlugin) -> Bool {
        installed.contains(plugin) && selected(plugin) && (plugin == .image || enabled(.image))
    }

    mutating func change(_ plugin: CapinPlugin, _ change: Change) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(plugin.file)
        defer { refresh() }
        switch change {
        case .install(let url):
            guard plugin == .image || installed.contains(.image) else {
                throw TranslationError.message("请先安装图片翻译。")
            }
            let data = try validated(plugin, from: url ?? packages.appendingPathComponent(plugin.file))
            try data.write(to: file, options: .atomic)
        case .uninstall:
            if fm.fileExists(atPath: file.path) {
                let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true || info.isSymbolicLink == true else {
                    throw TranslationError.message("插件路径不是文件，已保留原目录。")
                }
                try fm.removeItem(at: file)
            }
        case .enable(let value):
            let defaultValue = plugin != .scene
            if value != defaultValue { try Data().write(to: flag(plugin), options: .atomic) }
            else if fm.fileExists(atPath: flag(plugin).path) {
                let marker = flag(plugin)
                guard try marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                    throw TranslationError.message("无法保存开关，设置路径不是文件。")
                }
                try fm.removeItem(at: marker)
            }
        }
    }

    func instruction(_ plugin: CapinPlugin) throws -> String {
        guard enabled(plugin) else { throw TranslationError.message("请先启用" + plugin.title) }
        return String(decoding: try validated(plugin, from: directory.appendingPathComponent(plugin.file)), as: UTF8.self)
    }

    func prompt(language: String, style: TranslationStyle) throws -> String {
        var prompt = try instruction(.image).replacingOccurrences(of: "{language}", with: language)
        prompt += """

        In both halves put the main content first. Keep all article text, messages, speakers, titles, lists and tables together in reading order. Separate paragraphs with blank lines, joining visual line wraps. For tables, use a blank line before and after each table, one row per line and a literal TAB between cells. Keep code indentation.
        For multiple clearly corresponding main paragraphs, put a unique ID on a separate line before each (<<<CAPIN_P1>>>, <<<CAPIN_P2>>>, etc.). Reuse each ID exactly once before its translation. Never split tables or code, tag peripheral UI or add IDs if unsure.
        Only if there is a distinct main document or conversation AND unrelated surrounding UI, put a line containing only \(Self.interfaceMarker) immediately after the main content in EACH half, followed by all surrounding navigation, sidebars, controls and unrelated overlays. Keep every label. Never interleave UI with the body. Never add headings. For menus, settings, forms, dialogs, or ambiguous crops without a separate body, keep everything as main content and omit the UI markers.
        """
        prompt += "\n" + style.instruction
        if enabled(.scene) { prompt += "\n" + (try instruction(.scene)) }
        prompt += "\nIf the image contains no readable text, return only \(Self.noTextMarker), without the translation separator."
        return prompt
    }

    private static let noTextMarker = "<<<NO_TEXT>>>"
    static let separator = "<<<TRANSLATION>>>"
    static let interfaceMarker = "<<<CAPIN_UI>>>"

    // A streamed marker can arrive across several packets. Don't flash a
    // partial delimiter or expose the secondary block before final validation.
    static func streamedBody(_ content: String) -> String? {
        guard let divider = content.range(of: separator) else { return nil }
        let translated = content[divider.upperBound...]
        func visible(_ body: Substring) -> String {
            let value = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard value.contains("<<<") else { return value }
            return TranslationParagraphs(value.replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")).text
        }
        var remaining = translated
        while let match = remaining.range(of: interfaceMarker) {
            let start = translated[..<match.lowerBound].lastIndex(where: \.isNewline)
                .map { translated.index(after: $0) } ?? translated.startIndex
            let line = translated[start...].prefix { !$0.isNewline }
            if line.trimmingCharacters(in: .whitespaces) == interfaceMarker {
                return visible(translated[..<start])
            }
            remaining = translated[match.upperBound...]
        }
        let start = translated.lastIndex(where: \.isNewline).map { translated.index(after: $0) } ?? translated.startIndex
        let last = translated[start...].trimmingCharacters(in: .whitespaces)
        let end = interfaceMarker.hasPrefix(last) || TranslationParagraphs.pending(last) ? start : translated.endIndex
        return visible(translated[..<end])
    }

    private static func regions(_ text: String) -> [String] {
        guard text.contains(interfaceMarker) else { return [text] }
        var blocks = [String]()
        var lines = [String]()
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces) == interfaceMarker {
                blocks.append(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                lines.removeAll()
            } else { lines.append(line) }
        }
        blocks.append(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
        return blocks
    }

    enum ImageReply: Error {
        case noText
        case unstructured(String)
    }

    static func parse(_ text: String, allowMissingSource: Bool = false) throws -> TranslationDisplayResult {
        let raw = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = raw.components(separatedBy: separator).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if raw == noTextMarker || raw == separator {
            throw ImageReply.noText
        }
        guard !raw.isEmpty else { throw TranslationError.message("模型没有返回内容，请检查图片或更换模型。") }
        if parts.count == 1 && allowMissingSource {
            let visible = regions(raw).map { TranslationParagraphs($0).text }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            guard !visible.isEmpty else { throw ImageReply.noText }
            throw ImageReply.unstructured(visible)
        }
        guard parts.count == 2 else { throw TranslationError.message("无法区分模型返回的原文和译文，请重试。") }
        let source = regions(parts[0]).map(TranslationParagraphs.init)
        let translated = regions(parts[1]).map(TranslationParagraphs.init)
        let pairedUI = source.count == 2 && translated.count == 2 &&
            (source + translated).allSatisfy { !$0.text.isEmpty }
        if pairedUI || (source.count == 1 && translated.count == 1) {
            guard (allowMissingSource || !source[0].text.isEmpty) && !translated[0].text.isEmpty else {
                throw TranslationError.message("原文或译文为空。")
            }
            return TranslationDisplayResult(source: source[0].text, translation: translated[0].text,
                peripheral: pairedUI ? (source[1].text, translated[1].text) : nil,
                pairs: source[0].pairs(with: translated[0]))
        }
        // Unpaired, empty or repeated dividers never justify hiding text.
        let original = source.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        let output = translated.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard (allowMissingSource || !original.isEmpty) && !output.isEmpty else {
            throw TranslationError.message("原文或译文为空。")
        }
        return TranslationDisplayResult(source: original, translation: output)
    }
}

extension PluginCatalog.ImageReply: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .noText: return "未识别到可翻译的文字，请框选包含清晰文字的区域。"
        case .unstructured: return "模型未提供分开的原文和译文。"
        }
    }
}
