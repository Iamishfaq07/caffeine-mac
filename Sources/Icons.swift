// Icons drawn for Caffeine, each showing its own state as it changes. Everything else uses Apple's symbols.

import SwiftUI

/// A four-pointed star with two small ones. They twinkle while Caffeine is thinking.
struct Spark: View {
    var busy = false
    let theme: Theme

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !busy)) { timeline in
            let time = busy ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000) : 0
            Canvas { context, size in
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [theme.accent.opacity(0.75), theme.accent]), startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height))
                for (i, star) in [(x: 0.58, y: 0.58, r: 0.42), (x: 0.20, y: 0.24, r: 0.20), (x: 0.86, y: 0.14, r: 0.14)].enumerated() {
                    let beat = busy ? 0.78 + 0.22 * sin(time * 5 + Double(i) * 2.1) : 1
                    var one = context
                    one.opacity = busy ? 0.55 + 0.45 * beat : 1
                    one.fill(Self.star(at: CGPoint(x: star.x * size.width, y: star.y * size.height), radius: star.r * size.width * beat), with: shading)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func star(at center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        let waist = radius * 0.12
        path.move(to: CGPoint(x: center.x, y: center.y - radius))
        for (x, y) in [(1.0, 0.0), (0.0, 1.0), (-1.0, 0.0), (0.0, -1.0)] {
            let last = path.currentPoint ?? center
            let end = CGPoint(x: center.x + x * radius, y: center.y + y * radius)
            let turn = CGPoint(x: center.x + (last.x + end.x - 2 * center.x) / radius * waist, y: center.y + (last.y + end.y - 2 * center.y) / radius * waist)
            path.addQuadCurve(to: end, control: turn)
        }
        path.closeSubpath()
        return path
    }
}

/// The three switches on the main page.
struct StateIcon: View, Animatable {
    enum Kind { case lid, screen, battery(Double) }
    let kind: Kind
    var on: Double                // 0...1, so the change can be drawn
    let theme: Theme

    var animatableData: Double {
        get { on }
        set { on = newValue }
    }

    var body: some View {
        Canvas { context, size in
            let line = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            let ink = GraphicsContext.Shading.color(theme.accent.opacity(on))
            let gray = GraphicsContext.Shading.color(.secondary.opacity(1 - on))
            let drink = GraphicsContext.Shading.linearGradient(Gradient(colors: [theme.drink.top, theme.drink.bottom]),
                                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height))
            func stroke(_ path: Path) { context.stroke(path, with: gray, style: line); context.stroke(path, with: ink, style: line) }
            func fill(_ path: Path, _ strength: Double) {
                var part = context
                part.opacity = strength
                part.fill(path, with: drink)
            }
            let w = size.width, h = size.height

            switch kind {
            case .lid:
                // The lid folds down onto the keyboard.
                let floor = h - 2.6, top = 2 + (h - 9.2) * on, side = 5 - 2.4 * on
                let lid = Path(roundedRect: CGRect(x: side, y: top, width: w - 2 * side, height: floor - 0.9 - top), cornerRadius: 2.2 - 0.5 * on, style: .continuous)
                fill(lid, 0.18 + 0.72 * on)
                stroke(lid)
                var base = Path()
                base.move(to: CGPoint(x: 1.4, y: floor + 1.2))
                base.addLine(to: CGPoint(x: w - 1.4, y: floor + 1.2))
                context.stroke(base, with: gray, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                context.stroke(base, with: ink, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            case .screen:
                let screen = CGRect(x: 2, y: 1.6, width: w - 4, height: h - 7)
                let shape = Path(roundedRect: screen, cornerRadius: 3.2, style: .continuous)
                fill(shape, 0.95 * on)
                var lit = context
                lit.clip(to: shape)
                var glint = Path()
                glint.move(to: CGPoint(x: screen.minX + 4, y: screen.maxY))
                glint.addLine(to: CGPoint(x: screen.minX + 12, y: screen.minY))
                glint.addLine(to: CGPoint(x: screen.minX + 17, y: screen.minY))
                glint.addLine(to: CGPoint(x: screen.minX + 9, y: screen.maxY))
                glint.closeSubpath()
                lit.fill(glint, with: .color(.white.opacity(0.35 * on)))
                stroke(shape)
                var stand = Path()
                stand.move(to: CGPoint(x: w / 2, y: screen.maxY))
                stand.addLine(to: CGPoint(x: w / 2, y: h - 1.6))
                stand.move(to: CGPoint(x: w / 2 - 4.5, y: h - 1.6))
                stand.addLine(to: CGPoint(x: w / 2 + 4.5, y: h - 1.6))
                stroke(stand)
            case .battery(let level):
                let body = CGRect(x: 1.4, y: h / 2 - 6.4, width: w - 6, height: 12.8)
                let inside = body.insetBy(dx: 2.6, dy: 2.6)
                let charge = Path(roundedRect: CGRect(x: inside.minX, y: inside.minY, width: max(2.5, inside.width * level), height: inside.height),
                                  cornerRadius: 1.8, style: .continuous)
                context.fill(charge, with: .color(.secondary.opacity(0.45 * (1 - on))))
                fill(charge, on)
                stroke(Path(roundedRect: body, cornerRadius: 4, style: .continuous))
                var tip = Path()
                tip.move(to: CGPoint(x: body.maxX + 2.8, y: h / 2 - 1.8))
                tip.addLine(to: CGPoint(x: body.maxX + 2.8, y: h / 2 + 1.8))
                stroke(tip)
            }
        }
        .frame(width: 30, height: 22)
        .accessibilityHidden(true)
    }
}

/// An Apple symbol on a tinted tile.
struct Badge: View {
    let name: String
    let theme: Theme
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: name)
            .symbolRenderingMode(.hierarchical)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundColor(theme.accent)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.29, style: .continuous)
                    .fill(LinearGradient(colors: [theme.accent.opacity(0.24), theme.accent.opacity(0.12)], startPoint: .top, endPoint: .bottom))
            )
    }
}
