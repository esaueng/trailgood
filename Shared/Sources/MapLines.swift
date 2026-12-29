import TrailKit

/// A line of DESIGN.md's map table, for the maps of the phone and of the watch.
struct MapLine {
    var color: Shade
    var width: Double
    var edge: Double
    /// Dash and gap by turns, points. Empty for an unbroken line.
    var dash: [Double] = []
    /// Instead of a line, round dots of its width, each so far from the last, points.
    var dots: Double?
    var edgeColor = Shade.mapEdge

    static let walk = MapLine(color: .go, width: 5.5, edge: 9)
    static let walked = MapLine(color: .you, width: 4, edge: 7)
    /// The way back, which stands out by its edge in light mode.
    static let back = MapLine(color: .amber, width: 7.5, edge: 12, edgeColor: Shade(0x0F2226, 0x0C1210))
    static let closed = MapLine(color: .stop, width: 5.5, edge: 9, dash: [9, 8])
    /// A part of a route that is on no trail we know.
    static let unknown = MapLine(color: .soft, width: 3, edge: 6, dash: [3, 7])
    static let other = MapLine(color: .otherTrail, width: 2.4, edge: 5, dash: [7, 5])
    /// What is closed on the map of all trails. As thin as the others, with a dot between two dashes, so that it doesn't take
    /// a color to tell. Where a hiker decides or walks by it, it is `closed`.
    static let otherClosed = MapLine(color: .stop, width: 2.4, edge: 5, dash: [8, 3.6, 1.2, 3.6])
    /// Where a part of a trail is closed and nobody can say which: long dashes, green with red at both ends, as neither all
    /// red nor all green would be true. Each lies over the one before, and all begin where the line does, so that a line of a
    /// few points has both colors too.
    static let otherPartlyClosed = MapLine(color: .stop, width: 2.4, edge: 5, dash: [17, 5])
    static let otherPartlyClosedMiddle = MapLine(color: .otherTrail, width: 2.4, edge: 0, dash: [14, 8])
    static let otherPartlyClosedStart = MapLine(color: .stop, width: 2.4, edge: 0, dash: [3, 19])
    /// On land that may be private. The walk goes on without a gap under its dots, as what has gaps is closed.
    static let walkDots = MapLine(color: .mapEdge, width: 2.6, edge: 0, dots: 9)
    static let otherDots = MapLine(color: .otherTrail, width: 3.4, edge: 5, dots: 7)
}

extension Hike {
    /// The lines of a map, by how they look.
    struct Drawn {
        var walk: [[Coordinate]] = []
        var other: [[Coordinate]] = []
        var closed: [[Coordinate]] = []
        /// On no trail we know.
        var unknown: [[Coordinate]] = []
        /// On land that may be private: the part of `walk`, and those that would else be in `other`.
        var walkDots: [[Coordinate]] = []
        var otherDots: [[Coordinate]] = []
        /// Closed too, but only another trail on the same path says so.
        var closedByOthers: [[Coordinate]] = []

        /// The closed parts with a sign. The page says nothing of those of others, so there a sign for a few steps at a
        /// junction would say more than anybody knows.
        var signs: [[Coordinate]] { closed + closedByOthers.filter { Route.length(of: $0) >= 30 } }

        init() {}

        /// The lines are on the trails of `hike`.
        init(
            _ hike: Hike, walk: [[Coordinate]] = [], other: [[Coordinate]] = [], closed: [[Coordinate]] = [],
            unknown: [[Coordinate]] = []
        ) {
            (self.walk, self.closed, self.unknown) = (walk, closed, unknown)
            walkDots = hike.byLand(walk).mayBePrivate
            (self.other, otherDots) = hike.byLand(other)
        }
    }

    /// Where something is closed that can't be shown, no line looks like one to follow.
    var drawn: Drawn {
        if hasNoTrail { return Drawn(self, other: lines, closed: lines(.closed)) }
        if let route { return Drawn(self, walk: [route.line], other: lines, closed: lines(.closed)) }
        if access.status == .closed { return Drawn(self, closed: lines) }
        return hasUnplacedClosure
            ? Drawn(self, other: lines, closed: lines(.closed)) : Drawn(self, walk: lines, closed: lines(.closed))
    }
}

extension RoutePlan {
    /// Also when it can't be walked, to show where that is. Then nothing looks like a way to follow where a closure can't
    /// be shown.
    var drawn: Hike.Drawn {
        if isReady { return hike.drawn }
        return Hike.Drawn(
            hike, walk: unplaced.isEmpty ? known : [], other: hike.lines + (unplaced.isEmpty ? [] : known),
            closed: hike.lines(.closed) + (unplaced.isEmpty ? closed : []),
            unknown: unknown + own + (unplaced.isEmpty ? [] : closed))
    }
}
