import Foundation
import WaterKit

/// Follows a hike from GPS fixes: distance hiked, whether the hiker is on the trail, and the way back. Without a trail it leads
/// back the way the hiker came.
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
        /// Less accurate fixes are left out, m.
        public var maximumAccuracy = 40.0
        /// Shorter moves are GPS wander, m. So is one shorter than one and a half times the fix's accuracy, or
        /// three times without a speed to check it against.
        public var minimumStep = 5.0
        /// Standing still after a gap in GPS, a shorter move is drift, m: the first fixes are often further out than
        /// they say. Longer would lose short walks between two rests.
        public var minimumStillStep = 30.0
        /// Slower than this is standing still, m/s.
        public var minimumSpeed = 0.3
        /// Distance is at most this times what the measured speed adds up to. Under trees, places jump about far
        /// more than that speed does.
        public var speedMargin = 1.05
        /// Up to this much of what the speed allows, m, is kept for the next move: wander makes one move too short
        /// and the next too long.
        public var maximumCarry = 20.0
        /// Faster than this is not on foot, m/s, and for this long, s, it is a drive.
        public var maximumSpeed = 7.0
        public var driveAfter = 10.0
        /// A drive is over after this long at walking speed or slower, s: more than a stop at a junction.
        public var driveOverAfter = 60.0
        /// Walking this far after a drive goes on with the hike, m. Less is the way from the car to the door.
        public var hikeOnAfter = 200.0
        /// Driving on before walking this far, m, takes that back: a line of cars can look like a walk. It is meant to
        /// keep a walk of 500 m, of which rough GPS can miss a tenth.
        public var minimumHikeOn = 450.0
        /// Fixes further apart than this are a gap in the path, s.
        public var pathGap = 30.0
        /// A gap in GPS counts as walked in a straight line only up to this speed, m/s, and this long, s.
        /// After longer, such as with the app closed, a drive could look like a walk.
        public var maximumGapSpeed = 3.0
        public var maximumGap = 600.0
        /// A move without a measured speed counts only once places have not jumped for this long, s: one can be out for
        /// several seconds.
        public var steadyAfter = 10.0
        /// This close to a closed stretch, m, is worth a warning: about half a minute's walk.
        public var closedWarning = 50.0
        /// This far from it the warning is ready again, m.
        public var closedWarningReset = 150.0
        /// Off a closed stretch only after this long nearer to an open one, s.
        public var openAfter = 10.0
        /// On a closed stretch for this long, s, before saying so, so one bad fix never warns.
        public var closedAfter = 5.0
        /// Without a direction from GPS, it takes a move this long to tell which way the hiker walks, m.
        public var headingStep = 10.0
        /// This long after the last such move the hiker may have turned round, s.
        public var walkingFor = 15.0
        /// Back at the start this close to it, m, once the hiker was `awayFromStart` from it.
        public var backWithin = 25.0
        public var awayFromStart = 60.0
        /// For this long, s, so that one bad fix isn't it.
        public var awayAfter = 10.0
        /// GPS often begins with a bad fix. For this long, s, two in a row that are further from it than the hiker can have
        /// gone mean that they didn't join the trail there.
        public var settling = 10.0

        public init() {}
    }

    public enum Status: Sendable, Hashable {
        /// The hiker has stopped it. No fixes are taken.
        case paused
        case waitingForGPS
        /// Not on the trail yet since starting.
        case notReached
        case onTrail
        /// On a stretch of the trail that is listed as closed.
        case onClosed
        case offTrail
        case gpsLost
        /// There is no trail to follow: the hiker goes where they like.
        case onOwnWay
    }

    /// Something to tell the hiker.
    public enum Event: Sendable, Hashable {
        case reachedTrail, offTrail, backOnTrail, nearClosed, onClosed, driving, gpsLost, gpsBack, backAtStart
        /// Off the route, on another trail. The route is done, somewhere else than where the hiker joined the trail.
        case offRoute, endOfRoute
    }

    public let startedAt: Double
    public private(set) var distance = 0.0
    /// How long the hiker was on the move for that, s, without standing still and without breaks.
    public private(set) var movingTime = 0.0
    /// The path walked, in pieces split where GPS was missing.
    public private(set) var path: [[Coordinate]] = []
    public private(set) var lastFix: GPSFix?
    /// The nearest place on the trail to go to: on a part not listed as closed, unless all of it is.
    public private(set) var nearest: TrailGraph.Position?
    /// A closed part is closer than `nearest`.
    public private(set) var isCloserPartClosed = false
    /// The straight way to `nearest` leads along or across a closed part, so no direction is given.
    public private(set) var isBehindClosedPart = false
    /// Which way the hiker walks, degrees true. Kept while standing still.
    public private(set) var heading: Double?
    /// Back where the hiker joined the trail, after having been away from there.
    public private(set) var isBackAtStart = false
    /// The hiker only came by there in the middle of the walk.
    public private(set) var isPassingStart = false
    /// The hiker has been on the trail further from where they joined it than GPS wanders.
    public private(set) var hasLeftStart = false
    private var away = Spell()
    /// They haven't, and by the last fix they are still there.
    public var isStillAtStart: Bool { !hasLeftStart && !away.isOn }
    /// Where they joined the trail, how fast they were at most since then, m/s, for how long nobody knows how fast, s, how
    /// far they can have come in that time, m, and whether the last fix was too far away.
    private var joinedAt: GPSFix?
    private var fastest = 0.0
    private var unknownFor = 0.0
    private var unknownWay = 0.0
    private var wasFarFromFirst = false
    /// The nearest closed stretch, when it is close enough to warn about.
    public private(set) var closedNearby: TrailGraph.Position?
    /// A closed part can be so close to the hiker that a rough direction could lead there: as far as `Way.heading`
    /// looks ahead, and as far as GPS can be off.
    public private(set) var isNearClosed = false
    /// Too fast to be on foot, so nothing is counted.
    public private(set) var isDriving = false
    /// Where the hike ended, if the hiker has driven off and not hiked on since.
    public private(set) var endBeforeDrive: End?

    public struct End: Sendable, Hashable {
        public var at: Double
        public var distance: Double
        public var movingTime = 0.0
    }

    private var graph: TrailGraph
    /// The hike has no trail. Then `graph` only says what is closed around the hiker, and changes no number.
    public let hasNoTrail: Bool
    /// More of the trail turned out to be closed during the hike.
    private var hasLearned = false
    private var footsteps = Footsteps()
    /// The pieces of `path` that begin after a drive.
    private var drives: Set<Int> = []
    /// Those that begin after a break. While the hiker may still be driving, also those of `pending`, as they come next.
    private var breaks: Set<Int> = []
    /// `path` with the pieces from before and after each drive apart.
    var walks: [[WalkedPiece]] {
        var walks: [[WalkedPiece]] = [[]]
        for (index, piece) in path.enumerated() {
            if drives.contains(index) { walks.append([]) }
            walks[walks.count - 1].append(WalkedPiece(piece, isAfterBreak: breaks.contains(index)))
        }
        return walks.filter { !$0.isEmpty }
    }
    private let config: Config
    private var filter: GPSFilter
    private var isOff = false
    /// The hiker has been told so. Not when they are back at the start: the car can be a little away from the trail.
    private var hasToldOff = false
    private var isLost = false
    private var isOnClosed = false
    private var openSince: Double?
    private var hasWarnedOfClosed = false
    /// GPS came back after a gap in a place that may be off the trail, and it is too soon to say.
    private var isUnsure = false
    private var beyondSince: Double?
    private var onClosedSince: Double?
    private var hasToldOnClosed = false
    /// The last place that counts in `distance`.
    private var counted: GPSFix?
    /// How far the hiker has moved since then by measured speed, m.
    private var moved = 0.0
    /// A part of the way with no measured speed, until it is clear how much of it was walked.
    private var unmeasured: Unmeasured?
    /// How long the hiker has been on the move since the last move that counted, s.
    private var movedFor = 0.0
    private var recent = RecentPace()
    /// When a fix was last further from the one before than the measured speed allows.
    private var jumpedAt: Double?

    /// What was measured counts at once. The rest is the straight line from the last place before this part, less what
    /// was measured on it.
    private struct Unmeasured {
        var from: GPSFix
        /// For how long no speed was measured, s: in a gap, or by GPS too poor for it.
        var time = 0.0
        /// How far the hiker has moved by measured speed, m, and how much of that is counted.
        var moved: Double
        var counted = 0.0
        /// Some of the time was seen, by GPS too poor for a speed, so the hiker may have walked without it showing.
        var wasSeen = false
    }
    /// When the hiker got too fast to be on foot, and where the hike ended if that is a drive.
    private var fast: (since: Double, end: End)?
    /// The slow part after a drive: where it began, how long it was seen, s, and where it went in gaps, degrees north
    /// and east.
    private var slow: (from: GPSFix, seen: Double, north: Double, east: Double)?
    /// What that part adds to the hike once it is clear that the drive is over.
    private var pending: (distance: Double, path: [[Coordinate]], time: Double) = (0, [], 0)
    /// Where the hike ended before a drive, though it seems to have gone on since.
    private var endTakenBack: End?
    /// `path` at that end.
    private var pathBeforeDrive: [[Coordinate]] = []
    /// `distance` when the last drive was over.
    private var distanceAfterDrive = 0.0
    private var origin: TrailGraph.Origin?
    /// Where the way back begins. Nil on a closed part, and while it is too soon to say where the hiker is.
    private var wayBackFrom: TrailGraph.Position?
    /// When `heading` was last seen, and from where the next move is measured.
    private var headingAt = -Double.infinity
    private var headingFrom: GPSFix?
    private var pausedAt: Double?
    /// When the hiker last went on after a pause. What comes next is measured from the first fix after it.
    private var goneOnAt: Double?
    private var isNewStart = false
    /// The phone is not moving, so Core Location has stopped sending fixes on purpose.
    private var isStill = false
    /// Set after replaying a saved hike, until the first new fix.
    private var resumedAt: Double?

    /// How far along the walk the hiker is, when there is one with a line.
    private(set) var progress: RouteProgress?
    /// How fast the hiker usually is. Nothing but times depends on it.
    public let usualPace: PersonalPace
    private var pace = WalkingPace()
    /// Where the move began that counts next for `pace`.
    private var paceFrom: GPSFix?
    /// A part of the walk that is still too short to ask how much goes up and down on it: where along it that began, and how
    /// far, m, and how long, s, the hiker walked on it.
    private var hill: (from: Double, distance: Double, time: Double)?
    /// Where the hiker was last on the route, and once they are off it the ways back to there.
    private var lastOnRoute: TrailGraph.Position?
    private var routeOrigin: TrailGraph.Origin?
    private var hasToldOffRoute = false
    private var hasToldEnd = false

    /// - Parameters:
    ///   - course: The walk to follow, for how far it still is.
    ///   - pace: How fast the hiker usually is, for how long that takes.
    public init(
        graph: TrailGraph, startedAt: Double, course: RouteCourse? = nil, pace: PersonalPace = .rule,
        config: Config = Config()
    ) {
        usualPace = pace
        (self.graph, hasNoTrail) = (graph, false)
        self.startedAt = startedAt
        self.config = config
        progress = course.map { RouteProgress(course: $0) }
        filter = Self.filter(config)
    }

    /// A hike without a trail.
    public init(withoutTrailFrom startedAt: Double, pace: PersonalPace = .rule, config: Config = Config()) {
        usualPace = pace
        (graph, hasNoTrail) = (TrailGraph(lines: []), true)
        self.startedAt = startedAt
        self.config = config
        filter = Self.filter(config)
    }

    /// The trails around a hiker without one, and around the way they came, to warn of what is closed on them and to lead nobody
    /// back over it. They can come and change at any time: distance and path don't depend on them. Returns what is to be told
    /// at once, as somebody who stands still may not send another fix.
    @discardableResult
    public mutating func lookOut(on trails: TrailGraph) -> [Event] {
        guard hasNoTrail else { return [] }
        graph = trails
        (isOnClosed, closedNearby, isNearClosed) = (false, nil, false)
        footsteps = Footsteps()
        followSteps()
        guard let lastFix else { return [] }
        let told = (hasWarnedOfClosed, hasToldOnClosed, onClosedSince)
        let events = noticeClosures(at: lastFix, gap: 0)
        guard pausedAt == nil, resumedAt == nil, !isLost else {
            // The hiker can be somewhere else by now.
            (hasWarnedOfClosed, hasToldOnClosed, onClosedSince) = told
            return []
        }
        return events
    }

    /// More of this very trail turned out to be closed, as newer trails list it. From here on it warns of that and leads nobody over
    /// it. Distance, time and path don't depend on it. Returns what is to be told at once, as somebody who stands still may not send
    /// another fix.
    ///
    /// - Parameters:
    ///   - trail: The same lines, on which a part is closed or can be.
    ///   - keepsWalk: What is closed isn't on the walk, as with a route that leads past it. Else there is none to follow any more.
    ///   - mayHaveMoved: As it was then, when a saved hike is replayed.
    @discardableResult
    public mutating func learn(
        _ trail: TrailGraph, keepsWalk: Bool = false, mayHaveMoved: Bool? = nil
    ) -> [Event] {
        guard !hasNoTrail else { return [] }
        let wasNear = lastFix.flatMap { graph.nearest(to: $0.coordinate, closed: true)?.distance }
        (graph, hasLearned) = (trail, true)
        if !keepsWalk { (progress, hill) = (nil, nil) }
        (lastOnRoute, routeOrigin) = (lastOnRoute.flatMap { trail.nearest(to: $0.coordinate, closed: false) }, nil)
        // Closed from end to end there is no part to warn of any more.
        if !trail.hasClosed { (isOnClosed, closedNearby) = (false, nil) }
        origin = origin.flatMap { origin in
            let place = origin.position.coordinate
            let open = trail.nearest(to: place, closed: false).flatMap { $0.distance <= TrailGraph.snap ? $0 : nil }
            return (open ?? trail.nearest(to: place)).map(trail.origin)
        }
        guard let lastFix else { return [] }
        // The one they were told of was another one.
        if wasNear ?? .infinity > config.closedWarning { hasWarnedOfClosed = false }
        let told = (hasWarnedOfClosed, hasToldOnClosed, onClosedSince)
        guard let (_, way, isHereClosed) = find(lastFix, gap: 0) else { return [] }
        let events = noticeClosures(at: lastFix, gap: 0, way: way, isHereClosed: isHereClosed)
        guard !(mayHaveMoved ?? self.mayHaveMoved) else {
            (hasWarnedOfClosed, hasToldOnClosed, onClosedSince) = told
            return []
        }
        return events
    }

    /// The hiker can be somewhere else than at the last fix by now.
    var mayHaveMoved: Bool { pausedAt != nil || resumedAt != nil || isLost }

    /// When a saved hike is replayed: here `tick` had told of the closed part they stand on.
    mutating func hasTicked() { if isOnClosed { hasToldOnClosed = true } }

    private mutating func followSteps() { footsteps.follow(path, in: setting) }
    private var setting: Footsteps.Setting { .init(trails: graph, width: config.trailWidth, afterDrives: drives) }

    private static func filter(_ config: Config) -> GPSFilter {
        // MadeGood's filter, but a phone under trees is less accurate than one on a boat.
        var gps = GPSFilter.Config()
        gps.maxHorizontalAccuracy = config.maximumAccuracy
        return GPSFilter(config: gps)
    }

    public var status: Status {
        if pausedAt != nil { return .paused }
        if isLost { return .gpsLost }
        if lastFix == nil || resumedAt != nil || isUnsure { return .waitingForGPS }
        if hasNoTrail { return isOnClosed ? .onClosed : .onOwnWay }
        if origin == nil { return .notReached }
        return isOff ? .offTrail : isOnClosed ? .onClosed : .onTrail
    }

    /// By the last fix, however old that is. What a fix changes may not depend on when the app was opened again, or
    /// replaying the hike would give another result.
    private var isOnOpenTrail: Bool { (origin != nil || hasNoTrail) && !isUnsure && !isOff && !isOnClosed }

    /// The trail has a part that is not listed as closed.
    public var hasOpenTrail: Bool { nearest.map { !graph.isClosed(at: $0) } ?? false }

    /// Direction from the last fix to `nearest`, degrees true. Nil when it leads along or across a closed part.
    public var bearingToTrail: Double? { isBehindClosedPart ? nil : nearest.flatMap(bearing) }

    /// All of the trail is listed as closed.
    public var isAllClosed: Bool { !hasNoTrail && graph.isAllClosed }
    /// Some of the trail is listed as closed, and the ways here keep clear of it.
    public var hasClosedPart: Bool { graph.hasClosed }

    /// Where the hiker joined the trail, or began without one, and the way back ends.
    public var start: Coordinate? { hasNoTrail ? footsteps.start : origin?.position.coordinate }

    /// The hiker is moving, so `heading` is the way they face.
    public var isWalking: Bool { !isStill && !isLost && (lastFix?.t ?? 0) - headingAt <= config.walkingFor }

    /// By the last fix the hiker wasn't standing. Without a measured speed it is `isWalking`.
    var isOnTheMove: Bool { !isStill && (lastFix?.speed.map { $0 >= config.minimumSpeed } ?? isWalking) }

    /// The shortest way back along the trail to where the hiker joined it. Off the trail it begins at `nearest`, and
    /// its length has the way there in it. Nil when none is known that keeps clear of every closed part, and after a
    /// break or a restart until GPS says where the hiker is now: that can be on the other side of one. Without a trail it is the
    /// way the hiker came, and nil where a part of that is missing.
    public var wayBack: TrailGraph.Way? {
        if hasNoTrail {
            guard resumedAt == nil, !isOnClosed, !isDriving, let lastFix else { return nil }
            return footsteps.wayBack(from: lastFix.coordinate, in: setting)
        }
        guard resumedAt == nil, let origin, let from = wayBackFrom, var way = graph.way(from: from, backTo: origin)
        else { return nil }
        if from.distance > config.trailWidth { way.length += from.distance }
        return way
    }

    /// How far it is to a closed part on the way the hiker is walking, m. Nil when they can turn off before it.
    public var closedAhead: Double? {
        guard status == .onTrail, closedNearby != nil, let heading, let from = wayBackFrom else { return nil }
        return graph.closedAhead(of: from, heading: heading, within: 2 * config.closedWarning)
    }

    /// Where on the walk the hiker is.
    public struct Place: Sendable, Hashable {
        /// Along the walk, m.
        public var left: Double
        /// The length of the walk, m.
        public var total: Double
        /// How long that takes this hiker, as today goes. Nil when it is more than a day's walk.
        public var forecast: TimeForecast?
        /// Otherwise the time is for level ground.
        public var isClimbKnown: Bool
        /// How much the rest still goes up and down, m. Nil unless the heights along the walk are known: the climb of all of it
        /// doesn't say where that is.
        public var climb: Climb?
        public var isFinished: Bool

        /// The middle of `forecast`, s: an estimate.
        public var time: Double? { forecast?.time }
    }

    /// How the hike goes along the walk.
    public enum OnRoute: Sendable, Hashable {
        case on(Place)
        /// On another trail. With the way back to where the hiker left the route, when one is known that keeps clear of
        /// every closed part.
        case off(TrailGraph.Way?)
    }

    /// Nil when there is no walk to follow or the hiker has not come to it yet, and whenever it would be wrong: off the
    /// trail, on a closed part, without GPS, during a break, and after one until GPS says where the hiker is now.
    public var onRoute: OnRoute? {
        status == .onTrail ? placeOnRoute : nil
    }

    /// The same by the last fix, however old that is.
    private var placeOnRoute: OnRoute? {
        guard let progress, progress.hasJoined, isOnOpenTrail, !isDriving else { return nil }
        if progress.isOff {
            // Done with it, the hiker can go anywhere.
            guard !progress.isFinished else { return nil }
            guard let routeOrigin, let from = wayBackFrom else { return .off(nil) }
            return .off(graph.way(from: from, backTo: routeOrigin))
        }
        guard let left = progress.left else { return nil }
        let course = progress.course
        let parts = progress.partsLeft
        let climb = parts.isEmpty && !course.isClimbKnown ? nil : course.climb(along: parts)
        return .on(
            Place(
                left: left * course.scale, total: max(progress.total, left) * course.scale,
                forecast: forecast(for: left * course.scale, climb: climb), isClimbKnown: climb != nil,
                climb: course.climbBetween == nil ? nil : climb, isFinished: progress.isFinished))
    }

    /// The heights of the walk in the order in which the hiker walks it, from where they joined it, and how far along that they
    /// are, m. A loop can be walked either way round and begun anywhere. Nil where `onRoute` has no place either.
    ///
    /// - Parameter heights: Along the course as it is drawn.
    public func elevation(_ heights: ElevationProfile) -> (profile: ElevationProfile, here: Double)? {
        guard case .on = onRoute, let progress, let (offset, isForward) = progress.place, let left = progress.left
        else {
            return nil
        }
        let total = max(progress.total, left)
        let here = total - left
        guard
            let profile = heights.walked(
                from: isForward ? offset - here : offset + here, for: total, isForward: isForward,
                isClosed: progress.course.isClosed)
        else { return nil }
        return (profile, here)
    }

    /// The part of the walk that is still to come, for a map. Nil when there is no walk to follow.
    public var ahead: [[Coordinate]]? { progress?.ahead }

    /// How long it takes this hiker to walk this far from here, as today goes: an estimate, for level ground unless the
    /// climb is known. Nil when it is more than a day's walk.
    public func forecast(for distance: Double, climb: Climb? = nil) -> TimeForecast? {
        guard distance <= RouteCourse.longestWalk else { return nil }
        return usualPace.forecast(
            walking: usualPace.walking(distance, climb) * pace.factor, climb: climb, isClimbKnown: climb != nil,
            after: pace.time)
    }

    /// How fast the hiker is now, s for each metre: over the last three minutes on the move. Nil while they stand still
    /// or drive, without GPS, during a break, and until they have walked a little.
    public var currentPace: Double? {
        guard pausedAt == nil, resumedAt == nil, !isLost, !isStill, !isDriving, fast == nil, let lastFix else {
            return nil
        }
        return recent.pace(at: lastFix.t)
    }

    /// How fast the hiker was on this hike while on the move, s for each metre. Nil until they have walked a little.
    public var averagePace: Double? { distance >= RecentPace.least ? movingTime / distance : nil }

    /// Direction from the last fix to a place on the trail, degrees true.
    public func bearing(to position: TrailGraph.Position) -> Double? {
        lastFix.map { $0.coordinate.bearing(to: position.coordinate) }
    }

    @discardableResult
    public mutating func ingest(_ fix: GPSFix) -> [Event] {
        // Core Location can start with an old fix, from before the hike.
        guard pausedAt == nil, fix.t >= max(startedAt, goneOnAt ?? startedAt),
            case .accepted(let accepted) = filter.ingest(fix)
        else { return [] }
        var events: [Event] = []
        if isLost {
            isLost = false
            events.append(.gpsBack)
        }
        isStill = false
        // One from while the app was closed counts, but doesn't say where the hiker is now.
        if let since = resumedAt, fix.t > since - config.gpsLostAfter { resumedAt = nil }
        let previous = lastFix
        let gap = previous.map { fix.t - $0.t } ?? 0
        if gap > config.maxFixGap { isUnsure = true }
        lastFix = fix
        noticeHeading(fix, gap: gap)
        // The way during a pause is no part of the hike.
        let before = isNewStart ? nil : previous
        let isAfterBreak = isNewStart && previous != nil
        isNewStart = false
        if noticeDrive(fix, after: before, speed: accepted.speed) { events.append(.driving) }
        recent.note(speed: accepted.speed, at: fix.t)
        measure(fix, after: before, speed: accepted.speed)
        if isAfterBreak { breaks.insert(path.count + (isDriving ? pending.path.count : 0) - 1) }
        if hasNoTrail { return events + goOwnWay(to: fix, gap: gap) }
        guard let (near, way, isHereClosed) = find(fix, gap: gap) else { return events }
        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        let isOn = near.distance <= config.trailWidth
        if let first = joinedAt, fix.t - first.t < config.settling {
            if let speed = accepted.speed {
                fastest = max(fastest, speed)
            } else if let previous {
                unknownFor += gap
                unknownWay += min(previous.coordinate.distance(to: fix.coordinate), config.maximumSpeed * gap)
            }
            let most = fastest * (fix.t - first.t - unknownFor) + unknownWay
            let isFar =
                first.coordinate.distance(to: fix.coordinate)
                >= RouteProgress.leastStep(accuracy) + most * config.speedMargin
            if isFar, wasFarFromFirst {
                (origin, beyondSince, away, lastOnRoute) = (nil, nil, Spell(), nil)
                progress = progress.map { RouteProgress(course: $0.course) }
            }
            wasFarFromFirst = isFar
        }
        if origin == nil {
            if isOn {
                origin = graph.origin(at: way)
                let isFirst = joinedAt == nil
                (joinedAt, fastest, unknownFor, unknownWay, wasFarFromFirst) = (fix, 0, 0, 0, false)
                if !isOnClosed, isFirst { events.append(.reachedTrail) }
            }
        } else if isOff {
            if isOn {
                isOff = false
                beyondSince = nil
                if hasToldOff, !isOnClosed { events.append(.backOnTrail) }
                hasToldOff = false
            }
        } else if near.distance > config.trailWidth + accuracy {
            if gap > config.maxFixGap { beyondSince = nil }
            let since = beyondSince ?? fix.t
            beyondSince = since
            if fix.t - since >= config.offTrailAfter {
                isOff = true
                isUnsure = false
            }
        } else {
            beyondSince = nil
        }
        if isOff, !hasToldOff, !isBackAtStart || isPassingStart {
            hasToldOff = true
            events.append(.offTrail)
        }
        if beyondSince == nil || isOff { isUnsure = false }
        events += noticeClosures(at: fix, gap: gap, way: way, isHereClosed: isHereClosed)
        follow(fix, gap: gap, from: way)
        if noticeBack(fix) { events.append(.backAtStart) }
        if let event = noticeRoute() { events.append(event) }
        return events
    }

    /// Where on the trail that is: the nearest place, the one to count from, and whether that is on a closed part.
    private mutating func find(
        _ fix: GPSFix, gap: Double
    ) -> (near: TrailGraph.Position, way: TrailGraph.Position, isHereClosed: Bool)? {
        guard let near = graph.nearest(to: fix.coordinate) else { return nil }
        let open = graph.isClosed(at: near) ? graph.nearest(to: fix.coordinate, closed: false) : near
        nearest = open ?? near
        isCloserPartClosed = open.map { $0.distance > near.distance } ?? false
        isBehindClosedPart = open.map { graph.hasClosed(between: fix.coordinate, and: $0.coordinate) } ?? false

        // At a junction with a closed stretch GPS cannot tell which trail it is, so the open one counts.
        var way = near
        var isHereClosed = false
        if !graph.isClosed(at: near) {
            if gap > config.maxFixGap { openSince = nil }
            let since = openSince ?? fix.t
            openSince = since
            if fix.t - since >= config.openAfter { isOnClosed = false }
        } else if let open, open.distance <= TrailGraph.snap {
            openSince = nil
            if !isOnClosed { way = open }
        } else {
            openSince = nil
            isOnClosed = true
            isHereClosed = near.distance <= config.trailWidth
        }
        return (near, way, isHereClosed)
    }

    /// What is closed around a hiker on a trail, and where their way back begins.
    private mutating func noticeClosures(
        at fix: GPSFix, gap: Double, way: TrailGraph.Position, isHereClosed: Bool
    ) -> [Event] {
        var events: [Event] = []
        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        if graph.hasClosed {
            if noticeClosed(from: fix.coordinate) { events.append(.nearClosed) }
            if noticeOnClosed(isHereClosed, at: fix.t, gap: gap) { events.append(.onClosed) }
        }
        wayBackFrom = isUnsure ? nil : isOff ? (isBehindClosedPart ? nil : nearest) : isOnClosed ? nil : way
        // The way back is told from the place on the trail, which can be nearer to it than the fix.
        isNearClosed = [fix.coordinate, wayBackFrom?.coordinate].compactMap(\.self).contains {
            graph.nearest(to: $0, closed: true)?.distance ?? .infinity < TrailGraph.Way.reach + max(accuracy, 10)
        }
        return events
    }

    /// The rest of `ingest` for a hiker without a trail: the way back, and what is closed around them.
    private mutating func goOwnWay(to fix: GPSFix, gap: Double) -> [Event] {
        isUnsure = false
        followSteps()
        var events = noticeClosures(at: fix, gap: gap)
        follow(fix, gap: gap, from: nil)
        if noticeBack(fix) { events.append(.backAtStart) }
        return events
    }

    /// What is closed around a hiker without a trail.
    private mutating func noticeClosures(at fix: GPSFix, gap: Double) -> [Event] {
        guard graph.hasClosed else { return [] }
        var events: [Event] = []
        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        let isHere = graph.isShut(at: fix.coordinate, within: config.trailWidth)
        if isHere {
            (openSince, isOnClosed) = (nil, true)
        } else {
            if gap > config.maxFixGap { openSince = nil }
            let since = openSince ?? fix.t
            openSince = since
            if fix.t - since >= config.openAfter { isOnClosed = false }
        }
        if noticeClosed(from: fix.coordinate) { events.append(.nearClosed) }
        if noticeOnClosed(isHere, at: fix.t, gap: gap) { events.append(.onClosed) }
        let shut = graph.nearest(to: fix.coordinate, closed: true)?.distance ?? .infinity
        isNearClosed = shut < TrailGraph.Way.reach + max(accuracy, 10)
        return events
    }

    /// Moves on along the walk, and learns how fast the hiker is.
    private mutating func follow(_ fix: GPSFix, gap: Double, from place: TrailGraph.Position?) {
        guard !isDriving else { return paceFrom = nil }
        let hadJoined = progress?.hasJoined ?? true
        let moved = progress?.ingest(fix)
        if let start = paceFrom, gap <= config.pathGap, hadJoined || progress?.hasJoined == false {
            let step = start.coordinate.distance(to: fix.coordinate)
            if step >= RouteProgress.leastStep(min(max(fix.horizontalAccuracy ?? 0, 5), 40)) {
                // Between two bends the trail is longer than the straight line, and GPS makes that longer than it is.
                learnToday(moved ?? step / PersonalPace.wander, in: fix.t - start.t, isAlong: moved != nil)
                paceFrom = fix
            }
        } else {
            paceFrom = fix
        }
        guard let progress, progress.hasJoined, !isUnsure, !isOff, !isOnClosed else { return }
        if !progress.isOff {
            // Beside the route, but not off it yet, is where the hiker left it.
            if progress.isBeside { return }
            (lastOnRoute, routeOrigin) = (place, nil)
        } else if routeOrigin == nil, let lastOnRoute {
            routeOrigin = graph.origin(at: lastOnRoute)
        }
    }

    /// Heights are only told for parts longer than this, m.
    private static let hillLength = 150.0

    /// How fast the hiker walks today, against what is usual for them on such a way.
    /// - Parameter isAlong: The move was along the walk.
    private mutating func learnToday(_ distance: Double, in time: Double, isAlong: Bool) {
        let isWalk = WalkingPace.isWalk(distance, in: time)
        guard let course = progress?.course, course.climbBetween != nil else {
            // The way so far may have been the hilly one or not, so it counts as the whole walk does.
            let climb = progress.flatMap { $0.course.climb(along: [(0, distance / $0.course.scale)]) }
            if isWalk { pace.add(time, usual: usualPace.walking(distance, climb)) }
            return
        }
        guard isAlong, let here = progress?.place?.offset else { return hill = nil }
        guard var part = hill else { return hill = (here, 0, 0) }
        if isWalk { (part.distance, part.time) = (part.distance + distance, part.time + time) }
        hill = part
        guard part.distance >= Self.hillLength else { return }
        hill = (here, 0, 0)
        // Not over the end of a loop, nor where the hiker has turned round.
        guard abs(abs(here - part.from) * course.scale - part.distance) <= part.distance / 2 else { return }
        pace.add(part.time, usual: usualPace.walking(part.distance, course.climb(along: [(part.from, here)])))
    }

    /// Tells once each time that the hiker is off the route, or at its end.
    private mutating func noticeRoute() -> Event? {
        guard let progress else { return nil }
        if !progress.isOff { hasToldOffRoute = false }
        if !progress.isFinished { hasToldEnd = false }
        guard isOnOpenTrail, !isDriving else { return nil }
        if progress.isOff, !hasToldOffRoute {
            hasToldOffRoute = true
            return progress.isFinished ? nil : .offRoute
        }
        guard progress.isFinished, !hasToldEnd else { return nil }
        hasToldEnd = true
        return isBackAtStart && !isPassingStart ? nil : .endOfRoute
    }

    /// At the end of the walk, or still close to it.
    public var isAtEnd: Bool { progress?.isFinished ?? false }

    /// The hiker is on the walk, and more of it is still to come than the last few steps.
    private var isMidway: Bool {
        guard case .on = placeOnRoute else { return false }
        return progress?.isUnderWay ?? false
    }

    /// GPS tells the direction of someone who walks. Without that it takes a move further than GPS wanders.
    private mutating func noticeHeading(_ fix: GPSFix, gap: Double) {
        if gap > config.pathGap { (heading, headingFrom) = (nil, nil) }
        if let course = fix.course, fix.speed ?? 0 >= 0.7, fix.courseAccuracy ?? 0 <= 45 {
            (heading, headingAt, headingFrom) = (course, fix.t, fix)
            return
        }
        guard let from = headingFrom else { return headingFrom = fix }
        let step = max(config.headingStep, 1.5 * Self.accuracy(from, fix))
        guard from.coordinate.distance(to: fix.coordinate) >= step else { return }
        (heading, headingAt, headingFrom) = (from.coordinate.bearing(to: fix.coordinate), fix.t, fix)
    }

    /// True when the hiker has come back to where they joined the trail.
    private mutating func noticeBack(_ fix: GPSFix) -> Bool {
        guard let start else { return false }
        let distance = fix.coordinate.distance(to: start)
        away.note(distance > config.awayFromStart, at: fix.t)
        if away.isOn {
            (isBackAtStart, isPassingStart) = (false, false)
            // Someone who strays off right at the start hasn't set out yet.
            if isOnOpenTrail, away.lasts(config.awayAfter) { hasLeftStart = true }
        }
        guard distance <= config.backWithin, hasLeftStart, isOnOpenTrail else { return false }
        if !isBackAtStart {
            (isBackAtStart, isPassingStart) = (true, isMidway)
        } else if isPassingStart, !(progress?.isUnderWay ?? false) {
            // The walk ends here after all.
            isPassingStart = false
        } else {
            return false
        }
        return !isDriving && !isPassingStart
    }

    /// True when the hiker should be warned of a closed stretch: once each time they come close to one.
    private mutating func noticeClosed(from place: Coordinate) -> Bool {
        let closed = graph.nearest(to: place, closed: true)
        let distance = closed?.distance ?? .infinity
        closedNearby = distance <= config.closedWarning ? closed : nil
        if distance > config.closedWarningReset { hasWarnedOfClosed = false }
        guard closedNearby != nil, !hasWarnedOfClosed, origin != nil || hasNoTrail, !isUnsure else { return false }
        hasWarnedOfClosed = true
        return true
    }

    /// True when the hiker has been on a closed stretch long enough to be told: once each time.
    private mutating func noticeOnClosed(_ isHere: Bool, at time: Double, gap: Double) -> Bool {
        if !isOnClosed { hasToldOnClosed = false }
        guard isHere, origin != nil || hasNoTrail, !isUnsure, !isOff, isOnClosed, !hasToldOnClosed else {
            onClosedSince = nil
            return false
        }
        if gap > config.maxFixGap { onClosedSince = nil }
        let since = onClosedSince ?? time
        onClosedSince = since
        hasToldOnClosed = time - since >= config.closedAfter
        return hasToldOnClosed
    }

    /// Core Location says the phone has stopped moving, so no fixes are expected until it moves.
    public mutating func setStill(_ still: Bool) { isStill = still }

    /// The hiker takes a break: nothing counts until `goOn`.
    public mutating func pause(at now: Double) {
        guard pausedAt == nil else { return }
        pausedAt = now
        isLost = false
    }

    /// As it was when the break began. For what depends on where the hiker was then.
    var withoutBreak: HikeTracker {
        var tracker = self
        tracker.pausedAt = nil
        return tracker
    }

    /// The hike goes on, from wherever the hiker is now.
    public mutating func goOn(at now: Double) {
        guard pausedAt != nil else { return }
        pausedAt = nil
        (goneOnAt, resumedAt) = (now, now)
        isNewStart = true
        filter = Self.filter(config)
        (fast, slow, beyondSince, heading, headingFrom) = (nil, nil, nil, nil, nil)
        recent = RecentPace()
    }

    /// Call after replaying a saved hike: its last fix is old, but GPS has only just been asked again.
    public mutating func resume(at now: Double) { if pausedAt == nil { resumedAt = now } }

    /// Where a hike ended now would end: before a drive, or at its last fix if it was only just gone on with.
    public func end(at now: Double) -> End {
        endBeforeDrive
            ?? End(
                at: pausedAt ?? (resumedAt == nil ? now : lastFix?.t ?? now), distance: distance, movingTime: movingTime
            )
    }

    /// Call about once a second: notices when fixes stop coming.
    public mutating func tick(at now: Double) -> [Event] {
        // Somebody who stands still where a trail turned out to be closed sends no other fix.
        if hasNoTrail || hasLearned, pausedAt == nil, resumedAt == nil, !isLost, isOnClosed, !hasToldOnClosed,
            let since = onClosedSince,
            now - since >= config.closedAfter
        {
            hasToldOnClosed = true
            return [.onClosed]
        }
        guard let lastFix, !isLost, !isStill, pausedAt == nil,
            now - max(lastFix.t, resumedAt ?? lastFix.t) >= config.gpsLostAfter
        else { return [] }
        isLost = true
        beyondSince = nil
        return [.gpsLost]
    }

    /// True when a drive begins, such as the one home with the hike still running.
    private mutating func noticeDrive(_ fix: GPSFix, after previous: GPSFix?, speed: Double?) -> Bool {
        guard let previous, let counted else { return false }
        let gap = fix.t - previous.t
        if let speed, speed > config.maximumSpeed {
            slow = nil
            // A drive began after the last fix on foot, not at the first fast one: there can be a gap between them.
            var began = fast ?? (fix.t, End(at: previous.t, distance: distance, movingTime: movingTime))
            if gap > config.maxFixGap { began.since = fix.t }
            fast = began
            guard !isDriving, fix.t - began.since >= config.driveAfter else { return false }
            isDriving = true
            if distance - distanceAfterDrive < config.minimumHikeOn { endBeforeDrive = endBeforeDrive ?? endTakenBack }
            if let end = endBeforeDrive {
                // What came between the two drives is no part of the hike, also if it goes on later.
                (distance, movingTime) = (end.distance, end.movingTime)
                path = pathBeforeDrive
                drives = drives.filter { $0 < path.count }
                breaks = breaks.filter { $0 < path.count }
            } else {
                endBeforeDrive = began.end
                pathBeforeDrive = path
            }
            return true
        }
        fast = nil
        guard isDriving else { return false }
        // Judged by places too, as there can be no measured speed. Both can be out by their accuracy. All of the slow
        // part counts, as one bad fix would look like a drive from the last counted place.
        let from = slow?.from ?? counted
        let move = from.coordinate.distance(to: fix.coordinate) - 2 * Self.accuracy(from, fix)
        let isSlow = speed ?? 0 <= config.maximumGapSpeed && move / (fix.t - from.t) <= config.maximumGapSpeed
        guard isSlow, var part = slow else {
            slow = isSlow ? (fix, 0, 0, 0) : nil
            return false
        }
        // A gap can be a rest, a walk or a line of cars. So it is no part of the wait, and after more than a rest
        // the wait starts again.
        if gap > config.pathGap {
            // Drift goes back and forth, and a line of cars goes on.
            part.north += fix.latitude - previous.latitude
            part.east += fix.longitude - previous.longitude
            let before = Coordinate(latitude: fix.latitude - part.north, longitude: fix.longitude - part.east)
            let unseen = before.distance(to: fix.coordinate)
            if unseen >= max(config.minimumStillStep, 3 * Self.accuracy(previous, fix)) { part = (fix, 0, 0, 0) }
        } else {
            part.seen += gap
        }
        slow = part
        if part.seen >= config.driveOverAfter {
            isDriving = false
            slow = nil
            distanceAfterDrive = distance
            drives.insert(path.count)
            path += pending.path
            movedFor = 0
            movingTime += pending.time
            add(pending.distance)
            pending = (0, [], 0)
        }
        return false
    }

    /// Adds the way to `fix` once it is further than GPS wanders, and no more than the measured speed allows.
    private mutating func measure(_ fix: GPSFix, after previous: GPSFix?, speed: Double?) {
        guard let last = counted, let previous else { return count(from: fix) }
        // The walk after a drive counts from where the slow part began, once it is clear that it was one.
        if isDriving, slow?.seen ?? 0 == 0 {
            pending = (0, [], 0)
            breaks = breaks.filter { $0 < path.count }
            return count(from: fix)
        }
        let time = fix.t - previous.t
        if time > config.pathGap { return measureGap(to: fix, from: last, after: previous, speed: speed) }

        if let speed {
            // Both places can be out by their accuracy.
            let jump = previous.coordinate.distance(to: fix.coordinate) - 2 * Self.accuracy(previous, fix)
            if jump > speed * time * config.speedMargin { jumpedAt = fix.t }
            guard (config.minimumSpeed...config.maximumSpeed).contains(speed) else { return }
            moved += speed * time
            unmeasured?.moved += speed * time
            movedFor += time
        } else {
            var part = unmeasured ?? Unmeasured(from: last, moved: moved)
            part.time += time
            part.wasSeen = true
            unmeasured = part
            movedFor += time
        }
        let accuracy = fix.horizontalAccuracy ?? 0
        let step = last.coordinate.distance(to: fix.coordinate)
        if moved > 0, step >= max(config.minimumStep, 1.5 * accuracy) {
            countMeasured(step)
            counted = fix
            drawPath { $0[$0.count - 1].append(fix.coordinate) }
        }

        guard let part = unmeasured else { return }
        let whole = part.from.coordinate.distance(to: fix.coordinate)
        guard whole >= max(config.minimumStep, 3 * accuracy) else { return }
        // Either this place or the one before the jump is out. The next ones will tell.
        if let jumpedAt, fix.t - jumpedAt < config.steadyAfter { return }
        guard whole <= reach(part) else { return count(from: fix) }
        unmeasured = nil
        guard whole > part.counted else { return }
        add(whole - part.counted)
        if counted != fix { drawPath { $0[$0.count - 1].append(fix.coordinate) } }
        start(at: fix)
    }

    /// Adds the straight line across a gap, the least that was walked. Faster than a run is not a walk.
    private mutating func measureGap(to fix: GPSFix, from last: GPSFix, after previous: GPSFix, speed: Double?) {
        let time = fix.t - previous.t
        var part = unmeasured ?? Unmeasured(from: last, moved: moved)
        part.time += time
        // What was measured before the gap counts whatever the gap was, unless a drive has begun.
        if fast == nil { part.counted += countMeasured(last.coordinate.distance(to: previous.coordinate)) }
        let whole = part.from.coordinate.distance(to: fix.coordinate)
        // The gap starts at the last fix, not the last counted place: a rest before it is not part of it.
        // Both the move since that fix and the step that would count have to be possible, or drift would count.
        let move = previous.coordinate.distance(to: fix.coordinate)
        guard fast == nil, time <= config.maximumGap, move / time <= config.maximumGapSpeed, whole <= reach(part) else {
            return count(from: fix)
        }
        let isStill = speed.map { $0 < config.minimumSpeed } ?? false
        // With no speed that shows a move, the last place can also be the one that is out.
        let isUnsure = isStill || speed == nil
        let wander = 3 * (isUnsure ? Self.accuracy(part.from, fix) : fix.horizontalAccuracy ?? 0)
        if whole >= max(isStill ? config.minimumStillStep : config.minimumStep, wander) {
            let unseen = max(whole - part.counted, 0)
            // Nobody has seen how much of the gap was a rest. So it counts as a walk by the rule, or a faster one when that
            // is what it takes.
            movedFor += min(time, unseen * PersonalPace.levelRule)
            add(unseen)
            start(at: fix)
        } else if isUnsure, !part.wasSeen, part.from.horizontalAccuracy ?? 0 >= 2 * (fix.horizontalAccuracy ?? 0) {
            // Not a move in the gap, so a much better fix is where the hiker was all along.
            add(max(min(whole, part.moved * config.speedMargin) - part.counted, 0))
            return count(from: fix)
        } else {
            // Too short to tell yet. What is measured from here on doesn't wait for that.
            counted = fix
            unmeasured = part
        }
        drawPath { $0.append([fix.coordinate]) }
    }

    /// Counts a move, but no more of it than the measured speed allows. Returns how much that is.
    @discardableResult
    private mutating func countMeasured(_ step: Double) -> Double {
        let walked = min(step, moved * config.speedMargin)
        add(walked)
        unmeasured?.counted += walked
        moved = min(moved - walked / config.speedMargin, config.maximumCarry)
        return walked
    }

    /// Counts from this fix on, and not the way to it.
    private mutating func count(from fix: GPSFix) {
        drawPath {
            // A piece of one place is no path.
            if $0.last?.count == 1 { $0.removeLast() }
            $0.append([fix.coordinate])
        }
        start(at: fix)
    }

    /// The next step is measured from here.
    private mutating func start(at fix: GPSFix) {
        counted = fix
        moved = 0
        movedFor = 0
        unmeasured = nil
    }

    /// The furthest the hiker can have come since `part` began, m.
    private func reach(_ part: Unmeasured) -> Double {
        part.moved * config.speedMargin + part.time * config.maximumGapSpeed
    }

    private mutating func add(_ walked: Double) {
        // Without a speed standing still can't be told from walking, but nobody walks slower than this.
        let time = min(movedFor, walked / config.minimumSpeed)
        movedFor = 0
        guard !isDriving else {
            pending.time += time
            return pending.distance += walked
        }
        distance += walked
        movingTime += time
        if time > 0, let lastFix { recent.add(walked, in: time, at: lastFix.t) }
        if let end = endBeforeDrive, distance - distanceAfterDrive >= config.hikeOnAfter {
            endBeforeDrive = nil
            endTakenBack = end
        }
    }

    private mutating func drawPath(_ change: (inout [[Coordinate]]) -> Void) {
        if isDriving { change(&pending.path) } else { change(&path) }
    }

    /// The accuracy to judge a move between two fixes by, m: that of the last one, or more when the first was worse.
    private static func accuracy(_ first: GPSFix, _ last: GPSFix) -> Double {
        let (a, b) = (first.horizontalAccuracy ?? 0, last.horizontalAccuracy ?? 0)
        return max(b, ((a * a + b * b) / 2).squareRoot())
    }
}

extension GPSFix {
    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
}
