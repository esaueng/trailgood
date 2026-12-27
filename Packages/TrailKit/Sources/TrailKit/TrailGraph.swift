import Foundation
import WaterKit

/// A hike's lines joined into a network, to find the nearest trail and to measure along it.
///
/// Junctions follow TrailGood Data (`geometry.py`): line ends within `snap` of each other, or of the side
/// of a line, meet there. The gaps closed that way add no length.
///
/// Closed stretches stay in the network, so a hiker on one is still found, but no way leads along them.
public struct TrailGraph: Sendable {
    static let snap = 10.0
    /// A line's end meets its own side only this far along from it, m. Closer is a bend.
    static let bend = 50.0
    /// A closed stretch is cut from the trail's own lines, so it is this close to them, m.
    static let sameLine = 1.0
    /// Trails are not cut into pieces shorter than this, m.
    private static let shortest = 0.5
    /// Two hikes can draw the same trail a little apart. As long as this beside a closed one, m, it is that trail.
    static let beside = 30.0

    /// A place on the trail.
    public struct Position: Sendable, Hashable {
        /// The nearest point on the trail, and how far away it is, m.
        public var coordinate: Coordinate
        public var distance: Double
        var edge: Int
        /// Distance along the edge from its first point, m.
        var offset: Double
    }

    /// Shortest distances along the trail from one place to every junction, and the last stretch before each.
    public struct Origin: Sendable {
        let position: Position
        let toNode: [Double]
        let last: [Stretch?]
    }

    /// An edge walked from its first point to its last, or the other way.
    struct Stretch: Sendable {
        var edge: Int
        var isForward: Bool
        /// Only the part from the origin on.
        var isFirst = false
    }

    /// A way along the trail, beginning where the hiker is.
    public struct Way: Sendable, Hashable {
        public var length: Double
        public var line: [Coordinate]

        /// Which way it sets off, degrees true: to where it is `reach` on, not to its next bend, which can be far away.
        /// Nil at its end.
        public var heading: Double? {
            guard let first = line.first, line.count >= 2 else { return nil }
            let all = Edge(line)
            let place = all.part(from: 0, to: min(Self.reach, all.length)).last
            return place.flatMap { $0.distance(to: first) >= 1 ? first.bearing(to: $0) : nil }
        }

        /// How far on `heading` looks, m.
        static let reach = 20.0
    }

    struct Edge: Sendable {
        var from = 0
        var to = 0
        var points: [Coordinate]
        /// Distance along the edge at each point, m.
        var along: [Double]
        var isClosed = false
        /// Whose trail it is, where that was given: indices of hikes. Several can share one.
        var owners: [Int] = []

        var length: Double { along[along.count - 1] }

        init(_ points: [Coordinate]) {
            self.points = points
            along = [0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + a.distance(to: b)) }
        }
    }

    let edges: [Edge]
    let nodeCount: Int
    public let hasClosed: Bool
    /// Listed as closed from end to end. Then no edge is, so that there is a way out.
    public private(set) var isAllClosed = false
    let links: [[(node: Int, length: Double, stretch: Stretch)]]
    /// Every stretch that leaves a junction, also a closed one.
    let leaving: [[Stretch]]

    /// Total trail, m.
    public var length: Double { edges.reduce(0) { $0 + $1.length } }

    /// The trail of `hike`. One listed as closed from end to end keeps its ways, for a hiker already out there.
    public init(hike: Hike) {
        self.init(lines: hike.lines, closed: hike.lines(.closed))
        if hike.access.status == .closed, edges.allSatisfy(\.isClosed) {
            self.init(lines: hike.lines)
            isAllClosed = true
        }
    }

    /// `closed` are stretches of `lines`.
    public init(lines: [[Coordinate]], closed: [[Coordinate]] = []) {
        self.init(
            edges: lines.filter { $0.count >= 2 }.map { Edge($0) }, closed: closed.filter { $0.count >= 2 }.map { Edge($0) })
    }

    /// The trails of several hikes, each with the index of its hike. Where two hikes share a trail, both draw it: it
    /// stays once, with both as its owners.
    init(owned lines: [(owner: Int, line: [Coordinate])], closed: [(owner: Int, line: [Coordinate])]) {
        func edges(_ lines: [(owner: Int, line: [Coordinate])]) -> [Edge] {
            lines.filter { $0.line.count >= 2 }.map { owner, line in
                var edge = Edge(line)
                edge.owners = [owner]
                return edge
            }
        }
        self.init(edges: edges(lines), closed: edges(closed))
    }

    private init(edges lines: [Edge], closed: [Edge]) {
        var shut = closed
        var edges = Self.splitAtJunctions(lines, also: shut.flatMap(\.ends))
        if !shut.isEmpty {
            for i in edges.indices { edges[i].isClosed = edges[i].runs(along: shut) }
            edges = edges.flatMap { $0.closed(beside: closed) }
            shut += edges.filter { edge in edge.isClosed && !edge.runs(along: closed) }
        }
        if lines.contains(where: { !$0.owners.isEmpty }) { edges = Self.withoutCopies(edges) }
        let ends = edges.flatMap(\.ends)
        var parent = Array(ends.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        // Ends this close meet, nearest first. Places apart from each other on a closed stretch never do, not
        // even through a third end: that would lead over a closed footbridge shorter than a junction.
        var onClosed = ends.map { end in shut.contains { $0.isOn(end) } ? [end] : [] }
        // Nor do two that stop short of a closed stretch on either side of it: nothing says that one can cross there.
        var offClosed = zip(ends, onClosed).map { shut.isEmpty || !$1.isEmpty ? [] : [$0] }
        func isAcross(_ p: Coordinate, _ q: Coordinate) -> Bool {
            let gap = Edge([p, q])
            return p.distance(to: q) > 2 * Self.sameLine && shut.contains {
                $0.segments.contains { $0.isNear(gap, within: Self.sameLine) }
            }
        }
        var pairs: [(i: Int, j: Int, apart: Double)] = []
        for i in ends.indices {
            for j in ends.indices[(i + 1)...] where ends[i].isNear(ends[j], within: Self.snap) {
                pairs.append((i, j, ends[i].distance(to: ends[j])))
            }
        }
        pairs.sort { ($0.apart, $0.i, $0.j) < ($1.apart, $1.i, $1.j) }
        for pair in pairs {
            let (a, b) = (root(pair.i), root(pair.j))
            guard a != b,
                onClosed[a].allSatisfy({ p in onClosed[b].allSatisfy { q in Self.isSamePlace(p, q, on: shut) } }),
                !offClosed[a].contains(where: { p in offClosed[b].contains { isAcross(p, $0) } })
            else { continue }
            parent[a] = b
            onClosed[b] += onClosed[a]
            offClosed[b] += offClosed[a]
        }
        var ids: [Int: Int] = [:]
        func node(_ end: Int) -> Int {
            let root = root(end)
            if let id = ids[root] { return id }
            ids[root] = ids.count
            return ids.count - 1
        }
        for i in edges.indices {
            edges[i].from = node(2 * i)
            edges[i].to = node(2 * i + 1)
        }
        var links = [[(node: Int, length: Double, stretch: Stretch)]](repeating: [], count: ids.count)
        var leaving = [[Stretch]](repeating: [], count: ids.count)
        for (index, edge) in edges.enumerated() {
            let there = Stretch(edge: index, isForward: true)
            let back = Stretch(edge: index, isForward: false)
            leaving[edge.from].append(there)
            leaving[edge.to].append(back)
            guard !edge.isClosed else { continue }
            links[edge.from].append((edge.to, edge.length, there))
            links[edge.to].append((edge.from, edge.length, back))
        }
        self.edges = edges
        self.links = links
        self.leaving = leaving
        nodeCount = ids.count
        hasClosed = edges.contains(where: \.isClosed)
    }

    /// Whether two ends on closed stretches can be one place. Where a stretch begins can be a little off the junction it
    /// begins at. But the two ends of a short one, such as a footbridge, are never the same.
    private static func isSamePlace(_ p: Coordinate, _ q: Coordinate, on shut: [Edge]) -> Bool {
        guard p.isNear(q, within: 2 * sameLine) else { return false }
        // Nothing shorter is cut out of a trail.
        guard !p.isNear(q, within: shortest) else { return true }
        return !shut.contains { stretch in
            guard let a = stretch.nearest(to: p), a.distance <= sameLine, let b = stretch.nearest(to: q),
                b.distance <= sameLine
            else { return false }
            var apart = abs(a.offset - b.offset)
            // Round a loop, its two ends are one place.
            if stretch.length > 4 * sameLine, stretch.ends[0].isNear(stretch.ends[1], within: 2 * sameLine) {
                apart = min(apart, stretch.length - apart)
            }
            return apart >= min(2 * sameLine, stretch.length / 2)
        }
    }

    public func isClosed(at position: Position) -> Bool { edges[position.edge].isClosed }

    /// The nearest point on the trail; nil only when there is no trail. `closed` looks only at closed
    /// stretches, or only at open ones.
    public func nearest(to place: Coordinate, closed: Bool? = nil) -> Position? {
        var best: Position?
        for (index, edge) in edges.enumerated() where closed == nil || edge.isClosed == closed {
            guard let near = edge.nearest(to: place), near.distance < best?.distance ?? .infinity else { continue }
            best = Position(coordinate: near.point, distance: near.distance, edge: index, offset: near.offset)
        }
        return best
    }

    /// Whether going straight from one place to another leads along or across a closed stretch, or within 5 m of
    /// one. The closer to where the way ends, the nearer it has to be, as one that starts there is not in the way.
    public func hasClosed(between place: Coordinate, and end: Coordinate) -> Bool {
        let length = place.distance(to: end)
        guard hasClosed else { return false }
        let ways = [Self.snap, 2, 0.2].compactMap { short -> (line: Edge, near: Double)? in
            guard length > short else { return nil }
            let share = 1 - short / length
            let last = Coordinate(
                latitude: place.latitude + share * (end.latitude - place.latitude),
                longitude: place.longitude + share * (end.longitude - place.longitude))
            return (Edge([place, last]), short / 2)
        }
        return edges.contains { edge in
            edge.isClosed
                && zip(edge.points, edge.points.dropFirst()).contains { a, b in
                    ways.contains { $0.line.isNear(Edge([a, b]), within: $0.near) }
                }
        }
    }

    public func origin(at position: Position) -> Origin {
        let edge = edges[position.edge]
        var toNode = [Double](repeating: .infinity, count: nodeCount)
        var last = [Stretch?](repeating: nil, count: nodeCount)
        toNode[edge.from] = position.offset
        last[edge.from] = Stretch(edge: position.edge, isForward: false, isFirst: true)
        if edge.length - position.offset < toNode[edge.to] {
            toNode[edge.to] = edge.length - position.offset
            last[edge.to] = Stretch(edge: position.edge, isForward: true, isFirst: true)
        }
        var open = Set([edge.from, edge.to])
        while let node = open.min(by: { toNode[$0] < toNode[$1] }) {
            open.remove(node)
            for link in links[node] where toNode[node] + link.length < toNode[link.node] {
                toNode[link.node] = toNode[node] + link.length
                last[link.node] = link.stretch
                open.insert(link.node)
            }
        }
        return Origin(position: position, toNode: toNode, last: last)
    }

    /// The shortest open way along the trail, m; nil when there is none.
    public func distance(from origin: Origin, to position: Position) -> Double? {
        let edge = edges[position.edge]
        guard !edge.isClosed, !isClosed(at: origin.position) else { return nil }
        var shortest = min(
            origin.toNode[edge.from] + position.offset, origin.toNode[edge.to] + edge.length - position.offset)
        if origin.position.edge == position.edge {
            shortest = min(shortest, abs(origin.position.offset - position.offset))
        }
        return shortest.isFinite ? shortest : nil
    }

    /// The shortest open way along the trail from `position` back to `origin`; nil when there is none.
    public func way(from position: Position, backTo origin: Origin) -> Way? {
        guard let length = distance(from: origin, to: position) else { return nil }
        let edge = edges[position.edge]
        let start = origin.position
        if start.edge == position.edge, length == abs(start.offset - position.offset) {
            return Way(length: length, line: edge.part(from: position.offset, to: start.offset))
        }
        let isForward = length != origin.toNode[edge.from] + position.offset
        var line = edge.part(from: position.offset, to: isForward ? edge.length : 0)
        var node = isForward ? edge.to : edge.from
        // Each stretch back leads nearer to the origin, so this ends.
        while let last = origin.last[node] {
            let edge = edges[last.edge]
            let end = last.isForward ? edge.length : 0
            if last.isFirst {
                line += edge.part(from: end, to: start.offset)
                break
            }
            line += edge.part(from: end, to: edge.length - end)
            node = last.isForward ? edge.from : edge.to
        }
        return Way(length: length, line: line)
    }

    /// How far it is to a closed stretch for a hiker who goes on as before, m. Nil when none is that near, when there
    /// is an open trail to turn off to before it, or when it isn't clear which way along the trail `heading` is.
    public func closedAhead(of position: Position, heading: Double, within limit: Double) -> Double? {
        var edge = edges[position.edge]
        guard !edge.isClosed else { return nil }
        let near = edge.part(from: max(position.offset - 10, 0), to: min(position.offset + 10, edge.length))
        guard let first = near.first, let last = near.last, first.distance(to: last) > 1 else { return nil }
        let turn = Self.turn(from: heading, to: first.bearing(to: last))
        guard abs(turn) <= 60 || abs(turn) >= 120 else { return nil }
        var way = Stretch(edge: position.edge, isForward: abs(turn) <= 60)
        var far = way.isForward ? edge.length - position.offset : position.offset
        var steps = 0
        while far <= limit, steps < 100 {
            steps += 1
            // The other end of a loop is a way on, but not the end just reached.
            let next = leaving[way.isForward ? edge.to : edge.from].filter {
                $0.edge != way.edge || $0.isForward == way.isForward
            }
            guard !next.isEmpty else { return nil }
            if next.allSatisfy({ edges[$0.edge].isClosed }) { return far }
            guard next.count == 1 else { return nil }
            way = next[0]
            edge = edges[way.edge]
            far += edge.length
        }
        return nil
    }

    /// How far to turn from one direction to another, degrees: 90 is to the right, and -90 to the left.
    public static func turn(from: Double, to: Double) -> Double {
        let turn = (to - from).truncatingRemainder(dividingBy: 360)
        return turn > 180 ? turn - 360 : turn <= -180 ? turn + 360 : turn
    }

    /// Splits lines where another line's end or their own touches their side, and at the places in `also`.
    private static func splitAtJunctions(_ edges: [Edge], also: [Coordinate]) -> [Edge] {
        let bounds = edges.map { Bounds($0.points) }
        let ends = edges.map(\.ends)
        return edges.indices.flatMap { i -> [Edge] in
            let edge = edges[i]
            var cuts: [(offset: Double, point: Coordinate)] = []
            for j in edges.indices where j != i {
                for end in ends[j] where bounds[i].contains(end, margin: snap) {
                    guard let near = edge.nearest(to: end), near.distance <= snap,
                        !ends[i].contains(where: { $0.isNear(end, within: snap) })
                    else { continue }
                    cuts.append((near.offset, near.point))
                }
            }
            // A line that comes back to its own side goes round a loop from there.
            if edge.length > bend, !ends[i][0].isNear(ends[i][1], within: snap) {
                for (end, rest) in zip(ends[i], [bend...edge.length, 0...edge.length - bend]) {
                    if let near = edge.nearest(to: end, in: rest), near.distance <= snap {
                        cuts.append((near.offset, near.point))
                    }
                }
            }
            // Exact, unlike junctions: these places are on the line itself.
            for place in also where bounds[i].contains(place, margin: sameLine) {
                if let near = edge.nearest(to: place), near.distance <= sameLine {
                    cuts.append((near.offset, near.point))
                }
            }
            guard !cuts.isEmpty else { return [edge] }
            cuts.sort { $0.offset < $1.offset }
            var pieces: [Edge] = []
            var points = [edge.points[0]]
            var next = 1
            for cut in cuts where cut.offset > shortest && cut.offset < edge.length - shortest {
                while next < edge.points.count, edge.along[next] < cut.offset {
                    points.append(edge.points[next])
                    next += 1
                }
                guard points[points.count - 1].distance(to: cut.point) > shortest || points.count > 1 else { continue }
                pieces.append(Edge(points + [cut.point]))
                points = [cut.point]
            }
            pieces.append(Edge(points + edge.points[next...]))
            for i in pieces.indices { pieces[i].owners = edge.owners }
            return pieces
        }
    }

    /// Leaves out what another owner has drawn already. A copy that is closed closes the trail.
    private static func withoutCopies(_ edges: [Edge]) -> [Edge] {
        let bounds = edges.map { Bounds($0.points) }
        var kept = edges
        var isCopy = [Bool](repeating: false, count: edges.count)
        for i in edges.indices {
            let others = edges.indices.prefix(i).filter {
                !isCopy[$0] && edges[$0].owners != edges[i].owners && bounds[$0].meets(bounds[i], margin: sameLine)
            }
            guard !others.isEmpty, edges[i].runs(along: others.map { edges[$0] }) else { continue }
            isCopy[i] = true
            for other in others {
                let isPart = edges[other].runs(along: [edges[i]])
                guard isPart || edges[i].runs(along: [edges[other]]) else { continue }
                if edges[i].isClosed { kept[other].isClosed = true }
                // A few feet of a long trail don't make it a part of the other hike.
                guard isPart || edges[i].length >= edges[other].length / 2 else { continue }
                kept[other].owners += edges[i].owners.filter { !kept[other].owners.contains($0) }
            }
        }
        return edges.indices.filter { !isCopy[$0] }.map { kept[$0] }
    }
}

extension TrailGraph.Edge {
    var ends: [Coordinate] { [points[0], points[points.count - 1]] }

    /// The points between two places along it, with those places. Backwards when the first is further along.
    func part(from start: Double, to end: Double) -> [Coordinate] {
        let (low, high) = (min(start, end), max(start, end))
        let between = zip(points, along).filter { $0.1 > low && $0.1 < high }.map(\.0)
        let line = [point(at: low)] + between + [point(at: high)]
        return start <= end ? line : line.reversed()
    }

    func point(at offset: Double) -> Coordinate {
        guard let next = along.firstIndex(where: { $0 >= offset }), next > 0 else {
            return offset <= 0 ? points[0] : points[points.count - 1]
        }
        let (a, b) = (points[next - 1], points[next])
        let length = along[next] - along[next - 1]
        let share = length > 0 ? (offset - along[next - 1]) / length : 0
        return Coordinate(
            latitude: a.latitude + share * (b.latitude - a.latitude),
            longitude: a.longitude + share * (b.longitude - a.longitude))
    }

    /// Whether all of this edge lies on `others`. The middle of each segment is checked too, as a short
    /// trail between two places on a line is not that line.
    fileprivate func runs(along others: [Self]) -> Bool {
        let middles = zip(points, points.dropFirst()).map {
            Coordinate(latitude: ($0.latitude + $1.latitude) / 2, longitude: ($0.longitude + $1.longitude) / 2)
        }
        return (points + middles).allSatisfy { place in
            others.contains { $0.isOn(place) }
        }
    }

    /// This edge with the parts closed that run beside a closed trail of another owner, close enough to be the same one.
    /// The owner of that is then one of theirs, too.
    fileprivate func closed(beside shut: [Self]) -> [Self] {
        let bounds = Bounds(points)
        let others = shut.filter { other in
            !other.owners.isEmpty && Set(other.owners).isDisjoint(with: owners)
                && bounds.meets(Bounds(other.points), margin: TrailGraph.snap)
        }
        guard !isClosed, !others.isEmpty else { return [self] }
        let steps = max(1, Int((length / 5).rounded(.up)))
        let step = length / Double(steps)
        /// The closed trail beside each step.
        let found = (0..<steps).map { i -> Int? in
            let ends = [Double(i) * step, Double(i + 1) * step].map(point)
            return others.indices.first { others[$0].isBeside(ends[0], ends[1]) }
        }
        var parts: [(from: Int, to: Int, owners: [Int])] = []
        for (i, other) in found.enumerated() {
            guard let other else { continue }
            // One step without can be where two of its lines meet.
            if let last = parts.last, i - last.to <= 1 {
                parts[parts.count - 1].to = i + 1
            } else {
                parts.append((i, i + 1, []))
            }
            parts[parts.count - 1].owners += others[other].owners
        }
        // A trail that only crosses it, or leaves it, is another one.
        parts = parts.filter { Double($0.to - $0.from) * step >= min(TrailGraph.beside, length - step) }
        // The closed trail can begin or end within the next step.
        for i in parts.indices {
            parts[i].from = max(i > 0 ? parts[i - 1].to : 0, parts[i].from - 1)
            parts[i].to = min(steps, parts[i].to + 1)
        }
        guard !parts.isEmpty else { return [self] }
        var pieces: [Self] = []
        func add(from: Int, to: Int, closedFor: [Int]) {
            guard to > from else { return }
            var piece = Self(part(from: Double(from) * step, to: Double(to) * step))
            piece.isClosed = !closedFor.isEmpty
            piece.owners = owners + Set(closedFor).subtracting(owners).sorted()
            pieces.append(piece)
        }
        var last = 0
        for part in parts {
            add(from: last, to: part.from, closedFor: [])
            add(from: part.from, to: part.to, closedFor: part.owners)
            last = part.to
        }
        add(from: last, to: steps, closedFor: [])
        return pieces
    }

    /// Whether a short step goes along this edge and no further from it than a junction is wide.
    private func isBeside(_ from: Coordinate, _ to: Coordinate) -> Bool {
        guard let a = nearest(to: from), a.distance <= TrailGraph.snap, let b = nearest(to: to),
            b.distance <= TrailGraph.snap
        else { return false }
        // Across it, or past its end, the nearest place on it hardly moves.
        return abs(a.offset - b.offset) >= 0.8 * from.distance(to: to)
    }

    /// Its straight parts.
    fileprivate var segments: [Self] { zip(points, points.dropFirst()).map { Self([$0, $1]) } }

    /// Whether two straight lines cross, or come this close to each other, m.
    fileprivate func isNear(_ other: Self, within limit: Double) -> Bool {
        func side(_ a: Coordinate, _ b: Coordinate, _ p: Coordinate) -> Double {
            (b.longitude - a.longitude) * (p.latitude - a.latitude)
                - (b.latitude - a.latitude) * (p.longitude - a.longitude)
        }
        let (a, b, c, d) = (points[0], points[1], other.points[0], other.points[1])
        if side(a, b, c) * side(a, b, d) < 0, side(c, d, a) * side(c, d, b) < 0 { return true }
        // Lines that do not cross are nearest to each other at one of their ends.
        return zip([self, self, other, other], [c, d, a, b]).contains { line, end in
            (line.nearest(to: end)?.distance ?? .infinity) <= limit
        }
    }

    fileprivate func isOn(_ place: Coordinate) -> Bool {
        (nearest(to: place)?.distance ?? .infinity) <= TrailGraph.sameLine
    }

    /// The nearest point on this edge. The segments are measured on a flat map centered on `place`,
    /// which is exact enough wherever the answer is close by. `part` looks only between two places along it.
    func nearest(
        to place: Coordinate, in part: ClosedRange<Double>? = nil
    ) -> (point: Coordinate, distance: Double, offset: Double)? {
        let metres = Geo.earthRadius * .pi / 180
        let east = metres * cos(place.latitude * .pi / 180)
        var best: (squared: Double, segment: Int, share: Double)?
        var ax = (points[0].longitude - place.longitude) * east
        var ay = (points[0].latitude - place.latitude) * metres
        for i in 1..<points.count {
            let bx = (points[i].longitude - place.longitude) * east
            let by = (points[i].latitude - place.latitude) * metres
            let dx = bx - ax
            let dy = by - ay
            let squared = dx * dx + dy * dy
            var share = squared > 0 ? min(1, max(0, -(ax * dx + ay * dy) / squared)) : 0
            defer { (ax, ay) = (bx, by) }
            if let part {
                guard along[i] >= part.lowerBound, along[i - 1] <= part.upperBound else { continue }
                let length = max(along[i] - along[i - 1], .leastNonzeroMagnitude)
                share = min(share, (part.upperBound - along[i - 1]) / length)
                share = max(share, (part.lowerBound - along[i - 1]) / length)
            }
            let x = ax + share * dx
            let y = ay + share * dy
            if x * x + y * y < best?.squared ?? .infinity { best = (x * x + y * y, i - 1, share) }
        }
        guard let best else { return nil }
        let a = points[best.segment]
        let b = points[best.segment + 1]
        let point = Coordinate(
            latitude: a.latitude + best.share * (b.latitude - a.latitude),
            longitude: a.longitude + best.share * (b.longitude - a.longitude))
        let offset = along[best.segment] + best.share * (along[best.segment + 1] - along[best.segment])
        return (point, best.squared.squareRoot(), offset)
    }
}

struct Bounds {
    var south = Double.infinity
    var north = -Double.infinity
    var west = Double.infinity
    var east = -Double.infinity

    init(_ points: [Coordinate]) {
        for p in points {
            south = min(south, p.latitude)
            north = max(north, p.latitude)
            west = min(west, p.longitude)
            east = max(east, p.longitude)
        }
    }

    func contains(_ p: Coordinate, margin: Double) -> Bool {
        let lat = margin / (Geo.earthRadius * .pi / 180)
        let lon = lat / cos(p.latitude * .pi / 180)
        return p.latitude >= south - lat && p.latitude <= north + lat && p.longitude >= west - lon
            && p.longitude <= east + lon
    }

    /// Whether the two overlap, or come this close to each other, m.
    func meets(_ other: Bounds, margin: Double) -> Bool {
        let lat = margin / (Geo.earthRadius * .pi / 180)
        let lon = lat / cos(south * .pi / 180)
        return other.south <= north + lat && other.north >= south - lat && other.west <= east + lon
            && other.east >= west - lon
    }
}

extension Coordinate {
    public func distance(to other: Coordinate) -> Double {
        Geo.distance(lat1: latitude, lon1: longitude, lat2: other.latitude, lon2: other.longitude)
    }

    /// Degrees true, 0–360.
    public func bearing(to other: Coordinate) -> Double {
        Geo.bearing(lat1: latitude, lon1: longitude, lat2: other.latitude, lon2: other.longitude)
    }

    func isNear(_ other: Coordinate, within limit: Double) -> Bool {
        // The latitude check is cheap and rules out nearly every pair.
        abs(latitude - other.latitude) * 111_000 <= limit * 1.01 && distance(to: other) <= limit
    }
}
