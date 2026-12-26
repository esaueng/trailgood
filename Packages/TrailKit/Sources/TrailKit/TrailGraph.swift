import Foundation
import WaterKit

/// A hike's lines joined into a network, to find the nearest trail and to measure along it.
///
/// Junctions follow TrailGood Data (`geometry.py`): line ends within `snap` of each other, or of
/// another line's side, meet there. The gaps closed that way add no length.
public struct TrailGraph: Sendable {
    static let snap = 10.0

    /// A place on the trail.
    public struct Position: Sendable, Hashable {
        /// The nearest point on the trail, and how far away it is, m.
        public var coordinate: Coordinate
        public var distance: Double
        var edge: Int
        /// Distance along the edge from its first point, m.
        var offset: Double
    }

    /// Shortest distances along the trail from one place to every junction.
    public struct Origin: Sendable {
        let position: Position
        let toNode: [Double]
    }

    struct Edge: Sendable {
        var from = 0
        var to = 0
        var points: [Coordinate]
        /// Distance along the edge at each point, m.
        var along: [Double]

        var length: Double { along[along.count - 1] }

        init(_ points: [Coordinate]) {
            self.points = points
            along = [0]
            for (a, b) in zip(points, points.dropFirst()) { along.append(along[along.count - 1] + a.distance(to: b)) }
        }
    }

    let edges: [Edge]
    let nodeCount: Int
    private let links: [[(node: Int, length: Double)]]

    /// Total trail, m.
    public var length: Double { edges.reduce(0) { $0 + $1.length } }

    public init(lines: [[Coordinate]]) {
        var edges = Self.splitAtJunctions(lines.filter { $0.count >= 2 }.map(Edge.init))
        let ends = edges.flatMap { [$0.points[0], $0.points[$0.points.count - 1]] }
        var parent = Array(ends.indices)
        func root(_ i: Int) -> Int {
            var i = i
            while parent[i] != i {
                parent[i] = parent[parent[i]]
                i = parent[i]
            }
            return i
        }
        for i in ends.indices {
            for j in ends.indices[(i + 1)...] where ends[i].isNear(ends[j], within: Self.snap) {
                parent[root(i)] = root(j)
            }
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
        var links = [[(node: Int, length: Double)]](repeating: [], count: ids.count)
        for edge in edges {
            links[edge.from].append((edge.to, edge.length))
            links[edge.to].append((edge.from, edge.length))
        }
        self.edges = edges
        self.links = links
        nodeCount = ids.count
    }

    /// The nearest point on the trail; nil only when there is no trail.
    public func nearest(to place: Coordinate) -> Position? {
        var best: Position?
        for (index, edge) in edges.enumerated() {
            guard let near = edge.nearest(to: place), near.distance < best?.distance ?? .infinity else { continue }
            best = Position(coordinate: near.point, distance: near.distance, edge: index, offset: near.offset)
        }
        return best
    }

    public func origin(at position: Position) -> Origin {
        let edge = edges[position.edge]
        var toNode = [Double](repeating: .infinity, count: nodeCount)
        toNode[edge.from] = position.offset
        toNode[edge.to] = min(toNode[edge.to], edge.length - position.offset)
        var open = Set([edge.from, edge.to])
        while let node = open.min(by: { toNode[$0] < toNode[$1] }) {
            open.remove(node)
            for link in links[node] where toNode[node] + link.length < toNode[link.node] {
                toNode[link.node] = toNode[node] + link.length
                open.insert(link.node)
            }
        }
        return Origin(position: position, toNode: toNode)
    }

    /// The shortest way along the trail, m; nil when the two places are on separate pieces.
    public func distance(from origin: Origin, to position: Position) -> Double? {
        let edge = edges[position.edge]
        var shortest = min(
            origin.toNode[edge.from] + position.offset, origin.toNode[edge.to] + edge.length - position.offset)
        if origin.position.edge == position.edge {
            shortest = min(shortest, abs(origin.position.offset - position.offset))
        }
        return shortest.isFinite ? shortest : nil
    }

    /// Splits lines where another line's end touches their side.
    private static func splitAtJunctions(_ edges: [Edge]) -> [Edge] {
        let bounds = edges.map { Bounds($0.points) }
        let ends = edges.map { [$0.points[0], $0.points[$0.points.count - 1]] }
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
            guard !cuts.isEmpty else { return [edge] }
            cuts.sort { $0.offset < $1.offset }
            var pieces: [Edge] = []
            var points = [edge.points[0]]
            var next = 1
            for cut in cuts where cut.offset > 0.5 && cut.offset < edge.length - 0.5 {
                while next < edge.points.count, edge.along[next] < cut.offset {
                    points.append(edge.points[next])
                    next += 1
                }
                guard points[points.count - 1].distance(to: cut.point) > 0.5 || points.count > 1 else { continue }
                pieces.append(Edge(points + [cut.point]))
                points = [cut.point]
            }
            pieces.append(Edge(points + edge.points[next...]))
            return pieces
        }
    }
}

extension TrailGraph.Edge {
    /// The nearest point on this edge. The segments are measured on a flat map centered on `place`,
    /// which is exact enough wherever the answer is close by.
    fileprivate func nearest(to place: Coordinate) -> (point: Coordinate, distance: Double, offset: Double)? {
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
            let share = squared > 0 ? min(1, max(0, -(ax * dx + ay * dy) / squared)) : 0
            let x = ax + share * dx
            let y = ay + share * dy
            if x * x + y * y < best?.squared ?? .infinity { best = (x * x + y * y, i - 1, share) }
            ax = bx
            ay = by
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

private struct Bounds {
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
}

extension Coordinate {
    public func distance(to other: Coordinate) -> Double {
        Geo.distance(lat1: latitude, lon1: longitude, lat2: other.latitude, lon2: other.longitude)
    }

    /// Degrees true, 0–360.
    public func bearing(to other: Coordinate) -> Double {
        Geo.bearing(lat1: latitude, lon1: longitude, lat2: other.latitude, lon2: other.longitude)
    }

    fileprivate func isNear(_ other: Coordinate, within limit: Double) -> Bool {
        // The latitude check is cheap and rules out nearly every pair.
        abs(latitude - other.latitude) * 111_000 <= limit * 1.01 && distance(to: other) <= limit
    }
}
