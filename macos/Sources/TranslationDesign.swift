import SwiftUI

enum Reader {
    static let canvas = AppTheme.adaptive(light: 0xEDF7FF, dark: 0x101422)
    static let paper = AppTheme.adaptive(light: 0xFFFFFF, dark: 0x1B2132)
    static let result = AppTheme.adaptive(light: 0xFBFDFF, dark: 0x1E253B)
    static let ink = AppTheme.adaptive(light: 0x153350, dark: 0xE5EBFC)
    static let muted = AppTheme.adaptive(light: 0x546B7D, dark: 0xAAB8D4)
    static let accent = AppTheme.adaptive(light: 0x2656A8, dark: 0xACBAFF)
    static let line = AppTheme.adaptive(light: 0xDCE8F0, dark: 0x333B55)
    static let highlight = AppTheme.adaptive(light: 0x147DC4, dark: 0x6169DF)
    static let deep = AppTheme.adaptive(light: 0x125CB8, dark: 0x5145B8)
    static let languages = ["中文（简体）", "English", "日本語", "한국어"]
}

extension View {
    func readingPaper(_ color: Color = Reader.paper) -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(color, in: shape)
            .overlay(shape.strokeBorder(Reader.line, lineWidth: 0.8).allowsHitTesting(false))
            .shadow(color: Color.indigo.opacity(0.045), radius: 9, y: 4)
    }

    func readingIcon(_ title: String) -> some View {
        labelStyle(.iconOnly).font(.system(size: 15, weight: .medium))
            .buttonStyle(ReaderToolStyle()).help(title).accessibilityLabel(title)
    }
}

struct ReaderToolStyle: ButtonStyle {
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(width: 30, height: 30)
            .foregroundStyle(hover ? Reader.accent : Reader.muted)
            .background(Reader.accent.opacity(configuration.isPressed ? 0.16 : hover ? 0.08 : 0),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle()).onHover { hover = $0 }
            .opacity(enabled ? 1 : 0.4)
    }
}

struct ReaderPrimary: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 17).frame(height: 36)
            .background(LinearGradient(colors: [Reader.highlight, Reader.deep],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: Capsule())
            .brightness(configuration.isPressed ? -0.1 : hover ? 0.06 : 0)
            .shadow(color: .indigo.opacity(enabled ? 0.22 : 0), radius: 5, y: 3)
            .opacity(enabled ? 1 : 0.54).onHover { hover = $0 }
    }
}
