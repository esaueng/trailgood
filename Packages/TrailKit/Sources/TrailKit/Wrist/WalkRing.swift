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
        guard let setsOff = course.setsOff(back.line, ahead: ahead) else {
            // Then only what can't be anything else.
            return (before <= limit) == (after <= limit) ? nil : before <= limit ? .toStart : .toEnd
        }
        let isToStart: Bool
        if setsOff.isSure {
            isToStart = setsOff.isBackward
        } else if abs(before - after) > limit, course.kind == .thereAndBack || course.isWalkedTwice(back.line) {
            // On a trail that is walked twice its length tells which time it is, by more than the two ways of measuring can make up.
            // Where the way back leaves that it can't: a shortcut later on makes one way as long as the other.
            isToStart = before < after
        } else if course.kind == .thereAndBack {
            // Around the far end both are the same ground, so neither is wrong.
            isToStart = here < 0.5
        } else {
            return nil
        }
        if isToStart { return setsOff.isBackward && before <= limit ? .toStart : nil }
        return setsOff.isOnward && after <= limit ? .toEnd : nil
    }

    /// How far it is to the next closed part, as a part of the whole. 0 on one. Nil when there is none ahead.
    public var nextClosed: Double? {
        guard let here else { return nil }
        return closed.filter { $0.upperBound > here }.map { max($0.lowerBound - here, 0) }.min()
    }
}

extension RouteCourse {
    /// Neither when it is over no part of the walk next to the hiker.
    struct SettingOff: Sendable, Hashable {
        /// Along what is still to come of the walk, and over what the hiker has walked.
        var isOnward = false
        var isBackward = false
        /// Where two legs of the walk run beside each other the line can be on either, also when only one fits: a way back can leave
        /// the walk after a few steps, and then the other leg is the one that is still beside it.
        var isSure = false
    }

    /// Which way along the course a line sets off from where the hiker is. Only its first steps count, as it can leave the course at
    /// any time. Nil when nobody can tell which way they walk it, as at the beginning of a loop, or the line is hardly one.
    ///
    /// - Parameter ahead: What is still to come, from the hiker on.
    func setsOff(_ line: [Coordinate], ahead: [[Coordinate]]) -> SettingOff? {
        guard line.count >= 2, let first = ahead.first, first.count >= 2 else { return nil }
        let (line, next) = (TrailGraph.Edge(line), TrailGraph.Edge(first))
        // All of a loop is ahead until the hiker has left its start, from its first point on and not from where they are.
        let left = ahead.reduce(0) { $0 + TrailGraph.Edge($1).length }
        guard !isClosed || left < length - 1 else { return nil }
        let (far, step) = (min(Self.looks, line.length), min(Self.looks / 2, next.length))
        guard far >= Self.looks / 4, step >= Self.looks / 4 else { return nil }

        func offsets(_ place: Coordinate) -> [Double] { passes(near: place, within: Self.beside).map(\.offset) }
        let (begins, ends) = (offsets(line.point(at: 0)), offsets(line.point(at: far)))
        let nexts = offsets(next.point(at: step))
        var found = SettingOff()
        var isKnown = false
        for here in offsets(next.point(at: 0)) {
            for on in nexts.map({ along(here, $0) }) where abs(abs(on) - step) <= Self.beside {
                isKnown = true
                // The way back can begin a little further on: `ahead` is only as new as the last clear move.
                for begin in begins where abs(along(here, begin)) <= Self.lag {
                    for end in ends {
                        let way = along(begin, end) * (on < 0 ? -1 : 1)
                        if abs(way - far) <= Self.beside { found.isOnward = true }
                        if abs(way + far) <= Self.beside { found.isBackward = true }
                    }
                }
            }
        }
        guard isKnown else { return nil }
        /// Where it turns back on itself the two legs begin as one.
        func isTip(_ offset: Double) -> Bool {
            let sides = [offset - Self.beside, offset + Self.beside].map {
                path.point(at: isClosed ? $0 - ($0 / length).rounded(.down) * length : min(max($0, 0), length))
            }
            return sides[0].distance(to: sides[1]) <= Self.beside
        }
        found.isSure = begins.count == 1 && !isTip(begins[0]) && found.isOnward != found.isBackward
        return found
    }

    /// The course goes over all of a line at least twice, such as over the trail that leads to a loop and back. Two legs that only
    /// begin as one trail are not enough.
    func isWalkedTwice(_ line: [Coordinate]) -> Bool {
        guard line.count >= 2 else { return false }
        let line = TrailGraph.Edge(line)
        let begins = passes(near: line.point(at: 0), within: Self.beside)
        // Where it begins no other leg is close by, on which the hiker could be.
        guard begins.count > 1, begins.allSatisfy({ $0.distance <= Self.same }) else { return false }
        let steps = max(Int((line.length / (Self.looks / 2)).rounded(.up)), 2)
        let step = line.length / Double(steps)
        // Every leg has to go on along the course just as far as the line does. One that leaves it in between and comes back is longer.
        var legs = begins.flatMap { [(at: $0.offset, way: step), (at: $0.offset, way: -step)] }
        for i in 1...steps {
            let next = passes(near: line.point(at: step * Double(i)), within: Self.same).map(\.offset)
            legs = legs.reduce(into: []) { going, leg in
                guard let at = next.first(where: { abs(along(leg.at, $0) - leg.way) <= Self.same }) else { return }
                // Where a closed walk begins, and in a bend, one leg is found more than once.
                if going.contains(where: { $0.way == leg.way && abs(along($0.at, at)) <= Self.beside }) { return }
                going.append((at: at, way: leg.way))
            }
            guard legs.count > 1 else { return false }
        }
        return true
    }

    /// From one place on the course to another, m. A loop goes on over its beginning.
    private func along(_ from: Double, _ to: Double) -> Double {
        let way = to - from
        guard isClosed else { return way }
        return way - (way / length).rounded() * length
    }

    /// So far along both it looks, m, and a line this close to the course is on it.
    private static let looks = 40.0
    private static let beside = 10.0
    private static let lag = 60.0
    /// The same trail drawn twice is no further apart, m, and over one step no more than this longer or shorter.
    private static let same = 2 * TrailGraph.sameLine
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
