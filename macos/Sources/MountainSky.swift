import SwiftUI

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255,
                  blue: Double(rgb & 255) / 255)
    }
}

struct MountainSky: View {
    let night: Bool

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let rect = Path(CGRect(origin: .zero, size: size))
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: w*x, y: h*y) }
            let sky: [UInt32] = night ? [0x1C2453,0x344396,0x8181D5,0xEDACCC]
                                       : [0xAEDDF9,0xA5DAFC,0xD1F0FF,0xFFE7BD]
            ctx.fill(rect, with: .linearGradient(Gradient(colors: sky.map(Color.init(rgb:))),
                                                 startPoint: .zero, endPoint: point(0,0.58)))
            let center = point(w < 100 ? 0.59 : 0.69, night ? 0.316 : 0.355)
            let radius = min(17, h * 0.084)
            let halo = Color(rgb: night ? 0xB5C6FF : 0xFFCA67)
            ctx.fill(rect, with: .radialGradient(Gradient(colors: [halo.opacity(0.85), halo.opacity(0.33), .clear]),
                                                  center: center, startRadius: 0, endRadius: radius * 5))
            if night {
                drawStars(&ctx, size)
            } else {
                drawClouds(&ctx, size)
            }
            func disk(_ r: Double, dx: Double = 0, dy: Double = 0) -> Path {
                Path(ellipseIn: CGRect(x: center.x-r+dx, y: center.y-r+dy, width: 2*r, height: 2*r))
            }
            for scale in [1.95, 1.48] {
                ctx.fill(disk(radius*scale), with: .color(.white.opacity(night ? 0.055 : 0.16)))
            }
            if night {
                ctx.drawLayer { layer in
                    layer.fill(disk(radius), with: .color(Color(rgb: 0xFFF5D9)))
                    layer.blendMode = .destinationOut
                    layer.fill(disk(radius*0.88, dx: radius*0.45, dy: -radius*0.34), with: .color(.white))
                }
            } else {
                ctx.fill(disk(radius), with: .linearGradient(Gradient(colors: [Color(rgb: 0xFFFFF1), Color(rgb: 0xFFE6A7)]),
                                                             startPoint: point(0,0.26), endPoint: point(0,0.46)))
            }
            drawMountains(&ctx, size)
        }.accessibilityHidden(true)
    }

    private func drawStars(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        for i in 1...58 {
            let x = Double(i*47 % 103)/103, y = Double(i*i*23 % 89)/205
            guard abs(x - (w < 100 ? 0.59 : 0.69)) > 0.12 || abs(y - 0.316) > 0.12 else { continue }
            let r = i % 7 == 0 ? 1.05 : 0.58
            ctx.fill(Path(ellipseIn: CGRect(x: x*w, y: y*h, width: 2*r, height: 2*r)),
                     with: .color(.white.opacity(Double(i % 6 + 2)/9)))
        }
        let end = CGPoint(x: 0.18*w,y: 0.30*h)
        let start = CGPoint(x: 0.55*w,y: 0.14*h)
        var streak = Path()
        streak.move(to: start)
        streak.addLine(to: end)
        ctx.stroke(streak, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.93)]),
                                                 startPoint: start, endPoint: end), lineWidth: 1.1)
    }

    private func drawClouds(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        for (x,y,scale) in [(-0.07,0.22,0.45),(0.8,0.15,0.30),(0.52,0.43,0.6),(-0.12,0.39,0.25)] {
            var cloud = Path()
            let width = scale*w
            for (dx, radius) in [(0.18,0.11),(0.36,0.16),(0.54,0.095),(0.68,0.05)] {
                let r = min(h*0.065, width*radius)
                cloud.addEllipse(in: CGRect(x: x*w+width*dx-r, y: y*h-r, width: 2*r, height: 2*r))
            }
            cloud.addEllipse(in: CGRect(x: x*w, y: y*h-2, width: width, height: 5))
            ctx.drawLayer { layer in
                layer.clip(to: Path(CGRect(x: 0,y: 0,width: w,height: y*h+1.8)))
                layer.fill(cloud, with: .color(.white.opacity(0.74)))
            }
        }
        for (x,y,r) in [(0.29,0.32,5.0), (0.39,0.28,3.4), (0.43,0.35,2.6)] {
            var bird = Path()
            bird.move(to: CGPoint(x: x*w-r, y: y*h-1.4))
            bird.addQuadCurve(to: CGPoint(x: x*w,y: y*h+1), control: CGPoint(x: x*w-1,y: y*h-1.6))
            bird.addQuadCurve(to: CGPoint(x: x*w+r,y: y*h-2.6), control: CGPoint(x: x*w+1,y: y*h-1.8))
            ctx.stroke(bird, with: .color(Color(rgb: 0x316582)), lineWidth: 1.05)
        }
    }

    private func drawMountains(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let w = size.width, h = size.height
        let compact = w < 100
        func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: w*x, y: h*y) }
        let colors: [UInt32] = night ? [0x8888D5,0x5B62BA,0x384793,0x22316B,0x101731]
                                     : [0x98C8D9,0x6AABC4,0x458EA8,0x286F84,0x14475C]
        let ridges = [
            [0.42,0.48,0.45,0.53,0.50,0.55,0.49,0.52,0.5,0.47,0.5,0.44,0.43],
            [0.51,0.55,0.57,0.53,0.49,0.54,0.58,0.56,0.59,0.55,0.51,0.49,0.45],
            [0.52,0.55,0.58,0.6,0.61,0.66,0.67,0.63,0.61,0.59,0.54,0.55,0.53],
            [0.58,0.61,0.63,0.67,0.68,0.69,0.73,0.74,0.71,0.69,0.66,0.63,0.60],
            [0.72,0.75,0.78,0.77,0.79,0.82,0.81,0.79,0.77,0.74,0.70,0.69,0.68]
        ]
        for (layer, ridge) in ridges.enumerated() {
            var path = Path()
            path.move(to: p(0,1))
            for i in 0...180 {
                let j = min(i/15, 11)
                let position = Double(i)/180
                let y = ridge[j] + (ridge[j+1]-ridge[j])*Double(i-j*15)/15
                let rough = sin(Double(i*23 + layer*7))*0.002 + cos(Double(i*57))*0.001
                path.addLine(to: p(position, y + rough))
                if layer >= 3 && i % (compact ? 12 : 5) == 0 {
                    let height = (layer == 3 ? 0.024 : 0.057) * (1.1 + sin(Double(i*5))*0.6)
                    let halfWidth = height * h / w * 0.18
                    let center = position + 0.01
                    var pine = Path()
                    pine.move(to: p(center, y-height))
                    for tier in 1...3 {
                        let k = Double(tier)/3
                        pine.addLine(to: p(center - k*halfWidth, y-height*(1-k)))
                        pine.addLine(to: p(center - k*halfWidth*0.4, y-height*(1.15-k)))
                    }
                    pine.addLine(to: p(center, y+0.015))
                    for tier in (1...3).reversed() {
                        let k = Double(tier)/3
                        pine.addLine(to: p(center + k*halfWidth, y-height*(1-k)))
                        pine.addLine(to: p(center + k*halfWidth*0.4, y-height*(1.15-k)))
                    }
                    pine.closeSubpath()
                    ctx.fill(pine, with: .color(Color(rgb: colors[layer])))
                }
            }
            path.addLine(to: p(1,1))
            path.closeSubpath()
            ctx.fill(path, with: .color(Color(rgb: colors[layer])))
        }
    }
}
