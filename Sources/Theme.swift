// Colours and icon choices.

import SwiftUI

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }

    init(light: UInt32, dark: UInt32) { self.init(nsColor: NSColor(light: light, dark: dark)) }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }

    convenience init(light: UInt32, dark: UInt32) {
        self.init(name: nil) { appearance in
            NSColor(hex: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        }
    }
}

/// What's in the cup. Each theme colours the drink, the controls and the menu bar icon.
enum Theme: String, CaseIterable, Identifiable {
    case matcha, espresso, cherry, blueberry, charcoal

    var id: Self { self }
    var name: String { rawValue.capitalized }

    private var accentHex: (light: UInt32, dark: UInt32) {
        switch self {
        case .matcha: return (0x2F7A4D, 0x8FD69A)
        case .espresso: return (0x935525, 0xE2A66B)
        case .cherry: return (0xB8324F, 0xFF8FA3)
        case .blueberry: return (0x4B54C8, 0xA3ACFF)
        case .charcoal: return (0x3A3D42, 0xD7DADF)
        }
    }

    var accent: Color { Color(nsColor: accentNS) }
    var accentNS: NSColor { NSColor(light: accentHex.light, dark: accentHex.dark) }

    /// Text and symbols on top of `accent`.
    var onAccent: Color { Color(light: 0xFFFFFF, dark: 0x15171A) }

    /// The drink, from its surface down.
    var drink: (top: Color, bottom: Color) {
        switch self {
        case .matcha: return (Color(hex: 0xB4DC82), Color(hex: 0x4C9A5B))
        case .espresso: return (Color(hex: 0xC4834A), Color(hex: 0x5A3118))
        case .cherry: return (Color(hex: 0xFF9A8F), Color(hex: 0xC2304F))
        case .blueberry: return (Color(hex: 0xA6B0FF), Color(hex: 0x4650C4))
        case .charcoal: return (Color(hex: 0xA3A9B2), Color(hex: 0x4A4F57))
        }
    }
}

enum IconStyle: String, CaseIterable, Identifiable {
    case cup, bolt, eye, sun

    var id: Self { self }

    /// SF Symbol name. The cup is drawn by `MenuCup` instead, so that it can show how much time is left.
    var symbol: String {
        switch self {
        case .cup: return "cup.and.saucer"
        case .bolt: return "bolt"
        case .eye: return "eye"
        case .sun: return "sun.max"
        }
    }
}
