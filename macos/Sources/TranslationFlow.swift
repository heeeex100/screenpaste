import SwiftUI

/// One quiet motion cue. It occupies the empty reader while we wait, then
/// contracts to a small status mark outside the text column.
struct TranslationFlow: View {
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || scenePhase == .background)) { tick in
            let phase = reduceMotion ? 0.6 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) * .pi / 3
            Canvas { context, size in
                let w = size.width, h = size.height
                let colors: [Color] = scheme == .dark
                    ? [Color.mint, Color.cyan, Color(red: 0.61, green: 0.69, blue: 1), Color.purple]
                    : [Color.teal, Color.cyan, Color.blue, Color.indigo]
                let tint = GraphicsContext.Shading.linearGradient(Gradient(colors: colors),
                    startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
                let strands = compact ? 3 : 9
                for i in 0..<strands {
                    let t = Double(i) / Double(strands - 1)
                    var path = Path()
                    let steps = compact ? 32 : 96
                    for j in 0...steps {
                        let x = Double(j) / Double(steps)
                        let envelope = sin(.pi * x)
                        let wave = sin(3.6 * .pi * x - phase * 2 + 3.8 * t)
                        let ripple = cos(6 * .pi * x + phase - 2 * t)
                        let y = 0.5 + envelope * (0.32 * wave + 0.09 * ripple)
                        let p = CGPoint(x: x * w, y: y * h)
                        if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    context.opacity = compact || i == 0 || i == strands - 1 ? 0.92 : 0.36
                    context.stroke(path, with: tint, lineWidth: compact ? 1.35 : 1.15)
                }
            }
        }
        .frame(width: compact ? 34 : 132, height: compact ? 17 : 40)
        .accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct TranslationWaiting: View {
    let title: String
    var cancel: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            TranslationFlow()
            Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Reader.ink)
            if let cancel {
                Button("取消翻译", action: cancel).controlSize(.regular)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Reader.result)
    }
}

struct TranslationActivity: View {
    var title: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            TranslationFlow(compact: true)
            Text(title ?? "翻译中").monospacedDigit().font(.callout.weight(.medium)).foregroundStyle(Reader.accent)
        }.fixedSize()
    }
}
