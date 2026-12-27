import TrailKit

/// A line of DESIGN.md's map table, for the maps of the phone and of the watch.
struct MapLine {
    var color: Shade
    var width: Double
    var edge: Double
    /// Dash and gap, points. Empty for an unbroken line.
    var dash: [Double] = []
    var edgeColor = Shade.mapEdge

    static let walk = MapLine(color: .go, width: 5.5, edge: 9)
    static let walked = MapLine(color: .you, width: 4, edge: 7)
    /// The way back, which stands out by its edge in light mode.
    static let back = MapLine(color: .amber, width: 7.5, edge: 12, edgeColor: Shade(0x0F2226, 0x0C1210))
    static let closed = MapLine(color: .stop, width: 5.5, edge: 9, dash: [9, 8])
    /// A part of a route that is on no trail we know.
    static let unknown = MapLine(color: .soft, width: 3, edge: 6, dash: [3, 7])
    static let other = MapLine(color: .otherTrail, width: 2.4, edge: 5, dash: [7, 5])
}

extension Hike {
    /// The lines of a map, by how they look.
    struct Drawn {
        var walk: [[Coordinate]] = []
        var other: [[Coordinate]] = []
        var closed: [[Coordinate]] = []
        /// On no trail we know.
        var unknown: [[Coordinate]] = []
    }

    /// Where something is closed that can't be shown, no line looks like one to follow.
    var drawn: Drawn {
        if let route { return Drawn(walk: [route.line], other: lines, closed: lines(.closed)) }
        if access.status == .closed { return Drawn(closed: lines) }
        return hasUnplacedClosure
            ? Drawn(other: lines, closed: lines(.closed)) : Drawn(walk: lines, closed: lines(.closed))
    }
}
