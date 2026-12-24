// Puts the real panel, rendered by Tools/snapshot.sh, on 2880 x 1800 App Store screenshots. See Store/screenshots.sh.

import AppKit

let panels = URL(fileURLWithPath: CommandLine.arguments[1]), out = URL(fileURLWithPath: CommandLine.arguments[2])
let canvas = NSSize(width: 2880, height: 1800)
let shots: [(name: String, title: String, text: String, panels: [String], top: UInt32, bottom: UInt32, dark: Bool)] = [
    ("1-timer", "Keep your Mac awake", "The cup drains as your timer runs down.", ["timer-dark"], 0x24422F, 0x101A14, true),
    ("2-automatic", "Turns on by itself", "While an app is open, on the charger, with a display or when your Mac is busy.", ["automatic-light"], 0xE9F4E2, 0xC4E0BB, false),
    ("3-colors", "Pick your drink", "Five colors, in light and dark mode.", ["theme-espresso", "theme-cherry", "theme-blueberry"], 0x2C2A3A, 0x131218, true),
    ("4-settings", "Set it up your way", "Battery limit, menu bar icon, shortcut and more.", ["settings-light"], 0xF6EBDD, 0xE6CFB2, false),
]

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

for shot in shots {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width), pixelsHigh: Int(canvas.height), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGradient(starting: color(shot.top), ending: color(shot.bottom))!.draw(in: NSRect(origin: .zero, size: canvas), angle: -90)

    let ink = shot.dark ? NSColor.white : color(0x1C1F1D)
    let center = NSMutableParagraphStyle()
    center.alignment = .center
    func write(_ text: String, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat, y: CGFloat) {
        var font = NSFont.systemFont(ofSize: size, weight: weight)
        if let rounded = font.fontDescriptor.withDesign(.rounded) { font = NSFont(descriptor: rounded, size: size) ?? font }
        (text as NSString).draw(in: NSRect(x: 100, y: y, width: canvas.width - 200, height: size * 1.4),
                                withAttributes: [.font: font, .foregroundColor: ink.withAlphaComponent(alpha), .paragraphStyle: center])
    }
    write(shot.title, size: 132, weight: .bold, alpha: 1, y: 1500)
    write(shot.text, size: 60, weight: .medium, alpha: 0.75, y: 1390)

    let images = shot.panels.map { NSBitmapImageRep(data: try! Data(contentsOf: panels.appendingPathComponent($0 + ".png")))! }
    let gap: CGFloat = 70, room = NSSize(width: canvas.width - 260, height: 1200)
    let width = images.reduce(0) { $0 + CGFloat($1.pixelsWide) }, height = CGFloat(images.map(\.pixelsHigh).max()!)
    let scale = min((room.width - gap * CGFloat(images.count - 1)) / width, room.height / height)
    var x = (canvas.width - width * scale - gap * CGFloat(images.count - 1)) / 2
    for image in images {
        let size = NSSize(width: CGFloat(image.pixelsWide) * scale, height: CGFloat(image.pixelsHigh) * scale)
        let frame = NSRect(x: x, y: 90 + (room.height - size.height) / 2, width: size.width, height: size.height)
        let shape = NSBezierPath(roundedRect: frame, xRadius: 44, yRadius: 44)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
        shadow.shadowBlurRadius = 70
        shadow.shadowOffset = NSSize(width: 0, height: -24)
        shadow.set()
        NSColor.black.setFill()
        shape.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSGraphicsContext.current!.imageInterpolation = .high
        image.draw(in: frame)
        NSGraphicsContext.restoreGraphicsState()
        x += size.width + gap
    }
    NSGraphicsContext.current!.flushGraphics()
    // The App Store wants no transparency, and JPEG has none.
    try! rep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])!.write(to: out.appendingPathComponent(shot.name + ".jpg"))
}
