import Foundation

/// A part of the paths on the map of all trails. A path that several trails share is one of these, so that it is drawn once:
/// the dashes of two lines on each other are never in step.
public struct TrailLine: Sendable, Hashable {
    /// All trails on it, in the order of the list they come from.
    public let trails: [Hike.ID]
    /// What the data says of any of them. One that says nothing is no reason to doubt it less.
    public let mayBePrivate: Bool
    /// It is closed: one of the trails is, or this part of it.
    public let isClosed: Bool
    /// Its trail is so short that from farther out the gaps between the dashes would hide it.
    public let isShort: Bool
    public internal(set) var points: [Coordinate]

    private init(_ hikes: [Hike], _ points: [Coordinate], isClosed: Bool, isShort: Bool = false) {
        trails = hikes.map(\.id)
        mayBePrivate = hikes.contains { $0.mayBePrivate != nil }
        (self.isClosed, self.isShort, self.points) = (isClosed, isShort, points)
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

    /// Who uses a piece, and whether it is closed.
    private struct Use: Equatable {
        var hikes: [Int32] = []
        var isClosed = false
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
            for (from, to) in hike.lines.lazy.flatMap(pieces) {
                let piece = Piece(from, to)
                // A trail can also use a path twice.
                if uses[piece, default: Use()].hikes.last != Int32(index) {
                    uses[piece, default: Use()].hikes.append(Int32(index))
                }
                if hike.access.status == .closed { uses[piece]?.isClosed = true }
            }
        }
        // Most closed parts have the points of their trail. Those from another source than the trail can lie right beside it.
        var beside = NearLines()
        var lines: [TrailLine] = []
        for hike in hikes where hike.access.status != .closed {
            for line in hike.lines(.closed) {
                var part: [Coordinate] = []
                func end() {
                    if part.count >= 2 {
                        lines.append(TrailLine([hike], part, isClosed: true))
                        beside.add(part)
                    }
                    part = []
                }
                for (from, to) in pieces(line) {
                    if uses[Piece(from, to)] != nil {
                        uses[Piece(from, to)]?.isClosed = true
                        end()
                    } else {
                        if part.last != from {
                            end()
                            part = [from]
                        }
                        part.append(to)
                    }
                }
                end()
            }
        }
        let hasBeside = !lines.isEmpty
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
                        lines.append(TrailLine(use.hikes.map { hikes[Int($0)] }, [from, to], isClosed: use.isClosed))
                        now = use
                    }
                }
            }
        }
        guard hasBeside else { return lines }
        return lines.flatMap { line in
            if line.isClosed { return [line] }
            return beside.rest(of: line.points, beside: 3, along: 12, step: 6).filter { $0.count >= 2 }.map {
                var part = line
                part.points = $0
                return part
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
    /// is left out. What is closed comes first, and then what may be private, so that neither is hidden by one that isn't.
    static func outlines(_ hikes: [Hike]) -> [TrailLine] {
        var drawn = NearLines()
        var lines: [TrailLine] = []
        func add(_ hike: Hike, _ new: [[Coordinate]], isClosed: Bool) {
            let box = Bounds(hike.lines.lazy.joined())
            let isShort =
                !hike.lines.isEmpty
                && Coordinate(latitude: box.south, longitude: box.west).distance(
                    to: Coordinate(latitude: box.north, longitude: box.east)) <= short
            for line in new {
                for part in drawn.rest(of: line, beside: beside, along: along, step: step) where part.count >= 2 {
                    lines.append(TrailLine([hike], part, isClosed: isClosed, isShort: isShort))
                }
            }
            for line in new { drawn.add(line) }
        }
        let closed = hikes.filter { $0.access.status == .closed }
        for hike in closed { add(hike, hike.lines, isClosed: true) }
        let others = hikes.filter { $0.access.status != .closed }
        for hike in others { add(hike, hike.lines(.closed), isClosed: true) }
        for hike in others where hike.mayBePrivate != nil { add(hike, hike.lines, isClosed: false) }
        for hike in others where hike.mayBePrivate == nil { add(hike, hike.lines, isClosed: false) }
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
        guard !cells.isEmpty else { return [line] }
        var parts: [[Coordinate]] = []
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
                parts.append(part + [now.first])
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
        parts.append(part)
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
