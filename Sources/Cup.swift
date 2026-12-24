// The cup. How full it is shows how much time is left.

import SwiftUI

/// The glass cup in the panel: a drink that ripples and steams while the Mac is kept awake.
struct CupView: View, Animatable {
    var level: Double            // 0...1
    var warmth: Double           // 0 = cold, 1 = steaming
    var moving: Bool
    let theme: Theme

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(level, warmth) }
        set { level = newValue.first; warmth = newValue.second }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { timeline in
            // Wrapped, because Canvas maths on a full timestamp loses precision and stutters.
            let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
            Canvas { context, size in draw(in: context, size: size, time: moving ? time : 0) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize, time: Double) {
        let w = size.width, h = size.height
        let glass = CGRect(x: 0.14 * w, y: 0.36 * h, width: 0.56 * w, height: 0.54 * h)
        let line = 0.035 * w

        // Handle
        var handle = Path()
        handle.move(to: CGPoint(x: glass.maxX, y: 0.47 * h))
        handle.addCurve(to: CGPoint(x: glass.maxX - 0.02 * w, y: 0.76 * h),
                        control1: CGPoint(x: 0.95 * w, y: 0.42 * h), control2: CGPoint(x: 0.95 * w, y: 0.80 * h))
        context.stroke(handle, with: .color(.primary.opacity(0.28)), style: StrokeStyle(lineWidth: line * 1.5, lineCap: .round))

        // Glass
        let outline = Self.cup(glass, radius: 0.17 * w)
        context.fill(outline, with: .color(.primary.opacity(0.05)))

        // Drink: two waves, the back one lighter
        if level > 0.005 {
            let inside = glass.insetBy(dx: line * 1.3, dy: line * 1.3)
            var liquid = context
            liquid.clip(to: Self.cup(inside, radius: 0.14 * w))
            let surface = inside.maxY - (inside.height - 0.05 * h) * level
            let ripple = 0.013 * h * min(1, warmth + 0.15)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [theme.drink.top, theme.drink.bottom]),
                startPoint: CGPoint(x: 0, y: surface), endPoint: CGPoint(x: 0, y: inside.maxY))

            var back = liquid
            back.opacity = 0.45
            back.fill(Self.wave(in: inside, surface: surface - ripple, height: ripple * 1.3, phase: -time * 1.7), with: shading)
            liquid.fill(Self.wave(in: inside, surface: surface, height: ripple, phase: time * 2.3 + 1), with: shading)
        }

        // Shine, then the rim
        let shine = CGRect(x: glass.minX + line * 2.4, y: glass.minY + 0.09 * h, width: line, height: 0.24 * h)
        context.fill(Path(roundedRect: shine, cornerRadius: line / 2), with: .color(.white.opacity(0.4)))
        context.stroke(outline, with: .color(.primary.opacity(0.34)), lineWidth: line)

        // Steam
        guard warmth > 0.01 else { return }
        for strand in 0..<3 {
            let i = Double(strand)
            var path = Path()
            for step in 0...18 {
                let p = Double(step) / 18
                let sway = sin(p * 5 - time * 1.8 + i * 1.9) * 0.026 * w * (0.35 + p)
                let point = CGPoint(x: (0.28 + 0.14 * i) * w + sway, y: (0.30 - 0.25 * p * warmth) * h)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let strength = (0.5 + 0.2 * sin(time * 1.1 + i * 2)) * warmth
            context.stroke(path, with: .linearGradient(
                Gradient(colors: [theme.accent.opacity(0), theme.accent.opacity(strength), theme.accent.opacity(0)]),
                startPoint: CGPoint(x: 0, y: 0.31 * h), endPoint: CGPoint(x: 0, y: 0.04 * h)),
                style: StrokeStyle(lineWidth: 0.034 * w, lineCap: .round, lineJoin: .round))
        }
    }

    /// Nearly square at the rim, round at the base.
    private static func cup(_ rect: CGRect, radius: CGFloat) -> Path {
        let rim = radius * 0.22
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rim))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: rim)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: rim)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: radius)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: radius)
        path.closeSubpath()
        return path
    }

    private static func wave(in rect: CGRect, surface: CGFloat, height: CGFloat, phase: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        for step in 0...24 {
            let p = Double(step) / 24
            path.addLine(to: CGPoint(x: rect.minX + rect.width * p, y: surface + sin(p * 6.5 + phase) * height))
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The same cup, small enough for the menu bar.
enum MenuCup {
    static func image(level: CGFloat, steam: Bool, tint: NSColor?) -> NSImage {
        let image = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            let ink = tint == nil ? NSColor.black : NSColor.labelColor     // black becomes the template colour
            ink.setStroke()

            let body = NSBezierPath()
            body.move(to: NSPoint(x: 2.75, y: 11.25))
            body.line(to: NSPoint(x: 2.75, y: 6))
            body.appendArc(withCenter: NSPoint(x: 6.25, y: 6), radius: 3.5, startAngle: 180, endAngle: 270)
            body.line(to: NSPoint(x: 10.25, y: 2.5))
            body.appendArc(withCenter: NSPoint(x: 10.25, y: 6), radius: 3.5, startAngle: 270, endAngle: 360)
            body.line(to: NSPoint(x: 13.75, y: 11.25))
            body.close()
            body.lineWidth = 1.5
            body.lineJoinStyle = .round

            if level > 0.01 {
                NSGraphicsContext.saveGraphicsState()
                body.addClip()
                (tint ?? .black).setFill()
                NSRect(x: 2, y: 2, width: 13, height: 1.5 + 8 * min(1, level)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            body.stroke()

            let handle = NSBezierPath()
            handle.move(to: NSPoint(x: 13.75, y: 9.75))
            handle.curve(to: NSPoint(x: 13.5, y: 4.75), controlPoint1: NSPoint(x: 18, y: 10.5), controlPoint2: NSPoint(x: 18, y: 4.25))
            handle.lineWidth = 1.5
            handle.stroke()

            if steam {
                (tint ?? .black).setStroke()
                for x in [6.25, 10.25] {
                    let wisp = NSBezierPath()
                    wisp.move(to: NSPoint(x: x, y: 13.25))
                    wisp.curve(to: NSPoint(x: x, y: 16.75), controlPoint1: NSPoint(x: x - 1.6, y: 14.6), controlPoint2: NSPoint(x: x + 1.6, y: 15.4))
                    wisp.lineWidth = 1.3
                    wisp.lineCapStyle = .round
                    wisp.stroke()
                }
            }
            return true
        }
        image.isTemplate = tint == nil
        image.accessibilityDescription = "Caffeine"
        return image
    }
}
