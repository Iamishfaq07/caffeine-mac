// Makes the pictures in assets/ from the real panel, rendered by Tools/snapshot.sh. Run with: bash Tools/pictures.sh

import AppKit
import ImageIO
import UniformTypeIdentifiers

let panels = URL(fileURLWithPath: CommandLine.arguments[1]), assets = URL(fileURLWithPath: CommandLine.arguments[2])

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

func picture(_ url: URL) -> NSBitmapImageRep { NSBitmapImageRep(data: try! Data(contentsOf: url))! }
func panel(_ name: String) -> NSBitmapImageRep { picture(panels.appendingPathComponent(name + ".png")) }

func draw(_ width: Int, _ height: Int, _ work: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current!.imageInterpolation = .high
    work()
    NSGraphicsContext.current!.flushGraphics()
    return rep
}

func save(_ rep: NSBitmapImageRep, _ name: String) {
    try! rep.representation(using: .png, properties: [:])!.write(to: assets.appendingPathComponent(name))
}

/// A panel with rounded corners and a shadow, `width` wide, centered on a point.
func place(_ image: NSBitmapImageRep, width: CGFloat, center: NSPoint, shadow alpha: CGFloat) {
    let height = width * CGFloat(image.pixelsHigh) / CGFloat(image.pixelsWide), radius = width * 0.045
    let frame = NSRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    let shape = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(alpha)
    shadow.shadowBlurRadius = width * 0.09
    shadow.shadowOffset = NSSize(width: 0, height: -width * 0.03)
    shadow.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    image.draw(in: frame)
    NSGraphicsContext.restoreGraphicsState()
}

func write(_ text: String, size: CGFloat, weight: NSFont.Weight, _ ink: UInt32, at point: NSPoint) {
    (text as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color(ink)])
}

save(draw(2560, 1280) {
    NSGradient(starting: color(0x22543B), ending: color(0x0B1F16))!.draw(in: NSRect(x: 0, y: 0, width: 2560, height: 1280), angle: -35)
    picture(assets.appendingPathComponent("icon.png")).draw(in: NSRect(x: 141, y: 751, width: 288, height: 288), from: .zero,
                                                              operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
    write("Caffeine", size: 190, weight: .bold, 0xF3FAEA, at: NSPoint(x: 162, y: 535))
    write("AI that keeps your Mac awake.", size: 64, weight: .regular, 0xCBE8BF, at: NSPoint(x: 170, y: 425))
    write("Even with the lid closed.", size: 64, weight: .regular, 0xCBE8BF, at: NSPoint(x: 170, y: 340))
    place(panel("plan-dark"), width: 660, center: NSPoint(x: 1944, y: 640), shadow: 0.5)
}, "banner.png")

let light = panel("timer-light"), tall = 640 * light.pixelsHigh / light.pixelsWide + 220
save(draw(1600, tall) {
    for (x, back) in [(0, 0xCFE0CC), (800, 0x11271C)] as [(CGFloat, UInt32)] {
        color(back).setFill()
        NSRect(x: x, y: 0, width: 800, height: CGFloat(tall)).fill()
    }
    place(light, width: 640, center: NSPoint(x: 400, y: tall / 2), shadow: 0.25)
    place(panel("timer-dark"), width: 640, center: NSPoint(x: 1200, y: tall / 2), shadow: 0.5)
}, "light-dark.png")

let themes: [(String, UInt32)] = [("matcha", 0x1C3A2A), ("espresso", 0x3A2A1C), ("cherry", 0x3F1C27), ("blueberry", 0x1F2747), ("charcoal", 0x2A2C30)]
let row = 480 * light.pixelsHigh / light.pixelsWide + 160
save(draw(3000, row) {
    for (i, theme) in themes.enumerated() {
        color(theme.1).setFill()
        NSRect(x: i * 600, y: 0, width: 600, height: row).fill()
        place(panel("theme-" + theme.0), width: 480, center: NSPoint(x: i * 600 + 300, y: row / 2), shadow: 0.4)
    }
}, "themes.png")

let frames = try! FileManager.default.contentsOfDirectory(atPath: panels.path).filter { $0.hasPrefix("film-") }.sorted()
let film = CGImageDestinationCreateWithURL(assets.appendingPathComponent("demo.gif") as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(film, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (i, name) in frames.enumerated() {
    autoreleasepool {
        let frame = picture(panels.appendingPathComponent(name))
        let small = draw(600, 600 * frame.pixelsHigh / frame.pixelsWide) { frame.draw(in: NSRect(x: 0, y: 0, width: 600, height: 600 * frame.pixelsHigh / frame.pixelsWide)) }
        let delay = i == frames.count - 1 ? 1.2 : 0.08
        CGImageDestinationAddImage(film, small.cgImage!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary)
    }
}
CGImageDestinationFinalize(film)
