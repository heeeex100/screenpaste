import AppKit
import SwiftUI

/// Capin 的浅蓝界面，深色模式使用深蓝背景。
enum AppTheme {
    static let accent = Reader.accent
    static let ocean = adaptive(light: 0x146584, dark: 0x8AD8ED)
    static let ink = adaptive(light: 0x153350, dark: 0xE5F2FF)
    static let secondary = adaptive(light: 0x47637F, dark: 0xB7CBDE)
    static let background = Reader.canvas
    static let surface = Reader.paper
    static let input = adaptive(light: 0xFFFFFF, dark: 0x112334)
    static let tint = adaptive(light: 0xD9ECFF, dark: 0x303B62)
    static let border = adaptive(light: 0xCBD8E9, dark: 0x3B4966)
    static let success = adaptive(light: 0x197362, dark: 0x79DDCA)

    static func adaptive(light: UInt32, dark: UInt32) -> Color {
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
    var radius: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(AppTheme.border, lineWidth: 1))
    }
}

extension View {
    func capinCard(fill: Color = AppTheme.surface, radius: CGFloat = 14) -> some View {
        modifier(CapinCard(fill: fill, radius: radius))
    }

    @ViewBuilder
    func capinButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            if prominent { buttonStyle(.glassProminent) }
            else { buttonStyle(.glass) }
        } else {
            standardButton(prominent: prominent)
        }
        #else
        standardButton(prominent: prominent)
        #endif
    }

    @ViewBuilder
    private func standardButton(prominent: Bool) -> some View {
        if prominent { buttonStyle(.borderedProminent) }
        else { buttonStyle(.bordered) }
    }

    @ViewBuilder
    func capinGlass(interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
        #else
        background(.regularMaterial, in: shape)
        #endif
    }
}
