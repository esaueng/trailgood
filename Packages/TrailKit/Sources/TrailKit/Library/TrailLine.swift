import Foundation

/// A part of the paths on the map of all trails. A path that several trails share is one of these, so that it is drawn once:
/// the dashes of two lines on each other are never in step.
public struct TrailLine: Sendable, Hashable {
    /// All trails on it, in the order of the list they come from.
    public let trails: [Hike.ID]
    /// What the data says of any of them. One that says nothing is no reason to doubt it less.
    public let mayBePrivate: Bool
    /// The most careful of what the data says of the trails on it.
    public let closure: Closure
    public var isClosed: Bool { closure == .closed }
    /// Its trail is so short that from farther out the gaps between the dashes would hide it.
    public let isShort: Bool
    public internal(set) var points: [Coordinate]

    public enum Closure: Int, Sendable, Comparable {
        /// That doesn't make it open.
        case noneListed
        /// A part of one of the trails is closed, and the data can't say which. It can be this one.
        case somewhere
        /// One of the trails is closed, or this part of it.
        case closed

        public static func < (a: Closure, b: Closure) -> Bool { a.rawValue < b.rawValue }

        /// Of all of a trail. Its closed parts are more than that.
        init(_ hike: Hike) {
            self = hike.access.status == .closed ? .closed : hike.hasUnplacedClosure ? .somewhere : .noneListed
        }
    }

    private init(_ hikes: [Hike], _ points: [Coordinate], _ closure: Closure, isShort: Bool = false) {
        trails = hikes.map(\.id)
        mayBePrivate = hikes.contains { $0.mayBePrivate != nil }
        (self.closure, self.isShort, self.points) = (closure, isShort, points)
    }

    var bounds: Bounds { Bounds(points) }

    // MARK: Exact lines

    /// Between two points of a trail, in either direction. The files have six decimals.
    private struct Piece: Hashable {
        let a, b: UInt64

        init(_ from: Coordinate, _ to: Coordinate) {
            func number(_ place: Coordinate) -> UInt64 {
                UInt64(UInt32(bitPattern: Int32((place.latitude * 1e6).rounded()))) << 32
                    | UInt64(UInt32(bitPattern: Int32((place.longitude * 1e6).rounded())))
            }
            let (one, other) = (number(from), number(to))
            (a, b) = (min(one, other), max(one, other))
        }
    }

    /// Who uses a piece, and what is known of closures there.
    private struct Use: Equatable {
        var hikes: [Int32] = []
        var closure = Closure.noneListed
    }

    /// The lines of trails in full, each path once. Where trails share one, they have the same points there.
    ///
    /// - Parameter area: Only what comes by here, or nil for all.
    static func once(_ hikes: [Hike], in area: Bounds? = nil) -> [TrailLine] {
        func pieces(_ line: [Coordinate]) -> some Sequence<(Coordinate, Coordinate)> {
            zip(line, line.dropFirst()).lazy.filter { from, to in
                from != to && area?.isMet(from, to) ?? true
            }
        }
        var uses: [Piece: Use] = [:]
        for (index, hike) in hikes.enumerated() {
            let closure = Closure(hike)
            for (from, to) in hike.lines.lazy.flatMap(pieces) {
                let piece = Piece(from, to)
                // A trail can also use a path twice.
                if uses[piece, default: Use()].hikes.last != Int32(index) {
                    uses[piece, default: Use()].hikes.append(Int32(index))
                }
                if let known = uses[piece]?.closure, known < closure { uses[piece]?.closure = closure }
            }
        }
        // Most closed parts have the points of their trail. Those from another source than the trail can lie right beside it.
        var apart: [(hike: Hike, part: [Coordinate])] = []
        for hike in hikes where hike.access.status != .closed {
            for line in hike.lines(.closed) {
                var isGoingOn = false
                for (from, to) in pieces(line) {
                    if uses[Piece(from, to)] != nil {
                        uses[Piece(from, to)]?.closure = .closed
                        isGoingOn = false
                    } else if isGoingOn, apart[apart.count - 1].part.last == from {
                        apart[apart.count - 1].part.append(to)
                    } else {
                        apart.append((hike, [from, to]))
                        isGoingOn = true
                    }
                }
            }
        }
        // The trails beside such a part are closed there, all that share the path.
        let beside =
            apart.isEmpty
            ? [:] : cuts(in: hikes.flatMap { $0.lines.map { Array(pieces($0)) } }, by: apart.map(\.part))
        var lines: [TrailLine] = []
        for hike in hikes {
            for line in hike.lines {
                var now: Use?
                for (from, to) in pieces(line) {
                    // Drawn already.
                    guard let use = uses.removeValue(forKey: Piece(from, to)) else {
                        now = nil
                        continue
                    }
                    for part in beside[Piece(from, to)]?.parts(from: from) ?? [(from, to, false)] {
                        var use = use
                        if part.isBeside { use.closure = .closed }
                        if use == now, lines[lines.count - 1].points.last == part.from {
                            lines[lines.count - 1].points.append(part.to)
                        } else {
                            lines.append(
                                TrailLine(use.hikes.map { hikes[Int($0)] }, [part.from, part.to], use.closure))
                            now = use
                        }
                    }
                }
            }
        }
        guard !apart.isEmpty else { return lines }
        // The part itself is only left out where a trail beside it is closed now. Whatever else is there says nothing of it.
        var paths = NearLines()
        let around = Bounds(apart.lazy.flatMap(\.part))
        for line in lines where line.isClosed && line.bounds.meets(around, margin: 10) { paths.add(line.points) }
        return lines
            + apart.flatMap { hike, part in
                paths.rest(of: part, beside: 3, along: 12, step: 6).filter { $0.count >= 2 }
                    .map { TrailLine([hike], $0, .closed) }
            }
    }

    /// A piece in parts: where it is right beside a closed part, and where not.
    private struct Cut {
        var parts: [(from: Coordinate, to: Coordinate, isBeside: Bool)] = []

        /// Of the piece that begins here. Another trail can go the other way.
        func parts(from start: Coordinate) -> [(from: Coordinate, to: Coordinate, isBeside: Bool)] {
            parts.first?.from == start ? parts : parts.reversed().map { ($0.to, $0.from, $0.isBeside) }
        }
        var length: Double { parts.reduce(0) { $1.isBeside ? $0 + $1.from.distance(to: $1.to) : $0 } }
    }

    /// The pieces that go on right beside one of these closed parts. It looks at each line of a trail as a whole, as no piece of
    /// it may be long enough to tell from a crossing.
    private static func cuts(in lines: [[(Coordinate, Coordinate)]], by closed: [[Coordinate]]) -> [Piece: Cut] {
        var near = NearLines()
        for part in closed { near.add(part) }
        let around = Bounds(closed.lazy.joined())
        var cuts: [Piece: Cut] = [:]
        func cut(_ line: [Coordinate]) {
            let parts = near.split(line, beside: 3, along: 12, step: 6)
            guard parts.contains(where: \.isBeside) else { return }
            var (index, new) = (0, Cut())
            for part in parts {
                for (from, to) in zip(part.points, part.points.dropFirst()) where from != to {
                    new.parts.append((from, to, part.isBeside))
                    guard to == line[index + 1] else { continue }
                    let piece = Piece(line[index], to)
                    if new.length > cuts[piece]?.length ?? 0 { cuts[piece] = new }
                    (index, new) = (index + 1, Cut())
                }
            }
        }
        for line in lines {
            var run: [Coordinate] = []
            for (from, to) in line where Bounds([from, to]).meets(around, margin: 10) {
                if run.last != from {
                    if !run.isEmpty { cut(run) }
                    run = [from]
                }
                run.append(to)
            }
            if !run.isEmpty { cut(run) }
        }
        return cuts
    }

    /// Where a hike shares its path with another trail that is closed there, and its own closures don't say so.
    static func closed(on hike: Hike, by others: [Hike]) -> [[Coordinate]] {
        // An outline lies beside its path, so nobody can say which of the others are on it. Its own closures are known.
        guard hike.access.status != .closed, !hike.isOutline else { return [] }
        var bare = hike
        (bare.access.status, bare.sections) = (.noClosureListed, [])
        // A closed part can lie just outside, beside a trail along the edge. This is more than 10 m.
        var around = Bounds(hike.lines.lazy.joined())
        let margin = 0.0002
        (around.south, around.north) = (around.south - margin, around.north + margin)
        (around.west, around.east) = (around.west - margin, around.east + margin)
        let lines = once([bare] + others, in: around)
        var own = NearLines()
        for line in hike.lines(.closed) { own.add(line) }
        var parts: [[Coordinate]] = []
        for line in lines where line.isClosed && line.trails.contains(hike.id) {
            // It is one part, whoever else uses some of it.
            if let last = parts.last?.last, last == line.points[0] {
                parts[parts.count - 1] += line.points.dropFirst()
            } else {
                parts.append(line.points)
            }
        }
        return parts.flatMap { own.rest(of: $0, beside: 3, along: 12, step: 6) }.filter { $0.count >= 2 }
    }

    /// The same for closed lines of whichever trails.
    static func closed(on hike: Hike, along closed: [[Coordinate]]) -> [[Coordinate]] {
        // Without lines of its own, so that a part right beside the path of the hike is laid on that.
        var others = Hike.withoutTrail(named: "")
        (others.access.status, others.sections) = (.partlyClosed, [Hike.Section(kind: .closed, lines: closed)])
        return self.closed(on: hike, by: [others])
    }

    /// Whether something closed goes on beside a path, but too far from it to say where on it that is: a trail can have been measured
    /// anew. Two sources of one trail are up to 25 m apart.
    ///
    /// - Parameters:
    ///   - known: What of it is known already.
    ///   - reach: How far beside it can be, m, and beside what is known. An outline is only up to 10 m beside its own trail, and
    ///     another trail that is known to be closed can be a little farther away.
    static func isClosed(
        beside path: [[Coordinate]], by closed: [[Coordinate]], but known: [[Coordinate]], within reach: Double = 25
    ) -> Bool {
        guard !closed.isEmpty else { return false }
        var (near, done) = (NearLines(), NearLines())
        for line in path { near.add(line) }
        for line in known { done.add(line) }
        return closed.contains { line in
            done.rest(of: line, beside: reach, along: 12, step: 6).contains { part in
                let length = Route.length(of: part)
                return length > 1
                    && near.split(part, beside: reach, along: min(60, 0.9 * length), step: 6).contains { $0.isBeside }
            }
        }
    }

    /// The same for lines of which nobody asks whose they are.
    static func once(_ lines: [[Coordinate]]) -> [[Coordinate]] {
        var drawn = Set<Piece>()
        return lines.flatMap { line in
            var parts: [[Coordinate]] = []
            var isGoingOn = false
            for (from, to) in zip(line, line.dropFirst()) where from != to {
                guard drawn.insert(Piece(from, to)).inserted else {
                    isGoingOn = false
                    continue
                }
                if isGoingOn { parts[parts.count - 1].append(to) } else { parts.append([from, to]) }
                isGoingOn = true
            }
            return parts
        }
    }

    // MARK: Outlines

    /// Each of two outlines is up to 10 m beside its trail, so on the same path they can be this far apart, m. From where they
    /// are drawn two paths so close to each other are one line too.
    private static let beside = 20.0
    /// How far they have to go side by side, m. Two that only cross stay whole.
    private static let along = 120.0
    /// How often it is looked at, m.
    private static let step = 30.0

    /// A trail that is no longer than this from one end to the other, m, is short.
    private static let short = 400.0

    /// The outlines of trails, each path once. Those of a path aren't the same for two trails, so what goes on beside another
    /// is left out. The one that says more to look out for comes first, so that none is hidden by one that says less.
    ///
    /// Each trail only has what its own record says, so of a choice of trails nothing is asked of the others. The data has a
    /// closure in the record of every trail that shares 30 m of it or more. To guess it from what is near would close trails
    /// that only run beside a closed one.
    /// - Parameter isStopped: Asked again and again. Once it is, what comes back isn't all of them.
    static func outlines(_ hikes: [Hike], isStopped: @escaping () -> Bool = { false }) -> [TrailLine] {
        var outlines = Outlines(isStopped: isStopped)
        for hike in hikes where hike.access.status == .closed { outlines.add(hike, hike.lines, .closed) }
        let others = hikes.filter { $0.access.status != .closed }
        for hike in others { outlines.add(hike, hike.lines(.closed), .closed) }
        for hike in others where Closure(hike) == .somewhere { outlines.add(hike, hike.lines, .somewhere) }
        outlines.add(others.filter { Closure($0) == .noneListed })
        return outlines.lines
    }

    /// The same from so far away that nobody can tell the parts of a trail. One with something closed is that as a whole, so
    /// it can't be lost with a part that is too short to be seen.
    ///
    /// Only its own record counts, for the same reason as in `outlines`.
    /// - Parameters:
    ///   - isStopped: Asked again and again. Once it is, what comes back isn't all of them.
    ///   - isShown: By where it is in the list, whether a trail is on the map.
    static func outlinesFromAfar(
        _ hikes: [Hike], isStopped: @escaping () -> Bool = { false }, where isShown: (Int) -> Bool = { _ in true }
    ) -> [TrailLine] {
        var outlines = Outlines(isStopped: isStopped)
        let shown = hikes.indices.filter(isShown).map { hikes[$0] }
        for hike in shown where hike.access.status == .closed { outlines.add(hike, hike.lines, .closed) }
        let others = shown.filter { $0.access.status != .closed }
        for hike in others where hike.hasClosedPart { outlines.add(hike, hike.lines, .somewhere) }
        outlines.add(others.filter { !$0.hasClosedPart })
        return outlines.lines
    }

    private struct Outlines {
        let isStopped: () -> Bool
        private var drawn = NearLines()
        private(set) var lines: [TrailLine] = []

        /// What of these lines isn't there yet.
        mutating func add(_ hike: Hike, _ new: [[Coordinate]], _ closure: Closure) {
            if isStopped() { return }
            let box = Bounds(hike.lines.lazy.joined())
            let isShort =
                !hike.lines.isEmpty
                && Coordinate(latitude: box.south, longitude: box.west).distance(
                    to: Coordinate(latitude: box.north, longitude: box.east)) <= short
            for line in new {
                for part in drawn.rest(of: line, beside: beside, along: along, step: step) where part.count >= 2 {
                    lines.append(TrailLine([hike], part, closure, isShort: isShort))
                }
            }
            for line in new { drawn.add(line) }
        }

        /// Trails with nothing closed. Those that may be private come first.
        mutating func add(_ hikes: [Hike]) {
            for hike in hikes where hike.mayBePrivate != nil { add(hike, hike.lines, .noneListed) }
            for hike in hikes where hike.mayBePrivate == nil { add(hike, hike.lines, .noneListed) }
        }
    }
}

extension Hike {
    /// Its record says that a part of it is closed, wherever that is.
    var hasClosedPart: Bool {
        access.status == .partlyClosed || hasUnplacedClosure || !lines(.closed).isEmpty
    }
}

/// Lines by where they are, to find quickly what is close to a place. On a flat map, exact enough for so short distances.
private struct NearLines {
    private struct Cell: Hashable { var x, y: Int32 }
    private struct Piece { var from, to: (x: Double, y: Double) }

    /// Of a square, m.
    private static let size = 250.0
    /// One scale for all of the map. East and west it is out by up to 5% in Michigan, which is nothing for 20 m.
    private static let across = 111_195 * cos(44.5 * .pi / 180)
    private var cells: [Cell: [Piece]] = [:]

    private static func flat(_ place: Coordinate) -> (x: Double, y: Double) {
        (place.longitude * across, place.latitude * 111_195)
    }
    private static func cell(_ value: Double) -> Int32 { Int32((value / size).rounded(.down)) }

    mutating func add(_ line: [Coordinate]) {
        let points = line.map(Self.flat)
        for (from, to) in zip(points, points.dropFirst()) {
            for x in Self.cell(min(from.x, to.x))...Self.cell(max(from.x, to.x)) {
                for y in Self.cell(min(from.y, to.y))...Self.cell(max(from.y, to.y)) {
                    cells[Cell(x: x, y: y), default: []].append(Piece(from: from, to: to))
                }
            }
        }
    }

    private func has(_ place: (x: Double, y: Double), within reach: Double) -> Bool {
        for x in Self.cell(place.x - reach)...Self.cell(place.x + reach) {
            for y in Self.cell(place.y - reach)...Self.cell(place.y + reach) {
                for piece in cells[Cell(x: x, y: y)] ?? [] {
                    let (dx, dy) = (piece.to.x - piece.from.x, piece.to.y - piece.from.y)
                    let (px, py) = (place.x - piece.from.x, place.y - piece.from.y)
                    let length = dx * dx + dy * dy
                    let share = length > 0 ? min(max((px * dx + py * dy) / length, 0), 1) : 0
                    let (ax, ay) = (px - share * dx, py - share * dy)
                    if ax * ax + ay * ay <= reach * reach { return true }
                }
            }
        }
        return false
    }

    /// `line` without what goes on for `along` right beside one of these.
    func rest(of line: [Coordinate], beside: Double, along: Double, step: Double) -> [[Coordinate]] {
        split(line, beside: beside, along: along, step: step).filter { !$0.isBeside }.map(\.points)
    }

    /// `line` in parts: what goes on for `along` right beside one of these, and the rest of it.
    func split(
        _ line: [Coordinate], beside: Double, along: Double, step: Double
    ) -> [(points: [Coordinate], isBeside: Bool)] {
        guard !cells.isEmpty else { return [(line, false)] }
        var parts: [(points: [Coordinate], isBeside: Bool)] = []
        var part: [Coordinate] = []
        /// What may have to be left out, as long as nobody knows how far it goes on.
        var doubted: (first: Coordinate, last: Coordinate, points: [Coordinate], length: Double)?
        func end(isOver: Bool) {
            guard let now = doubted else { return }
            doubted = nil
            if now.length < along {
                part += now.points
            } else {
                // As far as where it comes to the other one, and on from where it leaves it.
                parts.append((part + [now.first], false))
                let points = now.points.drop { $0 == now.first }
                parts.append(([now.first] + points + (points.last == now.last ? [] : [now.last]), true))
                part = isOver ? [] : [now.last]
            }
        }
        var last: (x: Double, y: Double)?
        for (index, place) in line.enumerated() {
            let to = Self.flat(place)
            defer { last = to }
            guard let from = last else {
                if has(to, within: beside) { doubted = (place, place, [place], 0) } else { part = [place] }
                continue
            }
            let before = line[index - 1]
            let far = hypot(to.x - from.x, to.y - from.y)
            let count = max(Int((far / step).rounded(.up)), 1)
            for number in 1...count {
                let share = Double(number) / Double(count)
                let here = (x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
                let isPoint = number == count
                let point =
                    isPoint
                    ? place
                    : Coordinate(
                        latitude: before.latitude + (place.latitude - before.latitude) * share,
                        longitude: before.longitude + (place.longitude - before.longitude) * share)
                if has(here, within: beside) {
                    var now = doubted ?? (point, point, [], 0)
                    now.last = point
                    now.length += far / Double(count)
                    if isPoint { now.points.append(point) }
                    doubted = now
                } else {
                    end(isOver: false)
                    if isPoint { part.append(point) }
                }
            }
        }
        end(isOver: true)
        parts.append((part, false))
        return parts
    }
}

extension Bounds {
    /// Whether the box around two places overlaps this one.
    func isMet(_ a: Coordinate, _ b: Coordinate) -> Bool {
        min(a.latitude, b.latitude) <= north && max(a.latitude, b.latitude) >= south
            && min(a.longitude, b.longitude) <= east && max(a.longitude, b.longitude) >= west
    }
}
