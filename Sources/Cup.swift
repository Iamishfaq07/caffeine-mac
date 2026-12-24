// The cup. How full it is shows how much time is left.

import SwiftUI

/// The glass cup in the panel: a drink that ripples, fizzes and steams while the Mac is kept awake.
struct CupView: View, Animatable {
    var level: Double            // 0...1
    var warmth: Double           // 0 = cold, 1 = steaming
    var pour = 0.0               // how strongly the drink is being poured in
    var moving: Bool
    let theme: Theme
    var coffee: Coffee?          // nil = the theme's own drink
    var ink = Color.primary
    var bold = 1.0               // thicker glass, for the app icon

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(level, AnimatablePair(warmth, pour)) }
        set { level = newValue.first; warmth = newValue.second.first; pour = newValue.second.second }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !moving)) { timeline in
            // Wrapped, because Canvas maths on a full timestamp loses precision and stutters.
            let time = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1000)
            Canvas { context, size in draw(in: context, size: size, time: moving ? time : 0.6) }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private func draw(in context: GraphicsContext, size: CGSize, time: Double) {
        let w = size.width, h = size.height
        let glass = CGRect(x: 0.11 * w, y: 0.35 * h, width: 0.60 * w, height: 0.54 * h)
        let line = 0.032 * w * bold
        func up(_ top: Double, _ bottom: Double) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: [ink.opacity(min(1, top * bold)), ink.opacity(min(1, bottom * bold))]),
                            startPoint: CGPoint(x: 0, y: glass.minY), endPoint: CGPoint(x: 0, y: glass.maxY))
        }

        let drink = coffee?.colors ?? theme.drink

        // The table under it
        var floor = context
        floor.addFilter(.blur(radius: 0.022 * w))
        floor.fill(Path(ellipseIn: CGRect(x: glass.minX + 0.04 * w, y: glass.maxY - 0.005 * h, width: glass.width - 0.08 * w, height: 0.05 * h)),
                   with: .color(.black.opacity(0.28)))

        // Handle, tucked behind the glass
        let handle = Path(roundedRect: CGRect(x: glass.maxX - 0.2 * w, y: 0.445 * h, width: 0.40 * w, height: 0.315 * h), cornerRadius: 0.142 * w, style: .continuous)
        let outline = Self.cup(glass, radius: 0.19 * w)
        var behind = context
        behind.clip(to: Self.cup(glass.insetBy(dx: -line / 2, dy: -line / 2), radius: 0.19 * w + line / 2), options: .inverse)
        behind.stroke(handle, with: up(0.52, 0.32), style: StrokeStyle(lineWidth: line * 1.75, lineCap: .butt))
        if bold == 1 {
            behind.stroke(handle, with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: line * 0.45, lineCap: .round))
        }

        // Glass
        context.fill(outline, with: up(0.10, 0.04))

        // Drink: two waves, the back one lighter, a foam line and a few bubbles
        let inside = glass.insetBy(dx: line * 1.35, dy: line * 1.35)
        let surface = inside.maxY - (inside.height - 0.05 * h) * level
        if level > 0.005 {
            var liquid = context
            liquid.clip(to: Self.cup(inside, radius: 0.16 * w))
            let ripple = 0.013 * h * min(1, warmth + 0.15) * (1 + pour * 1.6)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [drink.top, drink.bottom]),
                startPoint: CGPoint(x: 0, y: surface), endPoint: CGPoint(x: 0, y: inside.maxY))

            var back = liquid
            back.opacity = 0.45
            back.fill(Self.wave(in: inside, surface: surface - ripple * 1.4, height: ripple * 1.4, phase: -time * 1.7), with: shading)
            let front = Self.wave(in: inside, surface: surface, height: ripple, phase: time * 2.3 + 1)
            liquid.fill(front, with: shading)

            var body = liquid
            body.clip(to: front)
            if let foam = coffee?.foam {
                let depth = (inside.maxY - surface) * foam.depth
                body.fill(Path(CGRect(x: inside.minX, y: surface - ripple * 2, width: inside.width, height: depth + ripple * 2)), with: .linearGradient(
                    Gradient(stops: [.init(color: foam.color, location: 0), .init(color: foam.color, location: 0.72), .init(color: foam.color.opacity(0), location: 1)]),
                    startPoint: CGPoint(x: 0, y: surface - ripple * 2), endPoint: CGPoint(x: 0, y: surface + depth)))
            }
            // Light from the left, shade on the right
            body.fill(Path(inside), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.16), .clear, .black.opacity(0.14)]),
                startPoint: CGPoint(x: inside.minX, y: 0), endPoint: CGPoint(x: inside.maxX, y: 0)))
            if warmth > 0.01 {
                for (bubble, place) in [(0.24, 0.10), (0.72, 0.58), (0.46, 0.34), (0.86, 0.86), (0.14, 0.70), (0.60, 0.05), (0.35, 0.90)].enumerated() {
                    let seed = Double(bubble)
                    let age = (time * (0.16 + 0.03 * seed.truncatingRemainder(dividingBy: 3)) + place.1).truncatingRemainder(dividingBy: 1)
                    let depth = inside.maxY - surface
                    let r = (0.008 + 0.005 * (seed * 0.61).truncatingRemainder(dividingBy: 1)) * w * bold
                    let x = inside.minX + inside.width * (0.08 + 0.84 * place.0) + sin(time * 2 + seed) * 0.006 * w
                    let y = inside.maxY - depth * (0.06 + 0.88 * age)
                    body.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)),
                              with: .color(.white.opacity(0.42 * warmth * sin(age * .pi))))
                }
            }
            liquid.stroke(Self.wave(in: inside, surface: surface, height: ripple, phase: time * 2.3 + 1, closed: false),
                          with: .color(.white.opacity(0.5)), lineWidth: line * 0.55)
        }

        // Being poured
        if pour > 0.01 {
            let x = inside.midX, half = 0.026 * w * pour
            var stream = Path()
            stream.move(to: CGPoint(x: x - half * 1.25, y: -0.02 * h))
            stream.addLine(to: CGPoint(x: x + half * 1.25, y: -0.02 * h))
            stream.addQuadCurve(to: CGPoint(x: x + half * 0.8, y: surface + 0.02 * h), control: CGPoint(x: x + half * 0.7, y: 0.25 * h))
            stream.addLine(to: CGPoint(x: x - half * 0.8, y: surface + 0.02 * h))
            stream.addQuadCurve(to: CGPoint(x: x - half * 1.25, y: -0.02 * h), control: CGPoint(x: x - half * 0.7, y: 0.25 * h))
            context.fill(stream, with: .linearGradient(Gradient(colors: [drink.top.opacity(0), drink.top, drink.top]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: 0.3 * h)))
        }

        // Rim, then the shine on the glass
        context.stroke(outline, with: up(0.62, 0.30), lineWidth: line)
        let shine = CGRect(x: glass.minX + line * 2.5, y: glass.minY + 0.085 * h, width: line * 0.95, height: 0.23 * h)
        context.fill(Path(roundedRect: shine, cornerRadius: line / 2), with: .linearGradient(
            Gradient(colors: [.white.opacity(0.75), .white.opacity(0.15)]), startPoint: CGPoint(x: 0, y: shine.minY), endPoint: CGPoint(x: 0, y: shine.maxY)))
        let dot = CGRect(x: shine.minX, y: shine.maxY + line * 0.8, width: line * 0.95, height: line * 0.95)
        context.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.3)))

        // Steam: a soft wide wisp with a finer one inside it
        guard warmth > 0.01 else { return }
        for strand in 0..<3 {
            let i = Double(strand)
            var path = Path()
            for step in 0...22 {
                let p = Double(step) / 22
                let sway = sin(p * 5 - time * 1.8 + i * 1.9) * 0.028 * w * (0.35 + p)
                let point = CGPoint(x: (0.265 + 0.145 * i) * w + sway, y: (0.295 - 0.25 * p * warmth) * h)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let strength = (0.55 + 0.2 * sin(time * 1.1 + i * 2)) * warmth * (1 - pour)
            let tint = bold > 1 ? ink : theme.accent
            let fade = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [tint.opacity(0), tint.opacity(strength), tint.opacity(0)]),
                startPoint: CGPoint(x: 0, y: 0.31 * h), endPoint: CGPoint(x: 0, y: 0.03 * h))
            var soft = context
            soft.addFilter(.blur(radius: 0.02 * w))
            soft.stroke(path, with: fade, style: StrokeStyle(lineWidth: 0.055 * w, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: fade, style: StrokeStyle(lineWidth: 0.026 * w * bold, lineCap: .round, lineJoin: .round))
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

    private static func wave(in rect: CGRect, surface: CGFloat, height: CGFloat, phase: Double, closed: Bool = true) -> Path {
        var path = Path()
        if closed { path.move(to: CGPoint(x: rect.minX, y: rect.maxY)) }
        for step in 0...24 {
            let p = Double(step) / 24
            let point = CGPoint(x: rect.minX + rect.width * p, y: surface + sin(p * 6.5 + phase) * height)
            if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
        }
        guard closed else { return path }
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
        image.accessibilityDescription = appName
        return image
    }
}
