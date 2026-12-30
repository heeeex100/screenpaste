import Foundation

enum HotKeyAction: UInt32, CaseIterable {
    case capture = 1, clipboard = 2, screenshot = 4, overview = 5
    var title: String {
        switch self {
        case .screenshot: return "截图"
        case .capture: return "框选翻译"
        case .overview: return "贴图总览"
        case .clipboard: return "翻译剪贴板"
        }
    }
    var id: UInt32 { rawValue }
}

struct HotKeyShortcut: Equatable {
    let keyCode: UInt32
    let modifiers: UInt32
}

/// 每项快捷键独立注册。新配置经过注册验证后，调用方才可持久化。
@MainActor
final class HotKeyRegistry<Handle> {
    private(set) var shortcuts: [HotKeyAction: HotKeyShortcut]
    private var handles: [HotKeyAction: Handle] = [:]
    private(set) var enabled = false
    private let register: (HotKeyAction, HotKeyShortcut) -> Handle?
    private let unregister: (Handle) -> Void

    init(shortcuts: [HotKeyAction: HotKeyShortcut],
         register: @escaping (HotKeyAction, HotKeyShortcut) -> Handle?,
         unregister: @escaping (Handle) -> Void) {
        self.shortcuts = shortcuts
        self.register = register
        self.unregister = unregister
    }

    private var captureAvailable = true

    func setCaptureAvailable(_ available: Bool) {
        captureAvailable = available
        if !available, let handle = handles.removeValue(forKey: .capture) { unregister(handle) }
    }

    func setEnabled(_ enabled: Bool) -> [String] {
        self.enabled = enabled
        if !enabled {
            handles.values.forEach(unregister)
            handles.removeAll()
            return []
        }
        var errors: [String] = []
        for action in HotKeyAction.allCases where handles[action] == nil {
            if action == .capture && !captureAvailable { continue }
            guard let shortcut = shortcuts[action] else { continue }
            // 升级新增的快捷键让位于已有配置，包括暂时停用的图片翻译键。
            if action == .overview || action == .screenshot, shortcuts.contains(where: { $0.key.id < action.id && $0.value == shortcut }) {
                errors.append("\(action.title)快捷键与已有快捷键重复，请在设置中更换\(action.title)快捷键。")
                continue
            }
            if let handle = register(action, shortcut) { handles[action] = handle }
            else { errors.append("\(action.title)快捷键注册失败，可能已被其他应用占用。") }
        }
        return errors
    }

    func update(_ action: HotKeyAction, to shortcut: HotKeyShortcut) -> String? {
        guard !shortcuts.contains(where: { $0.key != action && $0.value == shortcut }) else {
            return "两个快捷键不能设置为同一组合键，已保留原配置。"
        }
        let previous = shortcuts[action]
        if previous == shortcut && enabled && handles[action] != nil { return nil }
        let previousHandle = handles.removeValue(forKey: action)
        if let previousHandle { unregister(previousHandle) }
        guard let newHandle = register(action, shortcut) else {
            if enabled, previousHandle != nil, let previous {
                if let restored = register(action, previous) { handles[action] = restored }
                else { return "\(action.title)快捷键注册失败，旧快捷键恢复失败；已保留原配置，请重试。" }
            }
            return "\(action.title)快捷键注册失败，可能已被其他应用占用；已保留原配置。"
        }
        shortcuts[action] = shortcut
        if enabled { handles[action] = newHandle }
        else { unregister(newHandle) }
        return nil
    }
}
