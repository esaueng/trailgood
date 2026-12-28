import Foundation
import WaterKit

/// The line of a walk from its beginning to its end, to tell how far along it a hiker is: a route the hiker has built,
/// or a hike with only one way to walk it.
public struct RouteCourse: Sendable {
    enum Kind: Sendable {
        /// Ends where it begins. It can be walked either way round.
        case loop
        /// Its second half is the first one backwards.
        case thereAndBack
        case oneWay
    }

    /// A place where the line comes by.
    struct Pass: Sendable, Hashable {
        /// Along the line, m.
        var offset: Double
        /// How far away it is, m.
        var distance: Double
    }

    let kind: Kind
    let path: TrailGraph.Edge
    /// What the data says it is long, for each metre of the line.
    let scale: Double
    /// What the data says goes up and down on all of it. Nil when it doesn't.
    private let climb: Climb?
    /// What goes up and down between two places along the line, m from its beginning, the nearer one first. It is asked for
    /// parts of a few hundred feet and longer, and says nil where it doesn't know. Without it `climb` counts as if it were
    /// the same everywhere.
    public var climbBetween: (@Sendable (_ from: Double, _ to: Double) -> Climb?)?
    /// The same course, with the heights along it: those say where it goes up and down.
    public func with(_ heights: ElevationProfile?) -> RouteCourse {
        guard let heights else { return self }
        var course = self
        course.climbBetween = { from, to in
            let change = heights.change(from: from, to: to)
            return Climb(up: change.climb, down: change.descent)
        }
        return course
    }

    /// Otherwise the time is for level ground.
    public var isClimbKnown: Bool { climb(along: [(0, length)]) != nil }

    /// The points in metres east and north of the first one, and boxes around each few of them.
    private let flat: [(x: Double, y: Double)]
    private let narrow: Double
    private let boxes: [Box]

    private struct Box: Sendable {
        var pieces: Range<Int>
        var west = Double.infinity
        var south = Double.infinity
        var east = -Double.infinity
        var north = -Double.infinity
    }

    private static let perBox = 24
    private static let metre = 180 / (.pi * Geo.earthRadius)

    /// Along the line, m.
    var length: Double { path.length }
    /// As the hike's page says it, m.
    public var total: Double { length * scale }
    var isClosed: Bool { kind != .oneWay }
    /// The place this far along the line, m, as `ElevationProfile` measures it.
    public func place(at distance: Double) -> Coordinate { path.point(at: distance) }

    /// Two miles an hour.
    static let levelPace = 3600 / (2 * 1609.344)
    /// More than this, m, takes longer than a day.
    static let longestWalk = 20 * 1609.344

    /// - Parameter walk: What the data says about it, when there is any.
    init?(_ line: [Coordinate], kind: Kind, walk: Hike.Walk? = nil) {
        guard line.count >= 2 else { return nil }
        let path = TrailGraph.Edge(line)
        guard path.length > 0 else { return nil }
        (self.kind, self.path) = (kind, path)
        scale = walk.map { $0.miles * 1609.344 / path.length } ?? 1
        // It ends where it begins, or close to it.
        climb = walk?.climbFeet.map { Climb(up: $0 * 0.3048, down: $0 * 0.3048) }

        let narrow = cos(line[0].latitude * .pi / 180)
        let flat = line.map {
            (
                x: ($0.longitude - line[0].longitude) * narrow / Self.metre,
                y: ($0.latitude - line[0].latitude) / Self.metre
            )
        }
        boxes = stride(from: 0, to: line.count - 1, by: Self.perBox).map { first in
            var box = Box(pieces: first..<min(first + Self.perBox, line.count - 1))
            for point in flat[first...box.pieces.upperBound] {
                (box.west, box.east) = (min(box.west, point.x), max(box.east, point.x))
                (box.south, box.north) = (min(box.south, point.y), max(box.north, point.y))
            }
            return box
        }
        (self.narrow, self.flat) = (narrow, flat)
    }

    /// What goes up and down on these parts of the line, each walked from its first place to its second. Nil when it isn't
    /// known for all of them.
    func climb(along parts: [(from: Double, to: Double)]) -> Climb? {
        var sum = Climb(up: 0, down: 0)
        for (from, to) in parts where from != to {
            if let climbBetween {
                guard let part = climbBetween(min(from, to), max(from, to)) else { return evenly(along: parts) }
                sum = sum + (from < to ? part : part.reversed)
            } else {
                return evenly(along: parts)
            }
        }
        return sum
    }

    private func evenly(along parts: [(from: Double, to: Double)]) -> Climb? {
        climb.map { climb in
            let share = parts.reduce(0) { $0 + abs($1.to - $1.from) } / length
            return Climb(up: climb.up * share, down: climb.down * share)
        }
    }

    /// How long all of it takes this hiker, before it begins. Nil when it is more than a day's walk.
    public func forecast(for pace: PersonalPace) -> TimeForecast? {
        pace.forecast(for: total, climb: climb(along: [(0, length)]))
    }

    /// Every time the line comes by within `reach` m of `place`, each where it is nearest.
    func passes(near place: Coordinate, within reach: Double) -> [Pass] {
        let x = (place.longitude - path.points[0].longitude) * narrow / Self.metre
        let y = (place.latitude - path.points[0].latitude) / Self.metre
        var found: [Pass] = []
        /// The piece before, when it ends in the point where this one begins, and its end is where it is nearest.
        var endsNearest = -1
        func note(_ pass: Pass) {
            // Bends give more than one of the same.
            if let other = found.last, pass.offset - other.offset < 5 {
                if pass.distance < other.distance { found[found.count - 1] = pass }
            } else {
                found.append(pass)
            }
        }
        for box in boxes
        where x > box.west - reach && x < box.east + reach && y > box.south - reach && y < box.north + reach {
            for i in box.pieces {
                let (a, b) = (flat[i], flat[i + 1])
                let (dx, dy) = (b.x - a.x, b.y - a.y)
                let square = dx * dx + dy * dy
                let t = square > 0 ? min(max(((x - a.x) * dx + (y - a.y) * dy) / square, 0), 1) : 0
                let distance = hypot(a.x + t * dx - x, a.y + t * dy - y)
                guard distance <= reach else { continue }
                if t == 1, i + 2 < flat.count {
                    endsNearest = i
                    continue
                }
                // Nearest in its first point, a piece only counts when the one before leads there too.
                guard t > 0 || i == 0 || endsNearest == i - 1 else { continue }
                note(Pass(offset: path.along[i] + t * (path.along[i + 1] - path.along[i]), distance: distance))
            }
        }
        return found
    }

    /// The line ends with its first part backwards, for at least this long, m. That is the same trail walked twice, and not
    /// one that comes back close beside it.
    func isThereAndBack(for distance: Double) -> Bool {
        // Between their corners two straight pieces are nowhere further apart than at them.
        let corners = path.along.flatMap { [$0, length - $0] }.filter { $0 < distance }
        return (corners + [distance]).allSatisfy {
            path.point(at: $0).distance(to: path.point(at: length - $0)) <= TrailGraph.sameLine
        }
    }

    /// The line from one place along it to another, also backwards.
    func part(from: Double, to: Double) -> [Coordinate] { path.part(from: from, to: to) }
}

extension Hike {
    /// The course of the route chosen on it, else of its walk when there is only one way to walk that and no part of it
    /// is listed as closed.
    public var course: RouteCourse? {
        if let route {
            let kind: RouteCourse.Kind =
                switch route.shape {
                case .loop: .loop
                case .thereAndBack: .thereAndBack
                case .oneWay: .oneWay
                }
            return RouteCourse(route.line, kind: kind)
        }
        guard !isOutline, let walk, walk.kind != .around, !hasUnplacedClosure else { return nil }
        let graph = TrailGraph(hike: self)
        // It would lead over that.
        guard !graph.hasClosed else { return nil }
        let line: [Coordinate]? =
            switch walk.kind {
            case .loop: graph.round(from: start)
            case .nearLoop: graph.fromEndToEnd(from: start)
            case .thereAndBack: graph.fromEndToEnd(from: start).map { $0 + $0.reversed().dropFirst() }
            case .around: nil
            }
        let kind: RouteCourse.Kind =
            switch walk.kind {
            case .loop, .around: .loop
            case .nearLoop: .oneWay
            case .thereAndBack: .thereAndBack
            }
        guard let line, let course = RouteCourse(line, kind: kind, walk: walk) else { return nil }
        // Otherwise the data means another way than this.
        return abs(course.scale - 1) <= Self.courseError ? course : nil
    }

    private static let courseError = 0.05
}

extension TrailGraph {
    /// How many trails there are at each junction.
    private var degrees: [Int] { leaving.map(\.count) }

    /// All of a trail that can be walked in one go, from the end nearest to `place`. It may come back to its own side,
    /// and a stub of a few feet doesn't make it a fork.
    func fromEndToEnd(from place: Coordinate?) -> [Coordinate]? {
        var degrees = degrees
        var times = [Int](repeating: 1, count: edges.count)
        /// Where a way over every trail can only begin or end.
        var ends: [Int] { degrees.indices.filter { !degrees[$0].isMultiple(of: 2) } }
        let stubs = edges.indices.filter {
            edges[$0].length <= Self.stub && (degrees[edges[$0].from] == 1 || degrees[edges[$0].to] == 1)
        }.sorted { edges[$0].length < edges[$1].length }
        for stub in stubs where ends.count > 2 {
            times[stub] = 0
            degrees[edges[stub].from] -= 1
            degrees[edges[stub].to] -= 1
        }
        guard ends.count == 2 else { return nil }
        return line(through: walk(from: nearest(ends, to: place), times: times))
    }

    /// A trail that ends this soon after a junction, m, is drawn a little too long.
    private static let stub = 30.0

    /// Once around the only loop there is, with the trails that lead to it walked there and back.
    func round(from place: Coordinate?) -> [Coordinate]? {
        guard !edges.isEmpty, edges.count == nodeCount else { return nil }
        // What is left when all dead ends are taken away is the loop.
        var degrees = degrees
        var times = [Int](repeating: 1, count: edges.count)
        var open = degrees.indices.filter { degrees[$0] == 1 }
        while let node = open.popLast() {
            guard let stretch = leaving[node].first(where: { times[$0.edge] == 1 }) else { continue }
            times[stretch.edge] = 2
            let next = stretch.isForward ? edges[stretch.edge].to : edges[stretch.edge].from
            degrees[next] -= 1
            if degrees[next] == 1 { open.append(next) }
        }
        return line(through: walk(from: nearest(Array(degrees.indices), to: place), times: times))
    }

    private func nearest(_ nodes: [Int], to place: Coordinate?) -> Int {
        guard let place else { return nodes[0] }
        func distance(_ node: Int) -> Double {
            guard let stretch = leaving[node].first else { return .infinity }
            let points = edges[stretch.edge].points
            return place.distance(to: stretch.isForward ? points[0] : points[points.count - 1])
        }
        return nodes.min { distance($0) < distance($1) } ?? nodes[0]
    }

    /// Every edge as often as `times` says, one after another. Nil when they can't all be.
    private func walk(from node: Int, times: [Int]) -> [Span]? {
        var left = times
        var stack: [(node: Int, by: Stretch?)] = [(node, nil)]
        var way: [Stretch] = []
        while let (node, by) = stack.last {
            // The loop before the way home.
            let next = leaving[node].filter { left[$0.edge] > 0 }
            if let stretch = next.first(where: { times[$0.edge] == 2 && left[$0.edge] == 2 }) ?? next.first {
                left[stretch.edge] -= 1
                stack.append((stretch.isForward ? edges[stretch.edge].to : edges[stretch.edge].from, stretch))
            } else {
                stack.removeLast()
                if let by { way.append(by) }
            }
        }
        guard left.allSatisfy({ $0 == 0 }) else { return nil }
        return way.reversed().map { stretch in
            let length = edges[stretch.edge].length
            return Span(edge: stretch.edge, from: stretch.isForward ? 0 : length, to: stretch.isForward ? length : 0)
        }
    }

    private func line(through spans: [Span]?) -> [Coordinate]? { spans.map { line(along: $0) } }
}
