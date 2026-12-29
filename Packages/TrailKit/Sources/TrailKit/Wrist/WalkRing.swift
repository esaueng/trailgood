import Foundation

/// A walk from its beginning to its end, with the hiker on it and what is closed on it. All of them are parts of the whole, from 0
/// to 1, in the order in which the hiker walks it.
public struct WalkLine: Sendable, Hashable {
    /// Nil when nobody knows how far along the hiker is.
    public var here: Double?
    /// In order.
    public var closed: [ClosedRange<Double>]

    public init(here: Double? = nil, closed: [ClosedRange<Double>] = []) {
        self.here = here.map { min(max($0, 0), 1) }
        self.closed = closed
    }

    /// A stretch of one color.
    public struct Piece: Sendable, Hashable {
        public enum Kind: Sendable, Hashable {
            /// Behind the hiker, and still to come.
            case walked, ahead
            case closed
            /// The way back, and what the hiker doesn't walk any more then.
            case back, rest
        }
        public var kind: Kind
        public var from: Double
        public var to: Double

        public init(_ kind: Kind, from: Double, to: Double) { (self.kind, self.from, self.to) = (kind, from, to) }
    }

    /// Which way the hiker goes.
    public enum Way: Sendable, Hashable { case onward, toStart, toEnd }

    /// Everything from 0 to 1 once, in order.
    ///
    /// - Parameter leastClosed: No closed part is drawn shorter than this, however short it is.
    public func pieces(going way: Way = .onward, leastClosed: Double = 0) -> [Piece] {
        let here = here ?? 0
        let (before, after): (Piece.Kind, Piece.Kind) =
            switch way {
            case .onward: (.walked, .ahead)
            case .toStart: (.back, .rest)
            case .toEnd: (.rest, .back)
            }
        var pieces: [Piece] = []
        func add(_ kind: Piece.Kind, _ from: Double, _ to: Double) {
            if to > from { pieces.append(Piece(kind, from: from, to: to)) }
        }
        var done = 0.0
        for shut in shown(leastClosed) + [1...1] {
            add(before, done, min(shut.lowerBound, here))
            add(after, max(done, here), shut.lowerBound)
            add(.closed, max(shut.lowerBound, done), shut.upperBound)
            done = max(done, shut.upperBound)
        }
        return pieces
    }

    /// Wide enough to see. Those that then touch are one.
    private func shown(_ least: Double) -> [ClosedRange<Double>] {
        let least = min(max(least, 0), 1)
        var all: [ClosedRange<Double>] = []
        for part in closed.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            var wide = min(max(part.lowerBound, 0), 1)...min(max(part.upperBound, 0), 1)
            if wide.upperBound - wide.lowerBound < least {
                var from = (part.lowerBound + part.upperBound - least) / 2
                // One still ahead doesn't look like one the hiker is on or has passed, and the other way round.
                if let here {
                    if here <= part.lowerBound { from = max(from, here) }
                    if here >= part.upperBound { from = min(from, here - least) }
                }
                from = min(max(from, 0), 1 - least)
                wide = from...min(from + least, 1)
            }
            if let last = all.last, last.upperBound >= wide.lowerBound {
                all[all.count - 1] = last.lowerBound...max(last.upperBound, wide.upperBound)
            } else {
                all.append(wide)
            }
        }
        return all
    }

    /// Which way along the walk the way back goes. Nil when it goes another one, which can't be shown on it, and when nobody can
    /// tell: half way round a loop it is as long one way as the other.
    ///
    /// - Parameters:
    ///   - total: Of the walk, m.
    ///   - ahead: What is still to come of the walk, from the hiker on.
    public func way(back: TrailGraph.Way, of total: Double, ahead: [[Coordinate]], on course: RouteCourse) -> Way? {
        guard let here else { return nil }
        /// They are measured in different ways.
        let limit = max(60, back.length / 10)
        let (before, after) = (abs(here * total - back.length), abs((1 - here) * total - back.length))
        switch course.setsOff(back.line, ahead: ahead) {
        case .onward: return after <= limit ? .toEnd : nil
        case .backward: return before <= limit ? .toStart : nil
        case .both:
            guard min(before, after) <= limit else { return nil }
            // Only as much as the two ways of measuring can't make up.
            if abs(before - after) > limit { return before < after ? .toStart : .toEnd }
            // Around the far end of a trail walked there and back both are the same ground, so neither is wrong.
            return course.kind == .thereAndBack ? (here < 0.5 ? .toStart : .toEnd) : nil
        case .another: return nil
        // Then only what can't be anything else.
        case nil: return (before <= limit) == (after <= limit) ? nil : before <= limit ? .toStart : .toEnd
        }
    }

    /// How far it is to the next closed part, as a part of the whole. 0 on one. Nil when there is none ahead.
    public var nextClosed: Double? {
        guard let here else { return nil }
        return closed.filter { $0.upperBound > here }.map { max($0.lowerBound - here, 0) }.min()
    }
}

extension RouteCourse {
    enum SettingOff: Sendable, Hashable {
        /// Along what is still to come of the walk, or over what the hiker has walked.
        case onward, backward
        case both
        /// Over no part of the walk next to the hiker.
        case another
    }

    /// Which way along the course a line sets off from where the hiker is. Nil when nobody can tell which way they walk it, as at
    /// the beginning of a loop, or the line is hardly one.
    ///
    /// - Parameter ahead: What is still to come, from the hiker on.
    func setsOff(_ line: [Coordinate], ahead: [[Coordinate]]) -> SettingOff? {
        guard line.count >= 2, let first = ahead.first, first.count >= 2 else { return nil }
        // All of a loop is ahead until the hiker has left its start, from its first point on and not from where they are.
        let left = ahead.reduce(0) { $0 + TrailGraph.Edge($1).length }
        guard !isClosed || left < length - 1 else { return nil }
        guard let backs = runs(of: line, first: Self.looks), let ons = runs(of: first, first: Self.looks / 2),
            !ons.isEmpty
        else { return nil }
        var found: Set<SettingOff> = []
        for on in ons {
            // The way back can begin a little further on: `ahead` is only as new as the last clear move.
            for back in backs where abs(along(on.from, back.from)) <= Self.lag {
                found.insert(on.isForward == back.isForward ? .onward : .backward)
            }
        }
        return found.count > 1 ? .both : found.first ?? .another
    }

    /// Where on the course a line can begin, and which way along it it can go.
    private struct Run {
        let from: Double
        let isForward: Bool
        /// How far beside the course the line was at most, m.
        var beside = 0.0
    }

    /// All that a line can be a part of. Where two legs of a walk run beside each other these are more than one, so it follows the
    /// line until they part, and else the leg counts that the line is on. More than one are left where they are the same trail.
    /// Nil when the line is hardly one.
    private func runs(of line: [Coordinate], first: Double) -> [Run]? {
        let line = TrailGraph.Edge(line)
        guard line.length >= Self.looks / 4 else { return nil }
        let begins = passes(near: line.point(at: 0), within: Self.beside)
        var runs = begins.flatMap { begin in
            [true, false].map { Run(from: begin.offset, isForward: $0, beside: begin.distance) }
        }
        var far = min(first, line.length)
        while true {
            let places = passes(near: line.point(at: far), within: Self.beside)
            let next = runs.compactMap { run -> Run? in
                let end = run.from + (run.isForward ? far : -far)
                let fits = places.filter { abs(along(end, $0.offset)) <= Self.beside }
                guard let nearest = fits.map(\.distance).min() else { return nil }
                return Run(from: run.from, isForward: run.isForward, beside: max(run.beside, nearest))
            }
            // All of them end where the line leaves the course.
            if next.isEmpty, far > first { break }
            runs = next
            guard runs.count > 1, far < min(line.length, Self.looksAtMost) else { break }
            far = min(far + Self.looks, line.length)
        }
        let least = runs.map(\.beside).min() ?? 0
        return runs.filter { $0.beside <= least + Self.apart }
    }

    /// From one place on the course to another, m. A loop goes on over its beginning.
    private func along(_ from: Double, _ to: Double) -> Double {
        let way = to - from
        return isClosed ? way - (way / length).rounded() * length : way
    }

    /// So far along both it looks at first, and at most, m. A line this close to the course is on it.
    private static let looks = 40.0
    private static let looksAtMost = 1000.0
    private static let beside = 10.0
    private static let lag = 60.0
    /// The lines are drawn from the same trails, so one that is this much further from the course is on another one.
    private static let apart = 3.0
}

/// The line along the edge of a watch's screen, clockwise from the middle of its top. A place on it is a part of the whole, from
/// 0 to 1.
public struct RingShape: Sendable {
    /// Not a `CGPoint`: its numbers are smaller ones on a 32-bit watch.
    public struct Point: Hashable, Sendable {
        public var x, y: Double
    }

    private let middle: (x: Double, y: Double)
    /// Half of the straight sides, and the radius of the corners.
    private let across: Double
    private let down: Double
    private let radius: Double

    /// - Parameters:
    ///   - width: Of the screen, and its height.
    ///   - corner: The radius of its corners.
    ///   - inset: How far inside its edge the line is.
    public init(width: Double, height: Double, corner: Double, inset: Double) {
        middle = (width / 2, height / 2)
        let (width, height) = (max(width - 2 * inset, 1), max(height - 2 * inset, 1))
        radius = min(max(corner - inset, 0), width / 2, height / 2)
        (across, down) = (width / 2 - radius, height / 2 - radius)
    }

    private var bow: Double { .pi / 2 * radius }
    /// Points.
    public var length: Double { 4 * (across + down + bow) }

    /// Where its straight parts and corners begin and end.
    private var joints: [Double] {
        var sum = 0.0
        return [across, bow, 2 * down, bow, 2 * across, bow, 2 * down, bow].map { part in
            sum += part
            return sum / length
        }
    }

    public func point(at place: Double) -> Point {
        var rest = (place - place.rounded(.down)) * length
        /// From the middle of the screen.
        func at(_ x: Double, _ y: Double) -> Point { Point(x: middle.x + x, y: middle.y + y) }
        func corner(_ x: Double, _ y: Double, from start: Double) -> Point {
            let turn = radius > 0 ? start + rest / radius : start
            return at(x + radius * sin(turn), y - radius * cos(turn))
        }
        let (right, bottom) = (across + radius, down + radius)
        if rest <= across { return at(rest, -bottom) }
        rest -= across
        if rest <= bow { return corner(across, -down, from: 0) }
        rest -= bow
        if rest <= 2 * down { return at(right, rest - down) }
        rest -= 2 * down
        if rest <= bow { return corner(across, down, from: .pi / 2) }
        rest -= bow
        if rest <= 2 * across { return at(across - rest, bottom) }
        rest -= 2 * across
        if rest <= bow { return corner(-across, down, from: .pi) }
        rest -= bow
        if rest <= 2 * down { return at(-right, down - rest) }
        rest -= 2 * down
        if rest <= bow { return corner(-across, -down, from: 1.5 * .pi) }
        rest -= bow
        return at(rest - across, -bottom)
    }

    /// The line from one place to another. `to` can be past 1, over the top.
    public func points(from: Double, to: Double) -> [Point] {
        guard to > from else { return [] }
        let steps = max(Int(((to - from) * length / 2).rounded(.up)), 1)
        let even = (0...steps).map { from + (to - from) * Double($0) / Double(steps) }
        // With its corners in it every straight part is drawn exactly.
        let exact = joints.flatMap { [$0, $0 + 1] }.filter { $0 > from && $0 < to }
        return (even + exact).sorted().map(point)
    }

    /// Where a line from the middle of the screen in this direction comes to it. `turn` is in degrees, 0 is up and 90 to the right.
    public func place(toward turn: Double) -> Double {
        let angle = turn * .pi / 180
        let (x, y) = (sin(angle), -cos(angle))
        func isInside(_ far: Double) -> Bool {
            let (dx, dy) = (max(abs(x) * far - across, 0), max(abs(y) * far - down, 0))
            return hypot(dx, dy) <= radius
        }
        var (near, far) = (0.0, across + down + 2 * radius)
        for _ in 0..<40 {
            let half = (near + far) / 2
            if isInside(half) { near = half } else { far = half }
        }
        let (px, py) = (x * near, y * near)
        return place(x: px, y: py)
    }

    /// Of a point on the line, from the middle of the screen.
    private func place(x: Double, y: Double) -> Double {
        let quarter = across + bow + down
        // Every quarter from the middle of the top or bottom on.
        let isRight = x >= 0
        let isTop = y < 0
        let (ax, ay) = (abs(x), abs(y))
        /// Along the quarter from the middle of the top or bottom to the middle of the side.
        let way: Double =
            if ax <= across {
                ax
            } else if ay <= down {
                across + bow + (down - ay)
            } else {
                across + radius * atan2(ax - across, ay - down)
            }
        let along =
            switch (isRight, isTop) {
            case (true, true): way
            case (true, false): 2 * quarter - way
            case (false, false): 2 * quarter + way
            case (false, true): 4 * quarter - way
            }
        let place = along / length
        return place >= 1 ? place - 1 : place
    }
}
