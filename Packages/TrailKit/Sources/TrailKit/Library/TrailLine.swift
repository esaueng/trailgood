import Foundation

/// A part of the paths on the map of all trails. A path that several trails share is one of these, so that it is drawn once:
/// the dashes of two lines on each other are never in step.
public struct TrailLine: Sendable, Hashable {
    /// All trails on it, in the order of the list they come from.
    public let trails: [Hike.ID]
    /// What the data says of any of them. One that says nothing is no reason to doubt it less.
    public internal(set) var mayBePrivate: Bool
    /// The most careful of what the data says of the trails on it.
    public internal(set) var closure: Closure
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
                    if use == now, lines[lines.count - 1].points.last == from {
                        lines[lines.count - 1].points.append(to)
                    } else {
                        lines.append(TrailLine(use.hikes.map { hikes[Int($0)] }, [from, to], use.closure))
                        now = use
                    }
                }
            }
        }
        guard !apart.isEmpty else { return lines }
        // The trails beside such a part are closed there, all that share the path. The part itself is only drawn where there
        // is no trail beside it.
        var (closed, paths) = (NearLines(), NearLines())
        for (_, part) in apart { closed.add(part) }
        let around = Bounds(apart.lazy.flatMap(\.part))
        for line in lines where line.bounds.meets(around, margin: 10) { paths.add(line.points) }
        return lines.flatMap { line in
            line.isClosed ? [line] : line.split(by: closed, beside: 3, along: 12, step: 6) { $0.closure = .closed }
        }
            + apart.flatMap { hike, part in
                paths.rest(of: part, beside: 3, along: 12, step: 6).filter { $0.count >= 2 }
                    .map { TrailLine([hike], $0, .closed) }
            }
    }

    /// Where it goes on right beside others, `change` says what it is there.
    private func split(
        by others: NearLines, beside: Double, along: Double, step: Double, _ change: (inout TrailLine) -> Void
    ) -> [TrailLine] {
        others.split(points, beside: beside, along: along, step: step).filter { $0.points.count >= 2 }.map { part in
            var line = self
            line.points = part.points
            if part.isBeside { change(&line) }
            return line
        }
    }

    /// Where a hike shares its path with another trail that is closed there, and its own closures don't say so.
    static func closed(on hike: Hike, by others: [Hike]) -> [[Coordinate]] {
        guard hike.access.status != .closed else { return [] }
        var bare = hike
        (bare.access.status, bare.sections) = (.noClosureListed, [])
        let around = Bounds(hike.lines.lazy.joined())
        let all = [bare] + others
        let lines = hike.isOutline ? outlines(all, of: [hike.id]) : once(all, in: around)
        var own = NearLines()
        for line in hike.lines(.closed) { own.add(line) }
        var parts: [[Coordinate]] = []
        for line in lines where line.isClosed && line.trails.contains(hike.id) {
            for part in own.rest(of: line.points, beside: 3, along: 12, step: 6) where part.count >= 2 {
                // It is one part, whoever else uses some of it.
                if let last = parts.last?.last, last == part[0] {
                    parts[parts.count - 1] += part.dropFirst()
                } else {
                    parts.append(part)
                }
            }
        }
        return parts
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
    /// - Parameter only: The trails that are wanted, or nil for all. Of the others nothing is drawn, but what is known of them
    ///   still counts where they share a path with one of these.
    static func outlines(_ hikes: [Hike], of only: Set<Hike.ID>? = nil) -> [TrailLine] {
        var (closed, somewhere, doubted) = (NearLines(), NearLines(), NearLines())
        for hike in hikes where !(only?.contains(hike.id) ?? true) {
            for line in hike.access.status == .closed ? hike.lines : hike.lines(.closed) { closed.add(line) }
            if Closure(hike) == .somewhere { for line in hike.lines { somewhere.add(line) } }
            if hike.mayBePrivate != nil { for line in hike.lines { doubted.add(line) } }
        }
        func split(_ line: TrailLine, by others: NearLines, _ change: (inout TrailLine) -> Void) -> [TrailLine] {
            line.split(by: others, beside: beside, along: along, step: step, change)
        }
        func withTheOthers(_ line: TrailLine) -> [TrailLine] {
            (line.closure < .closed ? split(line, by: closed) { $0.closure = .closed } : [line]).flatMap { line in
                line.closure < .somewhere ? split(line, by: somewhere) { $0.closure = .somewhere } : [line]
            }.flatMap { line in
                line.mayBePrivate ? [line] : split(line, by: doubted) { $0.mayBePrivate = true }
            }
        }

        var drawn = NearLines()
        var lines: [TrailLine] = []
        func add(_ hike: Hike, _ new: [[Coordinate]], _ closure: Closure) {
            let box = Bounds(hike.lines.lazy.joined())
            let isShort =
                !hike.lines.isEmpty
                && Coordinate(latitude: box.south, longitude: box.west).distance(
                    to: Coordinate(latitude: box.north, longitude: box.east)) <= short
            for line in new {
                for part in drawn.rest(of: line, beside: beside, along: along, step: step) where part.count >= 2 {
                    lines += withTheOthers(TrailLine([hike], part, closure, isShort: isShort))
                }
            }
            for line in new { drawn.add(line) }
        }
        let wanted = hikes.filter { only?.contains($0.id) ?? true }
        for hike in wanted where hike.access.status == .closed { add(hike, hike.lines, .closed) }
        let others = wanted.filter { $0.access.status != .closed }
        for hike in others { add(hike, hike.lines(.closed), .closed) }
        for hike in others where Closure(hike) == .somewhere { add(hike, hike.lines, .somewhere) }
        let rest = others.filter { Closure($0) == .noneListed }
        for hike in rest where hike.mayBePrivate != nil { add(hike, hike.lines, .noneListed) }
        for hike in rest where hike.mayBePrivate == nil { add(hike, hike.lines, .noneListed) }
        return lines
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
