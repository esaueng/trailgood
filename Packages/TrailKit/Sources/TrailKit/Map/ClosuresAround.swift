import Foundation

/// What an edition draws as closed around a hike. On a map the line of the hike covers that, so it is drawn once more over it.
///
/// Nothing of the hike is compared with it, only where it is: a hike from the other device can have other points on the same
/// path, or go where a trail went before. So no closure is missed, and at worst a red line is beside the one of the hike.
public struct ClosuresAround: Sendable {
    /// What it depends on, and nothing else.
    public struct Question: Sendable, Hashable {
        public let edition: Int
        fileprivate let south, north, west, east: Double
        /// The trail that the hike itself knows better.
        fileprivate let without: Hike.ID?
        fileprivate let reach: Reach
        fileprivate var box: Bounds {
            Bounds([Coordinate(latitude: south, longitude: west), Coordinate(latitude: north, longitude: east)])
        }
    }

    /// How far from the hike its lines can cover a closure on the map, m. From farther out that is more.
    public struct Reach: Sendable, Hashable {
        public var near, fromAfar: Double

        public init(near: Double, fromAfar: Double) { (self.near, self.fromAfar) = (near, fromAfar) }
    }

    public let question: Question
    /// Those by the hike, and not all that its lines can cover on the map. Only these are read in full.
    let trails: Set<Hike.ID>
    /// For a map on which no parts of a trail can be told. One with something closed is that as a whole.
    public let fromAfar: MapTrails
    /// By the outlines, up to 10 m beside their trails.
    public let near: MapTrails
    /// Nil as long as that isn't read.
    public fileprivate(set) var exact: MapTrails?

    /// Close enough to speak of it.
    public var isSomethingClose: Bool { !trails.isEmpty }
}

extension Edition {
    /// Whether what is closed here can be open again in that one. When nobody knows which one it is, nothing says so.
    public func isOlder(than number: Int?) -> Bool { number.map { $0 > self.number } ?? false }

    /// - Parameter number: The edition the hike began on, such as that of the other device. Nil when nobody knows. In a newer one
    ///   what is closed here can be open again, so of its own trail the hike's word counts. Of all others it is this edition's.
    public func closures(around hike: Hike, from number: Int?, reach: ClosuresAround.Reach) -> ClosuresAround.Question {
        let box = Bounds((hike.lines + [hike.route?.line].compactMap(\.self)).lazy.joined())
        return .init(
            edition: self.number, south: box.south, north: box.north, west: box.west, east: box.east,
            without: isOlder(than: number) ? hike.id : nil, reach: reach)
    }

    /// From what is in memory, so at once: of the trails of December 2026 it takes 0.05 ms on a Mac, and 4 ms at most.
    public func answer(_ question: ClosuresAround.Question) -> ClosuresAround {
        let closed = hikes.filter {
            $0.id != question.without && ($0.access.status == .closed || $0.hasClosedPart)
        }.map { (hike: $0, box: Bounds(($0.lines + $0.lines(.closed)).lazy.joined())) }
        func within(_ margin: Double) -> [Hike] {
            closed.filter { question.box.meets($0.box, margin: margin) }.map(\.hike)
        }
        return ClosuresAround(
            question: question, trails: Set(within(Self.outlineMargin).map(\.id)),
            fromAfar: drawn(TrailLine.outlinesFromAfar(within(question.reach.fromAfar)), step: 130),
            near: drawn(TrailLine.outlines(within(question.reach.near))))
    }

    /// The same with the exact lines. It fails where they can't be read.
    @concurrent
    public func exactly(_ closures: ClosuresAround) async throws -> ClosuresAround {
        var closures = closures
        closures.exact =
            closures.isSomethingClose ? drawn(TrailLine.once(try await inFull(closures.trails))) : MapTrails()
        return closures
    }

    private func drawn(_ lines: [TrailLine], step: Double = 0) -> MapTrails {
        MapTrails(lines.filter { $0.closure != .noneListed }, places: places, step: step)
    }
}
