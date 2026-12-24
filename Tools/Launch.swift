// Films the real panel, with the real model, and turns it into the launch video. Run with: bash Tools/launch.sh <video.mp4> [short]

import AVFoundation
import SwiftUI

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// What happened when, in seconds from the first frame.
struct Take { var frames: [(time: Double, height: CGFloat)] = []; var marks: [String: Double] = [:] }

@main
@MainActor
struct Launch {
    static let work = URL(fileURLWithPath: CommandLine.arguments[1]), movie = URL(fileURLWithPath: CommandLine.arguments[2])
    static let short = CommandLine.arguments.last == "short"
    static let panel = CGSize(width: 320, height: 600)

    static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        Lid.rehearsing = true
        let take = await film()
        print("filmed \(take.frames.count) frames in \(String(format: "%.1f", take.frames.last!.time)) s; marks \(take.marks.sorted { $0.value < $1.value })")
        try await cut(take)
    }

    // MARK: Filming

    static func film() async -> Take {
        let suite = "launch-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let today = Calendar.current.startOfDay(for: Date())
        let star = CaffeineModel(defaults: UserDefaults(suiteName: suite)!, readBattery: { Battery(percent: 82, charging: false) },
                                 sleeps: { [SleepSpan(from: today - 3480, to: today + 7.25 * 3600, why: "the lid was closed")] }, turnScreenOff: {})
        star.notificationsOn = false
        star.panelOpened()
        star.panelVisible = false
        var height: CGFloat = 460
        let host = NSHostingView(rootView: PanelView(model: star)
            .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
            .onPreferenceChange(HeightKey.self) { height = $0 }
            .frame(width: panel.width, height: panel.height, alignment: .top)
            .background(Color(hex: 0x1E1F21)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: panel), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        window.alphaValue = 0.02            // there, but not in anyone's way
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        func nap(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        await nap(0.6)

        var take = Take()
        let began = Date(), files = DispatchQueue(label: "files", attributes: .concurrent), group = DispatchGroup()
        var rolling = true
        let camera = Task { @MainActor in
            while rolling {
                let time = Date().timeIntervalSince(began)
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 1800, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                           isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = panel
                host.cacheDisplay(in: host.bounds, to: rep)
                let file = work.appendingPathComponent("\(take.frames.count).jpg")
                take.frames.append((time, height))
                nonisolated(unsafe) let picture = rep
                files.async(group: group) { try! picture.representation(using: .jpeg, properties: [.compressionFactor: 0.95])!.write(to: file) }
                await nap(max(0.002, 1 / 30 - (Date().timeIntervalSince(began) - time)))
            }
        }
        func mark(_ name: String) { take.marks[name] = Date().timeIntervalSince(began) }
        func ask(_ text: String) async {
            for end in text.indices { star.asking = String(text[...end]); await nap(text[end] == " " ? 0.06 : 0.042) }
            await nap(0.35)
            if let problem = await star.submit(text) { print("PROBLEM: \(problem)") }
            print("\(text) => \(star.plan.map { $0.lines().map(\.text).joined(separator: " / ") } ?? star.reply ?? "-")")
        }

        await nap(0.3); star.panelVisible = true; mark("open")
        await nap(1.5); star.turnOn(minutes: 480); mark("pour")
        await nap(short ? 2.6 : 3.4); mark("say"); await ask(short ? "until my swift build ends" : "until my swift build ends, 2 hours max")
        mark("plan"); await nap(short ? 1.8 : 2.6); mark("start")
        let planned = star.plan?.wait, problem = await star.startPlan()
        guard problem == nil, planned != nil, star.endDate == nil else { fatalError("Start didn't start: \(String(describing: planned)), \(problem ?? "no problem"), \(star.status)") }
        star.asking = ""
        if short {
            await nap(1.4); mark("lid"); await nap(1.0); star.lidMode = true; mark("shut"); await nap(1.5); mark("end"); await nap(0.8)
        } else {
        await nap(2.8); mark("why"); await ask("did my Mac sleep last night?")
        mark("answer"); await nap(3.0); star.asking = ""; star.cancelPlan()
        await nap(0.5); mark("do"); await ask("stop at 30% battery")
        mark("done"); await nap(2.0); star.asking = ""; star.cancelPlan()
        await nap(0.6); mark("lid"); await nap(1.1); star.lidMode = true; mark("shut")
        await nap(1.7); mark("drinks")
        for theme in [Theme.espresso, .cherry, .blueberry, .matcha] { withAnimation(.easeInOut(duration: 0.3)) { star.theme = theme }; await nap(0.75) }
        await nap(0.5); mark("end"); await nap(0.8)
        }
        rolling = false
        await camera.value
        await withCheckedContinuation { done in group.notify(queue: .main) { done.resume() } }
        star.turnOff()
        window.orderOut(nil)
        return take
    }

    // MARK: Cutting

    static let size = CGSize(width: 1080, height: 1350), rate = 60.0, turn = short ? 1.65 : 2.3, intro = turn + (short ? 1.4 : 2.0)

    static func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }
    static func spring(_ x: Double) -> Double { x <= 0 ? 0 : 1 - exp(-7 * x) * cos(5 * x) }
    static func ink(_ hex: UInt32, _ alpha: Double = 1) -> NSColor { NSColor(hex: hex).withAlphaComponent(alpha) }

    /// One line, centered, whose words rise into place one after another.
    static func words(_ text: String, size: CGFloat, weight: NSFont.Weight = .bold, y: CGFloat, color: NSColor, age: Double, left: Double = 99, gap: Double = 0.07) {
        let base = NSFont.systemFont(ofSize: size, weight: weight)
        let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
        let out = ease(left / 0.25)
        var x = (Self.size.width - (text as NSString).size(withAttributes: [.font: font]).width) / 2
        for (i, word) in text.split(separator: " ").enumerated() {
            let part = String(word) + " ", here = ease((age - Double(i) * gap) / 0.38)
            (part as NSString).draw(at: NSPoint(x: x, y: y + 26 * (1 - here) - 14 * (1 - out)),
                                    withAttributes: [.font: font, .foregroundColor: color.withAlphaComponent(color.alphaComponent * here * out)])
            x += (part as NSString).size(withAttributes: [.font: font]).width
        }
    }

    static func cut(_ take: Take) async throws {
        let m = take.marks
        let captions: [(from: String, to: String, title: String, line: String)] = short ? [
            ("open", "pour", "Pick a time.", "One click in the menu bar."), ("pour", "say", "It pours the coffee.", "One shot for every hour awake."),
            ("say", "plan", "Or just say it.", "The AI runs on your Mac."), ("plan", "lid", "It checks with you first.", "Then keeps your Mac awake."),
            ("lid", "end", "Shut the lid.", "Your work keeps going."),
        ] : [
            ("open", "pour", "Pick a time.", "One click in the menu bar."), ("pour", "say", "It pours the coffee.", "One shot for every hour awake."),
            ("say", "plan", "Or just say it.", "In your own words."), ("plan", "why", "It checks with you first.", "Then keeps your Mac awake."),
            ("why", "do", "Ask it what happened.", "It looks at what your Mac recorded."), ("do", "lid", "Tell it what to do.", "It does it, right away."),
            ("lid", "drinks", "Shut the lid.", "Your work keeps going."), ("drinks", "end", "Make it yours.", "Five flavors."),
        ]
        // Where the camera looks: panel width in pixels, and how far down the panel to start
        let shots: [(at: String, width: Double, down: Double)] = [("open", 640, 0), ("pour", 800, 0), ("say", 800, 0), ("start", 700, 0), ("why", 800, 0), ("lid", 640, 0), ("drinks", 610, 0)]
        let icon = NSImage(contentsOf: URL(fileURLWithPath: "assets/icon.png"))!
        let arrow = NSCursor.arrow.image
        let end = intro + m["end"]!, total = end + (short ? 3.6 : 4.6)

        try? FileManager.default.removeItem(at: movie)
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                                        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 24_000_000, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel, AVVideoMaxKeyFrameIntervalKey: 120],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        var shown = -1, height = 460.0
        var picture: NSImage?
        for number in 0..<Int(total * rate) {
            let now = Double(number) / rate, t = now - intro
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 2_000_000) }
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
                CVPixelBufferLockBaseAddress(buffer!, [])
                defer { CVPixelBufferUnlockBaseAddress(buffer!, []) }
                let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer!), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                context.interpolationQuality = .high

                // Backdrop: dark at first, green once there's caffeine
                let lit = ease((now - turn) / (short ? 0.7 : 1.2))
                NSGradient(starting: ink(0x0A0D0C), ending: ink(0x050706))!.draw(in: CGRect(origin: .zero, size: size), angle: 90)
                NSGradient(colors: [ink(0x1D4A34, lit), ink(0x081A12, lit)])!.draw(in: CGRect(origin: .zero, size: size), angle: 70)
                let glow = CGPoint(x: 540 + 160 * sin(now * 0.35), y: 640 + 120 * cos(now * 0.28))
                context.drawRadialGradient(CGGradient(colorsSpace: nil, colors: [ink(0x9AD873, 0.20 * lit).cgColor, ink(0x9AD873, 0).cgColor] as CFArray, locations: nil)!,
                                           startCenter: glow, startRadius: 0, endCenter: glow, endRadius: 780, options: [])

                // Opening
                if now < intro + 0.3 {
                    let left = turn + 0.05 - now, head = short ? 2.0 : 0      // the short one opens with its words already there
                    words("Your Mac falls asleep", size: 84, y: 540, color: ink(0xF3F7F1), age: now + head - 0.1, left: left)
                    words("in the middle of your build.", size: 72, y: 648, color: ink(0xF3F7F1, 0.6), age: now + head - 0.5, left: left)
                    words("So I gave mine", size: 92, y: 520, color: ink(0xF3F7F1), age: now - turn - (short ? 0.1 : 0.25), left: intro + 0.1 - now)
                    words("some caffeine.", size: 108, y: 632, color: ink(0xB4DC82), age: now - turn - (short ? 0.25 : 0.5), left: intro + 0.1 - now)
                }

                // The panel
                let leaving = ease((now - end) / 0.45)
                if t > 0, leaving < 1 {
                    let index = max(0, (take.frames.firstIndex { $0.time > t } ?? take.frames.count) - 1)
                    if index != shown { picture = NSImage(contentsOf: work.appendingPathComponent("\(index).jpg")); shown = index }
                    height += (Double(take.frames[index].height) - height) * 0.15
                    var width = shots[0].width
                    for shot in shots.dropFirst() where m[shot.at] != nil { width += (shot.width - width) * ease((t - m[shot.at]!) / 0.9) }
                    let arrive = spring((t - m["open"]! + 0.35) / 0.9), scale = width / panel.width * (0.94 + 0.06 * arrive) * (1 - 0.06 * leaving)
                    let frame = CGRect(x: (size.width - panel.width * scale) / 2, y: 292 + 90 * (1 - arrive), width: panel.width * scale, height: height * scale)
                    let shape = NSBezierPath(roundedRect: frame, xRadius: 15 * scale, yRadius: 15 * scale)
                    context.saveGState()
                    context.setAlpha(min(1, max(0, arrive)) * (1 - leaving))
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    context.saveGState()
                    context.setShadow(offset: CGSize(width: 0, height: -26), blur: 80, color: ink(0x000000, 0.6).cgColor)
                    ink(0x1E1F21).setFill()
                    shape.fill()
                    context.restoreGState()
                    context.saveGState()
                    shape.addClip()
                    picture?.draw(in: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: panel.height * scale), from: .zero, operation: .sourceOver,
                                  fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                    context.restoreGState()
                    ink(0xFFFFFF, 0.14).setStroke()
                    shape.lineWidth = 2
                    shape.stroke()

                    // The pointer: on Start, then on the lid switch
                    for (mark, spot, from) in [("pour", CGPoint(x: 241, y: 244), CGPoint(x: 330, y: 400)), ("start", CGPoint(x: 268, y: short ? 120 : 152), CGPoint(x: 330, y: 330)), ("shut", CGPoint(x: 62, y: 322), CGPoint(x: 200, y: 470))] {
                        let since = t - m[mark]!
                        guard since > -1.0, since < 0.8 else { continue }
                        let way = ease((since + 0.95) / 0.75), dip = since > -0.08 && since < 0.1 ? 0.88 : 1.0
                        let x = from.x + (spot.x - from.x) * way, y = from.y + (spot.y - from.y) * way + 14 * sin(way * .pi)
                        let point = CGPoint(x: frame.minX + x * scale, y: frame.minY + y * scale)
                        if since > 0, since < 0.45 {
                            let r = 14 + 60 * ease(since / 0.45)
                            ink(0xFFFFFF, 0.5 * (1 - since / 0.45)).setStroke()
                            let ring = NSBezierPath(ovalIn: CGRect(x: point.x - r, y: point.y - r, width: 2 * r, height: 2 * r))
                            ring.lineWidth = 4
                            ring.stroke()
                        }
                        let tall = 2.5 * dip
                        arrow.draw(in: CGRect(x: point.x - NSCursor.arrow.hotSpot.x * tall, y: point.y - NSCursor.arrow.hotSpot.y * tall, width: arrow.size.width * tall, height: arrow.size.height * tall),
                                   from: .zero, operation: .sourceOver, fraction: ease((since + 1.0) / 0.2) * ease((0.8 - since) / 0.25), respectFlipped: true, hints: nil)
                    }
                    context.endTransparencyLayer()
                    context.restoreGState()
                    // The panel runs off the bottom softly when the camera is close
                    NSGradient(starting: ink(0x0B2218, 0), ending: ink(0x0B2218, 0.96 * (1 - leaving)))!.draw(in: CGRect(x: 0, y: 1230, width: size.width, height: 120), angle: 90)
                    for caption in captions {
                        let age = t - m[caption.from]!, left = m[caption.to]! - t
                        guard age > 0, left > 0 else { continue }
                        words(caption.title, size: 74, y: 98, color: ink(0xF6FBF2), age: age, left: left)
                        words(caption.line, size: 40, weight: .medium, y: 192, color: ink(0xCBE8BF, 0.85), age: age - 0.18, left: left, gap: 0.04)
                    }
                }

                // Closing
                let last = now - end - 0.3
                if last > 0 {
                    let pop = spring(last / 0.8), side = 330 * pop
                    icon.draw(in: CGRect(x: 540 - side / 2, y: 445 - side / 2, width: side, height: side), from: .zero, operation: .sourceOver, fraction: ease(last / 0.25), respectFlipped: true, hints: nil)
                    words("Caffeine", size: 124, y: 632, color: ink(0xF6FBF2), age: last - 0.25)
                    words("AI that keeps your Mac awake.", size: 56, weight: .semibold, y: 790, color: ink(0xB4DC82), age: last - 0.45)
                    words("Private, on your Mac. Free and open source.", size: 37, weight: .medium, y: 880, color: ink(0xF6FBF2, 0.7), age: last - 0.8, gap: 0.04)
                    words("github.com/Iamishfaq07/caffeine-mac", size: 37, weight: .semibold, y: 1010, color: ink(0xF6FBF2), age: last - 1.2)
                }
                NSGraphicsContext.current?.flushGraphics()
                if !adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(number), timescale: CMTimeScale(rate))) { throw writer.error ?? CancellationError() }
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        print("wrote \(movie.path): \(String(format: "%.1f", total)) s, status \(writer.status.rawValue)")
    }
}
