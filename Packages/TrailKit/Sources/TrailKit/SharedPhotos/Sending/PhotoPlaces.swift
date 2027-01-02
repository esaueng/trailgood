import Foundation

/// A spot on a trail, as others get it. It says where on the trail, and not where the hiker stood.
public struct PhotoPlace: Sendable, Hashable {
    public var trail: Hike.ID
    /// The trail's name, for the screen. It isn't sent.
    public var name: String
    /// Four decimals, as more would say more than anybody needs: that is 36 ft north or south.
    public var at: Coordinate
    /// m from where the hike began. It stays on this iPhone.
    public var along: Double

    static func rounded(_ place: Coordinate) -> Coordinate {
        Coordinate(
            latitude: (place.latitude * 10_000).rounded() / 10_000,
            longitude: (place.longitude * 10_000).rounded() / 10_000)
    }
}

/// Where on our trails a photo can be shown: where it was taken, moved onto the nearest trail, and what else the hiker walked around
/// there, so that they can move it along the trail.
public struct PhotoPlaces: Sendable, Hashable {
    public enum Problem: Error, Sendable, Hashable {
        /// Nobody knows where on the hike it was.
        case notKnown
        case farFromTrails
        /// The trails around it can't be read now.
        case unread
    }

    /// How far a photo may be from the trail that it is shown on, m. GPS is off by 5 to 25 m, and under leaves our line can be too. So
    /// whoever was on the trail is hardly ever farther from it than this. Farther away it was somewhere else, such as at a house or a
    /// camp, and then saying that it was on the trail would be wrong, and would give away more than that.
    public static let reach = 50.0
    /// How far along the walk it can be moved either way, m. Half a mile.
    static let around = 805.0
    /// From one spot to the next, m. About as far as the fourth decimal tells apart.
    static let step = 10.0
    /// Two trails this much closer or farther, m, are the same for GPS. Then it is the one that the hike was on.
    static let asClose = 10.0

    /// In the order of the walk, and no two next to each other alike.
    public let all: [PhotoPlace]
    /// Where it was taken.
    public let first: Int

    init?(around spot: PhotoSpot, walked: WalkedTimes, on trails: TrailNetwork, of hike: Hike.ID?) {
        guard let own = trails.place(near: spot.place, along: spot.along, of: hike) else { return nil }
        var (all, first) = ([PhotoPlace](), 0)
        func add(_ place: PhotoPlace?) {
            guard let place, all.last.map({ ($0.at, $0.trail) != (place.at, place.trail) }) ?? true else { return }
            all.append(place)
        }
        let before = stride(from: spot.along - Self.around, to: spot.along - Self.step / 2, by: Self.step)
        for along in before {
            add(walked.place(along: along).flatMap { trails.place(near: $0, along: along, of: hike) })
        }
        add(own)
        first = all.count - 1
        for count in 1...Int(Self.around / Self.step) {
            let along = spot.along + Double(count) * Self.step
            add(walked.place(along: along).flatMap { trails.place(near: $0, along: along, of: hike) })
        }
        (self.all, self.first) = (all, first)
    }
}

extension TrailNetwork {
    /// The nearest place on a trail of our data.
    fileprivate func place(near place: Coordinate, along: Double, of hike: Hike.ID?) -> PhotoPlace? {
        let here = Bounds([place])
        let near = graph.edges.compactMap { edge -> (owners: [Int], at: Coordinate, away: Double)? in
            guard here.meets(edge.bounds, margin: PhotoPlaces.reach),
                let found = edge.nearest(to: place, within: PhotoPlaces.reach)
            else { return nil }
            return (edge.owners, found.point, found.distance)
        }
        guard let nearest = near.min(by: { $0.away < $1.away }) else { return nil }
        func own(_ owners: [Int]) -> Int? { owners.first { hikes[$0].id == hike } }
        let best =
            near.filter { $0.away <= nearest.away + PhotoPlaces.asClose && own($0.owners) != nil }
            .min { $0.away < $1.away } ?? nearest
        guard let owner = own(best.owners) ?? best.owners.first else { return nil }
        return PhotoPlace(
            trail: hikes[owner].id, name: hikes[owner].name, at: PhotoPlace.rounded(best.at), along: along)
    }
}

extension WalkedTimes {
    /// Where the hiker was so far into the hike, m. Nil where nobody knows, as where GPS was missing.
    func place(along: Double) -> Coordinate? {
        guard let first = stays.first, let last = stays.last, along >= first.along, along <= last.along else {
            return nil
        }
        // The first one that is as far.
        var (low, high) = (0, stays.count - 1)
        while low < high {
            let middle = (low + high) / 2
            if stays[middle].along >= along { high = middle } else { low = middle + 1 }
        }
        let to = stays[low]
        guard low > 0, to.along > along else { return to.place }
        let from = stays[low - 1]
        guard to.after == .walk else { return nil }
        let share = (along - from.along) / (to.along - from.along)
        return Coordinate(
            latitude: from.place.latitude + share * (to.place.latitude - from.place.latitude),
            longitude: from.place.longitude + share * (to.place.longitude - from.place.longitude))
    }
}

extension Edition {
    /// Where each of these photos can be shown, or why it can't be.
    ///
    /// - Parameters:
    ///   - walked: The hike they are on.
    ///   - hike: The trail it was on.
    @concurrent
    public func places(
        for photos: [HikePhoto], on walked: WalkedTimes?, of hike: Hike.ID?
    ) async -> [HikePhoto.ID: Result<PhotoPlaces, PhotoPlaces.Problem>] {
        let spots = photos.compactMap { photo in photo.spot.map { (photo.id, $0) } }
        var found = Dictionary(
            uniqueKeysWithValues: photos.map { ($0.id, Result<PhotoPlaces, PhotoPlaces.Problem>.failure(.notKnown)) })
        guard !spots.isEmpty else { return found }
        let line = spots.flatMap { _, spot in
            stride(from: -PhotoPlaces.around, through: PhotoPlaces.around, by: 100).compactMap {
                walked?.place(along: spot.along + $0)
            } + [spot.place]
        }
        let trails = try? await network(along: line)
        for (id, spot) in spots {
            guard let trails else {
                found[id] = .failure(.unread)
                continue
            }
            let places = PhotoPlaces(
                around: spot, walked: walked ?? WalkedTimes(stays: []), on: trails, of: hike)
            found[id] = places.map { .success($0) } ?? .failure(.farFromTrails)
        }
        return found
    }
}

/// The month in which a photo was taken, and never the day.
public enum PhotoMonth {
    /// Such as "2026-12". Nil for a time that can't be right, or that the service doesn't take.
    public static func of(_ time: Double, in zone: TimeZone = .current, now: Date = .now) -> String? {
        let month = name(of: Date(timeIntervalSince1970: time), in: zone)
        // Not later than it is anywhere on earth.
        guard let first = TimeZone(secondsFromGMT: 14 * 3600) else { return nil }
        return month >= "2015-01" && month <= name(of: now, in: first) ? month : nil
    }

    private static func name(of date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
    }
}
