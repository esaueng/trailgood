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
    /// Two lines this close to each other that go the same way are one trail, m. Two ways to measure can differ by 4 cm here,
    /// such as on a sphere and on the real shape of the earth. So this is a little more than `snap`: all within that is
    /// found, however it is measured, and nothing 10 cm further away.
    fileprivate static let sameTrail = snap + 0.05
    /// A line's end meets its own side only this far along from it, m. Closer is a bend.
    static let bend = 50.0
    /// A closed stretch is cut from the trail's own lines, so it is this close to them, m.
    static let sameLine = 1.0
    /// Trails are not cut into pieces shorter than this, m.
    fileprivate static let shortest = 0.5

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
            // No more of it than that takes, as it can be a whole day's walk.
            var (count, length) = (1, 0.0)
            while count < line.count, length < Self.reach {
                length += line[count - 1].distance(to: line[count])
                count += 1
            }
            let begin = Edge(Array(line.prefix(count)))
            let place = begin.part(from: 0, to: min(Self.reach, begin.length)).last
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
        private let parts: LineParts

        /// Everything of it is in there.
        let bounds: Bounds

        var length: Double { along[along.count - 1] }

        init(_ points: [Coordinate]) {
            self.points = points
            bounds = Bounds(points)
            parts = LineParts(points)
            along = [0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + a.distance(to: b)) }
        }
    }

    let edges: [Edge]
    let nodeCount: Int
    public let hasClosed: Bool
    private let closedEdges: [Int]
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
            edges: lines.filter { $0.count >= 2 }.map { Edge($0) },
            closed: closed.filter { $0.count >= 2 }.map { Edge($0) })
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
        let copies = Self.copies(of: closed, in: lines)
        let shut = closed + copies
        var edges = Self.splitAtJunctions(lines, also: shut.flatMap(\.ends))
        if !shut.isEmpty {
            for i in edges.indices { edges[i].isClosed = edges[i].runs(along: shut) }
        }
        if lines.contains(where: { !$0.owners.isEmpty }) { edges = Self.withoutCopies(edges) }
        for i in edges.indices where edges[i].isClosed && !copies.isEmpty {
            let middle = edges[i].point(at: edges[i].length / 2)
            for copy in copies where copy.isOn(middle) {
                edges[i].owners += copy.owners.filter { !edges[i].owners.contains($0) }
            }
        }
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
        let shutSegments = shut.flatMap(\.segments)
        let nearShut = AreaIndex(shutSegments.map { Bounds($0.points) })
        func isAcross(_ p: Coordinate, _ q: Coordinate) -> Bool {
            let gap = Edge([p, q])
            return p.distance(to: q) > 2 * Self.sameLine
                && nearShut.near(Bounds(gap.points)).contains {
                    shutSegments[$0].isNear(gap, within: Self.sameLine)
                }
        }
        var pairs: [(i: Int, j: Int, apart: Double)] = []
        let nearby = AreaIndex(ends.map { Bounds([$0]) })
        for i in ends.indices {
            for j in nearby.near(Bounds([ends[i]])) where j > i && ends[i].isNear(ends[j], within: Self.snap) {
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
        closedEdges = edges.indices.filter { edges[$0].isClosed }
        hasClosed = !closedEdges.isEmpty
    }

    /// Whether two ends on closed stretches can be one place. Where a stretch begins can be a little off the junction it
    /// begins at. But the two ends of a short one, such as a footbridge, are never the same.
    private static func isSamePlace(_ p: Coordinate, _ q: Coordinate, on shut: [Edge]) -> Bool {
        guard p.isNear(q, within: 2 * sameLine) else { return false }
        return p == q
            || !shut.contains { stretch in
                guard let a = stretch.nearest(to: p), a.distance <= sameLine, let b = stretch.nearest(to: q),
                    b.distance <= sameLine
                else { return false }
                var apart = abs(a.offset - b.offset)
                // Round a loop, its two ends are one place. The ends of a tight bend are only close to each other.
                if stretch.length > 4 * sameLine, stretch.ends[0].isNear(stretch.ends[1], within: 0.2) {
                    apart = min(apart, stretch.length - apart)
                }
                return apart >= min(2 * sameLine, stretch.length / 2)
            }
    }

    public func isClosed(at position: Position) -> Bool { edges[position.edge].isClosed }

    /// Whether someone there is on a closed stretch. At a junction with one GPS can't tell which trail it is, so the open one
    /// counts.
    func isShut(at place: Coordinate, within width: Double) -> Bool {
        guard hasClosed, let shut = nearest(to: place, closed: true), shut.distance <= width else { return false }
        let open = nearest(to: place, closed: false)?.distance ?? .infinity
        return shut.distance < open && open > Self.snap
    }

    /// Whether a closed stretch is so close to the straight line between two places that GPS can't tell them apart.
    func isNearClosed(_ place: Coordinate, _ end: Coordinate) -> Bool {
        guard hasClosed else { return false }
        let around = Bounds([place, end])
        let near = closedEdges.lazy.map { edges[$0] }.filter { $0.bounds.meets(around, margin: Self.snap) }
        guard !near.isEmpty else { return false }
        let line = Edge([place, end])
        return near.contains { edge in
            zip(edge.points, edge.points.dropFirst()).contains { a, b in
                Bounds([a, b]).meets(around, margin: Self.snap) && line.isNear(Edge([a, b]), within: Self.snap)
            }
        }
    }

    /// Where somebody can be on each open trail that is so close to them that GPS can't tell.
    func openPlaces(near place: Coordinate) -> [Position] {
        let here = Bounds([place])
        return edges.indices.compactMap { index in
            guard !edges[index].isClosed, edges[index].bounds.meets(here, margin: Self.snap),
                let near = edges[index].nearest(to: place, within: Self.snap)
            else { return nil }
            return Position(coordinate: near.point, distance: near.distance, edge: index, offset: near.offset)
        }
    }

    /// The shortest open way along the trail that is no longer than `limit`, m. Nil when there is none. It looks no further than
    /// that, so for a few steps it is much quicker than `way(from:backTo:)`.
    func openWay(from place: Position, to end: Position, within limit: Double) -> Way? {
        let (first, last) = (edges[place.edge], edges[end.edge])
        guard !first.isClosed, !last.isClosed else { return nil }
        var best = (length: limit, node: Int?.none, isFound: false)
        if place.edge == end.edge, abs(place.offset - end.offset) <= limit {
            best = (abs(place.offset - end.offset), nil, true)
        }
        var toNode: [Int: Double] = [:]
        var before: [Int: (node: Int?, stretch: Stretch)] = [:]
        var open: Set<Int> = []
        func reach(_ node: Int, _ length: Double, _ from: Int?, _ stretch: Stretch) {
            guard length <= best.length, length < toNode[node] ?? .infinity else { return }
            (toNode[node], before[node]) = (length, (from, stretch))
            open.insert(node)
        }
        reach(first.from, place.offset, nil, Stretch(edge: place.edge, isForward: false))
        reach(first.to, first.length - place.offset, nil, Stretch(edge: place.edge, isForward: true))
        while let node = open.min(by: { (toNode[$0] ?? 0, $0) < (toNode[$1] ?? 0, $1) }), let here = toNode[node] {
            open.remove(node)
            guard here <= best.length else { break }
            for (isEnd, rest) in [(node == last.from, end.offset), (node == last.to, last.length - end.offset)]
            where isEnd && here + rest <= best.length && (here + rest < best.length || !best.isFound) {
                best = (here + rest, node, true)
            }
            for link in links[node] { reach(link.node, here + link.length, node, link.stretch) }
        }
        guard best.isFound else { return nil }
        guard var node = best.node, let toEnd = toNode[node] else {
            return Way(length: best.length, line: first.part(from: place.offset, to: end.offset))
        }
        // From the end back to where it begins.
        let isForward = node == last.from && abs(toEnd + end.offset - best.length) < 1e-6
        var parts = [last.part(from: isForward ? 0 : last.length, to: end.offset)]
        while let (from, stretch) = before[node] {
            let edge = edges[stretch.edge]
            let begin = from == nil ? place.offset : stretch.isForward ? 0 : edge.length
            parts.append(edge.part(from: begin, to: stretch.isForward ? edge.length : 0))
            guard let from else { break }
            node = from
        }
        return Way(length: best.length, line: parts.reversed().flatMap(\.self))
    }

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

    /// The same for a line with bends. Not used by `HikeTracker`, whose results have to stay as they are.
    func hasClosed(along line: [Coordinate]) -> Bool {
        guard hasClosed, line.count >= 2 else { return false }
        let path = Edge(line)
        let ways = [Self.snap, 2, 0.2].filter { path.length > $0 }.map { short in
            (parts: path.part(from: 0, to: path.length - short), near: short / 2)
        }
        let around = Bounds(line)
        return closedEdges.contains { index in
            let edge = edges[index]
            guard edge.bounds.meets(around, margin: Self.snap) else { return false }
            return zip(edge.points, edge.points.dropFirst()).contains { a, b in
                ways.contains { way in
                    zip(way.parts, way.parts.dropFirst()).contains {
                        Edge([$0, $1]).isNear(Edge([a, b]), within: way.near)
                    }
                }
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
        let nearby = AreaIndex(ends.joined().map { Bounds([$0]) })
        return edges.indices.flatMap { i -> [Edge] in
            let edge = edges[i]
            var cuts: [(offset: Double, point: Coordinate)] = []
            for index in nearby.near(bounds[i]) where index / 2 != i {
                let end = ends[index / 2][index % 2]
                guard bounds[i].contains(end, margin: snap), let near = edge.nearest(to: end, within: snap),
                    !ends[i].contains(where: { $0.isNear(end, within: snap) })
                else { continue }
                cuts.append((near.offset, near.point))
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

    /// Two hikes can draw the same trail a little apart. What closes it for one of them closes it for both: these are the
    /// parts of the others' lines that are the same trail as a closed stretch, each with the owner of that stretch.
    private static func copies(of closed: [Edge], in lines: [Edge]) -> [Edge] {
        let bounds = lines.map { Bounds($0.points) }
        return closed.flatMap { stretch -> [Edge] in
            let around = Bounds(stretch.points)
            let others = lines.indices.filter {
                lines[$0].owners != stretch.owners && bounds[$0].meets(around, margin: sameTrail)
            }
            guard !others.isEmpty else { return [] }
            func distance(_ line: Edge) -> Double {
                stretch.points.reduce(0) { $0 + (line.nearest(to: $1)?.distance ?? 0) }
            }
            let trail = lines.filter { $0.owners == stretch.owners && stretch.runs(along: [$0]) }
                .min { distance($0) < distance($1) }
            return others.flatMap { other in
                lines[other].parts(sameAs: stretch, of: trail).compactMap { part in
                    var copy = Edge(lines[other].part(from: part.lowerBound, to: part.upperBound))
                    copy.owners = stretch.owners
                    // Drawn alike, the closed stretch itself closes it.
                    let isAlike =
                        copy.runs(along: [stretch]) && stretch.runs(along: [copy])
                        && copy.length >= 0.9 * stretch.length
                    return isAlike ? nil : copy
                }
            }
        }
    }

    /// Leaves out what another owner has drawn already. A copy that is closed closes the trail.
    private static func withoutCopies(_ edges: [Edge]) -> [Edge] {
        let bounds = edges.map { Bounds($0.points) }
        let nearby = AreaIndex(bounds)
        var kept = edges
        var isCopy = [Bool](repeating: false, count: edges.count)
        for i in edges.indices {
            let others = nearby.near(bounds[i]).filter {
                $0 < i && !isCopy[$0] && edges[$0].owners != edges[i].owners && bounds[$0].meets(bounds[i], margin: sameLine)
                    && (edges[$0].isClosed || !edges[i].isClosed)
            }
            guard !others.isEmpty, edges[i].runs(along: others.map { edges[$0] }) else { continue }
            isCopy[i] = true
            for other in others {
                let isPart = edges[other].runs(along: [edges[i]])
                guard isPart || edges[i].runs(along: [edges[other]]) else { continue }
                // A few feet of a long trail don't make it a part of the other hike, nor close it.
                guard isPart || edges[i].length >= edges[other].length / 2 else { continue }
                if edges[i].isClosed { kept[other].isClosed = true }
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
        // The first point that far along. They are in order, so half of what is left is ruled out each time.
        var (next, end) = (0, along.count)
        while next < end {
            let middle = (next + end) / 2
            if along[middle] >= offset { end = middle } else { next = middle + 1 }
        }
        guard next > 0, next < along.count else { return offset <= 0 ? points[0] : points[points.count - 1] }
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

    /// The parts of this line that are the same trail as `stretch`: no further from it than a junction is wide, and going
    /// the same way. One that crosses it, or turns off it, is another trail. Where that can't be seen, as in a tight bend,
    /// the two are the same when they are so both before and after it, along the `trail` it was cut from.
    fileprivate func parts(sameAs stretch: Self, of trail: Self?) -> [ClosedRange<Double>] {
        typealias Place = (at: Double, offset: Double, distance: Double)
        // Places on `line`, and where they are on this one.
        func places(on line: Self, _ part: ClosedRange<Double>) -> [Place] {
            // Beside this line's ends too, so that not even a step of it is missed there.
            let ends = ends.compactMap { line.nearest(to: $0)?.offset }.filter { part.contains($0) }
            return (Self.steps(from: part.lowerBound, to: part.upperBound) + ends).sorted().compactMap { at in
                let point = line.point(at: at)
                guard let near = nearest(to: point), near.distance <= TrailGraph.sameTrail,
                    !isPastEnd(point, near.offset)
                else { return nil }
                return (at, near.offset, near.distance)
            }
        }
        func same(_ places: [Place], on line: Self, _ part: ClosedRange<Double>) -> [Place] {
            places.filter { goesAlong(line, in: part, around: $0.at, at: $0.offset) == true }
        }
        let all = 0...stretch.length
        var inside = places(on: stretch, all)
        guard !inside.isEmpty || stretch.length < Self.gap else { return [] }
        var before: [Place] = []
        var after: [Place] = []
        let moved = zip(inside, inside.dropFirst()).reduce(0) { $0 + abs($1.1.offset - $1.0.offset) }
        let span = (inside.last?.at ?? 0) - (inside.first?.at ?? 0)
        // Drawn alike, there is nothing to compare.
        if inside.count < 2 || inside.contains(where: { $0.distance > TrailGraph.sameLine })
            || abs(moved - span) > span / 10
        {
            var (isOther, isOtherAfter) = (false, false)
            var isSameTrail: (Place) -> Bool = { _ in false }
            if let trail, let start = trail.nearest(to: stretch.points[0])?.offset,
                let end = trail.nearest(to: stretch.ends[1])?.offset, abs(abs(end - start) - stretch.length) < 1
            {
                let turn: Double = start <= end ? 1 : -1
                isSameTrail = {
                    goesAlong(trail, in: 0...trail.length, around: start + turn * $0.at, at: $0.offset) == true
                }
                func outside(_ from: Double, _ way: Double) -> (same: [Place], isOther: Bool) {
                    let to = min(max(from + way * Self.gap, 0), trail.length)
                    let part = min(from, to)...max(from, to)
                    let places = places(on: trail, part)
                    let near = places.first { abs($0.at - from) < 0.01 }
                    return (
                        same(places, on: trail, part).map { ((($0.at - start) * turn), $0.offset, $0.distance) },
                        near.map { goesAlong(trail, in: part, around: $0.at, at: $0.offset) == false } ?? false
                    )
                }
                (before, isOther) = outside(start, -turn)
                (after, isOtherAfter) = outside(end, turn)
            }
            // Only a few steps of it can lie beside this line's end. Then it counts how the two go on from there.
            inside = inside.filter {
                goesAlong(stretch, in: all, around: $0.at, at: $0.offset) ?? isSameTrail($0)
            }
            // A short stretch alone says little.
            if stretch.length < TrailGraph.snap, isOther && isOtherAfter { inside = [] }
        }
        let places = (before + inside + after).sorted { $0.at < $1.at }
        var parts: [ClosedRange<Double>] = inside.map { $0.offset...$0.offset }
        for (a, b) in zip(places, places.dropFirst())
        where b.at > 0 && a.at < stretch.length && b.at > a.at && b.at - a.at <= Self.gap
            && abs(b.offset - a.offset) <= Self.gap
        {
            let ends = [max(a.at, 0), min(b.at, stretch.length)].map {
                a.offset + ($0 - a.at) / (b.at - a.at) * (b.offset - a.offset)
            }
            parts.append(min(ends[0], ends[1])...max(ends[0], ends[1]))
        }
        // On the inside of a bend, a stretch can lie beside a single place, and a way round can come back to one.
        return joined(parts).map(widened).flatMap { part in
            joined(near(stretch, in: part)).map {
                $0.lowerBound > part.lowerBound && $0.upperBound < part.upperBound ? widened($0) : $0
            }
        }
    }

    /// Parts of this line in their order, those that touch as one.
    private func joined(_ parts: [ClosedRange<Double>]) -> [ClosedRange<Double>] {
        var joined: [ClosedRange<Double>] = []
        for part in parts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = joined.last, part.lowerBound <= last.upperBound + TrailGraph.shortest {
                joined[joined.count - 1] = last.lowerBound...max(last.upperBound, part.upperBound)
            } else {
                joined.append(part)
            }
        }
        return joined
    }

    /// Long enough to be cut from this line.
    private func widened(_ part: ClosedRange<Double>) -> ClosedRange<Double> {
        part.upperBound - part.lowerBound >= 2 * TrailGraph.shortest
            ? part
            : max(0, part.lowerBound - TrailGraph.shortest)...min(length, part.upperBound + TrailGraph.shortest)
    }

    /// `part` without what is further away from `other` than a junction is wide, such as a way round something. Worked
    /// out for each two straight pieces, as between places a few steps apart it can come near and go away again.
    private func near(_ other: Self, in part: ClosedRange<Double>) -> [ClosedRange<Double>] {
        let metres = Geo.earthRadius * .pi / 180
        let reach = TrailGraph.sameTrail
        return points.indices.dropFirst().flatMap { i -> [ClosedRange<Double>] in
            let piece = along[i] - along[i - 1]
            guard piece > 0, along[i] >= part.lowerBound, along[i - 1] <= part.upperBound else { return [] }
            let start = points[i - 1]
            // Where a degree is least wide. So however long the piece is, nothing on it seems further away than it is, and
            // it is the same drawn the other way.
            let east = metres * min(cos(start.latitude * .pi / 180), cos(points[i].latitude * .pi / 180))
            func flat(_ place: Coordinate) -> (x: Double, y: Double) {
                ((place.longitude - start.longitude) * east, (place.latitude - start.latitude) * metres)
            }
            let end = flat(points[i])
            let others = other.points.map(flat)
            return zip(others, others.dropFirst()).compactMap { a, b in
                // All places near a straight piece are in one go: near one of its ends, or beside it.
                let shares =
                    [Self.shares(to: end, near: a, reach), Self.shares(to: end, near: b, reach)]
                    + [Self.shares(to: end, beside: a, b, reach)]
                let found = shares.compactMap(\.self)
                guard let low = found.map(\.lowerBound).min(), let high = found.map(\.upperBound).max() else {
                    return nil
                }
                let from = max(along[i - 1] + low * piece, part.lowerBound)
                let to = min(along[i - 1] + high * piece, part.upperBound)
                return from <= to ? from...to : nil
            }
        }
    }

    private typealias Flat = (x: Double, y: Double)

    /// Which part of the straight line from (0, 0) to `end` is within `reach` of a place, as shares of its length.
    private static func shares(to end: Flat, near place: Flat, _ reach: Double) -> ClosedRange<Double>? {
        let square = end.x * end.x + end.y * end.y
        guard square > 0 else { return nil }
        let middle = (end.x * place.x + end.y * place.y) / square
        let away = (end.x * place.y - end.y * place.x) / square.squareRoot()
        guard abs(away) <= reach else { return nil }
        let half = ((reach * reach - away * away) / square).squareRoot()
        let (low, high) = (max(0, middle - half), min(1, middle + half))
        return low <= high ? low...high : nil
    }

    /// The same for the sides of the straight line from `a` to `b`, without the places beyond its ends.
    private static func shares(to end: Flat, beside a: Flat, _ b: Flat, _ reach: Double) -> ClosedRange<Double>? {
        let (dx, dy) = (b.x - a.x, b.y - a.y)
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0 else { return nil }
        var (low, high) = (0.0, 1.0)
        // Along the line it is 0 to `length`, and to its side no more than `reach`.
        for (from, change, least, most) in [
            (-(a.x * dx + a.y * dy) / length, (end.x * dx + end.y * dy) / length, 0, length),
            ((a.x * dy - a.y * dx) / length, (end.y * dx - end.x * dy) / length, -reach, reach),
        ] {
            if abs(change) < 1e-9 {
                guard (least...most).contains(from) else { return nil }
                continue
            }
            let (one, other) = ((least - from) / change, (most - from) / change)
            (low, high) = (max(low, min(one, other)), min(high, max(one, other)))
        }
        return low <= high ? low...high : nil
    }

    /// Two trails that are the same before and after a part this long are the same in it, m.
    private static let gap = 40.0

    /// Whether this line goes the same way as `other` for up to a junction's width before and after `place` on it, no
    /// further than `part` of it. `offset` is where that is on this line. Two trails that part or cross come nearer or go
    /// away by more than three feet in ten. Nil when there is too little of them to tell, in one direction or the other.
    private func goesAlong(
        _ other: Self, in part: ClosedRange<Double>, around place: Double, at offset: Double
    ) -> Bool? {
        var isKnown = true
        for turn in [1.0, -1] {
            let (behind, ahead) = turn > 0 ? (offset, length - offset) : (length - offset, offset)
            let before = max(0, min(TrailGraph.snap, place - part.lowerBound, behind))
            let after = max(0, min(TrailGraph.snap, part.upperBound - place, ahead))
            let reach = before + after
            let least = min(TrailGraph.snap, part.upperBound - part.lowerBound, length) / 2
            guard reach > 0, reach >= least else {
                isKnown = false
                continue
            }
            let limit = max(0.5, 0.3 * reach)
            let (start, end) = (other.point(at: place - before), other.point(at: place + after))
            // Drawn beside each other: just as far apart at both ends.
            let around = max(0, offset - 2 * TrailGraph.snap)...min(length, offset + 2 * TrailGraph.snap)
            if let a = side(of: start, in: around), let b = side(of: end, in: around),
                turn * (b.offset - a.offset) >= reach / 2, abs(b.distance - a.distance) <= limit
            {
                return true
            }
        }
        return isKnown ? false : nil
    }

    /// How far a place is from this line, m: less than 0 on its right.
    private func side(of place: Coordinate, in part: ClosedRange<Double>) -> (distance: Double, offset: Double)? {
        guard let near = nearest(to: place, in: part) else { return nil }
        let (a, b) = (point(at: near.offset - 1), point(at: near.offset + 1))
        let turn =
            (b.longitude - a.longitude) * (place.latitude - near.point.latitude)
            - (b.latitude - a.latitude) * (place.longitude - near.point.longitude)
        return (turn < 0 ? -near.distance : near.distance, near.offset)
    }

    /// Whether a place lies beyond the end that is nearest to it, not beside this line.
    private func isPastEnd(_ place: Coordinate, _ offset: Double) -> Bool {
        guard offset <= 0 || offset >= length else { return false }
        let end = point(at: offset)
        let inside = point(at: offset <= 0 ? min(1, length) : max(0, length - 1))
        let away = end.distance(to: place) * cos((inside.bearing(to: end) - end.bearing(to: place)) * .pi / 180)
        return away > TrailGraph.sameLine
    }

    /// Places a few steps apart, with both ends.
    private static func steps(from: Double, to: Double) -> [Double] {
        let count = max(1, Int(((to - from) / 2.5).rounded(.up)))
        return (0..<count).map { from + (to - from) * Double($0) / Double(count) } + [to]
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

    fileprivate func isOn(_ place: Coordinate) -> Bool { nearest(to: place, within: TrailGraph.sameLine) != nil }

    /// The nearest point on this edge. The segments are measured on a flat map centered on `place`,
    /// which is exact enough wherever the answer is close by. `part` looks only between two places along it. Nil when
    /// the nearest is further away than `limit`, m.
    func nearest(
        to place: Coordinate, in part: ClosedRange<Double>? = nil, within limit: Double = .infinity
    ) -> (point: Coordinate, distance: Double, offset: Double)? {
        let metres = Geo.earthRadius * .pi / 180
        let east = metres * cos(place.latitude * .pi / 180)
        var best: Nearest?
        if parts.isEmpty {
            look(at: 1..<points.count, for: place, in: part, east, metres, &best)
        } else {
            func least(_ index: Int) -> Double { parts.least(index, to: place, east: east, metres: metres) }
            // The part that seems nearest says how far away the others can be and still matter. They are then gone through
            // in order, so that of two places just as near it is always the first.
            var closest = (index: 0, least: Double.infinity)
            for index in parts.indices {
                let least = least(index)
                if least < closest.least { closest = (index, least) }
            }
            var first: Nearest?
            if closest.least <= limit * limit + 1 {
                look(at: parts.segments(closest.index, of: points.count), for: place, in: part, east, metres, &first)
            }
            // A little more, for what rounding can do.
            let enough = min(first?.squared ?? .infinity, limit * limit) * (1 + 1e-9) + 1e-6
            for index in parts.indices where least(index) <= enough {
                look(at: parts.segments(index, of: points.count), for: place, in: part, east, metres, &best)
            }
        }
        guard let best, best.squared.squareRoot() <= limit else { return nil }
        let a = points[best.segment]
        let b = points[best.segment + 1]
        let point = Coordinate(
            latitude: a.latitude + best.share * (b.latitude - a.latitude),
            longitude: a.longitude + best.share * (b.longitude - a.longitude))
        let offset = along[best.segment] + best.share * (along[best.segment + 1] - along[best.segment])
        return (point, best.squared.squareRoot(), offset)
    }

    private typealias Nearest = (squared: Double, segment: Int, share: Double)

    private func look(
        at segments: Range<Int>, for place: Coordinate, in part: ClosedRange<Double>?, _ east: Double,
        _ metres: Double, _ best: inout Nearest?
    ) {
        var ax = (points[segments.lowerBound - 1].longitude - place.longitude) * east
        var ay = (points[segments.lowerBound - 1].latitude - place.latitude) * metres
        for i in segments {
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
    }
}

struct Bounds: Sendable {
    var south = Double.infinity
    var north = -Double.infinity
    var west = Double.infinity
    var east = -Double.infinity

    init(_ points: some Sequence<Coordinate>) {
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
        // Where a degree is least wide, so that long lines side by side are never left out.
        let lon = lat / min(cos(north * .pi / 180), cos(other.north * .pi / 180))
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
