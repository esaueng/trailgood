import Foundation

/// All hikes of the state with their closures, as they were published together. It never changes: a newer one is another
/// `Edition`.
public final class Edition: Sendable {
    /// Only grows.
    public let number: Int
    public let published: Date
    /// When each source of closures was last read.
    public let read: [String: Date]
    public let regions: [Region]
    /// Every hike of the state in outline, by region. Good for a list, a search and the map of the state.
    public let hikes: [Hike]
    /// Who made the data and the maps.
    public let attribution: String
    /// The coarse map of the whole state, for MapLibre. Nil on the watch, which draws its own.
    public let overview: URL?
    /// The exact lines of the trails around a part of the map. It reads nothing until it is asked.
    public let upClose: TrailsUpClose

    let index: AppIndex
    /// Where each hike is in `hikes`.
    private let places: [Hike.ID: Int]
    private let closures: ClosureList
    let store: LibraryStore
    private let loader = Loader()

    /// Reads the catalog and the closures. The hikes of a region are read when they are needed.
    init(_ index: AppIndex, in store: LibraryStore) throws(LibraryProblem) {
        func decode<Value: Decodable>(_ type: Value.Type, _ file: AppFile) throws(LibraryProblem) -> Value {
            let data = try store.read(file)
            do { return try JSONDecoder().decode(type, from: data) } catch { throw .damaged(file.name) }
        }
        let closures = try decode(ClosureList.self, index.closures)
        for file in store.files(of: index) where store.url(of: file) == nil { throw .damaged(file.name) }
        (number, published, regions) = (index.edition, index.published, index.regions)
        read = closures.read.compactMapValues { Date(timestamp: $0) }
        hikes = try decode(Catalog.self, index.catalog).hikes.map { closures.applied(to: $0.hike) }
        places = Dictionary(hikes.enumerated().map { ($1.id, $0) }) { first, _ in first }
        attribution = String(decoding: try store.read(index.attribution), as: UTF8.self)
        (self.index, self.closures, self.store) = (index, closures, store)
        upClose = TrailsUpClose(
            hikes, files: Dictionary(index.regions.map { ($0.id, $0.trails) }) { first, _ in first }, in: store)
        overview = store.files(of: index).contains(index.overview) ? store.url(of: index.overview) : nil
    }

    public func region(_ id: Region.ID) -> Region? { regions.first { $0.id == id } }

    /// The hikes of a region in full. The last few regions stay in memory.
    public func hikes(in region: Region.ID) async throws -> [Hike] {
        guard let region = self.region(region) else { throw LibraryProblem.noRegion }
        return try await loader.hikes(of: region.id) { try self.readHikes(of: region) }
    }

    /// The outlines of all hikes, or of only some, each path once, for a map from so far out that 10 m can't be seen. It
    /// compares all of them with each other, so off the main thread. Only what these trails say themselves counts.
    public func outlinesOnce(of only: Set<Hike.ID>? = nil) -> [TrailLine] {
        TrailLine.outlines(only.map { only in hikes.filter { only.contains($0.id) } } ?? hikes)
    }

    /// Where a hike shares its path with another trail that is closed there, and the hike's own closures don't say so. For the
    /// map, on which the hike takes the place of all lines on its path.
    public func closedByOthers(on hike: Hike) async -> [[Coordinate]] { await closedByOthers(on: hike, from: number) }

    /// The same, for a map that shows nothing of the hike before it knows all of it. It fails where the others can't be read.
    public func everythingClosedByOthers(on hike: Hike) async throws -> [[Coordinate]] {
        try await everythingClosedByOthers(on: hike, from: number)
    }

    /// - Parameter number: The edition the hike began on, as in `withClosures`.
    @concurrent
    public func closedByOthers(on hike: Hike, from number: Int?) async -> [[Coordinate]] {
        if let closed = try? await everythingClosedByOthers(on: hike, from: number) { return closed }
        // Where they can't be read, their closed parts are still known, but for those of a trail that is closed as a whole.
        return TrailLine.closed(on: hike, by: closedOnes(near: hike, from: number))
    }

    @concurrent
    public func everythingClosedByOthers(on hike: Hike, from number: Int?) async throws -> [[Coordinate]] {
        let near = closedOnes(near: hike, from: number)
        return near.isEmpty ? [] : TrailLine.closed(on: hike, by: try await inFull(Set(near.map(\.id))))
    }

    /// Whether this edition can know of a closure that a hike from that one doesn't. When nobody knows which it is from, it can.
    private func canKnowMore(than number: Int?) -> Bool { number.map { $0 < self.number } ?? true }

    /// A hike that can have begun on another edition, such as on the other device, with what this one says is closed on its
    /// trail too. What the hike says itself stays closed. Nil when there is nothing to add, and when the hike is from a newer
    /// edition: then what is closed here can be open again.
    ///
    /// A route is on many trails. For that `closedByOthers` has all of it.
    /// - Parameter number: The edition it began on. Nil when nobody knows.
    public func withClosures(_ hike: Hike, from number: Int?) -> Hike? {
        guard canKnowMore(than: number), !hike.hasNoTrail, hike.route == nil, hike.access.status != .closed,
            let known = outline(hike.id)
        else { return nil }
        var new = hike
        if known.access.status == .closed {
            new.access = known.access
            return new
        }
        // Closed parts are exact in an outline too.
        let parts = TrailLine.rest(of: known.lines(.closed), beside: hike.lines(.closed))
        if !parts.isEmpty { new.sections.append(Hike.Section(kind: .closed, lines: parts)) }
        // Where nobody can say which part it is, that stays so, whatever else is known.
        let isUnplaced = known.hasUnplacedClosure && !hike.hasUnplacedClosure
        guard !parts.isEmpty || isUnplaced else { return nil }
        if !hike.hasUnplacedClosure, known.hasUnplacedClosure || known.access.status == .partlyClosed {
            new.access = known.access
            if isUnplaced { new.access.isPlaced = false }
        }
        return new
    }

    /// The other trails around it on which something is closed, by their outlines. A route has the id of one of its trails, and
    /// that counts as another one when this edition can know more of it.
    private func closedOnes(near hike: Hike, from number: Int?) -> [Hike] {
        let around = Bounds(hike.lines.lazy.joined())
        let own = hike.route != nil && canKnowMore(than: number) ? nil : hike.id
        return hikes.filter { other in
            other.id != own && (other.access.status == .closed || !other.lines(.closed).isEmpty)
                && around.meets(Bounds((other.lines + other.lines(.closed)).lazy.joined()), margin: Self.outlineMargin)
        }
    }

    /// A hike as in `hikes`.
    public func outline(_ id: Hike.ID) -> Hike? { places[id].map { hikes[$0] } }

    /// A hike in full, such as the one an outline stands for or a recording is on. Nil when this edition hasn't got it.
    /// - Parameter withHeights: On a watch they are only read when they are needed. The phone always has them.
    public func hike(_ id: Hike.ID, withHeights: Bool = false) async throws -> Hike? {
        guard let region = outline(id)?.region else { return nil }
        // All of a large region takes more memory for a moment than an app on a watch may have.
        if store.isOnWatch { return try await readHikes([id], of: region, withHeights: withHeights).first }
        return try await hikes(in: region).first { $0.id == id }
    }

    /// The file is unpacked once for all of them, and gone from memory after that. Unpacked it has up to 11 MB.
    @concurrent
    private func readHikes(_ ids: Set<Hike.ID>, of region: Region.ID, withHeights: Bool = false) async throws -> [Hike]
    {
        guard let region = self.region(region) else { throw LibraryProblem.noRegion }
        let hikes = try autoreleasepool {
            try RegionTrails.hikes(ids, in: store.read(region.trails), withHeights: withHeights)
        }
        // They are in the catalog, so they have to be here.
        guard hikes.count == ids.count else { throw LibraryProblem.damaged(region.trails.name) }
        return hikes.map { full($0, in: region) }
    }

    /// The trails around a hike as one network, for a route that begins there. A trail that goes on in the next region goes
    /// on here too, with its closures: the trails of all regions are on the phone, and only the map of one may not be.
    /// `RoutePlan.regions` says which maps a route needs.
    ///
    /// - Parameter reach: How far from the hike the trails can be, m. 20 miles is more than a day's walk.
    public func network(around hike: Hike, within reach: Double = 32_000) async throws -> TrailNetwork {
        let around = Bounds(hike.lines.joined())
        let margin = max(reach, 0) + Self.outlineMargin
        let near = Set(
            hikes.filter { around.meets(Bounds($0.lines.joined() + [$0.mark].compactMap(\.self)), margin: margin) }
                .map(\.id))
        return try await network(of: near)
    }

    /// The same around a place, such as where the hiker looks at the map.
    public func network(around place: Coordinate, within reach: Double = 32_000) async throws -> TrailNetwork {
        try await network(of: Self.hikes(hikes, around: place, within: max(reach, 0) + Self.outlineMargin))
    }

    @concurrent
    static func hikes(
        _ hikes: [Hike], around place: Coordinate, within reach: Double, along path: Corridor? = nil
    ) async -> Set<Hike.ID> {
        let here = Bounds([place])
        // A trail across the state is only near where it comes by, and not wherever the area around it reaches.
        return Set(
            hikes.filter { hike in
                here.meets(Bounds(hike.lines.joined() + [hike.mark].compactMap(\.self)), margin: reach)
                    && hike.lines.contains { place.distance(to: $0) <= reach }
                    || path.map { hike.lines.contains(where: $0.meets) } ?? false
            }.map(\.id))
    }

    /// The nearest trail to a place and where on it that is, by the outlines. Nil when none is within `reach`, m. It goes over
    /// the trails of the whole state, so not in every frame.
    public func nearestTrail(to place: Coordinate, within reach: Double) -> (hike: Hike.ID, coordinate: Coordinate)? {
        let here = Bounds([place])
        var best: (hike: Hike.ID, coordinate: Coordinate, distance: Double)?
        for hike in hikes {
            for line in hike.lines where line.count >= 2 && here.meets(Bounds(line), margin: best?.distance ?? reach) {
                guard let near = TrailGraph.Edge(line).nearest(to: place, within: best?.distance ?? reach) else {
                    continue
                }
                best = (hike.id, near.point, near.distance)
            }
        }
        return best.map { ($0.hike, $0.coordinate) }
    }

    /// The trails along a line anywhere in the state, such as a saved route, to see whether it can be walked. As far to its
    /// sides as `TrailNetwork.plan` looks.
    public func network(along line: [Coordinate]) async throws -> TrailNetwork {
        let near = await Self.hikes(hikes, along: line)
        return try await network(of: near)
    }

    /// A saved route on the trails and closures of today. Where those around it can't be read nobody is led along it: what is
    /// closed there would be missing.
    public func plan(_ route: Route) async -> RoutePlan { await plan([route]) { $1 }[0] }

    /// The same for some routes. Each region is read once for all of them, as unpacking one takes much of what an app on a
    /// watch may have.
    /// - Parameters:
    ///   - isAbout: Told before each part of the work, which routes that is for.
    ///   - part: What to keep of the plan of a route, which has all trails around it. The next one is made after that.
    /// - Returns: One for each route.
    @concurrent
    public func plan<Part: Sendable>(
        _ routes: [Route], isAbout: @Sendable ([Route]) -> Void = { _ in },
        _ part: @Sendable (Route, RoutePlan) -> Part
    ) async -> [Part] {
        var near: [Set<Hike.ID>] = []
        for route in routes {
            isAbout([route])
            near.append(await Self.hikes(hikes, along: route.line))
        }
        let wanted = Dictionary(grouping: near.reduce(into: Set()) { $0.formUnion($1) }) { outline($0)?.region }
        var read: [(ids: Set<Hike.ID>, hikes: [Hike]?)] = []
        for region in regions {
            guard let ids = wanted[region.id].map({ Set($0) }) else { continue }
            isAbout(zip(routes, near).filter { !$1.isDisjoint(with: ids) }.map(\.0))
            // On a watch too it says how far a route goes up, as on the phone.
            read.append((ids, try? await inFull(ids, withHeights: true)))
        }
        var parts: [Part] = []
        for (route, near) in zip(routes, near) {
            // A region that can't be read only matters to the routes there.
            let around = read.filter { !$0.ids.isDisjoint(with: near) }.map(\.hikes)
            guard !around.contains(where: { $0 == nil }) else {
                parts.append(part(route, RoutePlan(unread: route)))
                continue
            }
            let hikes = around.flatMap { $0 ?? [] }.filter { near.contains($0.id) }
            isAbout([route])
            parts.append(part(route, await Self.join(hikes).plan(route)))
        }
        return parts
    }

    @concurrent
    private static func hikes(_ hikes: [Hike], along line: [Coordinate]) async -> Set<Hike.ID> {
        let around = Bounds(line)
        let margin = TrailNetwork.area + outlineMargin
        let near = hikes.filter { around.meets(Bounds($0.lines.joined()), margin: margin) }
        // The area around a line across the state, as one from a file can be, is all of the state.
        guard max(around.north - around.south, around.east - around.west) > longestDay else {
            return Set(near.map(\.id))
        }
        let corridor = Corridor(line)
        return Set(near.filter { $0.lines.contains(where: corridor.meets) }.map(\.id))
    }

    /// Degrees. No route that can be walked in a day is longer than this from one end to the other.
    private static let longestDay = 0.5

    private func network(of near: Set<Hike.ID>) async throws -> TrailNetwork { await Self.join(try await inFull(near)) }

    /// All of these hikes, from whichever regions they are in.
    /// - Parameter withHeights: On a watch they are only read when they are needed. The phone always has them.
    func inFull(_ near: Set<Hike.ID>, withHeights: Bool = false) async throws -> [Hike] {
        let wanted = Dictionary(grouping: near) { outline($0)?.region }
        var full: [Hike] = []
        for region in regions {
            guard let ids = wanted[region.id] else { continue }
            if store.isOnWatch {
                // Only these, for the same reason as in `hike`.
                full += try await readHikes(Set(ids), of: region.id, withHeights: withHeights)
            } else {
                full += try await hikes(in: region.id).filter { near.contains($0.id) }
            }
        }
        return full
    }

    /// An outline is up to 10 m beside its trail, for either of two hikes, and two trails up to 10 m apart can be one,
    /// with one closure. This is far more than both, m, as a hike too many costs nothing and one too few a closure.
    static let outlineMargin = 100.0

    @concurrent
    private static func join(_ hikes: [Hike]) async -> TrailNetwork { TrailNetwork(hikes: hikes) }

    private func readHikes(of region: Region) throws(LibraryProblem) -> [Hike] {
        let data = try store.read(region.trails)
        guard let trails = try? JSONDecoder().decode(RegionTrails.self, from: data) else {
            throw .damaged(region.trails.name)
        }
        return trails.hikes.map { full($0, in: region) }
    }

    private func full(_ hike: Hike, in region: Region) -> Hike {
        var hike = closures.applied(to: hike)
        hike.region = region.id
        return hike
    }

    /// Reads all of it once, before it takes the place of one that works. The signature says who made it, and not that
    /// nothing went wrong there.
    func check() throws {
        let listed = Dictionary(grouping: hikes) { $0.region ?? "" }.mapValues { Set($0.map(\.id)) }
        guard Set(hikes.map(\.id)).count == hikes.count, Set(listed.keys).isSubset(of: regions.map(\.id)) else {
            throw LibraryProblem.damaged(index.catalog.name)
        }
        for region in regions {
            try Task.checkCancellation()
            guard try Set(readHikes(of: region).map(\.id)) == listed[region.id] ?? [] else {
                throw LibraryProblem.damaged(region.trails.name)
            }
        }
    }

    /// Reads each region once, however many ask for it at the same time.
    private actor Loader {
        private static let kept = 3
        private var regions: [(id: Region.ID, hikes: Task<[Hike], any Error>)] = []

        func hikes(of id: Region.ID, read: @escaping @Sendable () throws -> [Hike]) async throws -> [Hike] {
            let task = regions.first { $0.id == id }?.hikes ?? Task.detached(priority: .userInitiated) { try read() }
            regions.removeAll { $0.id == id }
            regions.append((id, task))
            if regions.count > Self.kept { regions.removeFirst() }
            do {
                return try await task.value
            } catch {
                regions.removeAll { $0.id == id && $0.hikes == task }
                throw error
            }
        }
    }
}
