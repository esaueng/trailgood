import Foundation
import WaterKit

/// How far along a course a hiker is, from the whole way so far and not only from the nearest point: a course can come
/// by the same place more than once, such as there and back, and it can be walked the other way round.
///
/// It keeps every place on the course where the hiker could be, each with how much speaks against it, m. A move that
/// fits the course adds nothing, and one that doesn't, such as walking backwards or jumping ahead, adds how far it is
/// out. A fix can also be wrong altogether, and then the hiker is still where they were. So a moment of bad GPS or a few
/// steps back change nothing, and a hiker who really turns round is believed soon.
/// The same fixes always give the same result.
struct RouteProgress: Sendable {
    struct Config: Sendable {
        /// On the course within this, m, and off it beyond this plus the fix's accuracy, as for the trail.
        var width = 25.0
        /// Off it only after this long, s, so that one bad fix changes nothing.
        var offAfter = 10.0
        /// Away from its start only after this long, s, and at its end only this long after a move that doesn't fit the
        /// course, for the same reason.
        var leftAfter = 10.0
        var endAfter = 10.0
        var maxFixGap = 10.0
        /// What a jump to another part of the course costs, m.
        var jump = 80.0
        /// What it costs to go on in the other direction, m.
        var turn = 60.0
        /// What it costs when a fix is just wrong, m: less than a jump, so that one takes two fixes.
        var wrong = 60.0
        /// What speaks against having begun the other way round, m.
        var backwards = 30.0
        /// Unseen for longer than this, s, the hiker can have walked on, at this speed, m/s.
        var unseenAfter = 30.0
        var unseenSpeed = 1.5
        /// The car can be this far from the start of the course, m.
        var ownStart = 400.0
        /// Hardly away from the start or the end, m.
        var atEnd = 25.0
        var away = 60.0
    }

    /// Where the hiker can be.
    private struct Spot: Sendable {
        /// Along the course, m.
        var offset: Double
        /// Not the other way round.
        var isForward: Bool
        var cost: Double
        /// The fix that says so, and how far the hiker can have walked unseen since then, m.
        var seen: Coordinate
        var free = 0.0
        /// It goes on from the one that was believed before.
        var isBelieved = false
        /// How far along the course the last move was, m, when that was a usual one.
        var moved: Double?
    }

    let course: RouteCourse
    private let config: Config
    private var spots: [Spot] = []
    private var believed: Spot?
    /// Where the last move began.
    private var from: GPSFix?
    private var last: GPSFix?
    /// How long the hiker was unseen since then, s, and how far they walked away from the course, m.
    private var unseen = 0.0
    private var roamed = 0.0

    /// Where the hiker came to the course.
    private var joined: Double?
    /// A course that ends where it begins can be begun anywhere, and ends there again. How far that is from the line's own
    /// start, m.
    private var home = 0.0
    /// The same on a part that is walked there and back: this much is left out at both ends of the line, m.
    private var short = 0.0
    /// Someone who joins a loop close to its start can go back there first.
    private enum Beginning: Sendable, Equatable {
        case onTheWay
        /// With how near to it they have been, m.
        case atStart(Double)
        case fromStart
    }
    private var beginning = Beginning.onTheWay
    /// Or has gone on round it.
    private var hasSetOut = false
    /// The hiker has walked away from the start of the course, so being there again is its end.
    private var hasLeft = false
    private var leftSince: Double?
    private var seemsFinished = false
    /// When the hiker last seemed to move to another part of the course, or came to it.
    private var jumpedAt = -Double.infinity
    private(set) var isFinished = false

    private(set) var isOff = false
    private var beyondSince: Double?

    init(course: RouteCourse, config: Config = Config()) { (self.course, self.config) = (course, config) }

    var hasJoined: Bool { joined != nil }
    /// Further from the course than its width, though not off it yet.
    private(set) var isBeside = false
    /// More of it is still to come than the last few steps.
    var isUnderWay: Bool { (hasLeft || beginning == .fromStart) && !isFinished && (left ?? 0) > config.atEnd }
    private var away: Double { min(config.away, course.length / 4) }
    /// From where the hiker joined it to its end, m.
    var total: Double { course.length - 2 * short }

    /// Takes the next fix. Returns how far along the course the hiker has moved since the last move that counted, m, when
    /// that can be told.
    @discardableResult
    mutating func ingest(_ fix: GPSFix) -> Double? {
        let gap = last.map { fix.t - $0.t } ?? 0
        last = fix
        if gap > config.unseenAfter { unseen += gap }
        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        let passes = course.passes(near: fix.coordinate, within: config.width + accuracy)
        noticeOff(passes.map(\.distance).min(), at: fix.t, gap: gap)
        guard let start = from, !spots.isEmpty else {
            if passes.contains(where: { $0.distance <= config.width }) { begin(at: passes, fix) }
            return nil
        }
        let step = start.coordinate.distance(to: fix.coordinate)
        defer {
            if let leftSince, fix.t - leftSince >= config.leftAfter { hasLeft = true }
            if seemsFinished {
                // Not while GPS says that this is another part of the course.
                if !isBelieved(by: passes) { jumpedAt = fix.t }
                if fix.t - jumpedAt >= config.endAfter { isFinished = true }
            }
        }
        if passes.isEmpty { seemsFinished = false }
        // Less can be GPS wander. After a while unseen it says where the hiker is now.
        guard step >= Self.leastStep(accuracy) || gap > config.unseenAfter else {
            noticeStop(at: fix.coordinate, accuracy: accuracy)
            return nil
        }
        from = fix
        guard !passes.isEmpty else {
            roamed += step
            return nil
        }
        move(to: passes, of: fix.coordinate, accuracy: accuracy)
        if believed?.moved == nil { jumpedAt = fix.t }
        noticeEnds(at: fix.t)
        return believed?.moved
    }

    /// Moves are taken this long at least, m.
    static func leastStep(_ accuracy: Double) -> Double { max(10, 1.5 * accuracy) }

    /// Off the course only after a while, so that one bad fix changes nothing.
    private mutating func noticeOff(_ distance: Double?, at time: Double, gap: Double) {
        guard hasJoined else { return }
        isBeside = distance ?? .infinity > config.width
        if let distance {
            // Between the two it stays as it is.
            if distance <= config.width { (isOff, beyondSince) = (false, nil) } else if !isOff { beyondSince = nil }
            return
        }
        if gap > config.maxFixGap { beyondSince = nil }
        let since = beyondSince ?? time
        beyondSince = since
        if time - since >= config.offAfter { isOff = true }
    }

    private mutating func begin(at passes: [RouteCourse.Pass], _ fix: GPSFix) {
        let length = course.length
        let nearEnd = min(config.ownStart, length / 4)
        spots = passes.flatMap { pass in
            directions.map { isForward in
                // Of several the first on the course, unless the hiker walks another way.
                var cost = pass.distance / 2 + 10 * pass.offset / length
                if !isForward { cost += config.backwards }
                // Nobody begins with the end.
                if !course.isClosed, (isForward ? length - pass.offset : pass.offset) < nearEnd { cost += config.turn }
                return Spot(offset: pass.offset, isForward: isForward, cost: cost, seen: fix.coordinate)
            }
        }
        believe()
        guard let offset = believed?.offset else { return }
        (joined, from, jumpedAt) = (offset, fix, fix.t)
        let near = min(offset, length - offset)
        guard course.isClosed, near > config.atEnd else { return }
        if course.kind == .thereAndBack {
            // From the far end there is only the way home.
            if length / 2 - near >= min(config.ownStart, length / 8) { short = near }
        } else if course.isThereAndBack(for: near) {
            short = near
        } else {
            home = offset
        }
    }

    /// There and back is the same the other way round.
    private var directions: [Bool] { course.kind == .thereAndBack ? [true] : [true, false] }

    private mutating func move(to passes: [RouteCourse.Pass], of place: Coordinate, accuracy: Double) {
        let unseen = unseen * config.unseenSpeed + roamed
        let slack = 15 + accuracy
        /// How far `spot` is before `to` on the way the hiker walks, m, and what that costs.
        func along(from spot: Spot, to: Double, isForward: Bool) -> (way: Double, cost: Double, isUsual: Bool) {
            let step = spot.seen.distance(to: place)
            let free = spot.free + unseen
            let most = 1.6 * step + slack + free
            let least = 0.4 * step - slack
            let straight = isForward ? to - spot.offset : spot.offset - to
            let ways = course.isClosed ? [straight, straight + course.length, straight - course.length] : [straight]
            return ways.map { way in
                let out = way < 0 ? -way : way > most ? way - most : max(least - way, 0)
                // Nobody has seen how they came to be back there.
                let cost = min(out, way < 0 && free > 0 ? 20 : config.jump)
                // Of two that fit, such as nearly at the end and on the way out again, the one with less to walk.
                return (way, cost + min(abs(way - step) / 10, 5), out < 1 && free == 0)
            }.min { $0.cost < $1.cost } ?? (straight, config.jump, false)
        }
        var next: [Spot] = []
        for pass in passes {
            let beside = pass.distance / max(accuracy, 10)
            for isForward in directions {
                var best: Spot?
                for spot in spots {
                    let (way, out, fits) = along(from: spot, to: pass.offset, isForward: isForward)
                    let cost =
                        spot.cost + out + (spot.isForward == isForward ? 0 : config.turn) + min(5 * beside * beside, 45)
                    guard cost < best?.cost ?? .infinity else { continue }
                    let isUsual = fits && spot.isForward == isForward
                    best = Spot(
                        offset: pass.offset, isForward: isForward, cost: cost, seen: place,
                        isBelieved: spot.isBelieved, moved: isUsual ? max(way, 0) : nil)
                }
                if let best { next.append(best) }
            }
        }
        next += spots.map {
            var spot = $0
            spot.cost += config.wrong
            spot.free += unseen
            spot.moved = nil
            return spot
        }
        let lowest = next.map(\.cost).min() ?? 0
        spots = next.filter { $0.cost <= lowest + 200 }.map {
            var spot = $0
            spot.cost -= lowest
            return spot
        }
        (self.unseen, roamed) = (0, 0)
        believe()
    }

    /// Stays with what was believed before unless something else is clearly better.
    private mutating func believe() {
        guard let best = spots.indices.min(by: { spots[$0].cost < spots[$1].cost }) else { return }
        let same = spots.indices.filter { spots[$0].isBelieved && spots[$0].cost <= spots[best].cost + 5 }
            .min { spots[$0].cost < spots[$1].cost }
        let chosen = same ?? best
        believed = spots[chosen]
        if !spots[chosen].isBelieved { believed?.moved = nil }
        for i in spots.indices { spots[i].isBelieved = i == chosen }
    }

    /// Whether the hiker is as near to where they are believed to be as to any other part of the course.
    private func isBelieved(by passes: [RouteCourse.Pass]) -> Bool {
        guard let believed else { return false }
        let there = passes.filter {
            let apart = abs($0.offset - believed.offset)
            return (course.isClosed ? min(apart, course.length - apart) : apart) <= 2 * config.atEnd
        }
        guard let distance = there.map(\.distance).min(), let nearest = passes.map(\.distance).min() else {
            return false
        }
        return distance <= nearest + 5
    }

    // MARK: How far still

    /// From the hiker to the start of the course on the way they walk, m, and from there to them.
    private func ends(_ spot: Spot) -> (to: Double, from: Double) {
        let length = course.length
        var offset = spot.offset - home
        if offset < 0 { offset += length }
        return spot.isForward ? (length - offset, offset) : (offset, length - offset)
    }

    /// The last steps to the end can be too short to count as a move.
    private mutating func noticeStop(at place: Coordinate, accuracy: Double) {
        guard hasLeft, !seemsFinished, let believed else { return }
        let left = ends(believed).to - short
        guard left > 0, left <= config.atEnd + Self.leastStep(accuracy) else { return }
        let end = believed.isForward ? believed.offset + left : believed.offset - left
        let length = course.length
        let offset = end > length ? end - length : end < 0 ? end + length : end
        seemsFinished = course.path.point(at: offset).distance(to: place) <= config.atEnd
    }

    private mutating func noticeEnds(at time: Double) {
        guard let joined else { return }
        noticeStart()
        guard let believed else { return }
        let hasMoved = abs(believed.offset - joined) >= away
        let (to, from) = ends(believed)
        let isAtEnd: Bool
        let isAway: Bool
        let isLeaving: Bool
        if short > 0 {
            isLeaving = hasMoved && to - short >= away
            // Someone can go on from where they joined it to the start of the line.
            isAtEnd = abs(to - short) <= config.atEnd || to <= config.atEnd
            isAway = abs(to - short) > away && to > config.atEnd
        } else if course.isClosed {
            isLeaving = hasMoved && from >= away && from <= course.length / 2
            isAtEnd = min(to, from) <= config.atEnd
            isAway = min(to, from) > away
        } else {
            isLeaving = hasMoved
            isAtEnd = to <= config.atEnd
            isAway = to > away
        }
        leftSince = isLeaving ? leftSince ?? time : nil
        seemsFinished = hasLeft && isAtEnd
        if isAway { isFinished = false }
    }

    /// Someone who joins a loop a little past its start, goes back there and turns round walks it from its start.
    private mutating func noticeStart() {
        guard home > 0, !hasSetOut, let believed, let joined else { return }
        let length = course.length
        let isNear = joined <= length / 2
        let near = isNear ? joined : length - joined
        guard near <= config.ownStart else { return }
        /// From the start towards where they joined it, and on from there.
        let place = isNear ? believed.offset : length - believed.offset
        let nearest = min(place, length - place)
        switch beginning {
        case .onTheWay where nearest <= min(config.atEnd, near / 2): beginning = .atStart(nearest)
        case .onTheWay: hasSetOut = place > near + away && place < length - away
        // Over the start and on round the loop the other way.
        case .atStart where place > length / 2: hasSetOut = place < length - away
        case .atStart(let before) where place > min(near, before + config.atEnd):
            (home, self.joined, hasLeft, isFinished) = (0, isNear ? 0 : length, false, false)
            beginning = .fromStart
        case .atStart(let before): beginning = .atStart(min(before, nearest))
        case .fromStart: break
        }
    }

    /// How far it still is along the course, m. Nil before the hiker has come to it.
    var left: Double? {
        guard let believed else { return nil }
        if isFinished { return 0 }
        let (to, from) = ends(believed)
        // At the end of a loop its beginning is as near.
        if seemsFinished, course.isClosed, short == 0 { return min(to, from) }
        // Still on the way to the start, or hardly away from it.
        if course.isClosed, !hasLeft, from > course.length / 2 { return to + course.length - short }
        return to >= short ? to - short : to
    }

    /// The part still to come, for a map.
    var ahead: [[Coordinate]] {
        guard let believed else { return [course.path.points] }
        if isFinished || seemsFinished { return [] }
        let offset = believed.offset
        let length = course.length
        if course.isClosed, !hasLeft { return [course.path.points] }
        let end = believed.isForward ? length : 0
        if short > 0, ends(believed).to >= short { return [course.part(from: offset, to: abs(end - short))] }
        guard home > 0 else { return [course.part(from: offset, to: end)] }
        // Past the place where the line begins and ends, unless `home` comes first.
        if believed.isForward == (offset < home) { return [course.part(from: offset, to: home)] }
        return [course.part(from: offset, to: end), course.part(from: length - end, to: home)]
    }
}

/// How fast the hiker walks on this hike, against the rule for every walk.
struct WalkingPace: Sendable {
    /// What the hiker's own pace has to outweigh, s: after half an hour it counts as much as the rule.
    private static let prior = 1800.0
    /// Slower is a rest, and faster not a walk, m/s.
    private static let walking = 0.5...4.5

    /// How long the hiker has walked, s, and how long that takes by the rule.
    private var time = 0.0
    private var byRule = 0.0

    mutating func add(_ distance: Double, in time: Double, rule: Double) {
        guard time > 0, Self.walking.contains(distance / time) else { return }
        self.time += time
        byRule += distance * rule
    }

    /// How much longer than the rule the hiker takes. Never more than anyone would believe.
    var factor: Double { min(max((Self.prior + time) / (Self.prior + byRule), 0.4), 3) }
}
