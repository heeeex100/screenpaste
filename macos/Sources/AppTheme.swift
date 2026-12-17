import AppKit
import SwiftUI

/// Capin 的浅蓝界面，深色模式使用深蓝背景。
enum AppTheme {
    static let accent = adaptive(light: 0x075FB8, dark: 0x83C5FF)
    static let ocean = adaptive(light: 0x146584, dark: 0x8AD8ED)
    static let ink = adaptive(light: 0x162F48, dark: 0xE5F2FF)
    static let secondary = adaptive(light: 0x4D667E, dark: 0xB7CBDE)
    static let background = adaptive(light: 0xEDF5FC, dark: 0x101E2B)
    static let surface = adaptive(light: 0xFAFCFF, dark: 0x192C3D)
    static let input = adaptive(light: 0xFFFFFF, dark: 0x112334)
    static let tint = adaptive(light: 0xD9ECFF, dark: 0x203F5C)
    static let border = adaptive(light: 0xCDDFEF, dark: 0x35536D)
    static let success = adaptive(light: 0x197362, dark: 0x79DDCA)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                red: CGFloat((value >> 16) & 0xff) / 255,
                green: CGFloat((value >> 8) & 0xff) / 255,
                blue: CGFloat(value & 0xff) / 255,
                alpha: 1
            )
        })
    }
}

struct BrandIcon: View {
    var size: CGFloat = 52
    private static let icon: NSImage? = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        #if DEBUG
        // SwiftPM 调试和离线布局测试没有 App 的 Resources 目录。
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return NSImage(contentsOf: root.appendingPathComponent("Packaging/AppIcon.png"))
        #else
        return nil
        #endif
    }()

    var body: some View {
        Group {
            if let icon = Self.icon {
                Image(nsImage: icon).resizable().interpolation(.high).scaledToFit()
            } else {
                Image(systemName: "bubble.left.and.bubble.right.fill")
                    .resizable().scaledToFit().padding(10)
                    .foregroundStyle(AppTheme.accent)
                    .background(AppTheme.tint, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct CapinCard: ViewModifier {
    var fill: Color = AppTheme.surface
    var radius: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(AppTheme.border, lineWidth: 1))
    }
}

extension View {
    func capinCard(fill: Color = AppTheme.surface, radius: CGFloat = 18) -> some View {
        modifier(CapinCard(fill: fill, radius: radius))
    }
}

struct CapinActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(AppTheme.tint.opacity(configuration.isPressed ? 0.65 : (hovered ? 1 : 0.55)),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.accent.opacity(hovered ? 0.35 : 0.12)))
            .opacity(isEnabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct CapinButtonStyle: ButtonStyle {
    var prominent = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(prominent ? AppTheme.background : AppTheme.ink)
            .background(prominent ? AppTheme.accent : AppTheme.tint.opacity(0.65),
                        in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(prominent ? Color.clear : AppTheme.border))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : (hovered ? 0.88 : 1)) : 0.45)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
    }
}
