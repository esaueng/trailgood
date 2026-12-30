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
        fileprivate var box: Bounds {
            Bounds([Coordinate(latitude: south, longitude: west), Coordinate(latitude: north, longitude: east)])
        }
    }

    public let question: Question
    let trails: Set<Hike.ID>
    /// For a map on which no parts of a trail can be told. One with something closed is that as a whole.
    public let fromAfar: MapTrails
    /// By the outlines, up to 10 m beside their trails.
    public let near: MapTrails
    /// Nil as long as that isn't read.
    public fileprivate(set) var exact: MapTrails?

    public var isEmpty: Bool { trails.isEmpty }
}

extension Edition {
    /// Whether what is closed here can be open again in that one. When nobody knows which one it is, nothing says so.
    public func isOlder(than number: Int?) -> Bool { number.map { $0 > self.number } ?? false }

    /// - Parameter number: The edition the hike began on, such as that of the other device. Nil when nobody knows. In a newer one
    ///   what is closed here can be open again, so of its own trail the hike's word counts. Of all others it is this edition's.
    public func closures(around hike: Hike, from number: Int?) -> ClosuresAround.Question {
        let box = Bounds((hike.lines + [hike.route?.line].compactMap(\.self)).lazy.joined())
        return .init(
            edition: self.number, south: box.south, north: box.north, west: box.west, east: box.east,
            without: isOlder(than: number) ? hike.id : nil)
    }

    /// From what is in memory, so at once: of the trails of December 2026 it takes 0.05 ms on a Mac, and 4 ms at most.
    public func answer(_ question: ClosuresAround.Question) -> ClosuresAround {
        let hikes = hikes.filter { hike in
            hike.id != question.without && (hike.access.status == .closed || hike.hasClosedPart)
                && question.box.meets(
                    Bounds((hike.lines + hike.lines(.closed)).lazy.joined()), margin: Self.outlineMargin)
        }
        return ClosuresAround(
            question: question, trails: Set(hikes.map(\.id)),
            fromAfar: closed(TrailLine.outlinesFromAfar(hikes), step: 130), near: closed(TrailLine.outlines(hikes)))
    }

    /// The same with the exact lines. It fails where they can't be read.
    @concurrent
    public func exactly(_ closures: ClosuresAround) async throws -> ClosuresAround {
        var closures = closures
        closures.exact = closures.isEmpty ? MapTrails() : closed(TrailLine.once(try await inFull(closures.trails)))
        return closures
    }

    private func closed(_ lines: [TrailLine], step: Double = 0) -> MapTrails {
        MapTrails(lines.filter { $0.closure != .noneListed }, places: places, step: step)
    }
}
