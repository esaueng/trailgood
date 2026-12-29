import Foundation
import TrailKit

/// All that the full map says. Nothing in here moves or draws anything.
enum MapWords {
    static let title = "Map"
    static let entry = "All trails, and where you are"
    static let close = "Close the map"
    static let toMe = "Show where you are"
    static let findMe = "Find you on the map"
    static let closeCard = "Close"
    static let next = "Next trail"

    /// m. Nearer than this nobody asks how far it is.
    private static let there = 30.0

    static func away(_ metres: Double) -> String {
        metres < there ? "You’re here" : "\(Units.far(metres)) away"
    }

    /// Several trails on one path.
    static func number(_ index: Int, of count: Int) -> String { "\(index + 1) of \(count)" }

    /// What VoiceOver says of the whole map.
    /// - Parameters:
    ///   - town: The place whose name is nearest to the middle.
    ///   - across: How much of it is on the screen from left to right, m.
    static func sight(isAroundYou: Bool, town: String?, across: Double, isAll: Bool) -> String {
        if isAll { return "All of Michigan" }
        let middle = isAroundYou ? "Around you" : town.map { "Near \($0)" }
        return [middle, "\(Units.spoken(Units.long(across))) across"].compactMap(\.self).joined(separator: ", ")
    }

    static func location(_ issue: HikeSession.Issue) -> String { issue.text }
}

/// What the card says of a trail.
struct MapCardText: Equatable {
    let name: String
    /// How long it is, worded as in every list.
    let summary: String
    let away: String?

    init(_ hike: Hike, away: Double?) {
        (name, summary, self.away) = (hike.name, hike.summary, away.map(MapWords.away))
    }
}
