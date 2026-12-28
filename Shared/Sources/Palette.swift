import SwiftUI

/// The colors of DESIGN.md, which says what each is for. The watch is always dark.
struct Shade: Hashable {
    let light: Int
    let dark: Int

    init(_ light: Int, _ dark: Int) { (self.light, self.dark) = (light, dark) }

    static let lake = Shade(0x0A4F57, 0x97DDDB)
    static let onLake = Shade(0xFFFFFF, 0x08262B)
    static let go = Shade(0x0F5233, 0x7BE0AB)
    static let stop = Shade(0x941210, 0xFF9A90)
    static let stopGround = Shade(0xFBE6E2, 0x431512)
    static let care = Shade(0x6B4300, 0xFFD27A)
    static let careGround = Shade(0xFDEECB, 0x3A2A08)
    static let you = Shade(0x0A47A9, 0x7DB4FF)
    static let ink = Shade(0x0F2226, 0xF1F6F4)
    static let soft = Shade(0x3C5155, 0xBACACC)
    static let paper = Shade(0xFFFFFF, 0x0B1B1F)
    static let mist = Shade(0xE9F2F1, 0x172B30)
    /// How likely rain is. Violet as on the rain map.
    static let rain = Shade(0x4A3FAE, 0xB3A9FF)
    static let rule = Shade(0xCBD9D8, 0x33494F)

    /// The way back on the map, and the amber band.
    static let amber = Shade(0xFFC12E, 0xFFC12E)
    /// Around every line on the map.
    static let mapEdge = Shade(0xFFFFFF, 0x0C1210)
    static let land = Shade(0xEEF0E2, 0x19211C)
    static let otherTrail = Shade(0x24563B, 0x6FAE8A)
}

extension Color {
    init(hex: Int) {
        self.init(
            red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The app's own signs, one for each meaning. They are read out by the word next to them.
enum Sign: String {
    case arrow, tick, closed, paused, gps, gpsLost = "gps-lost"

    var image: Image { Image(decorative: rawValue).resizable() }
}

extension BandText.Tone {
    /// The same in light and dark.
    var ground: Color {
        switch self {
        case .green: Color(hex: 0x0F5233)
        case .amber: Color(hex: 0xFFC12E)
        case .red: Color(hex: 0x941210)
        case .ink: Color(hex: 0x0F2226)
        }
    }

    var words: Color { self == .amber ? Color(hex: 0x0F2226) : .white }
}
