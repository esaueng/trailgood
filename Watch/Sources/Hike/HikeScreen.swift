import SwiftUI
import TrailKit

/// How the watch looks during a hike. The hiker picks one, as they pick a watch face.
enum HikeScreen: String, Codable, CaseIterable, Identifiable {
    /// The walk around the edge, the map and one number.
    case ring
    /// The map over the whole screen, with two numbers.
    case map
    /// One number, and the climb of the walk.
    case number

    var id: Self { self }

    var name: String {
        switch self {
        case .ring: "Ring"
        case .map: "Map first"
        case .number: "Big number"
        }
    }

    static let choice = Setting<HikeScreen>("hikeScreen") { .ring }
}

/// The measures of a watch's screen, in its points.
struct WatchScreen: Equatable {
    let size: CGSize

    var width: Double { size.width }
    var height: Double { size.height }

    /// 40 and 41 mm.
    var isSmall: Bool { width < 180 }

    /// The radius of its corners, as well as an arc can follow them. watchOS doesn't tell.
    var corner: Double {
        let known: [(width: Double, corner: Double)] = [
            (162, 29), (176, 39), (184, 33), (187, 47), (198, 43), (205, 48), (208, 53), (211, 50),
        ]
        return known.min { abs($0.width - width) < abs($1.width - width) }?.corner ?? 40
    }

    /// Between the small watch and the large ones.
    func between(_ small: Double, _ large: Double) -> Double {
        small + (large - small) * min(max((width - 162) / (205 - 162), 0), 1)
    }

    /// How far inside its edge the middle of the ring is, and how wide that is.
    var inset: Double { between(3.2, 5) }
    /// Thin on the small ones, where the time comes closest to it.
    var ringWidth: Double { between(4.2, 6) }
    /// Its corners are a little tighter than those of the screen, which is as far out as all of it can be seen: the time is
    /// right inside one of them.
    var ring: RingShape { RingShape(width: width, height: height, corner: corner - 4, inset: inset) }

    /// How far from the edge words can begin whose lowest line is this far above the bottom, without a corner of the screen or of
    /// the ring cutting into them.
    func side(above bottom: Double, ringed: Bool) -> Double {
        // The ring has a black ground, which is where the map ends.
        let edge = ringed ? 2 * inset + 0.5 : 0
        let radius = corner - edge - (ringed ? 4 : 0)
        let missing = max(radius - max(bottom - edge, 0), 0)
        return (edge + radius - (radius * radius - missing * missing).squareRoot()).rounded(.up) + 1
    }

    /// Where watchOS draws the time, as seen on the simulators: it doesn't tell. In the hours with two digits it is wider.
    func clock(at time: Date = .now) -> CGRect {
        let hour = Calendar.current.component(.hour, from: time)
        let isLong = hour >= 10 && hour <= 12 || hour >= 22 || hour == 0
        let (wide, high) = (between(33, 36) + (isLong ? 9 : 0), between(17, 20))
        return CGRect(
            x: width - between(10, 16) - wide, y: between(15.5, 27) - high / 2, width: wide, height: high)
    }
    var clock: CGRect { clock() }

    /// From the edge to where words can begin next to the clock, on a screen with the ring and on one without.
    func side(ringed: Bool) -> Double { between(13, 20) + (ringed ? between(4, 3) : 0) }
}

extension EnvironmentValues {
    /// Of the watch, or of the small one in the choice.
    @Entry var screen = WatchScreen(size: CGSize(width: 208, height: 248))
}

/// Pieces of a walk in the colors they have everywhere on the watch.
extension WalkLine.Piece.Kind {
    enum Mood { case bright, faded, dimmed }

    func color(_ mood: Mood) -> Color {
        switch (self, mood) {
        case (.walked, .bright): Color(hex: Shade.you.dark)
        case (.walked, .faded): Color(hex: 0x5B7BAD)
        case (.walked, .dimmed): Color(hex: 0x33507F)
        case (.ahead, .bright): .go
        case (.ahead, .faded): Color(hex: 0x4C7A62)
        case (.ahead, .dimmed): Color(hex: 0x47906B)
        case (.closed, .dimmed): Color(hex: 0xB4655D)
        case (.closed, _): .stop
        case (.back, .dimmed): Color(hex: 0xB4851F)
        case (.back, _): .amber
        case (.rest, .dimmed): Color(hex: 0x263A31)
        case (.rest, _): Color(hex: 0x3C5A4B)
        }
    }
}
