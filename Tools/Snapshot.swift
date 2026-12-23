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
            save(PanelView(model: model { $0.autoOnCharger = true; $0.addApp("com.apple.finder") }, page: .automatic), dark, "automatic-\(mode)")
            save(PanelView(model: model(), page: .settings), dark, "settings-\(mode)")
        }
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
        exit(0)
    }

    static func model(_ theme: Theme = .matcha, setUp: (CaffeineModel) -> Void = { _ in }) -> CaffeineModel {
        let suite = "snapshot-\(UUID().uuidString)"
        suites.append(suite)
        let model = CaffeineModel(defaults: UserDefaults(suiteName: suite)!,
                                  readBattery: { Battery(percent: 76, charging: false) })
        model.theme = theme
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
        let star = model { $0.panelVisible = true }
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
