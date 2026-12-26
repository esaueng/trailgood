import Foundation
import WaterKit

/// Follows a hike from GPS fixes: distance hiked, whether the hiker is on the trail, and the way back.
/// The same fixes always give the same result, so a recording replays exactly. Times are Unix seconds.
public struct HikeTracker: Sendable {
    public struct Config: Sendable {
        /// Off the trail beyond this plus the fix's own accuracy, m. TrailGood Data counts two
        /// sources as the same route within 25 m, so the line itself can be out by that much.
        public var trailWidth = 25.0
        /// Off the trail only after this long, s, so one bad fix never warns.
        public var offTrailAfter = 10.0
        /// Fixes further apart than this start that wait again, s.
        public var maxFixGap = 10.0
        /// No usable fix for this long is lost GPS, s.
        public var gpsLostAfter = 20.0
        /// Shorter moves are GPS wander, m. A fix less accurate than this needs a longer move, up to 15 m.
        public var minimumStep = 5.0
        /// Slower than this is standing still, m/s.
        public var minimumSpeed = 0.3
        /// A gap in GPS counts as walked in a straight line only up to this speed, m/s, and this long, s.
        /// After longer, such as with the app closed, a drive could look like a walk.
        public var maximumGapSpeed = 3.0
        public var maximumGap = 600.0
        /// This close to a closed stretch, m, is worth a warning: about half a minute's walk.
        public var closedWarning = 50.0
        /// This far from it the warning is ready again, m.
        public var closedWarningReset = 150.0
        /// Off a closed stretch only after this long nearer to an open one, s.
        public var openAfter = 10.0

        public init() {}
    }

    public enum Status: Sendable, Hashable {
        case waitingForGPS
        /// Not on the trail yet since starting.
        case notReached
        case onTrail
        /// On a stretch of the trail that is listed as closed.
        case onClosed
        case offTrail
        case gpsLost
    }

    /// Something to tell the hiker.
    public enum Event: Sendable, Hashable {
        case reachedTrail, offTrail, backOnTrail, nearClosed, gpsLost, gpsBack
    }

    public let startedAt: Double
    public private(set) var distance = 0.0
    /// The path walked, in pieces split where GPS was missing.
    public private(set) var path: [[Coordinate]] = []
    public private(set) var lastFix: GPSFix?
    /// The nearest place on the trail to the last fix.
    public private(set) var nearest: TrailGraph.Position?
    /// The shortest way back along the trail to where the hiker joined it, m. Nil off the trail, or on
    /// a piece the data does not connect to the start.
    public private(set) var backToStart: Double?
    /// The nearest closed stretch, when it is close enough to warn about.
    public private(set) var closedNearby: TrailGraph.Position?

    private let graph: TrailGraph
    private let config: Config
    private var filter: GPSFilter
    private var isOff = false
    private var isLost = false
    private var isOnClosed = false
    private var openSince: Double?
    private var hasWarnedOfClosed = false
    /// GPS came back after a gap in a place that may be off the trail, and it is too soon to say.
    private var isUnsure = false
    private var beyondSince: Double?
    private var counted: (at: Coordinate, t: Double)?
    private var origin: TrailGraph.Origin?
    /// The phone is not moving, so Core Location has stopped sending fixes on purpose.
    private var isStill = false
    /// Set after replaying a saved hike, until the first new fix.
    private var resumedAt: Double?

    public init(graph: TrailGraph, startedAt: Double, config: Config = Config()) {
        self.graph = graph
        self.startedAt = startedAt
        self.config = config
        // MadeGood's filter with limits for a phone under trees, on foot or by bike.
        var gps = GPSFilter.Config()
        gps.maxHorizontalAccuracy = 40
        gps.maxSpeed = 20
        filter = GPSFilter(config: gps)
    }

    public var status: Status {
        if isLost { return .gpsLost }
        if lastFix == nil || resumedAt != nil || isUnsure { return .waitingForGPS }
        if origin == nil { return .notReached }
        return isOff ? .offTrail : isOnClosed ? .onClosed : .onTrail
    }

    /// Direction from the last fix to the nearest trail, degrees true.
    public var bearingToTrail: Double? { nearest.flatMap(bearing) }

    /// Direction from the last fix to a place on the trail, degrees true.
    public func bearing(to position: TrailGraph.Position) -> Double? {
        lastFix.map { $0.coordinate.bearing(to: position.coordinate) }
    }

    @discardableResult
    public mutating func ingest(_ fix: GPSFix) -> [Event] {
        guard case .accepted(let accepted) = filter.ingest(fix) else { return [] }
        var events: [Event] = []
        if isLost {
            isLost = false
            events.append(.gpsBack)
        }
        isStill = false
        resumedAt = nil
        let previous = lastFix
        let gap = previous.map { fix.t - $0.t } ?? 0
        if gap > config.maxFixGap { isUnsure = true }
        lastFix = fix
        measure(fix, after: previous, speed: accepted.speed, isAnchor: accepted.isAnchor)
        guard let near = graph.nearest(to: fix.coordinate) else { return events }
        nearest = near

        // At a junction with a closed stretch GPS cannot tell which trail it is, so the open one counts.
        var way = near
        if !graph.isClosed(at: near) {
            if gap > config.maxFixGap { openSince = nil }
            let since = openSince ?? fix.t
            openSince = since
            if fix.t - since >= config.openAfter { isOnClosed = false }
        } else if let open = graph.nearest(to: fix.coordinate, closed: false), open.distance <= TrailGraph.snap {
            openSince = nil
            if !isOnClosed { way = open }
        } else {
            openSince = nil
            isOnClosed = true
        }

        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        let isOn = near.distance <= config.trailWidth
        if origin == nil {
            if isOn {
                origin = graph.origin(at: way)
                events.append(.reachedTrail)
            }
        } else if isOff {
            if isOn {
                isOff = false
                beyondSince = nil
                events.append(.backOnTrail)
            }
        } else if near.distance > config.trailWidth + accuracy {
            if gap > config.maxFixGap { beyondSince = nil }
            let since = beyondSince ?? fix.t
            beyondSince = since
            if fix.t - since >= config.offTrailAfter {
                isOff = true
                isUnsure = false
                events.append(.offTrail)
            }
        } else {
            beyondSince = nil
        }
        if beyondSince == nil || isOff { isUnsure = false }
        if graph.hasClosed, noticeClosed(from: fix.coordinate) { events.append(.nearClosed) }
        backToStart = isOff || isUnsure || isOnClosed ? nil : origin.flatMap { graph.distance(from: $0, to: way) }
        return events
    }

    /// True when the hiker should be warned of a closed stretch: once each time they come close to one.
    private mutating func noticeClosed(from place: Coordinate) -> Bool {
        let closed = graph.nearest(to: place, closed: true)
        let distance = closed?.distance ?? .infinity
        closedNearby = distance <= config.closedWarning ? closed : nil
        if distance > config.closedWarningReset { hasWarnedOfClosed = false }
        guard closedNearby != nil, !hasWarnedOfClosed, origin != nil, !isUnsure else { return false }
        hasWarnedOfClosed = true
        return true
    }

    /// Core Location says the phone has stopped moving, so no fixes are expected until it moves.
    public mutating func setStill(_ still: Bool) { isStill = still }

    /// Call after replaying a saved hike: its last fix is old, but GPS has only just been asked again.
    public mutating func resume(at now: Double) { resumedAt = now }

    /// Call about once a second: notices when fixes stop coming.
    public mutating func tick(at now: Double) -> [Event] {
        guard let lastFix, !isLost, !isStill,
            now - max(lastFix.t, resumedAt ?? lastFix.t) >= config.gpsLostAfter
        else { return [] }
        isLost = true
        beyondSince = nil
        return [.gpsLost]
    }

    private mutating func measure(_ fix: GPSFix, after previous: GPSFix?, speed: Double?, isAnchor: Bool) {
        let here = fix.coordinate
        guard let last = counted, let previous else {
            counted = (here, fix.t)
            path.append([here])
            return
        }
        let step = last.at.distance(to: here)
        if isAnchor {
            // The straight line across a gap is the least that was walked. Faster than a run is not a walk.
            // The gap starts at the last fix, not the last counted place: a rest before it is not part of it.
            // Both the move since that fix and the step that would count have to fit in it, or drift would count.
            let gap = max(fix.t - previous.t, 1)
            let move = max(step, previous.coordinate.distance(to: here))
            if step >= config.minimumStep, gap <= config.maximumGap, move / gap <= config.maximumGapSpeed {
                distance += step
            }
            path.append([here])
            counted = (here, fix.t)
            return
        }
        guard step >= max(config.minimumStep, min(fix.horizontalAccuracy ?? 0, 15)),
            speed.map({ $0 >= config.minimumSpeed }) ?? true
        else { return }
        distance += step
        path[path.count - 1].append(here)
        counted = (here, fix.t)
    }
}

extension GPSFix {
    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}
