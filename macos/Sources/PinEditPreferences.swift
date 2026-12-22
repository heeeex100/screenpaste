import SwiftUI

struct PinStyle: Equatable {
    var color = 0
    var width: CGFloat = 4
    var fontSize: CGFloat = 27
}

struct PinToolbarOptions: Equatable {
    enum Visibility: String, CaseIterable {
        case hover, always, hidden
        var title: String {
            switch self {
            case .hover: "悬停显示"
            case .always: "始终显示"
            case .hidden: "隐藏"
            }
        }
    }
    var visibility: Visibility = .hover
    var autoExpand = true
}

@MainActor
final class PinEditPreferences: ObservableObject {
    static let shared = PinEditPreferences(defaults: .standard)
    private let defaults: UserDefaults
    @Published var style: PinStyle {
        didSet {
            defaults.set(style.color, forKey: "pinEdit.color")
            defaults.set(Int(style.width), forKey: "pinEdit.width")
            defaults.set(Int(style.fontSize), forKey: "pinEdit.fontSize")
        }
    }
    @Published var toolbar: PinToolbarOptions {
        didSet {
            defaults.set(toolbar.visibility.rawValue, forKey: "pinEdit.visibility")
            defaults.set(toolbar.autoExpand, forKey: "pinEdit.autoExpand")
        }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        var style = PinStyle()
        let color = defaults.integer(forKey: "pinEdit.color")
        let width = defaults.integer(forKey: "pinEdit.width")
        let size = defaults.integer(forKey: "pinEdit.fontSize")
        if PinEditor.colors.indices.contains(color) { style.color = color }
        if PinEditor.widths.contains(width) { style.width = CGFloat(width) }
        if PinEditor.fontSizes.contains(size) { style.fontSize = CGFloat(size) }
        self.style = style
        toolbar = PinToolbarOptions(
            visibility: .init(rawValue: defaults.string(forKey: "pinEdit.visibility") ?? "") ?? .hover,
            autoExpand: defaults.object(forKey: "pinEdit.autoExpand") as? Bool ?? true)
    }

    func reset() {
        style = PinStyle()
        toolbar = PinToolbarOptions()
    }
}
