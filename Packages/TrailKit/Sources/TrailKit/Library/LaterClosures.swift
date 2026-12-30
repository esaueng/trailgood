import Foundation
import WaterKit

/// What newer trails list as closed on the way of a hike that began with older ones, such as those of the other device.
///
/// The hike keeps the trail it began with, on both devices. This lies over it: it says what else to warn of and where nobody is led,
/// and no number of the hike depends on it.
public struct LaterClosures: Sendable, Hashable, Codable {
    /// The one that says so.
    public let edition: Int
    /// The parts of the hike's own lines that are closed.
    var parts: PackedLines
    /// The trail is closed from end to end.
    var isAll = false
    /// A part of it is closed, and nobody can say where on these lines.
    public internal(set) var isUnplaced = false
    /// The hiker's own route goes there for sure. Nobody is led along it where that is only possible either: see `isUnplaced`.
    public internal(set) var blocksRoute = false
    /// This isn't all that the edition lists: a file couldn't be read, or it was too much for a word. So all of it counts for more.
    public internal(set) var isPart = false

    init(edition: Int, parts: [[Coordinate]] = [], isAll: Bool = false, isUnplaced: Bool = false) {
        // As the data has them, so that they are the same on both devices.
        func number(_ value: Double) -> Double { (value * 1e7).rounded() / 1e7 }
        let parts = parts.map {
            $0.map { Coordinate(latitude: number($0.latitude), longitude: number($0.longitude)) }
        }
        (self.edition, self.parts) = (edition, PackedLines(parts))
        (self.isAll, self.isUnplaced) = (isAll, isUnplaced)
    }

    /// Whether this says more than what is known already. The newest edition counts, and of the same one all of it.
    public func adds(to known: LaterClosures?) -> Bool {
        known.map { adds(to: $0.edition, isPart: $0.isPart) } ?? true
    }

    func adds(to edition: Int, isPart: Bool) -> Bool {
        self.edition > edition || self.edition == edition && isPart && !self.isPart
    }

    /// As much as fits in so many bytes: the closed parts nearest to a place, each from end to end, as one that is cut off would look
    /// open from there on. Of the others it only says that there are some, and nobody is led anywhere.
    func shortened(to bytes: Int, near place: Coordinate?) throws -> LaterClosures {
        var short = self
        (short.parts, short.isPart, short.isUnplaced) = (PackedLines([]), true, true)
        var lines = Array(parts.lines.enumerated())
        if let place {
            let far = lines.map { $0.element.reduce(.infinity) { min($0, $1.distance(to: place)) } }
            lines.sort { far[$0.offset] < far[$1.offset] }
        }
        // Together they take less than one by one.
        var (left, kept) = (bytes - (try short.packed().count), [Int]())
        for (i, line) in lines {
            let size = try Gzip.compress(PackedLines.pack([line])).count
            if size <= left { (left, kept) = (left - size, kept + [i]) }
        }
        let all = parts.lines
        short.parts = PackedLines(kept.sorted().map { all[$0] })
        return short
    }

    /// For a file, and for the other device.
    public func packed() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try Gzip.compress(encoder.encode(self))
    }

    public init(packed data: Data) throws {
        self = try PropertyListDecoder().decode(LaterClosures.self, from: Gzip.decompressAvailable(data).data)
    }
}

/// When a hike under way learned of closures, and how. It is saved beside the hike, so that one that goes on after a restart has told
/// the hiker the same as before: no more, and nothing that is still to be told.
public struct LearnedClosures: Sendable, Hashable, Codable {
    public let closures: LaterClosures
    /// After the last fix until then.
    let at: Double
    /// Nobody knew just then where the hiker was, such as in a break. So they are still to be told of what is near.
    let mayHaveMoved: Bool
    /// When the hiker was last told that they are on a closed part. Whoever stands there sends no fix that would show it.
    private(set) var toldAt: Double?

    /// - Parameter tracker: As it is before it learns of them.
    public init(_ closures: LaterClosures, at now: Double, by tracker: HikeTracker) {
        self.closures = closures
        (at, mayHaveMoved) = (max(now, tracker.lastFix?.t ?? now), tracker.mayHaveMoved)
    }

    public mutating func told(at now: Double, by tracker: HikeTracker) { toldAt = max(now, tracker.lastFix?.t ?? now) }
}

extension Hike {
    /// The hike as it began, with what was found to be closed on it since. Nothing that was closed is left out.
    public func with(_ later: LaterClosures?) -> Hike {
        guard let later, access.status != .closed else { return self }
        var hike = self
        if later.isAll {
            hike.sections = [Section(kind: .closed, lines: lines)]
            (hike.access.status, hike.access.isPlaced, hike.route) = (.closed, true, nil)
            return hike
        }
        let parts = later.parts.lines
        if !parts.isEmpty { hike.sections.append(Section(kind: .closed, lines: parts)) }
        let hadNone = access.status == .noClosureListed || access.status == .unknown
        if !parts.isEmpty || later.isUnplaced {
            hike.access.status = .partlyClosed
            hike.access.isPlaced = (hadNone || access.isPlaced) && !later.isUnplaced
            // Nobody knows how long all of them are, when some are missing.
            hike.access.closedMiles =
                later.isPart ? 0 : access.closedMiles + parts.reduce(0) { $0 + Route.length(of: $1) } / 1609.344
        }
        // Where a part is closed that nobody can place, it can be on the route.
        if later.blocksRoute || later.isUnplaced { hike.route = nil }
        return hike
    }
}

extension Edition {
    /// What is closed on the way of a hike by these trails, and wasn't by those it began with. Nil when that is nothing, and always
    /// for an edition that isn't newer: what it lists can be open again.
    ///
    /// - Parameter number: The edition the hike began on. Nil when nobody knows.
    @concurrent
    public func laterClosures(on hike: Hike, from number: Int?) async -> LaterClosures? {
        guard let number, self.number > number, !hike.hasNoTrail, hike.access.status != .closed else { return nil }
        let later: LaterClosures
        if let route = hike.route {
            later = await closures(along: route, of: hike)
        } else {
            later = await closures(on: hike)
        }
        let after = hike.with(later)
        // That a part is closed somewhere around can be known already, but not that it can be on the route.
        let losesRoute = hike.route != nil && after.route == nil
        return losesRoute || !after.hasSameClosures(as: hike) ? later : nil
    }

    private func closures(on hike: Hike) async -> LaterClosures {
        let own = outline(hike.id)
        if own?.access.status == .closed { return LaterClosures(edition: self.number, isAll: true) }
        // The outlines have their closed parts as they are. Only of a trail that is closed as a whole they are too rough.
        let near = closedOnes(near: hike)
        let whole = near.filter { $0.access.status == .closed }
        let (full, unread) = await read(whole)
        let listed = own?.lines(.closed) ?? []
        let others = near.filter { $0.access.status != .closed }.flatMap { $0.lines(.closed) } + full.flatMap(\.lines)
        let parts = TrailLine.closed(on: hike, along: listed + others)
        let known = hike.lines(.closed) + parts
        var later = LaterClosures(
            edition: self.number, parts: parts,
            isUnplaced: own?.hasUnplacedClosure == true
                || TrailLine.isClosed(beside: hike.lines, by: listed, but: known)
                || Self.isShut(beside: hike.lines, unread, but: known))
        later.isPart = !unread.isEmpty
        return later
    }

    /// The same as before a hike along that route, by all trails it follows. The rules are the same for those that can't be read: what is
    /// closed on them is known, and their outlines say where they are.
    private func closures(along route: Route, of hike: Hike) async -> LaterClosures {
        let near = await Self.hikes(hikes, along: route.line)
        let (full, unread) = await read(hikes.filter { near.contains($0.id) })
        let outlines = unread.map { hike in
            var bare = hike
            (bare.access.status, bare.sections) = (.noClosureListed, [])
            return bare
        }
        let plan = TrailNetwork(hikes: full + outlines).plan(route)
        // These are exact in an outline too.
        let placed = unread.filter { $0.access.status != .closed }.flatMap { $0.lines(.closed) }
        let parts = TrailLine.closed(on: hike, along: plan.hike.lines(.closed) + placed)
        let known = hike.lines(.closed) + parts
        var later = LaterClosures(
            edition: self.number, parts: parts,
            isUnplaced: !plan.unplaced.isEmpty
                || TrailLine.isClosed(beside: [route.line], by: plan.closed, but: known)
                || Self.isShut(beside: [route.line], unread, but: known))
        later.isPart = !unread.isEmpty
        var way = hike
        way.lines = [route.line]
        // Of a trail with a part that nobody can place, the plan has all as closed. That doesn't say that it is on the route.
        later.blocksRoute =
            !plan.closed.isEmpty && plan.unplaced.isEmpty
            || !TrailLine.closed(on: way, along: plan.hike.lines(.closed) + placed).isEmpty
        return later
    }

    /// These in full, and the outlines of those that can't be read. Each region is read on its own, so that one takes nothing from the
    /// others.
    private func read(_ outlines: [Hike]) async -> (full: [Hike], unread: [Hike]) {
        var (full, unread): ([Hike], [Hike]) = ([], [])
        for region in regions {
            let there = outlines.filter { $0.region == region.id }
            guard !there.isEmpty else { continue }
            if let read = try? await inFull(Set(there.map(\.id))) { full += read } else { unread += there }
        }
        return (full, unread)
    }

    /// Whether something closed on trails that can't be read is on the way, where nobody can place it. Of one that is closed, or in a
    /// part that nobody can place, the outline says so.
    private static func isShut(beside path: [[Coordinate]], _ outlines: [Hike], but known: [[Coordinate]]) -> Bool {
        outlines.contains { hike in
            // What is known to be closed around a part that nobody can place doesn't say that it is that part.
            TrailLine.isClosed(
                beside: path, by: hike.isShut ? hike.lines : hike.lines(.closed),
                but: hike.hasUnplacedClosure ? [] : known, within: 13)
        }
    }
}
