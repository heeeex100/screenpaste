import SwiftUI

enum AppearanceMode: String, CaseIterable {
    case day, system, night

    var name: String {
        switch self {
        case .day: "白天"
        case .system: "跟随系统"
        case .night: "夜晚"
        }
    }

    var icon: String {
        switch self {
        case .day: "sun.max.fill"
        case .system: "circle.lefthalf.filled"
        case .night: "moon.stars.fill"
        }
    }
}

@MainActor
final class AppearanceController: ObservableObject {
    static let key = "capinAppearance"
    private let defaults: UserDefaults
    @Published private(set) var mode: AppearanceMode

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: Self.key).flatMap(AppearanceMode.init) ?? .system
    }

    func select(_ value: AppearanceMode) {
        defaults.set(value.rawValue, forKey: Self.key)
        mode = value
        apply()
    }

    // AppKit 负责向现有窗口、新面板和 SwiftUI 的 colorScheme 传播外观。
    func apply() {
        switch mode {
        case .day: NSApp.appearance = NSAppearance(named: .aqua)
        case .night: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .system: NSApp.appearance = nil
        }
    }
}

struct AppearanceSwitch: View {
    @EnvironmentObject private var appearance: AppearanceController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var slider
    let compact: Bool

    var body: some View {
        if compact {
            Menu {
                Picker("外观", selection: Binding(get: { appearance.mode }, set: appearance.select)) {
                    ForEach(AppearanceMode.allCases, id: \.self) { mode in
                        Label(mode.name, systemImage: mode.icon).tag(mode)
                    }
                }.pickerStyle(.inline)
            } label: { Image(systemName: appearance.mode.icon) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("外观").accessibilityValue(appearance.mode.name)
            .help("切换外观 · " + appearance.mode.name)
        } else {
            HStack(spacing: 1) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    let current = mode == appearance.mode
                    Button { appearance.select(mode) } label: {
                        Image(systemName: mode.icon)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(current ? AppTheme.adaptive(light: 0x07588F, dark: 0xF3F4FF) : Reader.muted)
                            .frame(width: 31, height: 26)
                            .background {
                                if current {
                                    Capsule().fill(AppTheme.adaptive(light: 0xFFFFFF, dark: 0x414E77))
                                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                        .matchedGeometryEffect(id: "selection", in: slider)
                                }
                            }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(mode.name).accessibilityLabel(mode.name)
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            .padding(3)
            .background(Reader.accent.opacity(0.09), in: Capsule())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: appearance.mode)
        }
    }
}

struct AppearanceChoices: View {
    @EnvironmentObject private var appearance: AppearanceController
    var body: some View {
        HStack(spacing: 14) {
            ForEach(AppearanceMode.allCases, id: \.self) { mode in
                let current = mode == appearance.mode
                Button { appearance.select(mode) } label: {
                    VStack(spacing: 7) {
                        ZStack {
                            MountainSky(night: mode == .night)
                            if mode == .system {
                                MountainSky(night: true).mask {
                                    GeometryReader { geo in
                                        Rectangle().frame(width: geo.size.width / 2).offset(x: geo.size.width / 2)
                                    }
                                }
                            }
                        }
                        .frame(height: 82)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .padding(3)
                        .overlay(RoundedRectangle(cornerRadius: 13)
                            .strokeBorder(current ? Reader.accent : Reader.line, lineWidth: current ? 2 : 1))
                        Label(mode.name, systemImage: current ? "checkmark.circle.fill" : mode.icon)
                            .font(.system(size: 13, weight: current ? .semibold : .regular))
                            .foregroundStyle(current ? Reader.accent : Reader.muted)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(mode.name)
                .accessibilityAddTraits(current ? .isSelected : [])
            }
        }
    }
}
