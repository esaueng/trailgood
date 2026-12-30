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
    var isUnplaced = false
    /// The hiker's own route goes there, so nobody is led along it any more.
    var blocksRoute = false

    init(edition: Int, parts: [[Coordinate]] = [], isAll: Bool = false, isUnplaced: Bool = false) {
        // As the data has them, so that they are the same on both devices.
        func number(_ value: Double) -> Double { (value * 1e7).rounded() / 1e7 }
        let parts = parts.map {
            $0.map { Coordinate(latitude: number($0.latitude), longitude: number($0.longitude)) }
        }
        (self.edition, self.parts) = (edition, PackedLines(parts))
        (self.isAll, self.isUnplaced) = (isAll, isUnplaced)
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
            hike.access.closedMiles += parts.reduce(0) { $0 + Route.length(of: $1) } / 1609.344
        }
        if later.blocksRoute { hike.route = nil }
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
        let later: LaterClosures?
        if let route = hike.route {
            later = await closures(along: route, of: hike)
        } else {
            later = await closures(on: hike)
        }
        guard let later, later.blocksRoute || !hike.with(later).hasSameClosures(as: hike) else { return nil }
        return later
    }

    private func closures(on hike: Hike) async -> LaterClosures {
        let own = outline(hike.id)
        if own?.access.status == .closed { return LaterClosures(edition: self.number, isAll: true) }
        // The outlines have their closed parts as they are. Only of a trail that is closed as a whole they are too rough.
        let near = closedOnes(near: hike)
        let whole = near.filter { $0.access.status == .closed }
        let full = whole.isEmpty ? [] : (try? await inFull(Set(whole.map(\.id)))) ?? []
        let listed = own?.lines(.closed) ?? []
        let others = near.filter { $0.access.status != .closed }.flatMap { $0.lines(.closed) } + full.flatMap(\.lines)
        let parts = TrailLine.closed(on: hike, along: listed + others)
        return LaterClosures(
            edition: self.number, parts: parts,
            isUnplaced: own?.hasUnplacedClosure == true
                || TrailLine.isClosed(beside: hike.lines, by: listed, but: hike.lines(.closed) + parts))
    }

    /// The same as before a hike along that route.
    private func closures(along route: Route, of hike: Hike) async -> LaterClosures? {
        let plan = await plan(route)
        guard !plan.isUnread else { return nil }
        let parts = TrailLine.closed(on: hike, along: plan.hike.lines(.closed))
        var later = LaterClosures(
            edition: self.number, parts: parts,
            isUnplaced: !plan.unplaced.isEmpty
                || TrailLine.isClosed(beside: [route.line], by: plan.closed, but: hike.lines(.closed) + parts))
        later.blocksRoute = !plan.closed.isEmpty || !plan.unplaced.isEmpty
        return later
    }
}
