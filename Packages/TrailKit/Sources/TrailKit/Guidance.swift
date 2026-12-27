import Foundation

/// What the band says during a hike. One thing at a time, in the order of DESIGN.md, which also has the words.
public struct Guidance: Sendable, Hashable {
    public enum Now: Sendable, Hashable {
        case paused, finding, gpsLost, driving
        /// On a part that is listed as closed.
        case onClosed
        /// On the way the hiker is walking. `turnsAround` when there is a way back, behind them.
        case closedAhead(distance: Double, turnsAround: Bool)
        /// Back where the hiker joined the trail.
        case back
        /// Nil when the data has no trail at all.
        case offTrail(ToTrail?)
        /// The hiker has asked for the way back. `turn` is as in `Toward`.
        case wayBack(bearing: Double, turn: Double?)
        /// The same, but so close to a closed part that an arrow could be taken for the way there.
        case wayBackOnMap
        /// On a trail that is listed as closed from end to end.
        case allClosed
        /// Not there yet since the start.
        case notReached(ToTrail?)
        case onTrail
    }

    /// Something to go to, or to stay away from.
    public struct Toward: Sendable, Hashable {
        public var distance: Double
        /// Degrees true.
        public var bearing: Double
        /// How far to turn, degrees: 90 is to the right, and -90 to the left. Nil when nobody knows which way the
        /// hiker is facing.
        public var turn: Double?
    }

    /// How to get to the trail. A direction only where that leads along or over no closed part.
    public enum ToTrail: Sendable, Hashable {
        case toward(Toward, isCloserPartClosed: Bool)
        /// Past a closed part, or perhaps, when nobody can say where that is.
        case pastClosed(distance: Double)
        case unplacedClosure(distance: Double)
        /// All of the trail is listed as closed.
        case closed
    }

    public private(set) var now = Now.finding
    /// The way back, when one is known that stays clear of every closed part.
    public private(set) var wayBack: TrailGraph.Way?
    /// Whether to draw it: when the hiker asks for it, or has to turn around.
    public private(set) var showsWayBack = false
    /// How far to turn from the way the hiker walks to the way back, degrees.
    public private(set) var turnBack: Double?
    /// There is a place to show on the map, though perhaps an old one.
    public let hasPlace: Bool
    /// Hardly away from where the way back ends.
    public private(set) var isAtStart = false
    /// The way back ends at the parking.
    public private(set) var isParkingAtStart = false
    /// So close to a closed part that a rough direction could lead there.
    public let isNearClosed: Bool
    /// A closed part close by, when `now` says nothing about it.
    public private(set) var closedNearby: Toward?
    /// The whole trail is listed as closed.
    public let isAllClosed: Bool
    /// Some of it is, so there can be no way back that avoids that.
    public let hasClosedPart: Bool

    /// The way back leads to the parking when that is this close to its end, m.
    private static let atParking = 50.0
    /// An arrow looks this far ahead, and GPS can be a little off, m. With no closed part that near, following it
    /// can't lead onto one.
    private static let nearClosed = TrailGraph.Way.reach + 10
    /// Under this from the end of the way back there is nothing to lead along, m.
    private static let atStart = 25.0

    /// - Parameters:
    ///   - facing: Which way the hiker faces, degrees true, when the phone knows.
    ///   - wantsWayBack: The hiker has asked for it.
    ///   - walksOn: The hiker is back, but goes on.
    public init(_ tracker: HikeTracker, on hike: Hike, facing: Double?, wantsWayBack: Bool, walksOn: Bool) {
        func toward(_ place: TrailGraph.Position) -> Toward? {
            tracker.bearing(to: place).map { bearing in
                Toward(
                    distance: place.distance, bearing: bearing,
                    turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
            }
        }
        hasPlace = tracker.lastFix != nil
        isNearClosed = tracker.closedNearby.map { $0.distance < Self.nearClosed } ?? false
        isAllClosed = tracker.isAllClosed || tracker.nearest != nil && !tracker.hasOpenTrail
        hasClosedPart = tracker.hasClosedPart || hike.hasUnplacedClosure
        // It could lead through a closed part that nobody can place.
        let way = hike.hasUnplacedClosure ? nil : tracker.wayBack
        wayBack = way
        let walking = tracker.heading
        turnBack = way?.heading.flatMap { back in walking.map { TrailGraph.turn(from: $0, to: back) } }
        isAtStart =
            way.map { $0.length <= Self.atStart || !tracker.hasLeftStart && tracker.status == .onTrail } ?? false
        if let start = tracker.start {
            isParkingAtStart = hike.parking.contains { $0.coordinate.distance(to: start) <= Self.atParking }
        }

        var toTrail: ToTrail? {
            guard let near = tracker.nearest else { return nil }
            if isAllClosed, !(wantsWayBack && way != nil) { return .closed }
            if hike.hasUnplacedClosure { return .unplacedClosure(distance: near.distance) }
            guard !tracker.isBehindClosedPart, let toward = toward(near) else {
                return .pastClosed(distance: near.distance)
            }
            return .toward(toward, isCloserPartClosed: tracker.isCloserPartClosed)
        }

        let isBack = tracker.isBackAtStart && !walksOn
        switch tracker.status {
        case .paused: now = .paused
        case .waitingForGPS: now = .finding
        case .gpsLost: now = .gpsLost
        case _ where tracker.isDriving: now = .driving
        case .onClosed: now = .onClosed
        // Off the trail too: the car can be a little away from it.
        case .offTrail: now = isBack ? .back : .offTrail(toTrail)
        case .notReached: now = .notReached(toTrail)
        case .onTrail:
            if let ahead = tracker.closedAhead {
                now = .closedAhead(distance: ahead, turnsAround: turnBack.map { abs($0) >= 90 } ?? false)
            } else if isBack {
                now = .back
            } else if wantsWayBack, way != nil, isNearClosed {
                now = .wayBackOnMap
            } else if wantsWayBack, let bearing = way?.heading {
                now = .wayBack(bearing: bearing, turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
            } else {
                now = isAllClosed ? .allClosed : .onTrail
            }
        }

        // During a break the hiker can be anywhere.
        showsWayBack = way != nil && wantsWayBack && now != .back && now != .paused
        closedNearby = tracker.closedNearby.flatMap(toward)
        switch now {
        case .closedAhead(_, turnsAround: true): (showsWayBack, closedNearby) = (true, nil)
        case .paused, .finding, .gpsLost, .onClosed, .closedAhead, .offTrail(.pastClosed): closedNearby = nil
        default: break
        }
    }

    /// Whether there is a way back to ask for.
    public var offersWayBack: Bool { wayBack != nil && !isAtStart }
}
