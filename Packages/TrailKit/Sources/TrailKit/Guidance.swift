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
        /// On another trail than the hiker's own route. `distance` is how far along the trails it is to where they left
        /// it, and `toward` which way that is, when one is known that stays clear of every closed part.
        case offRoute(distance: Double?, toward: Toward?)
        /// At the end of the walk, when that is somewhere else than where the hiker joined the trail.
        case routeEnd
        /// How far along the walk the hiker is.
        case onRoute(HikeTracker.Place)
        /// Not there yet since the start.
        case notReached(ToTrail?)
        case onTrail
        /// There is no trail to follow. `toStart` is the straight way there, when nobody knows how the hiker could walk back.
        case onOwnWay(toStart: Toward?)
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
    /// The hiker follows a route of their own, and not a hike's walk.
    public let isOwnRoute: Bool
    /// The nearest place to follow is on no trail we know, but where their route goes the way they once walked.
    public let isOwnWay: Bool
    /// Something that comes later, for as long as it is to be read. It takes the band only while all is well on the trail.
    public var caution: Caution?
    /// The next turn. Only along the walk, so there is none whenever something about the trail matters more.
    public var turn: NextTurn? {
        didSet { if case .onRoute = now {} else { turn = nil } }
    }
    /// How long it still takes: to the end of the walk, or else back to the start. An estimate, and nil whenever it would
    /// be wrong or says no more than the distance does.
    public private(set) var forecast: TimeForecast?
    /// The middle of it, s.
    public var timeLeft: Double? { forecast?.time }

    /// The way back leads to the parking when that is this close to its end, m.
    private static let atParking = 50.0
    /// Under this from the end of the way back there is nothing to lead along, m.
    private static let atStart = 25.0
    /// From this far on the way back has a time, m: a quarter mile.
    private static let worthTiming = 400.0

    /// - Parameters:
    ///   - facing: Which way the hiker faces, degrees true, when the phone knows.
    ///   - wantsWayBack: The hiker has asked for it.
    ///   - walksOn: The hiker is back, or at the end of the walk, but goes on.
    ///   - climbAlong: What goes up and down along a line, for the time of the way back. Nil, or saying nil, it is for level
    ///     ground.
    public init(
        _ tracker: HikeTracker, on hike: Hike, facing: Double?, wantsWayBack: Bool, walksOn: Bool,
        climbAlong: (([Coordinate]) -> Climb?)? = nil
    ) {
        func toward(_ place: TrailGraph.Position) -> Toward? {
            tracker.bearing(to: place).map { bearing in
                Toward(
                    distance: place.distance, bearing: bearing,
                    turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
            }
        }
        hasPlace = tracker.lastFix != nil
        isNearClosed = tracker.isNearClosed
        isAllClosed = tracker.isAllClosed || tracker.nearest != nil && !tracker.hasOpenTrail
        hasClosedPart = tracker.hasClosedPart || hike.hasUnplacedClosure
        isOwnRoute = hike.route != nil
        isOwnWay =
            tracker.nearest.map { near in
                hike.ownStretches.contains { near.coordinate.distance(to: $0) <= 1 }
            } ?? false
        // It could lead through a closed part that nobody can place.
        let way = hike.hasUnplacedClosure ? nil : tracker.wayBack
        wayBack = way
        let walking = tracker.heading
        turnBack = way?.heading.flatMap { back in walking.map { TrailGraph.turn(from: $0, to: back) } }
        isAtStart =
            way.map {
                $0.length <= Self.atStart || tracker.isStillAtStart && [.onTrail, .onOwnWay].contains(tracker.status)
            }
            ?? false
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

        // A walk can come by its start on the way, and that is not being back, unless the hiker wants to be.
        let isBack = tracker.isBackAtStart && !walksOn && (wantsWayBack || !tracker.isPassingStart)
        // Nobody is led along a walk that a closed part could be on.
        let onRoute = hike.hasUnplacedClosure ? nil : tracker.onRoute
        switch tracker.status {
        case .paused: now = .paused
        case .waitingForGPS: now = .finding
        case .gpsLost: now = .gpsLost
        case _ where tracker.isDriving: now = .driving
        case .onClosed: now = .onClosed
        // Off the trail too: the car can be a little away from it.
        case .offTrail: now = isBack ? .back : .offTrail(toTrail)
        case .notReached: now = .notReached(toTrail)
        case .onOwnWay where !isBack && !(wantsWayBack && way?.heading != nil):
            let start = way == nil && !tracker.isStillAtStart ? tracker.start : nil
            now = .onOwnWay(
                toStart: start.flatMap { start in
                    tracker.lastFix.map { fix in
                        let bearing = fix.coordinate.bearing(to: start)
                        return Toward(
                            distance: fix.coordinate.distance(to: start), bearing: bearing,
                            turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
                    }
                })
        case .onTrail, .onOwnWay:
            if let ahead = tracker.closedAhead {
                now = .closedAhead(distance: ahead, turnsAround: turnBack.map { abs($0) >= 90 } ?? false)
            } else if isBack {
                now = .back
            } else if wantsWayBack, way != nil, isNearClosed {
                now = .wayBackOnMap
            } else if wantsWayBack, let bearing = way?.heading {
                now = .wayBack(bearing: bearing, turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
            } else if isAllClosed {
                now = .allClosed
            } else {
                switch onRoute {
                // Close to a closed part the way back matters more, and GPS can't tell for sure which trail this is.
                case .on(let place) where !place.isFinished:
                    now = isNearClosed || tracker.closedNearby != nil ? .onTrail : .onRoute(place)
                case .on where !walksOn: now = .routeEnd
                case .off(let way) where isOwnRoute:
                    let bearing = isNearClosed ? nil : way?.heading
                    now = .offRoute(
                        distance: way?.length,
                        toward: bearing.map { bearing in
                            Toward(
                                distance: way?.length ?? 0, bearing: bearing,
                                turn: facing.map { TrailGraph.turn(from: $0, to: bearing) })
                        })
                default: now = .onTrail
                }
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
        switch now {
        case .onRoute(let place): forecast = place.forecast
        case .onTrail, .onOwnWay, .wayBack, .wayBackOnMap, .routeEnd:
            forecast = way.flatMap {
                $0.length >= Self.worthTiming ? tracker.forecast(for: $0.length, climb: climbAlong?($0.line)) : nil
            }
        default: break
        }
    }

    /// Whether there is a way back to ask for.
    public var offersWayBack: Bool { wayBack != nil && !isAtStart }
}
