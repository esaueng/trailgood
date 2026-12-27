import Foundation

/// Ways over the trail network that remember which trails they use, to build a route from.
extension TrailGraph {
    /// A part of an edge, walked from one place along it to another, m from its first point.
    struct Span: Sendable, Hashable {
        var edge: Int
        var from: Double
        var to: Double

        var length: Double { abs(to - from) }
        var isForward: Bool { to >= from }
        var reversed: Span { Span(edge: edge, from: to, to: from) }
    }

    func position(on edge: Int, at offset: Double) -> Position {
        Position(coordinate: edges[edge].point(at: offset), distance: 0, edge: edge, offset: offset)
    }

    /// The junction or trail end a position is at.
    func node(at position: Position) -> Int? {
        let edge = edges[position.edge]
        if position.offset < 0.01 { return edge.from }
        return position.offset > edge.length - 0.01 ? edge.to : nil
    }

    func line(along spans: [Span]) -> [Coordinate] {
        var line: [Coordinate] = []
        for span in spans {
            for point in edges[span.edge].part(from: span.from, to: span.to) where point != line.last {
                line.append(point)
            }
        }
        return line
    }

    /// The cheapest way from one place to another. `cost` is for each metre of an edge, and nil where nobody may walk.
    func spans(from start: Position, to end: Position, cost: (Int) -> Double?) -> [Span]? {
        guard let firstCost = cost(start.edge), let lastCost = cost(end.edge) else { return nil }
        let (first, last) = (edges[start.edge], edges[end.edge])
        var toNode = [Double](repeating: .infinity, count: nodeCount)
        var came = [Stretch?](repeating: nil, count: nodeCount)
        toNode[first.from] = start.offset * firstCost
        came[first.from] = Stretch(edge: start.edge, isForward: false, isFirst: true)
        let ahead = (first.length - start.offset) * firstCost
        if ahead < toNode[first.to] {
            toNode[first.to] = ahead
            came[first.to] = Stretch(edge: start.edge, isForward: true, isFirst: true)
        }
        func arrival() -> (total: Double, isForward: Bool) {
            let there = toNode[last.from] + end.offset * lastCost
            let back = toNode[last.to] + (last.length - end.offset) * lastCost
            return there <= back ? (there, true) : (back, false)
        }
        var open = Set([first.from, first.to])
        while let node = open.min(by: { toNode[$0] < toNode[$1] }), toNode[node] < arrival().total {
            open.remove(node)
            for stretch in leaving[node] {
                guard let each = cost(stretch.edge) else { continue }
                let edge = edges[stretch.edge]
                let next = stretch.isForward ? edge.to : edge.from
                guard toNode[node] + edge.length * each < toNode[next] else { continue }
                toNode[next] = toNode[node] + edge.length * each
                came[next] = stretch
                open.insert(next)
            }
        }
        let (total, isForward) = arrival()
        if start.edge == end.edge, abs(start.offset - end.offset) * firstCost <= total {
            return Self.joined([Span(edge: start.edge, from: start.offset, to: end.offset)])
        }
        guard total.isFinite else { return nil }
        var spans = [Span(edge: end.edge, from: isForward ? 0 : last.length, to: end.offset)]
        var node = isForward ? last.from : last.to
        // Each stretch back leads nearer to the start, so this ends.
        while let stretch = came[node] {
            let edge = edges[stretch.edge]
            let far = stretch.isForward ? edge.length : 0
            if stretch.isFirst {
                spans.append(Span(edge: stretch.edge, from: start.offset, to: far))
                break
            }
            spans.append(Span(edge: stretch.edge, from: edge.length - far, to: far))
            node = stretch.isForward ? edge.from : edge.to
        }
        return Self.joined(spans.reversed())
    }

    /// Without parts of no length, and with those that go on in the same direction as one.
    static func joined(_ spans: [Span]) -> [Span] {
        var result: [Span] = []
        for span in spans where span.length > 0.01 {
            if let last = result.last, last.edge == span.edge, last.isForward == span.isForward,
                abs(last.to - span.from) < 0.01
            {
                result[result.count - 1].to = span.to
            } else {
                result.append(span)
            }
        }
        return result
    }
}
