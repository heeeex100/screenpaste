import SwiftUI

struct CaptureTools: View {
    @EnvironmentObject var store: TranslationStore
    @EnvironmentObject var visibility: AppVisibilityController
    let compact: Bool
    let capture: () -> Void
    let recognize: () -> Void
    let pin: () -> Void
    let pinClipboard: () -> Void
    let settings: (SettingsView.Page) -> Void

    var body: some View {
        HStack(spacing: compact ? 10 : 16) {
            Button(action: pin) {
                Label("截图钉住", systemImage: "viewfinder").padding(.horizontal, 4)
            }.controlSize(.large).buttonStyle(.borderedProminent)
                .help("松手钉住  " + store.screenshotShortcutTitle + " / " + store.pinShortcutTitle)
            Menu {
                Button("截图后选择操作…") { visibility.captureOptions?() }
                Button("钉住剪贴板", action: pinClipboard)
            } label: {
                Label("更多", systemImage: "ellipsis.circle")
            }.menuStyle(.borderlessButton).fixedSize()
            if !compact {
                Button(action: recognize) { Label("识别文字", systemImage: "text.viewfinder") }
                    .buttonStyle(.plain).help("框选识别并复制")
            }
            Button { store.translateClipboard() } label: {
                Label("翻译剪贴板", systemImage: "doc.on.clipboard")
            }.buttonStyle(.plain).help("翻译剪贴板  " + store.clipboardShortcutTitle)
            Spacer(minLength: 0)
            AppearanceSwitch(compact: compact)
            Menu {
                if store.plugins.enabled(.image) {
                    Button("框选翻译   " + store.captureShortcutTitle, action: capture)
                }
                Button("识别并复制", action: recognize)
                Divider()
                Button("模型服务…") { settings(.translation) }
                Button("插件管理…") { settings(.plugins) }
                Button("设置…") { settings(.general) }
                Divider()
                Button("隐藏到菜单栏", action: visibility.hideToMenuBar)
            } label: {
                Image(systemName: "gearshape").font(.system(size: 16))
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("设置和更多操作").help("设置和更多操作")
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 16).frame(height: 48)
    }
}

struct PicturePane: View {
    let image: CGImage
    @Environment(\.displayScale) private var scale
    @State private var zoom: CGFloat?

    static func fit(_ pixels: CGSize, scale: CGFloat, available: CGSize) -> CGFloat {
        min(1, max(1, available.width - 24) * scale / pixels.width,
            max(1, available.height - 24) * scale / pixels.height)
    }

    var body: some View {
        GeometryReader { geo in
            let pixels = CGSize(width: image.width, height: image.height)
            let available = CGSize(width: geo.size.width, height: max(1, geo.size.height - 36))
            let factor = zoom ?? Self.fit(pixels, scale: scale, available: available)
            VStack(spacing: 0) {
                ScrollView([.horizontal,.vertical]) {
                    Image(decorative: image, scale: scale)
                        .resizable().interpolation(factor > 1 ? .none : .high)
                        .frame(width: pixels.width * factor / scale, height: pixels.height * factor / scale)
                        .shadow(color: .black.opacity(0.11),radius: 3,y: 1)
                        .padding(12)
                        .frame(minWidth: available.width, minHeight: available.height)
                }
                HStack(spacing: 10) {
                    Button { zoom = max(0.001, factor / 1.25) } label: { Image(systemName: "minus") }.help("缩小")
                    Button("\(Int((factor * 100).rounded()))%") { zoom = 1 }.monospacedDigit()
                        .frame(minWidth: 44).help("原始像素")
                    Button { zoom = min(4, factor * 1.25) } label: { Image(systemName: "plus") }.help("放大")
                    Divider().frame(height: 14)
                    Button("适应") { zoom = nil }
                }.buttonStyle(.borderless).frame(height: 36).frame(maxWidth: .infinity)
                    .background(.regularMaterial)
            }
        }.background(Reader.canvas)
    }
}

extension View {
    func paneHeader() -> some View {
        padding(.horizontal, 16).frame(height: 44).frame(maxWidth: .infinity, alignment: .leading)
            .background(Reader.canvas)
            .overlay(alignment: .bottom) { Divider() }
    }

    func paneFooter() -> some View {
        controlSize(.large).padding(.horizontal, 14).frame(height: 52)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Reader.canvas.opacity(0.45)).overlay(alignment: .top) { Divider() }
    }
}
