import Foundation
import TrailKit

/// All that the full map says. Nothing in here moves or draws anything.
enum MapWords {
    static let title = "Map"
    static let close = "Close the map"
    static let toMe = "Show where you are"
    static let findMe = "Find you on the map"
    /// What VoiceOver says of that button while the map goes along with the hiker.
    static let isWithMe = "In the middle"
    static let closeCard = "Close"
    static let next = "Next trail"

    /// m. Nearer than this nobody asks how far it is.
    static let there = 30.0

    /// What tells one card from the next as the hiker walks.
    static func away(_ metres: Double) -> String { metres < there ? "" : Units.far(metres) }

    /// Several trails on one path.
    static func number(_ index: Int, of count: Int) -> String { "\(index + 1)/\(count)" }

    /// What VoiceOver says of the whole map.
    /// - Parameters:
    ///   - town: The place whose name is nearest to the middle.
    ///   - across: How much of it is on the screen from left to right, m.
    static func sight(isAroundYou: Bool, town: String?, across: Double, isAll: Bool) -> String {
        if isAll { return "All of Michigan" }
        let middle = isAroundYou ? "Around you" : town.map { "Near \($0)" }
        return [middle, "\(Units.spoken(Units.long(across))) across"].compactMap(\.self).joined(separator: ", ")
    }

    /// What VoiceOver says of the map of a hike. That nothing is closed is never said.
    /// - Parameters:
    ///   - known: Its trail in the edition of the watch, unless the hike is from a newer one.
    ///   - isSomethingClosed: The map has something in red around the hike.
    static func hike(_ hike: Hike, known: Hike?, isSomethingClosed: Bool) -> String {
        if hike.hasNoTrail { return "Map of where you have walked and where you are" }
        // A route has the id of a trail that it is only partly on, so that one says nothing sure of it.
        let all = hike.route == nil ? [hike, known].compactMap(\.self) : []
        let map = "Map of the trail and where you are"
        if all.contains(where: { $0.access.status == .closed }) { return "The trail is closed. \(map)" }
        if !hike.lines(.closed).isEmpty || all.contains(where: { $0.hasUnplacedClosure || !$0.lines(.closed).isEmpty })
        {
            return "A part of the trail is closed. \(map)"
        }
        return isSomethingClosed ? "Something near this hike is closed. \(map)" : map
    }

    static func location(_ issue: HikeSession.Issue) -> String { issue.text }
}

/// What the card says of a trail.
struct MapCardText: Equatable {
    let name: String
    /// How long it is, as in every list: "~50 min · 1.7 mi", or "81.4 mi of trails".
    let length: String

    init(_ hike: Hike) {
        name = hike.name
        let about = hike.walk.map { "About \(Units.duration(hours: $0.hours)) · \(Units.long(miles: $0.miles))" }
        length = (about ?? hike.totalLine).inShort
    }
}
