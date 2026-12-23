// Renders the real panel to PNG files for the README and for checking the design in CI.
// Not part of the app. Run with: bash Tools/snapshot.sh <folder>

import AppKit
import SwiftUI

@main
struct Snapshot {
    @MainActor
    static func main() {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        func model(_ theme: Theme = .matcha, set up: (CaffeineModel) -> Void) -> CaffeineModel {
            let suite = "snapshot-\(UUID().uuidString)"
            let model = CaffeineModel(defaults: UserDefaults(suiteName: suite)!, readBattery: { Battery(percent: 76, charging: false) })
            model.theme = theme
            model.clickToToggle = true
            up(model)
            model.panelVisible = true
            return model
        }
        func timer(_ model: CaffeineModel) {
            let now = Date()
            model.lidMode = true
            model.begin(from: now - 1062, until: now + 2538, preset: 60)
        }

        for dark in [false, true] {
            let mode = dark ? "dark" : "light"
            save(PanelView(model: model { _ in }), dark, folder, "off-\(mode)")
            save(PanelView(model: model(set: timer)), dark, folder, "timer-\(mode)")
            save(PanelView(model: model { $0.autoOnCharger = true; $0.addApp("com.apple.finder") }, page: .automatic), dark, folder, "automatic-\(mode)")
            save(PanelView(model: model { _ in }, page: .settings), dark, folder, "settings-\(mode)")
        }
        for theme in Theme.allCases { save(PanelView(model: model(theme, set: timer)), theme != .espresso, folder, "theme-\(theme.rawValue)") }

        let icons = HStack(spacing: 14) {
            ForEach([0, 0.3, 0.65, 1], id: \.self) { level in
                Image(nsImage: MenuCup.image(level: level, steam: level > 0, tint: level == 0.65 ? Theme.matcha.accentNS : nil))
            }
        }.padding(12)
        save(icons, false, folder, "menubar-light")
        save(icons, true, folder, "menubar-dark")
        exit(0)
    }

    @MainActor
    static func save<Content: View>(_ view: Content, _ dark: Bool, _ folder: URL, _ name: String) {
        let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date() + 1.2)
        let size = host.fittingSize
        window.setContentSize(size)
        host.layoutSubtreeIfNeeded()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        rep.size = size
        host.cacheDisplay(in: host.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name + ".png"))
        print("\(name): \(Int(size.width))x\(Int(size.height))")
        window.orderOut(nil)
    }
}
