import Foundation

/// A part of a hike in which GPS never was missing for long.
public struct WalkedPiece: Sendable, Hashable {
    public var line: [Coordinate]
    /// Nobody knows where the hiker went during a break.
    public var isAfterBreak: Bool

    public init(_ line: [Coordinate], isAfterBreak: Bool = false) {
        (self.line, self.isAfterBreak) = (line, isAfterBreak)
    }
}

/// The line of a finished hike, to make a route of.
public struct WalkedLine: Sendable, Hashable {
    public var line: [Coordinate]
    /// How long the parts of the hike are that aren't in it, m. GPS was missing between them, and nobody knows how to get
    /// from one to the other.
    public var left: Double
}

/// A route from the hiker's own hike can go where there is no trail we know: they have been there. It follows the trails
/// where it is on them, and what is closed on those is closed for it too.
extension TrailNetwork {
    /// The most that is missing between two parts of a hike, m, for a straight line from one to the other. GPS that is out
    /// for half a minute misses about half of it.
    private static let gap = 100.0
    /// Along an open trail it can be this much, m, as far as somebody walks in the ten minutes that `HikeTracker` counts.
    private static let trailGap = 1800.0
    /// Shorter than this is no route, m, and neither is it worth a word when it is left out.
    private static let shortest = 100.0
    private static let hardlyAny = 50.0
    /// A hike that ends this close to where it began is a loop, m.
    private static let closes = 60.0

    /// All of a hike as one line, or its longest part when nobody knows how the parts join. Nil when there is hardly any.
    ///
    /// - Parameter walks: The hiker's path as `HikeStore.walks(of:)` has it. Nothing leads over a drive.
    public func line(walked walks: [[WalkedPiece]]) -> WalkedLine? {
        var lines: [[Coordinate]] = []
        for walk in walks {
            var last: Coordinate?
            for piece in walk where !piece.line.isEmpty {
                // After a break only a few steps are no question, as the hiker can have gone over a bridge meanwhile.
                let most = piece.isAfterBreak ? Self.trailWidth : Self.gap
                if let last, let way = way(from: last, to: piece.line[0], straight: most) {
                    lines[lines.count - 1] += way + piece.line
                } else {
                    lines.append(piece.line)
                }
                last = piece.line.last
            }
        }
        let lengths = lines.map { Route.length(of: $0) }
        guard let best = lengths.indices.max(by: { lengths[$0] < lengths[$1] }), lengths[best] >= Self.shortest else {
            return nil
        }
        let left = lengths.reduce(0, +) - lengths[best]
        return WalkedLine(
            line: Self.tidied(lines[best], areOnTwoTrails: areOnTwoTrails), left: left < Self.hardlyAny ? 0 : left)
    }

    /// Two ways so close together that GPS alone would take them for one, but there are two trails.
    private func areOnTwoTrails(_ there: [Coordinate], _ back: [Coordinate]) -> Bool {
        func trails(_ line: [Coordinate]) -> [TrailGraph.Span] {
            let fit = fit(line, isWalked: true)
            return fit.pieces.flatMap(\.self) + fit.blocked
        }
        /// From where to where the way there is on each. What GPS missed in between was walked too.
        let walked = Dictionary(trails(there).map { ($0.edge, min($0.from, $0.to)...max($0.from, $0.to)) }) {
            min($0.lowerBound, $1.lowerBound)...max($0.upperBound, $1.upperBound)
        }
        guard !walked.isEmpty else { return false }
        let others = trails(back).map { span in
            // A few steps onto a trail that branches off are only GPS that was out.
            guard let same = walked[span.edge] else { return span.length > Self.trailWidth ? span.length : 0 }
            // A narrow loop can be one line, whose two sides are different parts of it.
            let beyond = max(same.lowerBound - min(span.from, span.to), max(span.from, span.to) - same.upperBound)
            let rest = min(beyond, span.length)
            return rest > Self.hardlyAny ? rest : 0
        }
        return others.reduce(0, +) > Self.hardlyAny
    }

    /// What lies between two parts of a hike. Nil when nobody knows.
    ///
    /// - Parameter straight: The most it can be without a trail, m.
    private func way(from place: Coordinate, to next: Coordinate, straight: Double) -> [Coordinate]? {
        let gap = place.distance(to: next)
        if gap > Self.trailWidth, gap <= Self.trailGap,
            let from = graph.nearest(to: place, closed: false), from.distance <= Self.trailWidth,
            let to = graph.nearest(to: next, closed: false), to.distance <= Self.trailWidth,
            let way = graph.openWay(from: from, to: to, within: 1.5 * gap + Self.trailWidth)
        {
            return way.line
        }
        return gap <= straight ? [] : nil
    }

    private static let trailWidth = 25.0

    // MARK: A line as somebody would draw it

    /// GPS draws the same path a little beside itself on the way home, and ends a loop a few steps from where it began. Here
    /// both are one, and what is no bend is left out.
    ///
    /// - Parameter areOnTwoTrails: Asked whether the way there and the one back are two all the same.
    private static func tidied(
        _ line: [Coordinate], areOnTwoTrails: ([Coordinate], [Coordinate]) -> Bool
    ) -> [Coordinate] {
        let path = TrailGraph.Edge(line)
        guard path.length > 0, let first = line.first, let last = line.last else { return line }
        let same = there(of: path)
        if same.out >= hardlyAny,
            !areOnTwoTrails(path.part(from: 0, to: same.out), path.part(from: path.length, to: same.back))
        {
            // Hardly anything is between them, so this is where the hiker turned round.
            let isAll = same.back - same.out <= 2 * step + trailWidth
            let there = thinned(path.part(from: 0, to: isAll ? (same.out + same.back) / 2 : same.out))
            let round = isAll ? [] : thinned(path.part(from: same.out, to: same.back)).dropFirst()
            return there + round + (isAll ? there.reversed().dropFirst() : there.reversed()[...])
        }
        let isLoop = path.length > 4 * closes && first.distance(to: last) <= closes
        return thinned(isLoop && first != last ? line + [first] : line)
    }

    private static let step = 10.0

    /// How much of the beginning of a line is walked back at its end: up to `out` on the way there, m along the line, and
    /// from `back` on on the way home.
    ///
    /// - Parameters:
    ///   - beside: This far apart, m, both are the same path.
    ///   - most: For a few steps they can be this far apart, m.
    private static func there(
        of path: TrailGraph.Edge, beside: Double = 20, most: Double = 35
    ) -> (out: Double, back: Double) {
        let length = path.length
        var (at, home) = (0.0, length)
        // The hike can have ended a little before or after the place where it began.
        let reach = min(150, length / 4)
        if let end = path.nearest(to: path.points[path.points.count - 1], in: 0...reach),
            let start = path.nearest(to: path.points[0], in: length - reach...length)
        {
            if end.distance <= start.distance { at = end.offset } else { home = start.offset }
            if min(end.distance, start.distance) > beside { return (0, length) }
        }
        var same = (out: 0.0, back: length)
        var beyond = 0.0
        while at + step < home {
            at += step
            let ahead = max(at, home - beyond - 4 * step)...home
            guard let near = path.nearest(to: path.point(at: at), in: ahead) else { break }
            if near.distance <= beside {
                (home, beyond) = (near.offset, 0)
                same = (at, home)
            } else {
                beyond += step
                if near.distance > most || beyond > 4 * step { break }
            }
        }
        return same
    }

    /// Without the points that are less than 16 ft beside the line between two others, as GPS can't tell that.
    private static func thinned(_ line: [Coordinate]) -> [Coordinate] {
        guard line.count > 2 else { return line }
        var isKept = [Bool](repeating: false, count: line.count)
        // In parts, as the time for one long line goes up with the square of its points.
        var parts = stride(from: 0, to: line.count - 1, by: 200).map { ($0, min($0 + 200, line.count - 1)) }
        for (from, to) in parts { (isKept[from], isKept[to]) = (true, true) }
        while let (from, to) = parts.popLast() {
            guard to - from > 1 else { continue }
            let ends = [line[from], line[to]]
            let far = (from + 1..<to).map { (index: $0, distance: line[$0].distance(to: ends)) }
                .max { $0.distance < $1.distance }
            guard let far, far.distance > 5 else { continue }
            isKept[far.index] = true
            parts += [(from, far.index), (far.index, to)]
        }
        return line.indices.filter { isKept[$0] }.map { line[$0] }
    }

    // MARK: On the trails of today

    /// What a route from the hiker's own hike is on today's trails.
    struct OwnFit {
        /// From end to end, over the trails where it is on them.
        var line: [Coordinate] = []
        /// Its parts on trails we know, and those on none.
        var pieces: [[TrailGraph.Span]] = []
        var own: [[Coordinate]] = []
        /// Those on closed trails, and those on none that come too close to one, and which these are.
        var closed: [[Coordinate]] = []
        var crossed: [Int] = []
        var blocked: [TrailGraph.Span] = []
        var endsOnTrail = false
        /// Bits before and after the trails that are too short to matter.
        var ends: [[Coordinate]] = []
    }

    /// - Parameter line: Of such a route.
    func own(_ line: [Coordinate]) -> OwnFit {
        guard line.count >= 3, !line.count.isMultiple(of: 2), zip(line, line.reversed()).allSatisfy({ $0 == $1 }) else {
            return own(fit(line, isWalked: true))
        }
        // There and back is the same trails both ways.
        var there = own(fit(Array(line.prefix(line.count / 2 + 1)), isWalked: true))
        func back(_ lines: [[Coordinate]]) -> [[Coordinate]] { lines.reversed().map { $0.reversed() } }
        there.line += there.line.reversed().dropFirst()
        there.own += back(there.own)
        there.closed += back(there.closed)
        there.ends += back(there.ends)
        var pieces = there.pieces.reversed().map { $0.reversed().map(\.reversed) }
        if there.endsOnTrail, let first = pieces.first {
            // The hiker turned round on it, so there and back it is one.
            there.pieces[there.pieces.count - 1] += first
            pieces.removeFirst()
        }
        there.pieces += pieces
        return there
    }

    private func own(_ fit: Fit) -> OwnFit {
        var own = OwnFit()
        /// The last thing in `line` is a trail, and the last in `pieces`.
        var isOnTrail = false
        func add(_ line: [Coordinate]) { own.line += own.line.last == line.first ? line.dropFirst() : line[...] }
        func add(_ spans: [TrailGraph.Span]) {
            add(graph.line(along: spans))
            if isOnTrail { own.pieces[own.pieces.count - 1] += spans } else { own.pieces.append(spans) }
            isOnTrail = true
        }
        for (index, part) in fit.order.enumerated() {
            let next = index + 1 < fit.order.count ? fit.start(of: fit.order[index + 1], on: graph) : nil
            switch part {
            case .piece(let piece): add(fit.pieces[piece])
            case .closed: isOnTrail = false
            case .end(let end) where Route.length(of: fit.ends[end]) <= Self.hardlyAny && fit.order.count > 1:
                own.ends.append(fit.ends[end])
            case .end(let i), .unknown(let i):
                var line = if case .end = part { fit.ends[i] } else { fit.unknown[i] }
                // It begins and ends right on the trail, and not where GPS had the hiker.
                let last = isOnTrail ? own.line.last : nil
                if let last { line[0] = last }
                if let next { line[line.count - 1] = next }
                if let way = wander(line, isFromTrail: last != nil, isToTrail: next != nil) {
                    add(way)
                    continue
                }
                isOnTrail = false
                add(line)
                let shut = closed(along: line, isFromTrail: last != nil, isToTrail: next != nil)
                if let shut {
                    own.closed.append(line)
                    own.crossed += shut
                } else {
                    own.own.append(line)
                }
            }
        }
        own.closed += fit.closed
        own.crossed += fit.crossed
        (own.blocked, own.endsOnTrail) = (fit.blocked, isOnTrail)
        return own
    }

    /// The way along open trails, when a short part beside them is only GPS that was out. Never so far beside them that who
    /// walks there again is told that they left the route.
    private func wander(_ line: [Coordinate], isFromTrail: Bool, isToTrail: Bool) -> [TrailGraph.Span]? {
        let (length, most) = (Route.length(of: line), 30.0)
        guard length <= 200, let from = graph.nearest(to: line[0], closed: false),
            from.distance <= (isFromTrail ? 1 : most),
            let to = graph.nearest(to: line[line.count - 1], closed: false), to.distance <= (isToTrail ? 1 : most),
            let way = graph.spans(from: from, to: to, cost: { graph.edges[$0].isClosed ? nil : 1 }),
            way.reduce(0, { $0 + $1.length }) <= 1.3 * length + Self.trailWidth
        else { return nil }
        let trail = graph.line(along: way)
        return trail.count >= 2 && line.allSatisfy { $0.distance(to: trail) <= most } ? way : nil
    }

    /// What is closed so close to a line over no trail that GPS can't tell them apart. Nil when nothing is. Where it leaves an
    /// open trail a closed one can begin too, so there it only counts whether the line goes over that.
    private func closed(along line: [Coordinate], isFromTrail: Bool, isToTrail: Bool) -> [Int]? {
        guard graph.hasClosed, line.count >= 2 else { return nil }
        let path = TrailGraph.Edge(line)
        let from = isFromTrail ? min(Self.trailWidth, path.length / 2) : 0
        let to = isToTrail ? max(path.length - Self.trailWidth, path.length / 2) : path.length
        let middle = path.part(from: from, to: to)
        let isShut =
            isFromTrail && graph.hasClosed(along: path.part(from: from, to: 0))
            || isToTrail && graph.hasClosed(along: path.part(from: to, to: path.length))
            || zip(middle, middle.dropFirst()).contains { graph.isNearClosed($0, $1) }
        guard isShut else { return nil }
        let near =
            stride(from: 0, through: path.length, by: Self.step).map { path.point(at: $0) } + [line[line.count - 1]]
        return Set(near.flatMap(grid.edges)).sorted().filter { index in
            let edge = graph.edges[index]
            return edge.isClosed && near.contains { edge.nearest(to: $0, within: Self.trailWidth) != nil }
        }
    }

    /// The parts of a route on no trail, each once, however often the route goes over it.
    static func once(_ own: [[Coordinate]]) -> [[Coordinate]] {
        var once: [[Coordinate]] = []
        for line in own where !once.contains(where: { isSame(line, $0) }) {
            let path = TrailGraph.Edge(line)
            let same = there(of: path, beside: 5, most: 8)
            if same.out < trailWidth {
                once.append(line)
            } else if same.back - same.out <= 2 * step + trailWidth {
                once.append(path.part(from: 0, to: (same.out + same.back) / 2))
            } else {
                // It meets its own beginning there.
                once.append(path.part(from: 0, to: same.back) + [path.point(at: same.out)])
            }
        }
        return once
    }

    private static func isSame(_ line: [Coordinate], _ other: [Coordinate]) -> Bool {
        let (a, b) = (Route.length(of: line), Route.length(of: other))
        return abs(a - b) <= max(a, b) / 10 && line.allSatisfy { $0.distance(to: other) <= 5 }
            && other.allSatisfy { $0.distance(to: line) <= 5 }
    }
}
