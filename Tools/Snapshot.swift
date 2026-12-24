// Renders the real panel to PNG files for the README and for checking the design in CI.
// Not part of the app. Run with: bash Tools/snapshot.sh <folder>

import AppKit
import SwiftUI

@main
@MainActor
struct Snapshot {
    static let folder = URL(fileURLWithPath: CommandLine.arguments[1])
    static var suites: [String] = []

    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        print("kernel accepts the lid flag: on \(Lid.hold(true)), off \(Lid.hold(false))")

        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            save(PanelView(model: model()), dark, "off-\(mode)")
            save(PanelView(model: model(setUp: timer)), dark, "timer-\(mode)")
            save(PanelView(model: model(setUp: { $0.autoOnCharger = true; $0.addApp("com.apple.finder") }), page: .automatic), dark, "automatic-\(mode)")
            save(PanelView(model: model(), page: .settings), dark, "settings-\(mode)")
        }
        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            let asked = model(intelligence: pretend)
            finish { check(await asked.submit("Keep going till 6 with the lid closed, but stop at 20% battery") == nil, "a sentence becomes a plan") }
            check(asked.plan?.lidClosed == true && asked.plan?.batteryCutoff == 20 && asked.status == .off, "nothing starts before a yes")
            save(PanelView(model: asked), dark, "plan-\(mode)")
            finish { check(await asked.startPlan() == nil, "the plan starts") }
            check(asked.lidMode && asked.batteryCutoff == 20 && asked.endDate != nil && asked.status.isAwake, "the plan does what it says")
            asked.turnOff()

            let watching = model(intelligence: pretend, window: { exportWindow(["Exporting 41%"]) }) { $0.spotJobs = true }
            finish { check(await watching.watchWindow() == nil, "watches a window") }
            save(PanelView(model: watching, page: .automatic), dark, "window-\(mode)")
            watching.turnOff()

            let offered = model(intelligence: pretend, setUp: { $0.offer(Job(pid: 1, name: "ffmpeg", isApp: false, cores: 4)) })
            save(PanelView(model: offered), dark, "offer-\(mode)")
        }
        checkIntelligence()
        for theme in Theme.allCases { save(PanelView(model: model(theme, setUp: timer)), true, "theme-\(theme.rawValue)") }

        let icons = HStack(spacing: 14) {
            ForEach([0, 0.3, 0.65, 1], id: \.self) { level in
                Image(nsImage: MenuCup.image(level: level, steam: level > 0, tint: level == 0.65 ? Theme.matcha.accentNS : nil))
            }
        }.padding(12)
        save(icons, false, "menubar-light")
        save(icons, true, "menubar-dark")
        film()

        // Leave the Mac as we found it: the models above really did hold the lid flag.
        Lid.recheck()
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
        exit(failed ? 1 : 0)
    }

    // MARK: Checks that need a Mac but not Apple Intelligence, which CI machines don't have

    static func check(_ passed: Bool, _ what: String) {
        print(passed ? "ok: \(what)" : "FAIL: \(what)")
        if !passed { failed = true }
    }
    static var failed = false

    static func finish(_ work: @escaping () async -> Void) {
        var done = false
        Task { await work(); done = true }
        while !done { RunLoop.main.run(until: Date() + 0.02) }
    }

    /// Stands in for the model.
    static let pretend = Intelligence(
        understand: { _, _ in Picked(time: "till 6") },
        jobThatEnds: { $0.first },
        state: { _, words in words.contains("Done") ? .finished : .working })

    /// A window that says each of these in turn, as real pictures for the real text recognition.
    static func exportWindow(_ says: [String]) -> ChosenWindow {
        var looks = 0
        return ChosenWindow(name: "HandBrake", title: "", look: {
            defer { looks += 1 }
            return readPicture(picture(of: says[min(looks, says.count - 1)]))
        }, isGone: { false }, letGo: {})
    }

    static func picture(of text: String) -> CGImage {
        let context = CGContext(data: nil, width: 1200, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 1200, height: 400).fill()
        (text as NSString).draw(at: NSPoint(x: 80, y: 180), withAttributes: [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black])
        NSGraphicsContext.current = nil
        return context.makeImage()!
    }

    static func checkIntelligence() {
        print("Apple Intelligence here: \(Intelligence.onDevice == nil ? "no, \(Intelligence.whyNot)" : "yes")")
        let words = readPicture(picture(of: "Exporting movie 41%"))?.text ?? "nothing"
        check(words.contains("41%"), "reads a window: \(words)")
        check(readPicture(picture(of: "")) == nil, "a blank window says nothing")

        let export = model(intelligence: pretend, window: { exportWindow(["Exporting 41%", "Exporting 80%", "Done"]) })
        finish { _ = await export.watchWindow() }
        check(export.status == .awake(.window("HandBrake")), "awake while the export runs")
        let deadline = Date() + 20
        while export.status != .off, Date() < deadline { RunLoop.main.run(until: Date() + 0.05) }
        check(export.status == .off && export.watchedWindow == nil, "off when the export is done")

        let names = knownApps().map(\.name)
        check(names.contains("TextEdit") && names.contains("Finder"), "finds apps (\(names.count))")

        guard !Edition.isStore else { return }
        // Started by a shell that exits, or it would count as ours.
        finish { _ = await run("/bin/bash", ["-c", "/usr/bin/yes >/dev/null 2>&1 & sleep 3"]) }
        var job: Job?
        finish { job = await currentJobs()?.first { $0.name == "yes" } }
        check((job?.cores ?? 0) > 0.3, "sees a busy job: \(String(describing: job))")
        guard let job = job else { return }
        var watch = JobWatch(job), over = true
        finish { over = watch.isOver(await currentJobs() ?? [], at: Date()) }
        check(!over, "the job is still running")
        kill(job.pid, SIGKILL)
        usleep(300_000)
        finish { over = watch.isOver(await currentJobs() ?? [job], at: Date()) }
        check(over, "the job is over once it ends")
    }

    static func model(_ theme: Theme = .matcha, intelligence: Intelligence? = nil,
                      window: @escaping () async throws -> ChosenWindow? = { nil }, setUp: (CaffeineModel) -> Void = { _ in }) -> CaffeineModel {
        let suite = "snapshot-\(UUID().uuidString)"
        suites.append(suite)
        let model = CaffeineModel(defaults: UserDefaults(suiteName: suite)!,
                                  readBattery: { Battery(percent: 76, charging: false) },
                                  intelligence: { intelligence }, pickWindow: window, lookInterval: 0.2)
        model.theme = theme
        // Only a real app may send notifications, and these models would try to.
        if intelligence != nil { model.notificationsOn = false }
        setUp(model)
        model.panelVisible = true
        return model
    }

    static func timer(_ model: CaffeineModel) {
        let now = Date()
        model.lidMode = true
        model.begin(from: now - 1062, until: now + 2538, preset: 60)
    }

    /// A short run through the panel, one PNG per frame, for the README animation.
    static func film() {
        let star = model(setUp: { $0.panelVisible = true })
        let (window, host) = stage(PanelView(model: star), dark: true)
        let script: [Int: () -> Void] = [
            8: { star.turnOn(minutes: 60) }, 26: { star.lidMode = true }, 38: { star.turnOn(minutes: 240) },
            50: { withAnimation { star.theme = .blueberry } }, 60: { withAnimation { star.theme = .cherry } },
            70: { withAnimation { star.theme = .matcha } }, 80: { star.turnOff(); star.lidMode = false },
        ]
        for frame in 0..<92 {
            script[frame]?()
            let next = Date() + 0.08
            capture(host, "film-" + String(format: "%03d", frame))
            RunLoop.main.run(until: next)
        }
        window.orderOut(nil)
    }

    static func save<Content: View>(_ view: Content, _ dark: Bool, _ name: String) {
        let (window, host) = stage(view, dark: dark)
        RunLoop.main.run(until: Date() + 0.8)
        capture(host, name)
        print("\(name): \(Int(host.bounds.width / 2))x\(Int(host.bounds.height / 2))")
        window.orderOut(nil)
    }

    /// Puts the view in a real window at twice its size, because CI displays aren't Retina.
    static func stage<Content: View>(_ view: Content, dark: Bool) -> (NSWindow, NSView) {
        let size = NSHostingView(rootView: view).fittingSize
        let host = NSHostingView(rootView: view
            .background(Color(light: 0xF6F6F6, dark: 0x1E1F21))
            .frame(width: size.width, height: size.height)
            .scaleEffect(2, anchor: .topLeading)
            .frame(width: size.width * 2, height: size.height * 2, alignment: .topLeading))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: size.width * 2, height: size.height * 2),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        return (window, host)
    }

    static func capture(_ host: NSView, _ name: String) {
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
    }
}
