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
