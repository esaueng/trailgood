import Foundation

/// Puts a route together, one place after the other. Each new place is joined to the last by the shortest open way
/// along the trails.
public struct RouteBuilder: Sendable {
    /// Why a place can't be added.
    public enum Refusal: Sendable, Hashable {
        case notATrail
        case closed([String])
        case unplaced(hike: String)
        /// The route is already there.
        case here
        /// No way joins the two places. `isClosed` when one would, over a closed part.
        case noWay(isClosed: Bool)
    }

    private struct Step: Sendable {
        var stop: TrailGraph.Position
        /// The way here. Empty at the start.
        var spans: [TrailGraph.Span] = []
    }

    public let network: TrailNetwork
    private var steps: [Step] = []
    /// The way over trails not walked yet, back to the start.
    private var loop: [TrailGraph.Span]?
    private var graph: TrailGraph { network.graph }
    private var spans: [TrailGraph.Span] { steps.flatMap(\.spans) }

    /// m.
    private static let shortest = 2 * TrailNetwork.jitter
    /// More of the round than this, as a part, is on trails not walked before.
    private static let leastNew = 0.15

    public init(network: TrailNetwork) { self.network = network }

    /// To change a route: all of it when it can be walked, and otherwise as far as it can be from its start. Undoing
    /// then goes back from one junction to the one before.
    public init(network: TrailNetwork, changing plan: RoutePlan) {
        self.network = network
        let spans = plan.first
        guard let start = spans.first else { return }
        steps = [Step(stop: graph.position(on: start.edge, at: start.from))]
        var part: [TrailGraph.Span] = []
        for (i, span) in spans.enumerated() {
            part.append(span)
            let end = graph.position(on: span.edge, at: span.to)
            let isJunction = graph.node(at: end).map { graph.leaving[$0].count != 2 } ?? true
            if isJunction || i == spans.count - 1 {
                steps.append(Step(stop: end, spans: part))
                part = []
            }
        }
        lookForLoop()
    }

    // MARK: What there is so far

    public var isEmpty: Bool { steps.isEmpty }
    public var start: Coordinate? { steps.first?.stop.coordinate }
    /// The start and every place the route was then led to, which `undo` takes back one after the other.
    public var stops: [Coordinate] { steps.map(\.stop.coordinate) }
    /// Where the route has got to.
    public var end: Coordinate? { steps.last?.stop.coordinate }
    public var line: [Coordinate] { graph.line(along: TrailGraph.joined(spans)) }
    /// Of the line, m, so with the few feet over a junction.
    public var length: Double { Route.length(of: line) }
    /// There is something to save: of a few steps there and back no trail would be found when it is opened again.
    public var isRoute: Bool { Self.length(spans) > Self.shortest }
    public var hikes: [Hike] { network.hikes(along: spans) }
    /// The parts of the line on land that may be private.
    public var onPrivateLand: [[Coordinate]] { network.onPrivateLand(TrailGraph.joined(spans)).map(graph.line) }

    private static func length(_ spans: [TrailGraph.Span]) -> Double { spans.reduce(0) { $0 + $1.length } }

    private var isAtStart: Bool {
        guard let first = steps.first?.stop, let last = steps.last?.stop else { return true }
        if let a = graph.node(at: first), a == graph.node(at: last) { return true }
        return first.coordinate.distance(to: last.coordinate) <= 1
    }

    /// How long the route would be, m, with the same way back. Nil when it already ends where it began, or would still be none.
    public var lengthThereAndBack: Double? {
        2 * Self.length(spans) > Self.shortest && !isAtStart ? 2 * length : nil
    }
    /// How long it would be, m, back to the start over other trails. Nil when there is no such way.
    public var lengthOfLoop: Double? { loop.map { length + Self.length($0) } }

    // MARK: Changing it

    /// Adds the trail nearest to `place`, no further away than `reach`, m.
    public mutating func add(_ place: Coordinate, within reach: Double) -> Refusal? {
        guard let near = graph.nearest(to: place), near.distance <= reach else { return .notATrail }
        var stop = near
        if graph.isClosed(at: near) {
            // At a junction with a closed trail the finger can't tell which it means.
            guard let open = graph.nearest(to: place, closed: false), open.distance <= near.distance + reach / 4 else {
                return refusal(network.block(of: near.edge))
            }
            stop = open
        }
        return go(to: snapped(stop, to: place, within: reach / 2))
    }

    private func refusal(_ block: TrailNetwork.Block?) -> Refusal {
        switch block {
        case .unplaced(let hike): .unplaced(hike: hike)
        case .closed(let reasons): .closed(reasons)
        case nil: .closed([])
        }
    }

    /// The start or a junction close by is most likely what is meant.
    private func snapped(
        _ stop: TrailGraph.Position, to place: Coordinate, within reach: Double
    ) -> TrailGraph.Position {
        if let start = steps.first?.stop, steps.count > 1, start.coordinate.distance(to: place) <= reach {
            return start
        }
        let edge = graph.edges[stop.edge]
        let ends = [(edge.from, 0), (edge.to, edge.length)].filter { node, offset in
            graph.leaving[node].count != 2 && abs(stop.offset - offset) <= reach
        }
        guard let end = ends.min(by: { abs(stop.offset - $0.1) < abs(stop.offset - $1.1) }) else { return stop }
        return graph.position(on: stop.edge, at: end.1)
    }

    private mutating func go(to stop: TrailGraph.Position) -> Refusal? {
        guard let last = steps.last?.stop else {
            steps = [Step(stop: stop)]
            return nil
        }
        guard let way = graph.spans(from: last, to: stop, cost: { graph.edges[$0].isClosed ? nil : 1 }) else {
            return .noWay(isClosed: graph.spans(from: last, to: stop, cost: { _ in 1 }) != nil)
        }
        guard Self.length(way) > 1 else { return .here }
        add(way, to: stop)
        return nil
    }

    private mutating func add(_ way: [TrailGraph.Span], to stop: TrailGraph.Position) {
        steps.append(Step(stop: stop, spans: way))
        lookForLoop()
    }

    public mutating func undo() {
        if !steps.isEmpty { steps.removeLast() }
        lookForLoop()
    }

    public mutating func startOver() { (steps, loop) = ([], nil) }

    /// Back the same way to the start.
    public mutating func goBack() {
        guard lengthThereAndBack != nil, let start = steps.first?.stop else { return }
        add(spans.reversed().map(\.reversed), to: start)
    }

    /// Back to the start over other trails.
    public mutating func closeLoop() {
        guard let loop, let start = steps.first?.stop else { return }
        add(loop, to: start)
    }

    /// Trails already on the route count four times as long, so that they are used only where there is no other way.
    private mutating func lookForLoop() {
        loop = nil
        guard !isAtStart, let first = steps.first?.stop, let last = steps.last?.stop else { return }
        var used: [Int: Double] = [:]
        for span in spans { used[span.edge, default: 0] += span.length }
        let isUsed = Set(used.filter { $0.value > min(20, graph.edges[$0.key].length / 2) }.keys)
        guard
            let way = graph.spans(
                from: last, to: first, cost: { graph.edges[$0].isClosed ? nil : isUsed.contains($0) ? 4 : 1 })
        else { return }
        let new = Self.length(way.filter { !isUsed.contains($0.edge) })
        if new > 20, new >= Self.leastNew * Self.length(way) { loop = way }
    }

    // MARK: Without the map

    /// Somewhere to begin: a parking, an end of a trail or a junction. On a loop with none of them, a place on it.
    public struct Start: Sendable, Hashable, Identifiable {
        public enum Kind: Sendable, Hashable { case parking(String?), endOfTrail, junction, trail }

        public var kind: Kind
        /// On the trail.
        public var coordinate: Coordinate
        /// How far the parking is from there, m.
        public var distance: Double
        var position: TrailGraph.Position
        public var id: Self { self }
    }

    /// The places to begin on the trails of `hike`: its parking, and when there is none the ends of its trails. A trail
    /// system without either begins at a junction, and a loop anywhere.
    public func starts(on hike: Hike) -> [Start] {
        guard let owner = network.hikes.firstIndex(where: { $0.id == hike.id }) else { return [] }
        let edges = graph.edges.indices.filter { graph.edges[$0].owners.contains(owner) && !graph.edges[$0].isClosed }
        var found: [Start] = []
        func note(_ start: Start) {
            guard !found.contains(where: { $0.coordinate.distance(to: start.coordinate) < 30 }) else { return }
            found.append(start)
        }
        for parking in hike.parking {
            let near = edges.compactMap { index in
                graph.edges[index].nearest(to: parking.coordinate).map { (index, $0) }
            }.min { $0.1.distance < $1.1.distance }
            guard let (index, near) = near, near.distance <= 400 else { continue }
            let stop = snapped(
                .init(coordinate: near.point, distance: 0, edge: index, offset: near.offset),
                to: near.point, within: 30)
            note(
                Start(
                    kind: .parking(parking.name), coordinate: stop.coordinate, distance: near.distance, position: stop))
        }
        for (kind, isRight) in [(Start.Kind.endOfTrail, { $0 == 1 }), (.junction, { $0 > 2 })]
            as [(Start.Kind, (Int) -> Bool)]
        where found.isEmpty {
            for index in edges {
                let edge = graph.edges[index]
                for (node, offset) in [(edge.from, 0), (edge.to, edge.length)] where isRight(graph.leaving[node].count)
                {
                    let stop = graph.position(on: index, at: offset)
                    note(Start(kind: kind, coordinate: stop.coordinate, distance: 0, position: stop))
                }
            }
        }
        if found.isEmpty, let index = edges.first {
            let stop = graph.position(on: index, at: 0)
            note(Start(kind: .trail, coordinate: stop.coordinate, distance: 0, position: stop))
        }
        return found
    }

    public mutating func begin(at start: Start) {
        startOver()
        steps = [Step(stop: start.position)]
    }

    /// A trail to take from where the route has got to, as far as the next place to choose.
    public struct Choice: Sendable, Hashable, Identifiable {
        public enum End: Sendable, Hashable {
            /// How many trails meet there.
            case junction(Int)
            case endOfTrail, start, closedPart
        }

        public var id: Int
        /// Which way it sets off, degrees true.
        public var bearing: Double
        /// m.
        public var length: Double
        public var end: End
        /// Nobody is led along it. The reason why.
        public var refusal: Refusal?
        /// The way the route came.
        public var isBack: Bool
        /// The hikes that share this trail.
        public var hikes: [String]
        var spans: [TrailGraph.Span]
    }

    public var choices: [Choice] {
        guard let here = steps.last?.stop, let first = steps.first?.stop else { return [] }
        let node = graph.node(at: here)
        let ways: [TrailGraph.Stretch] =
            node.map { graph.leaving[$0] } ?? [
                .init(edge: here.edge, isForward: true), .init(edge: here.edge, isForward: false),
            ]
        let came = steps.last?.spans.last
        return ways.enumerated().compactMap { index, way in
            let edge = graph.edges[way.edge]
            let from = node == nil ? here.offset : way.isForward ? 0 : edge.length
            var choice = follow(way, from: from, until: first)
            guard let span = choice.spans.first else { return nil }
            choice.id = index
            choice.isBack = came.map { $0.edge == span.edge && $0.isForward != span.isForward } ?? false
            choice.refusal = edge.isClosed ? refusal(network.block(of: way.edge)) : nil
            return choice
        }
    }

    public mutating func take(_ choice: Choice) {
        guard choice.refusal == nil, let last = choice.spans.last else { return }
        add(choice.spans, to: graph.position(on: last.edge, at: last.to))
    }

    /// Along a trail to the next place where there is something to choose.
    private func follow(_ way: TrailGraph.Stretch, from offset: Double, until start: TrailGraph.Position) -> Choice {
        var way = way
        var from = offset
        var spans: [TrailGraph.Span] = []
        var end = Choice.End.endOfTrail
        let startNode = graph.node(at: start)
        for _ in 0..<10_000 {
            let edge = graph.edges[way.edge]
            // The route can have begun between two junctions.
            if startNode == nil, way.edge == start.edge, abs(start.offset - from) > 1,
                way.isForward == (start.offset > from)
            {
                spans.append(.init(edge: way.edge, from: from, to: start.offset))
                end = .start
                break
            }
            spans.append(.init(edge: way.edge, from: from, to: way.isForward ? edge.length : 0))
            let node = way.isForward ? edge.to : edge.from
            if node == startNode {
                end = .start
                break
            }
            let next = graph.leaving[node].filter { $0.edge != way.edge || $0.isForward == way.isForward }
            guard next.count == 1 else {
                end = next.isEmpty ? .endOfTrail : .junction(next.count + 1)
                break
            }
            if graph.edges[next[0].edge].isClosed != edge.isClosed {
                end = edge.isClosed ? .junction(2) : .closedPart
                break
            }
            way = next[0]
            from = way.isForward ? 0 : graph.edges[way.edge].length
        }
        spans = spans.filter { $0.length > 0.01 }
        let points = graph.line(along: spans)
        let line = TrailGraph.Edge(points.isEmpty ? [start.coordinate] : points)
        return Choice(
            id: 0, bearing: line.points[0].bearing(to: line.point(at: min(30, line.length))),
            length: Self.length(spans), end: end, refusal: nil, isBack: false,
            hikes: network.hikes(along: spans).map(\.name), spans: spans)
    }
}
