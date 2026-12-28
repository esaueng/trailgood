import Foundation
import TrailKit

/// The scale in the corner of the map: a round length, how long its line is on the screen, and how long that takes to walk.
struct MapScale: Equatable {
    /// m
    let metres: Double
    /// Of its line, points.
    let width: Double
    /// "¼ mile, about 5 min".
    let text: String
    /// For VoiceOver.
    var spoken: String { Units.spoken(text) }

    /// So long, m, somebody asks how long it takes: from ¼ mile to 2 miles. Shorter is there at a glance, and longer has hills
    /// that nobody has counted.
    private static let timed = 400.0...3300
    /// The longest line, points.
    static let widest = 120.0

    /// The longest round length that has room. Nil when even the shortest is too long, or the map isn't there yet.
    /// - Parameters:
    ///   - metresPerPoint: How much of the land one point of the map is.
    ///   - pace: How fast the hiker is, on level ground.
    init?(metresPerPoint: Double, pace: PersonalPace, widest: Double = Self.widest) {
        guard metresPerPoint.isFinite, metresPerPoint > 0,
            let scale = Units.scales.last(where: { $0.metres <= widest * metresPerPoint })
        else { return nil }
        (metres, width) = (scale.metres, scale.metres / metresPerPoint)
        text =
            Self.timed.contains(metres)
            ? "\(scale.name), about \(Units.duration(hours: metres * pace.level / 3600))" : scale.name
    }
}
