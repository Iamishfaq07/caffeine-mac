// Draws the app icon from the cup in the panel. Run with: bash Tools/icon.sh

import AppKit
import SwiftUI

private struct AppIcon: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            shape.fill(LinearGradient(colors: [Color(hex: 0x3B8A5F), Color(hex: 0x1C5239), Color(hex: 0x0B2A1D)], startPoint: .topLeading, endPoint: .bottomTrailing))
            shape.fill(RadialGradient(colors: [Color(hex: 0xC9F08E).opacity(0.34), .clear], center: UnitPoint(x: 0.44, y: 0.62), startRadius: 0, endRadius: 430))
            shape.fill(LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center))
            CupView(level: 0.72, warmth: 1, moving: false, theme: .matcha, ink: Color(hex: 0xF6FCEE), bold: 1.65).frame(width: 660, height: 660).offset(x: 14, y: -22)
            shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.04), .black.opacity(0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 5)
        }
        .frame(width: 824, height: 824)
        .frame(width: 1024, height: 1024)
        .background(Canvas { context, _ in
            context.addFilter(.blur(radius: 16))
            context.fill(Path(roundedRect: CGRect(x: 104, y: 114, width: 816, height: 816), cornerRadius: 186, style: .continuous), with: .color(.black.opacity(0.45)))
        })
    }
}

@main
struct Icon {
    @MainActor static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        NSApplication.shared.setActivationPolicy(.prohibited)
        let view = NSHostingView(rootView: AppIcon())
        view.frame = NSRect(x: 0, y: 0, width: 1024, height: 1024)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = view
        RunLoop.main.run(until: Date() + 0.5)
        let large = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        large.size = view.bounds.size
        view.cacheDisplay(in: view.bounds, to: large)
        for (name, side) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                             ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
            let small = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                         isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: small)
            NSGraphicsContext.current!.imageInterpolation = .high
            large.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.current!.flushGraphics()
            try small.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("icon_\(name).png"))
        }
    }
}
