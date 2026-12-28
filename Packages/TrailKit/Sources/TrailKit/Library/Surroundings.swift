import Foundation

/// The trails around a hiker who follows none, and along the way they came: to show them, to warn of what is closed on them, and
/// to lead nobody back over that.
public struct Surroundings: Sendable {
    /// As far from `middle` as it looks for trails, m.
    public let reach: Double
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

    init(
        _ hikes: [Hike], around middle: Coordinate, within reach: Double, along path: Corridor? = nil, read: Date?
    ) {
        // A trail across the state is only here where it comes by.
        func near(_ lines: [[Coordinate]]) -> [[Coordinate]] {
            lines.filter { line in
                middle.distance(to: line) <= reach || path?.meets(line) ?? false
            }
        }
        func shut(_ hike: Hike) -> [[Coordinate]] {
            near(hike.access.status == .closed ? hike.lines : hike.lines(.closed))
        }
        (self.middle, self.reach, self.read) = (middle, reach, read)
        lines = hikes.flatMap { near($0.lines) }
        closed = hikes.flatMap(shut)
        // With the open ones: who is on one of those isn't on the closed one next to it.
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
    ///
    /// - Parameters:
    ///   - reach: How far around, m. Within 8 km there can be some 2,500 lines, as around Detroit.
    ///   - path: The way the hiker came, however long. The trails close to it are there too, or the way back would lead over
    ///     what is closed on them once the hiker is further away.
    public func surroundings(
        of place: Coordinate, within reach: Double = 8000, along path: [[Coordinate]] = []
    ) async throws -> Surroundings {
        let path = await Self.corridor(along: path)
        let near = await Self.hikes(hikes, around: place, within: reach + Self.outlineMargin, along: path)
        return await Self.surroundings(
            of: place, within: reach, along: path, among: try await inFull(near), read: closuresRead)
    }

    /// Some 800 m to each side: far more than GPS and an outline can be out together.
    @concurrent
    private static func corridor(along path: [[Coordinate]]) async -> Corridor { Corridor(path, size: 0.01) }

    @concurrent
    private static func surroundings(
        of place: Coordinate, within reach: Double, along path: Corridor, among hikes: [Hike], read: Date?
    ) async -> Surroundings {
        Surroundings(hikes, around: place, within: reach, along: path, read: read)
    }
}
