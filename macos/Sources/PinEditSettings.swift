import SwiftUI

struct PinEditSettings: View {
    @ObservedObject var preferences: PinEditPreferences

    var body: some View {
        VStack(spacing: 14) {
            section("新贴图的默认样式", icon: "pencil.line") {
                StylePreview(style: preferences.style).padding(.vertical, 6)
                row("标注颜色") {
                    HStack(spacing: 6) {
                        ForEach(PinEditor.colors.indices, id: \.self) { index in
                            let (name, color) = PinEditor.colors[index]
                            let selected = preferences.style.color == index
                            Button { preferences.style.color = index } label: {
                                Circle().fill(Color(nsColor: color))
                                    .overlay(Circle().stroke(.gray.opacity(0.3)))
                                    .frame(width: 18, height: 18).padding(3)
                                    .overlay(Circle().stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).help(name).accessibilityLabel(name)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                Divider()
                row("线宽", hint: "画笔、矩形和箭头") {
                    sizes(PinEditor.widths, selection: $preferences.style.width, showLine: true)
                }
                Divider()
                row("文字大小") {
                    sizes(PinEditor.fontSizes, selection: $preferences.style.fontSize)
                }
            }
            section("贴图工具栏", icon: "menubar.rectangle") {
                row("显示方式") {
                    Picker("显示方式", selection: $preferences.toolbar.visibility) {
                        ForEach(PinToolbarOptions.Visibility.allCases, id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 222)
                }
                Divider()
                row("选中工具时自动展开样式栏", hint: expansionHint) {
                    Toggle("选中工具时自动展开样式栏", isOn: Binding(
                        get: { preferences.toolbar.visibility != .hidden && preferences.toolbar.autoExpand },
                        set: { preferences.toolbar.autoExpand = $0 }
                    ))
                        .labelsHidden().toggleStyle(.switch)
                        .disabled(preferences.toolbar.visibility == .hidden)
                }
            }
        }
    }

    private func sizes(_ choices: [Int], selection: Binding<CGFloat>, showLine: Bool = false) -> some View {
        HStack(spacing: 0) {
            ForEach(choices, id: \.self) { value in
                let selected = selection.wrappedValue == CGFloat(value)
                Button { selection.wrappedValue = CGFloat(value) } label: {
                    HStack(spacing: 7) {
                        if showLine { Capsule().frame(width: 16, height: CGFloat(value)) }
                        Text("\(value) px")
                    }
                    .frame(maxWidth: .infinity).frame(height: 23)
                    .background(selected ? AppTheme.adaptive(light: 0xFFFFFF, dark: 0x42516A) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(showLine ? "线宽" : "字号") \(value) 像素")
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .font(.callout).padding(2).frame(width: 204)
        .background(AppTheme.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var expansionHint: String {
        preferences.toolbar.autoExpand || preferences.toolbar.visibility == .hidden
            ? "" : "再次点击当前工具可展开"
    }

    private func section(_ title: String, icon: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(AppTheme.accent).padding(.bottom, 5)
            content()
        }
        .padding(.horizontal, 16).padding(.top, 15).padding(.bottom, 6).capinCard()
    }

    private func row(_ title: String, hint: String = "", @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 10) {
            Text(title).fontWeight(.medium)
            if !hint.isEmpty { Text(hint).font(.caption).foregroundStyle(AppTheme.secondary) }
            Spacer()
            control()
        }.frame(height: 44)
    }
}

private struct StylePreview: View {
    let style: PinStyle

    var body: some View {
        let selected = PinEditor.colors[style.color].1
        let ink = Color(nsColor: selected)
        ZStack(alignment: .topLeading) {
            LinearGradient(colors: [AppTheme.tint, AppTheme.background], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: 6.0, to: size.width, by: 13) {
                    for y in stride(from: 6.0, to: size.height, by: 13) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 1.5, height: 1.5))
                    }
                }
                context.fill(dots, with: .color(AppTheme.secondary.opacity(0.17)))
            }
            Text("实时预览").font(.caption).foregroundStyle(AppTheme.secondary).padding(12)
            HStack(spacing: 16) {
                Text("14:30 – 15:00").font(.system(size: 16, weight: .semibold)).monospacedDigit()
                    .frame(width: 136, height: 44).background(AppTheme.surface)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(ink, lineWidth: style.width))
                Path { path in
                    path.move(to: CGPoint(x: 74, y: 10))
                    path.addLine(to: CGPoint(x: 0, y: 10))
                    path.move(to: CGPoint(x: 17, y: 0))
                    path.addLine(to: CGPoint(x: 0, y: 10))
                    path.addLine(to: CGPoint(x: 17, y: 20))
                }
                .stroke(ink, style: StrokeStyle(lineWidth: style.width, lineCap: .round, lineJoin: .round))
                .frame(width: 74, height: 20)
                Text("会议时间").font(.system(size: style.fontSize, weight: .semibold)).foregroundStyle(ink)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: 90).clipShape(RoundedRectangle(cornerRadius: 10))
        .modifier(PreviewContrast(color: selected))
    }
}

private struct PreviewContrast: ViewModifier {
    let color: NSColor
    @ViewBuilder func body(content: Content) -> some View {
        if color == .white { content.environment(\.colorScheme, .dark) }
        else if color == .black { content.environment(\.colorScheme, .light) }
        else { content }
    }
}
