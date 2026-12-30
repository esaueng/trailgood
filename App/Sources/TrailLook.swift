import Foundation
import TrailKit

/// How the lines of all trails look on the map: what each layer shows, and from how far out. The layers themselves are in
/// `TrailsPart`.
struct TrailLook {
    /// Added to the name of its layer.
    let part: String
    let line: MapLine
    /// Which lines it shows, by their `attributes`.
    let rule: String

    /// From here on a line has dashes. Farther out they would run into each other.
    static let dashes = 9.0

    /// The unbroken lines, and the outlines with dashes that take their place.
    static let (whole, dashed) = (Span(from: 0, to: dashes), Span(from: dashes, to: MapSight.near, stays: 2))

    /// From which zoom to which lines are to be seen.
    ///
    /// Until the tiles of a new level are made, MapLibre shows those of the level before, and a tile has only the lines that
    /// belong on its own level. Where one kind of line takes over from another, all trails were gone for that moment. So
    /// the tiles have each kind for one level more on either side, where it is not to be seen.
    struct Span {
        let from, to: Double
        /// For so many levels more they are in the tiles.
        var stays = 1.0

        var inTiles: ClosedRange<Double> { max(from - 1, 0)...to + stays }
        /// How visible they are, from which zoom on.
        /// - Parameter isWaiting: What takes their place isn't there yet. Then they stay, for as long as they are in the tiles.
        func steps(isWaiting: Bool = false) -> [Double: Double] {
            let end = isWaiting ? to + stays : to
            return from > 0 ? [0: 0, from: 1, end: 0] : [0: 1, end: 0]
        }
    }

    /// From far out, unbroken. Where no piece can be told from the next, a trail that is closed somewhere has the color of a
    /// closed one: nobody may take it for one with no closure listed.
    static let far = [
        TrailLook(part: "", line: .other, rule: "closure == 0"),
        TrailLook(part: "-closed", line: .otherClosed, rule: "closure > 0"),
    ]

    /// With dashes. The later ones lie over the others.
    static let near = [
        TrailLook(part: "", line: .other, rule: "closure == 0 AND private == NO"),
        TrailLook(part: "-dots", line: .otherDots, rule: "closure == 0 AND private == YES"),
        // A closure says more than private.
        TrailLook(part: "-partly", line: .otherPartlyClosed, rule: "closure == 1"),
        TrailLook(part: "-partly-middle", line: .otherPartlyClosedMiddle, rule: "closure == 1"),
        TrailLook(part: "-partly-start", line: .otherPartlyClosedStart, rule: "closure == 1"),
        TrailLook(part: "-closed", line: .otherClosed, rule: "closure == 2"),
    ]
}

extension TrailLine {
    /// What makes two lines look the same and stand for the same.
    private struct Kind: Hashable {
        var trails: [Hike.ID]
        var closure: Closure
        var mayBePrivate, isShort: Bool
    }

    /// The lines that MapLibre can have as one. It keeps what it knows of each for every tile, so one by one they would
    /// take twice the memory of the whole app.
    static func alike(_ lines: [TrailLine]) -> [[TrailLine]] {
        let kinds = Dictionary(grouping: lines) { line in
            Kind(trails: line.trails, closure: line.closure, mayBePrivate: line.mayBePrivate, isShort: line.isShort)
        }
        return Array(kinds.values)
    }

    /// For the rules of the layers. `ids` has all trails on it, each between two bars.
    var attributes: [String: Any] {
        ["ids": Self.mark(trails), "private": mayBePrivate, "closure": closure.rawValue, "short": isShort]
    }

    static func mark(_ trails: [Hike.ID]) -> String { "|\(trails.joined(separator: "|"))|" }
}
