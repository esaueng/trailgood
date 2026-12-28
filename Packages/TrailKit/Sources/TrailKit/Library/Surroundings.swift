import Foundation

/// The trails around a hiker who follows none: to show them, and to warn of what is closed on them.
public struct Surroundings: Sendable {
    /// As far from `middle` as it looks for trails, m.
    public static let reach = 8000.0

    /// Where the hiker was.
    public let middle: Coordinate
    /// The park or town of the nearest trail. Nil when there is none.
    public let place: String?
    /// For `HikeTracker.lookOut`. A closure that nobody can place on the map isn't in it: it could be anywhere on its trail.
    public let graph: TrailGraph
    private let lines: [[Coordinate]]
    private let closed: [[Coordinate]]
    private let land: PrivateLand
    private let read: Date?

    init(_ hikes: [Hike], around middle: Coordinate, read: Date?) {
        // A trail across the state is only here where it comes by.
        func near(_ lines: [[Coordinate]]) -> [[Coordinate]] {
            lines.filter { middle.distance(to: $0) <= Self.reach }
        }
        func shut(_ hike: Hike) -> [[Coordinate]] {
            near(hike.access.status == .closed ? hike.lines : hike.lines(.closed))
        }
        (self.middle, self.read) = (middle, read)
        lines = hikes.flatMap { near($0.lines) }
        closed = hikes.flatMap(shut)
        graph = TrailGraph(lines: lines, closed: closed)
        land = PrivateLand(
            hikes.filter { $0.mayBePrivate != nil }.flatMap { near($0.lines) },
            others: hikes.filter { $0.mayBePrivate == nil }.flatMap { near($0.lines) })
        let nearest = hikes.filter { !$0.place.isEmpty }.map { hike in
            (hike.place, hike.lines.map { middle.distance(to: $0) }.min() ?? .infinity)
        }.min { $0.1 < $1.1 }
        place = nearest?.0
    }

    /// A hike without a trail as a map shows it.
    ///
    /// - Parameter withTrails: Also the trails around it, for a map that has no others.
    public func hike(named name: String, withTrails: Bool) -> Hike {
        var hike = Hike.withoutTrail(named: name)
        hike.access.asOf = read
        if withTrails { (hike.lines, hike.privateLand) = (lines, land) }
        if !closed.isEmpty { hike.sections = [Hike.Section(kind: .closed, lines: closed)] }
        return hike
    }
}

extension Edition {
    /// The trails around a place in full, with their closures.
    public func surroundings(of place: Coordinate) async throws -> Surroundings {
        let near = await Self.hikes(hikes, around: place, within: Surroundings.reach + Self.outlineMargin)
        return await Self.surroundings(of: place, among: try await inFull(near), read: closuresRead)
    }

    @concurrent
    private static func surroundings(of place: Coordinate, among hikes: [Hike], read: Date?) async -> Surroundings {
        Surroundings(hikes, around: place, read: read)
    }
}
