import Foundation

/// Finds the trails that a line follows, such as one saved earlier or drawn by another app.
///
/// The nearest trail alone would jump between trails that run close together or cross. So this looks for the way over
/// the network that fits the whole line best: each place on it is compared with the trails near it, and each step with
/// how far that is along the trail (a hidden Markov model, solved by Viterbi's algorithm). Where no trail fits, the line
/// is reported as unknown and nothing is guessed.
extension TrailNetwork {
    struct Fit {
        /// Unbroken ways along open trails, in order.
        var pieces: [[TrailGraph.Span]] = []
        /// What the line does on closed trails, as spans and as lines.
        var blocked: [TrailGraph.Span] = []
        var closed: [[Coordinate]] = []
        /// Closed edges that lie between two pieces which nothing joins.
        var crossed: [Int] = []
        var unknown: [[Coordinate]] = []
        /// Unknown too, but only a short bit before the first trail or after the last.
        var ends: [[Coordinate]] = []
        /// All of these in the order in which the line goes over them.
        var order: [Part] = []

        /// With the number of a piece, of an unknown part or of an end.
        enum Part { case piece(Int), closed, unknown(Int), end(Int) }

        /// Where a piece begins. Nil for anything else.
        func start(of part: Part, on graph: TrailGraph) -> Coordinate? {
            guard case .piece(let index) = part, let first = pieces[index].first else { return nil }
            return graph.edges[first.edge].point(at: first.from)
        }
    }

    /// No longer than this, m, a bit at an end is only the way from a car to the trail.
    private static let end = 160.0

    /// The same trail in two maps is within 25 m, by TrailGood Data's rule.
    private static let reach = 25.0
    /// How far places on a line are usually out, m.
    private static let wander = 10.0
    /// Between places on the line, m. Farther apart, a trail between them could be missed.
    private static let step = 25.0
    /// Moves shorter than this back and forth are the line's own wander, m.
    private static let jitter = 10.0

    private struct Candidate {
        /// Nil is a place on no trail.
        var position: TrailGraph.Position?
        var cost: Double
        var before = -1
        /// The way here from the place before. Nil when nothing joins them.
        var spans: [TrailGraph.Span]?
    }

    /// - Parameter isWalked: The line is the hiker's own, so where it is on no trail it is the way itself, and matters from
    ///   where it leaves the trail.
    func fit(_ line: [Coordinate], isWalked: Bool = false) -> Fit {
        let places = Self.thinned(line)
        guard places.count >= 2 else { return Fit(unknown: line.isEmpty ? [] : [line]) }
        var columns: [[Candidate]] = [candidates(at: places[0])]
        for i in 1..<places.count {
            let move = places[i - 1].distance(to: places[i])
            let before = columns[i - 1]
            var next = candidates(at: places[i])
            // The same few edges are asked for again and again.
            let ways = before.map { from in from.position.map { nearby($0, within: 3 * move + 60) } }
            for j in next.indices {
                var best = (cost: Double.infinity, before: -1, spans: [TrailGraph.Span]?.none)
                for (k, from) in before.enumerated() {
                    var cost = from.cost
                    var spans: [TrailGraph.Span]?
                    switch (from.position, next[j].position) {
                    case (let a?, let b?):
                        if let way = way(from: a, to: b, ways[k] ?? [:]) {
                            cost += abs(way.length - move) / Self.wander
                            spans = way.spans
                        } else {
                            cost += 12
                        }
                    case (nil, nil): break
                    default: cost += 4
                    }
                    if cost < best.cost { best = (cost, k, spans) }
                }
                next[j].cost += best.cost
                (next[j].before, next[j].spans) = (best.before, best.spans)
            }
            // Only differences count, and the sum of a long line would lose them.
            let least = next.map(\.cost).min() ?? 0
            for j in next.indices { next[j].cost -= least }
            columns.append(next)
        }
        var chosen: [Candidate] = []
        let last = columns[columns.count - 1]
        var at = last.indices.min { last[$0].cost < last[$1].cost }
        for column in columns.reversed() {
            guard let index = at else { break }
            chosen.append(column[index])
            at = column[index].before >= 0 ? column[index].before : nil
        }
        chosen.reverse()
        if isWalked { leaveInTime(&chosen, places) }
        return sorted(chosen, places, isWalked: isWalked)
    }

    /// Beside a trail that it has left, a line still fits that for a while. Here it leaves where it was last right on it, and
    /// the same where it comes to one. A closed trail it doesn't leave: it is closed as long as the line may be on it.
    private func leaveInTime(_ chosen: inout [Candidate], _ places: [Coordinate]) {
        /// Right on the trail, and how far it is looked for, m.
        let (on, reach) = (6.0, 60.0)
        for isBack in [false, true] {
            let order = isBack ? Array(places.indices.reversed()) : Array(places.indices)
            for i in order.indices.dropLast()
            where chosen[order[i]].position != nil && chosen[order[i + 1]].position == nil {
                var nearest = (at: i, distance: Double.infinity)
                var way = 0.0
                for at in (0...i).reversed() {
                    guard let position = chosen[order[at]].position, !graph.isClosed(at: position) else { break }
                    if at < i { way += places[order[at]].distance(to: places[order[at + 1]]) }
                    if way > reach { break }
                    if position.distance < nearest.distance { nearest = (at, position.distance) }
                    if position.distance <= on { break }
                }
                for at in nearest.at + 1..<i + 1 { (chosen[order[at]].position, chosen[order[at]].spans) = (nil, nil) }
            }
        }
    }

    /// Splits the chosen way into what can be walked, what is closed and what is unknown.
    private func sorted(_ chosen: [Candidate], _ places: [Coordinate], isWalked: Bool) -> Fit {
        var fit = Fit()
        /// Unbroken ways, open or closed, with the places on the line where each begins and ends.
        var ways: [(spans: [TrailGraph.Span], first: Int, last: Int)] = []
        for (i, choice) in chosen.enumerated() where choice.position != nil {
            if let spans = choice.spans, !ways.isEmpty, ways[ways.count - 1].last == i - 1 {
                ways[ways.count - 1].spans += spans
                ways[ways.count - 1].last = i
            } else {
                ways.append(([], i, i))
            }
        }
        ways = ways.compactMap { way in
            let spans = Self.steady(way.spans)
            let length = spans.reduce(0) { $0 + $1.length }
            let drawn = Route.length(of: places[way.first...way.last])
            // A line that only crosses a trail doesn't follow it.
            return length >= 0.5 * drawn && length > 1 ? (spans, way.first, way.last) : nil
        }
        var last = 0
        var end: TrailGraph.Span?
        for way in ways {
            if way.first > last {
                // Where the hiker walked is known, so that way itself is looked at later and not the straight one.
                let gap = places[last...way.first]
                if isWalked, end != nil {
                    noteUnknown(gap, in: &fit)
                } else {
                    noteGap(gap, after: end, before: way.spans[0], in: &fit)
                }
            }
            for (i, span) in way.spans.enumerated() {
                let isClosed = graph.edges[span.edge].isClosed
                let isNew = i == 0 || isClosed != end.map { graph.edges[$0.edge].isClosed }
                if isClosed {
                    fit.blocked.append(span)
                    let line = graph.line(along: [span])
                    if isNew { fit.closed.append(line) } else { fit.closed[fit.closed.count - 1] += line }
                    if isNew { fit.order.append(.closed) }
                } else if isNew {
                    fit.pieces.append([span])
                    fit.order.append(.piece(fit.pieces.count - 1))
                } else {
                    fit.pieces[fit.pieces.count - 1].append(span)
                }
                end = span
            }
            last = way.last
        }
        if last < places.count - 1 { noteEnd(places[last...], in: &fit) }
        return fit
    }

    /// Between two ways that nothing joins there can be a closed trail that nobody may cross, or no trail we know.
    private func noteGap(
        _ places: ArraySlice<Coordinate>, after end: TrailGraph.Span?, before next: TrailGraph.Span, in fit: inout Fit
    ) {
        if let end {
            let (a, b) = (graph.edges[end.edge].point(at: end.to), graph.edges[next.edge].point(at: next.from))
            if a.distance(to: b) <= 3 * Self.reach, graph.hasClosed(between: a, and: b) {
                fit.closed.append([a, b])
                fit.order.append(.closed)
                fit.crossed += grid.edges(near: a).filter { graph.edges[$0].isClosed }
                return
            }
        }
        if end == nil { noteEnd(places, in: &fit) } else { noteUnknown(places, in: &fit) }
    }

    private func noteUnknown(_ places: ArraySlice<Coordinate>, in fit: inout Fit) {
        fit.unknown.append(Array(places))
        fit.order.append(.unknown(fit.unknown.count - 1))
    }

    private func noteEnd(_ places: ArraySlice<Coordinate>, in fit: inout Fit) {
        if Route.length(of: places) <= Self.end, !fit.pieces.isEmpty || places.startIndex == 0 {
            fit.ends.append(Array(places))
            fit.order.append(.end(fit.ends.count - 1))
        } else {
            noteUnknown(places, in: &fit)
        }
    }

    /// The trails a place can be on, and the chance that it is on none.
    private func candidates(at place: Coordinate) -> [Candidate] {
        func cost(_ distance: Double) -> Double { pow(distance / Self.wander, 2) / 2 }
        var found: [Candidate] = []
        for index in grid.edges(near: place) {
            let edge = graph.edges[index]
            guard let near = edge.nearest(to: place), near.distance <= Self.reach else { continue }
            found.append(
                Candidate(
                    position: TrailGraph.Position(
                        coordinate: near.point, distance: near.distance, edge: index, offset: near.offset),
                    cost: cost(near.distance)))
            // One that turns back on itself passes the place twice.
            for part in [0...max(0, near.offset - 60), min(edge.length, near.offset + 60)...edge.length]
            where part.upperBound - part.lowerBound > 1 {
                if let other = edge.nearest(to: place, in: part), other.distance <= Self.reach {
                    found.append(
                        Candidate(
                            position: TrailGraph.Position(
                                coordinate: other.point, distance: other.distance, edge: index, offset: other.offset),
                            cost: cost(other.distance)))
                }
            }
        }
        found.sort { $0.cost < $1.cost }
        return found.prefix(10) + [Candidate(position: nil, cost: cost(Self.reach))]
    }

    /// The junctions near a position, how far they are and the way there. Also over closed trails: whether the line uses
    /// them is what has to be found out.
    private func nearby(
        _ start: TrailGraph.Position, within limit: Double
    ) -> [Int: (length: Double, spans: [TrailGraph.Span])] {
        let edge = graph.edges[start.edge]
        var found: [Int: (length: Double, spans: [TrailGraph.Span])] = [:]
        var open: [Int: (length: Double, spans: [TrailGraph.Span])] = [:]
        func reach(_ node: Int, _ length: Double, _ spans: [TrailGraph.Span]) {
            guard length <= limit, found[node] == nil, length < open[node]?.length ?? .infinity else { return }
            open[node] = (length, spans)
        }
        reach(edge.from, start.offset, [.init(edge: start.edge, from: start.offset, to: 0)])
        reach(edge.to, edge.length - start.offset, [.init(edge: start.edge, from: start.offset, to: edge.length)])
        while let (node, way) = open.min(by: { ($0.value.length, $0.key) < ($1.value.length, $1.key) }) {
            open[node] = nil
            found[node] = way
            for stretch in graph.leaving[node] {
                let edge = graph.edges[stretch.edge]
                let far = stretch.isForward ? edge.length : 0
                reach(
                    stretch.isForward ? edge.to : edge.from, way.length + edge.length,
                    way.spans + [.init(edge: stretch.edge, from: edge.length - far, to: far)])
            }
        }
        return found
    }

    private func way(
        from start: TrailGraph.Position, to end: TrailGraph.Position,
        _ junctions: [Int: (length: Double, spans: [TrailGraph.Span])]
    ) -> (length: Double, spans: [TrailGraph.Span])? {
        let edge = graph.edges[end.edge]
        var best: (length: Double, spans: [TrailGraph.Span])?
        if start.edge == end.edge {
            best = (abs(end.offset - start.offset), [.init(edge: end.edge, from: start.offset, to: end.offset)])
        }
        for (node, from) in [(edge.from, 0.0), (edge.to, edge.length)] {
            guard let way = junctions[node] else { continue }
            let length = way.length + abs(end.offset - from)
            if length < best?.length ?? .infinity {
                best = (length, way.spans + [.init(edge: end.edge, from: from, to: end.offset)])
            }
        }
        return best
    }

    /// Takes out short moves back and forth, on a trail or into another one at a junction.
    private static func steady(_ spans: [TrailGraph.Span]) -> [TrailGraph.Span] {
        var spans = TrailGraph.joined(spans)
        while let i = spans.indices.dropFirst().first(where: { i in
            let (a, b) = (spans[i - 1], spans[i])
            return a.edge == b.edge && a.isForward != b.isForward && min(a.length, b.length) < jitter
        }) {
            spans.replaceSubrange(
                i - 1...i, with: [.init(edge: spans[i].edge, from: spans[i - 1].from, to: spans[i].to)])
            spans = TrailGraph.joined(spans)
        }
        return spans
    }

    /// Places not much closer to each other than GPS can tell, and none so far apart that a trail could be missed.
    private static func thinned(_ line: [Coordinate]) -> [Coordinate] {
        guard let first = line.first, let end = line.last else { return [] }
        var places = [first]
        for (i, place) in line.enumerated().dropFirst() {
            let last = places[places.count - 1]
            let isTurn =
                i < line.count - 1
                && abs(TrailGraph.turn(from: last.bearing(to: place), to: place.bearing(to: line[i + 1]))) > 120
            let distance = last.distance(to: place)
            guard distance >= 5 || i == line.count - 1 || isTurn && distance >= 1 else { continue }
            let parts = Int((distance / step).rounded(.up))
            for part in 1..<max(parts, 1) {
                let share = Double(part) / Double(parts)
                places.append(
                    Coordinate(
                        latitude: last.latitude + share * (place.latitude - last.latitude),
                        longitude: last.longitude + share * (place.longitude - last.longitude)))
            }
            places.append(place)
        }
        if places.last != end { places.append(end) }
        return places
    }
}
