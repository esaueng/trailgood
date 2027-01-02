import Foundation
import WaterKit

extension Hike {
    /// The walk the data gives a length for. It has no line of its own, so for a trail system the map can't show it.
    public struct Walk: Sendable, Hashable {
        public enum Kind: Sendable {
            case loop, nearLoop, thereAndBack
            /// Once around the outside of a trail system, with the links between its loops walked twice.
            case around
        }

        public var kind: Kind
        public var miles: Double
        /// Nil when the data doesn't say. For `thereAndBack` of both ways, and where the data has only the way there, as if the
        /// way back climbed as much.
        public var climbFeet: Double?

        /// Two miles an hour, and half an hour more for every 1,000 ft up.
        public var hours: Double { miles / 2 + (climbFeet ?? 0) / 2000 }
        public var isLoop: Bool { kind != .thereAndBack }
    }

    /// More than this, miles, takes longer than a day, so it isn't one walk.
    private static let longestWalk = 20.0
    /// A round that is less than this much of all the trails is only a small loop somewhere in them.
    private static let leastRound = 0.25

    /// Nil when there is none to give: something is listed as closed or rerouted, the trails have no set way around,
    /// or it would take more than a day.
    public var walk: Walk? {
        guard access.status == .noClosureListed || access.status == .unknown else { return nil }
        let walk: Walk? =
            switch shape {
            case .loop, .lollipop: walkMiles.map { Walk(kind: .loop, miles: $0, climbFeet: climbFeet) }
            case .nearLoop: walkMiles.map { Walk(kind: .nearLoop, miles: $0, climbFeet: climbFeet) }
            case .oneWay:
                walkMiles.map {
                    Walk(kind: .thereAndBack, miles: $0 * 2, climbFeet: climbFeet.map { $0 + (climbBackFeet ?? $0) })
                }
            case .network:
                circuitMiles.flatMap {
                    $0 >= trailMiles * Self.leastRound ? Walk(kind: .around, miles: $0, climbFeet: climbFeet) : nil
                }
            case .disconnected: nil
            }
        return walk.flatMap { $0.miles <= Self.longestWalk ? $0 : nil }
    }

    /// How hilly its walk is, by what it goes up and down for its length, in the same words as `Relief`. Nil when there is no
    /// walk or nobody knows its climb. Quick, and also known for an outline.
    public var hilliness: Relief.Hilliness? {
        guard let walk, let climb = walk.climbFeet, walk.miles > 0 else { return nil }
        // A walk that ends where it begins goes down as much as up.
        return Relief.hilliness(of: 2 * climb / (walk.miles * 5280))
    }

    /// Days of the year a trail is managed for walking, both included. It can go over New Year.
    public struct Season: Sendable, Hashable {
        public struct Day: Sendable, Hashable, Comparable {
            public var month: Int
            public var day: Int

            public static func < (a: Day, b: Day) -> Bool { (a.month, a.day) < (b.month, b.day) }
        }

        public var from: Day
        public var to: Day

        /// From "04/01-11/30". Nil for anything else.
        public init?(_ text: String) {
            guard let match = text.wholeMatch(of: /\s*(\d{1,2})\/(\d{1,2})\s*-\s*(\d{1,2})\/(\d{1,2})\s*/) else {
                return nil
            }
            func day(_ month: Substring, _ day: Substring) -> Day? {
                guard let month = Int(month), let day = Int(day), 1...12 ~= month, 1...31 ~= day else { return nil }
                return Day(month: month, day: day)
            }
            guard let from = day(match.1, match.2), let to = day(match.3, match.4) else { return nil }
            self.from = from
            self.to = to
        }

        public func contains(_ date: Date, in calendar: Calendar = .current) -> Bool {
            let parts = calendar.dateComponents([.month, .day], from: date)
            let day = Day(month: parts.month ?? 1, day: parts.day ?? 1)
            return from <= to ? from <= day && day <= to : from <= day || day <= to
        }
    }

    public var seasons: [Season] { access.season.compactMap(Season.init) }

    /// Only when every season listed could be read: one that couldn't may be the one it is now.
    public func isOutOfSeason(on date: Date, in calendar: Calendar = .current) -> Bool {
        let seasons = seasons
        return !seasons.isEmpty && seasons.count == access.season.count
            && !seasons.contains { $0.contains(date, in: calendar) }
    }

    /// What matters most about whether the trail can be walked. The first that is true, in this order.
    public enum Notice: Sendable, CaseIterable {
        case closed, partlyClosed, rerouted, outOfSeason, closuresUnknown, noClosureListed
    }

    public func notice(on date: Date, in calendar: Calendar = .current) -> Notice {
        switch access.status {
        case .closed: .closed
        case .partlyClosed: .partlyClosed
        case .rerouted: .rerouted
        case .unknown: isOutOfSeason(on: date, in: calendar) ? .outOfSeason : .closuresUnknown
        case .noClosureListed: isOutOfSeason(on: date, in: calendar) ? .outOfSeason : .noClosureListed
        }
    }

    /// Whether someone is too far away to start, more than a mile from the trail and its parking. `accuracy` is how far
    /// out `place` can be, m. Nil when that leaves it open.
    public func isTooFar(from place: Coordinate, accuracy: Double) -> Bool? {
        let away = distance(from: place)
        if away - accuracy > Self.tooFar { return true }
        return away + accuracy <= Self.tooFar ? false : nil
    }

    private static let tooFar = 1609.344

    /// How far `place` is from the nearest trail or parking here, m, in a straight line. With a route chosen only that
    /// counts, and not the other trails around it.
    public func distance(from place: Coordinate) -> Double {
        let cars = parking.map { place.distance(to: $0.coordinate) }.min() ?? .infinity
        return (route.map { [$0.line] } ?? lines).reduce(cars) { min($0, place.distance(to: $1)) }
    }

    /// The parking to drive to from `place`. Nil when the data has none.
    public func parking(from place: Coordinate?) -> Parking? {
        guard let place else { return parking.first }
        return parking.min { place.distance(to: $0.coordinate) < place.distance(to: $1.coordinate) }
    }

    /// How near someone has to be to stand where a hike begins, m: 330 ft. As on the iPhone, over the bar of Find.
    public static let atStart = 100.0

    /// Whether someone at `place` stands where it begins: no farther than `reach`, m, from its parking, its mark, or an end
    /// of its trail when it has only one. A trail system can be begun anywhere, but only these are places to begin.
    public func begins(near place: Coordinate, within reach: Double) -> Bool {
        var starts = parking.map(\.coordinate) + [mark, route?.line.first].compactMap(\.self)
        if route == nil, lines.count == 1 { starts += [lines[0].first, lines[0].last].compactMap(\.self) }
        return starts.contains { place.distance(to: $0) <= reach }
    }

    /// Where to mark the hike on a map, or to drive to where no parking is known: an end of the trail. Nil for an outline,
    /// which has only a `mark`.
    public var start: Coordinate? {
        isOutline ? nil : parking.first?.coordinate ?? route?.line.first ?? lines.first?.first
    }
}

extension Coordinate {
    /// To the nearest place on `line`, m. Straight pieces are treated as flat, which is exact enough for these.
    public func distance(to line: [Coordinate]) -> Double {
        let metre = 180 / (.pi * Geo.earthRadius)
        let narrow = cos(latitude * .pi / 180)
        func flat(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - longitude) * narrow / metre, (c.latitude - latitude) / metre)
        }
        guard let first = line.first else { return .infinity }
        var a = flat(first)
        var best = hypot(a.x, a.y)
        for next in line.dropFirst() {
            let b = flat(next)
            let (dx, dy) = (b.x - a.x, b.y - a.y)
            let along = dx * dx + dy * dy
            let t = along > 0 ? min(max(-(a.x * dx + a.y * dy) / along, 0), 1) : 0
            best = min(best, hypot(a.x + t * dx, a.y + t * dy))
            a = b
        }
        return best
    }
}

/// Whether a hike that has just started did so too far away, from one fix after another until one tells.
public struct TooFarCheck: Sendable {
    private let hike: Hike
    private let startedAt: Double
    private var isDone: Bool

    /// - Parameter wasThere: The hiker was known to be near enough at the start. Then nothing after it is too far.
    public init(hike: Hike, startedAt: Double, wasThere: Bool) {
        self.hike = hike
        self.startedAt = startedAt
        isDone = wasThere
    }

    /// How far away the hiker is, m, once a fix tells that this is too far. Only once, and nil until then.
    public mutating func distanceIfTooFar(_ fix: GPSFix) -> Double? {
        // Core Location can start with an old fix, from before the hike.
        guard !isDone, fix.t >= startedAt,
            let isTooFar = hike.isTooFar(from: fix.coordinate, accuracy: fix.horizontalAccuracy ?? .infinity)
        else { return nil }
        isDone = true
        return isTooFar ? hike.distance(from: fix.coordinate) : nil
    }
}
