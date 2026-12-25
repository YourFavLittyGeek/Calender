import Foundation

/// A color as numbers, so that its contrast can be calculated and tested.
struct RGB: Equatable {
    var red: Double, green: Double, blue: Double

    init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

    init(_ value: UInt32) {
        self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }

    /// From "#RRGGBB".
    init?(hex: String) {
        guard hex.count == 7, hex.hasPrefix("#"), let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        self.init(value)
    }

    private var luminance: Double {
        func linear(_ part: Double) -> Double { part <= 0.04045 ? part / 12.92 : pow((part + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// From 1 to 21, as WCAG defines it.
    func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This color, moved toward black or white only as far as text needs to be readable on all of `surfaces`.
    func readable(on surfaces: [RGB], isDark: Bool) -> RGB {
        func mixed(_ share: Double) -> RGB {
            func part(_ value: Double) -> Double { value + ((isDark ? 1 : 0) - value) * share }
            return RGB(red: part(red), green: part(green), blue: part(blue))
        }
        let shares = stride(from: 0, through: 1, by: 0.02).map(mixed)
        return shares.first { color in surfaces.allSatisfy { color.contrast(with: $0) >= 4.5 } } ?? mixed(1)
    }
}

/// The colors of the app, each for the light and the dark theme.
struct Tone: Equatable {
    let light: RGB, dark: RGB

    init(light: UInt32, dark: UInt32) { (self.light, self.dark) = (RGB(light), RGB(dark)) }

    /// The stored color of an area or project. It may be too light or too dark for text in one of the themes.
    init(stored hex: String) {
        if let accent = Self.accents.first(where: { $0.dark == RGB(hex: hex) }) {
            self = accent
        } else {
            let color = RGB(hex: hex) ?? RGB(0x808080)
            light = color.readable(on: [Self.page.light, Self.card.light], isDark: false)
            dark = color.readable(on: [Self.page.dark, Self.card.dark], isDark: true)
        }
    }

    // Surfaces: warm paper and true black
    static let page = Tone(light: 0xF8F7F4, dark: 0x000000)
    static let card = Tone(light: 0xFFFFFF, dark: 0x0D0D0F)

    // Accents
    static let cobalt = Tone(light: 0x1D4ED8, dark: 0x3B82F6)
    static let sage = Tone(light: 0x047857, dark: 0x10B981)
    static let violet = Tone(light: 0x6D28D9, dark: 0x8B5CF6)
    /// Conflicts and warnings.
    static let amber = Tone(light: 0xB45309, dark: 0xF59E0B)
    /// Only for what is overdue or destructive.
    static let crimson = Tone(light: 0xB91C1C, dark: 0xEF4444)
    static let accents = [cobalt, sage, violet, amber, crimson]
}
