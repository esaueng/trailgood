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
        /// Away from its start only after this long, s, and at its end only after this long there, for the same reason.
        var leftAfter = 10.0
        var endAfter = 10.0
        var maxFixGap = 10.0
        /// What a jump to another part of the course costs, m.
        var jump = 80.0
        /// What it costs to go on in the other direction, m.
        var turn = 60.0
        /// What it costs when a fix is just wrong, m: less than a jump, so that one takes two fixes.
        var wrong = 60.0
        /// What speaks against having begun the other way round, m. A loop can be walked either way, so there it only
        /// decides between two that fit as well. More would hide for long on which of two close sides the hiker is.
        var backwards = 30.0
        var backwardsOnLoop = 5.0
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
        /// Where on the course the hiker joined it, when this is where they are.
        var joined: Double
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
    /// The hiker has walked away from the start of the course, so being there again is its end.
    private var hasLeft = false
    /// While every fix is away from there, and while every one is at the end.
    private var away = Spell()
    private var atEnd = Spell()
    private var seemsFinished = false
    private(set) var isFinished = false

    private(set) var isOff = false
    private var beyondSince: Double?

    init(course: RouteCourse, config: Config = Config()) { (self.course, self.config) = (course, config) }

    var hasJoined: Bool { joined != nil }
    /// Further from the course than its width, though not off it yet.
    private(set) var isBeside = false
    /// More of it is still to come than the last few steps.
    var isUnderWay: Bool { hasLeft && !isFinished && (left ?? 0) > config.atEnd }
    private var awayFromStart: Double { min(config.away, course.length / 4) }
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
            if passes.contains(where: { $0.distance <= config.width }) { begin(at: passes, fix, accuracy: accuracy) }
            return nil
        }
        let step = start.coordinate.distance(to: fix.coordinate)
        defer {
            // One off the course says nothing about it, either way.
            if !passes.isEmpty { away.note(isAway(fix.coordinate, passes, accuracy: accuracy), at: fix.t) }
            if away.lasts(config.leftAfter) { hasLeft = true }
            atEnd.note(isAtEnd(fix.coordinate, passes, accuracy: accuracy), at: fix.t)
            if atEnd.lasts(config.endAfter) { isFinished = true }
        }
        if passes.isEmpty { seemsFinished = false }
        // Less can be GPS wander. After a while unseen it says where the hiker is now.
        guard step >= Self.leastStep(accuracy) || gap > config.unseenAfter else { return nil }
        from = fix
        guard !passes.isEmpty else {
            roamed += step
            return nil
        }
        move(to: passes, of: fix.coordinate, accuracy: accuracy)
        noticeEnds()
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

    private mutating func begin(at passes: [RouteCourse.Pass], _ fix: GPSFix, accuracy: Double) {
        let length = course.length
        let nearEnd = min(config.ownStart, length / 4)
        spots = passes.flatMap { pass in
            directions.map { isForward in
                // Of several the first on the course, unless the hiker walks another way. The last steps of a loop are as
                // close to its start as the first, but where it goes back the same way they are the end of it.
                let near = min(pass.offset, length - pass.offset)
                let isRound = course.kind == .loop && !course.isThereAndBack(for: near)
                var cost = Self.beside(pass, accuracy) + 10 * (isRound ? near : pass.offset) / length
                if !isForward { cost += course.kind == .loop ? config.backwardsOnLoop : config.backwards }
                // Nobody begins with the end.
                if !course.isClosed, (isForward ? length - pass.offset : pass.offset) < nearEnd { cost += config.turn }
                return Spot(
                    offset: pass.offset, isForward: isForward, cost: cost, seen: fix.coordinate, joined: pass.offset)
            }
        }
        from = fix
        believe()
    }

    /// The nearest part to the first fix can be the wrong one, so the next ones can still say where the hiker joined the
    /// course. It is always a place close to that fix.
    private mutating func noticeJoined() {
        guard let offset = believed?.joined, offset != joined else { return }
        (joined, home, short, away) = (offset, 0, 0, Spell())
        let length = course.length
        let near = min(offset, length - offset)
        guard course.isClosed else { return }
        guard course.kind == .thereAndBack || course.isThereAndBack(for: near) else { return home = offset }
        guard near > config.atEnd else { return }
        if course.kind == .thereAndBack {
            // From the far end there is only the way home.
            if length / 2 - near >= min(config.ownStart, length / 8) { short = near }
        } else {
            short = near
        }
    }

    /// What it costs that a fix is this far from the course, m.
    private static func beside(_ pass: RouteCourse.Pass, _ accuracy: Double) -> Double {
        min(5 * pow(pass.distance / max(accuracy, 10), 2), 45)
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
            let beside = Self.beside(pass, accuracy)
            for isForward in directions {
                var best: Spot?
                for spot in spots {
                    let (way, out, fits) = along(from: spot, to: pass.offset, isForward: isForward)
                    let cost =
                        spot.cost + out + (spot.isForward == isForward ? 0 : config.turn) + beside
                    guard cost < best?.cost ?? .infinity else { continue }
                    let isUsual = fits && spot.isForward == isForward
                    best = Spot(
                        offset: pass.offset, isForward: isForward, cost: cost, seen: place,
                        isBelieved: spot.isBelieved, moved: isUsual ? max(way, 0) : nil, joined: spot.joined)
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
        noticeJoined()
    }

    // MARK: How far still

    /// From the hiker to the start of the course on the way they walk, m, and from there to them.
    private func ends(_ spot: Spot) -> (to: Double, from: Double) {
        let length = course.length
        var offset = spot.offset - home
        if offset < 0 { offset += length }
        return spot.isForward ? (length - offset, offset) : (offset, length - offset)
    }

    /// Between two places on the course, along it, m.
    private func apart(_ a: Double, _ b: Double) -> Double {
        course.isClosed ? min(abs(a - b), course.length - abs(a - b)) : abs(a - b)
    }

    /// Whether a fix is away from where the hiker joined the course, at a place that goes on from the one that is believed.
    private func isAway(_ place: Coordinate, _ passes: [RouteCourse.Pass], accuracy: Double) -> Bool {
        guard let joined, let believed, let nearest = passes.map(\.distance).min(),
            course.path.point(at: joined).distance(to: place) > config.atEnd
        else { return false }
        let here = passes.filter {
            $0.distance <= nearest + 5 && apart($0.offset, believed.offset) <= config.atEnd + Self.leastStep(accuracy)
        }.map(\.offset)
        return !here.isEmpty
            && here.allSatisfy { at in
                guard short > 0 else { return apart(at, joined) >= awayFromStart }
                // Joined on the way out, the part before that is no walk of its own on the way home.
                let to = believed.isForward ? course.length - at : at
                return min(abs(at - joined), to - short) >= awayFromStart
            }
    }

    /// Whether a fix is at the end of the course: the hiker has come there along it, but for the last steps, which can be
    /// too short to count as a move, and no other part of it is nearer.
    private func isAtEnd(_ place: Coordinate, _ passes: [RouteCourse.Pass], accuracy: Double) -> Bool {
        guard hasLeft, let believed, let nearest = passes.map(\.distance).min() else { return false }
        let length = course.length
        let to = ends(believed).to
        // Someone can go on from where they joined it to the start of the line.
        return Set([short, 0]).contains { rest in
            var left = to - rest
            if course.isClosed, left > length / 2 { left -= length }
            guard left >= -config.atEnd, left <= config.atEnd + Self.leastStep(accuracy) else { return false }
            var end = believed.isForward ? believed.offset + left : believed.offset - left
            if course.isClosed { end = end > length ? end - length : end < 0 ? end + length : end }
            guard course.path.point(at: end).distance(to: place) <= config.atEnd else { return false }
            // Along a bend it is a little further than straight there.
            return passes.contains { $0.distance <= nearest + 5 && apart($0.offset, end) <= config.atEnd + 5 }
        }
    }

    private mutating func noticeEnds() {
        guard let believed else { return }
        let (to, from) = ends(believed)
        let isAtEnd: Bool
        let isAway: Bool
        if short > 0 {
            // Someone can go on from where they joined it to the start of the line.
            isAtEnd = abs(to - short) <= config.atEnd || to <= config.atEnd
            isAway = abs(to - short) > awayFromStart && to > config.atEnd
        } else if course.isClosed {
            isAtEnd = min(to, from) <= config.atEnd
            isAway = min(to, from) > awayFromStart
        } else {
            isAtEnd = to <= config.atEnd
            isAway = to > awayFromStart
        }
        seemsFinished = hasLeft && isAtEnd
        if isAway { isFinished = false }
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

    /// What `left` is made of, as places along the course, m, each part from where the hiker comes to it. For its climb: the
    /// map shows all of the course until the hiker has left its start, even what they will not walk.
    var partsLeft: [(from: Double, to: Double)] {
        guard let believed, var rest = left else { return [] }
        let length = course.length
        // At the end of a loop its beginning is as near, and then they are past it.
        let (to, from) = ends(believed)
        let isPast = seemsFinished && course.isClosed && short == 0 && from < to
        let isForward = believed.isForward != isPast
        var offset = believed.offset
        var parts: [(from: Double, to: Double)] = []
        // Over the place where the line begins and ends once at most, or twice from just before it.
        for _ in 0..<3 where rest > 0 {
            let part = min(rest, isForward ? length - offset : offset)
            if part > 0 { parts.append((offset, isForward ? offset + part : offset - part)) }
            rest -= part
            offset = isForward ? 0 : length
        }
        return parts
    }

    /// Where along the course the hiker is, m, and which way they walk it.
    var place: (offset: Double, isForward: Bool)? { believed.map { ($0.offset, $0.isForward) } }

    /// Every place where the hiker can be by the last fix, the one that is believed first. Only what speaks against a place by
    /// `margin` more than against that one, m, is left out. A move of a few steps doesn't count yet in `place`, but it does here.
    func spots(at fix: GPSFix, sureBy margin: Double) -> [HikeTracker.Spot] {
        guard let believed else { return [] }
        let accuracy = min(max(fix.horizontalAccuracy ?? 0, 5), 40)
        let passes = course.passes(near: fix.coordinate, within: config.width + accuracy)
        let reach = Self.leastStep(accuracy) + 10
        func now(_ spot: Spot) -> HikeTracker.Spot {
            let near = passes.filter { apart($0.offset, spot.offset) <= reach }.min { $0.distance < $1.distance }
            return .init(
                offset: near?.offset ?? spot.offset, isForward: spot.isForward, beside: near?.distance ?? .infinity)
        }
        let others = spots.filter { $0.cost <= believed.cost + margin && !$0.isBelieved }
        return [now(believed)]
            + others.filter { $0.isForward != believed.isForward || apart($0.offset, believed.offset) > reach }.map(now)
    }
}

/// While every fix says the same. One or two can be wrong, however long there is none between them, so it takes three.
struct Spell: Sendable {
    private var since = 0.0
    private var until = 0.0
    private var count = 0

    var isOn: Bool { count > 0 }
    func lasts(_ time: Double) -> Bool { count >= 3 && until - since >= time }

    mutating func note(_ isSo: Bool, at time: Double) {
        if !isSo { return count = 0 }
        if count == 0 { since = time }
        until = time
        count += 1
    }
}

/// How fast the hiker walks on this hike, against how fast they usually are.
struct WalkingPace: Sendable {
    /// What today has to outweigh, s: after half an hour it counts as much as what is usual.
    static let prior = 1800.0
    /// Slower is a rest, and faster not a walk, m/s.
    private static let walking = 0.5...4.5

    /// How long the hiker has walked, s, and how long that usually takes them.
    private(set) var time = 0.0
    private var usual = 0.0

    static func isWalk(_ distance: Double, in time: Double) -> Bool { time > 0 && walking.contains(distance / time) }

    mutating func add(_ time: Double, usual: Double) {
        self.time += time
        self.usual += usual
    }

    /// How much longer than usual the hiker takes. Never more than anyone would believe.
    var factor: Double { min(max((Self.prior + time) / (Self.prior + usual), 0.4), 3) }
}
