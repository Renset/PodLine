import AppKit

/// How the light of a HomePod looks, as the user has set it up.
struct Light: Hashable {
    var glow = Glow.fruit, brightness = 1.0, saturation = 1.0, isOn = true
    /// macOS doesn't tell other apps the cover of the song, so the speaker gets a picture with these colours instead.
    var track: Track { Track(title: "Mac", artist: "PodLine", picture: Track.picture(glow.colors(brightness: brightness, saturation: saturation))) }
}

/// Sets of colours for the light on top of a HomePod.
enum Glow: String, CaseIterable, Identifiable {
    case fruit, sunset, candle, forest, ocean, aurora, neon, white
    var id: String { rawValue }
    var next: Glow { let all = Self.allCases; return all[(all.firstIndex(of: self)! + 1) % all.count] }

    var name: String {
        switch self {
        case .fruit: String(localized: "Fruit")
        case .sunset: String(localized: "Sunset")
        case .candle: String(localized: "Candle")
        case .forest: String(localized: "Forest")
        case .ocean: String(localized: "Ocean")
        case .aurora: String(localized: "Aurora")
        case .neon: String(localized: "Neon")
        case .white: String(localized: "White")
        }
    }
    /// From left to right, red, green and blue from 0 to 1.
    var shades: [SIMD3<Float>] {
        let hex: [UInt32] = switch self {
        case .fruit: [0xFF2D55, 0xFF9500, 0xAF52DE]
        case .sunset: [0xFF3B30, 0xFF9500, 0xFFCC00]
        case .candle: [0xFF8A3D, 0xFFB46B, 0xFFD9A0]
        case .forest: [0x34C759, 0xA8E05F, 0x0B7A4B]
        case .ocean: [0x0A84FF, 0x00C7BE, 0x5E5CE6]
        case .aurora: [0x30D158, 0x00C7BE, 0xBF5AF2]
        case .neon: [0xFF00A8, 0x00E5FF, 0x7A00FF]
        case .white: [0xFFFFFF, 0xFFF1E0, 0xE8F0FF]
        }
        return hex.map { SIMD3(Float($0 >> 16 & 255), Float($0 >> 8 & 255), Float($0 & 255)) / 255 }
    }
    var colors: [NSColor] { colors(brightness: 1, saturation: 1) }
    /// Darker or closer to white, but always of the same hue.
    func colors(brightness: Double, saturation: Double) -> [NSColor] {
        pale(saturation).map { let c = $0 * Float(brightness); return NSColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1) }
    }
    private func pale(_ saturation: Double) -> [SIMD3<Float>] { shades.map { let high = SIMD3(repeating: max($0.x, $0.y, $0.z)); return high - (high - $0) * Float(saturation) } }
}
