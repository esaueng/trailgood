import Foundation

/// Estimated heights along a way from its beginning to its end: the walk of a hike, a route, or a part of either.
///
/// It exists only where the height of all of it is known. All of it is in metres, along the way as `RouteCourse` measures
/// it. How much it climbs follows the same rule as the data's `climb_ft`: a height every 20 m, five of them averaged, and
/// ups and downs under 2 m ignored.
public struct ElevationProfile: Sendable, Hashable {
    /// How far apart the heights are at most, m, how many are averaged, and what is too small to count as a climb, m.
    private static let step = 20.0
    private static let smooth = 5
    private static let rise: Float = 2
    /// The same for whoever has heights from somewhere else.
    static let leastRise = Double(rise)

    /// A place on the way.
    public struct Point: Sendable, Hashable {
        /// From the beginning, m.
        public var distance: Double
        /// Above sea level, m.
        public var height: Double
    }

    /// How much a way goes up and down, m. Two parts of a way can be added.
    public struct Change: Sendable, Hashable {
        public var climb: Double
        public var descent: Double

        public init(climb: Double = 0, descent: Double = 0) { (self.climb, self.descent) = (climb, descent) }
        public static func + (a: Change, b: Change) -> Change {
            Change(climb: a.climb + b.climb, descent: a.descent + b.descent)
        }
        /// The same the other way.
        public var reversed: Change { Change(climb: descent, descent: climb) }
    }

    /// A stretch of the way with its slope from its beginning to its end.
    public struct Slope: Sendable, Hashable {
        public var from: Double
        public var to: Double
        /// Height for each metre walked. Negative when it goes down.
        public var grade: Double
    }

    /// How long the way is, m.
    public let length: Double
    public let lowest: Point
    public let highest: Point

    /// At even steps, both ends included.
    private let heights: [Float]
    /// How much the way has climbed and gone down until there.
    private let up: [Float]
    private let down: [Float]

    /// - Parameters:
    ///   - heights: At even steps along the way, both ends included.
    ///   - rise: What is too small to count as a climb, m. More for heights that are less exact.
    init?(heights: [Float], length: Double, rise: Float = Self.rise) {
        guard heights.count >= 2, length > 0, heights.allSatisfy(\.isFinite) else { return nil }
        (self.heights, self.length) = (heights, length)
        (up, down) = Self.changes(Self.smoothed(heights), rise: rise)
        let step = length / Double(heights.count - 1)
        func point(_ index: Int) -> Point { Point(distance: Double(index) * step, height: Double(heights[index])) }
        lowest = point(heights.indices.min { heights[$0] < heights[$1] } ?? 0)
        highest = point(heights.indices.min { heights[$0] > heights[$1] } ?? 0)
    }

    /// Nil when a part of `line` isn't on these trails, or its height is not known.
    init?(along line: [Coordinate], over trails: TrailHeights) {
        guard line.count >= 2 else { return nil }
        let edge = TrailGraph.Edge(line)
        guard edge.length > 0 else { return nil }
        let places = Self.places(along: edge, steps: max(Int((edge.length / Self.step).rounded(.up)), 1))
        guard let heights = trails.heights(at: places, along: line) else { return nil }
        self.init(heights: heights, length: edge.length)
    }

    private static func places(along edge: TrailGraph.Edge, steps: Int) -> [Coordinate] {
        var index = 1
        return (0...steps).map { step in
            let offset = edge.length * Double(step) / Double(steps)
            while index < edge.points.count - 1, edge.along[index] < offset { index += 1 }
            let (a, b) = (edge.points[index - 1], edge.points[index])
            let whole = edge.along[index] - edge.along[index - 1]
            let share = whole > 0 ? min(max((offset - edge.along[index - 1]) / whole, 0), 1) : 0
            return Coordinate(
                latitude: a.latitude + share * (b.latitude - a.latitude),
                longitude: a.longitude + share * (b.longitude - a.longitude))
        }
    }

    private static func smoothed(_ heights: [Float]) -> [Float] {
        heights.indices.map { index in
            let near = heights[max(0, index - smooth / 2)...min(heights.count - 1, index + smooth / 2)]
            return near.reduce(0, +) / Float(near.count)
        }
    }

    /// Goes from each turning point to the next. One is only where the way then goes at least `rise` the other way.
    private static func changes(_ heights: [Float], rise: Float) -> (up: [Float], down: [Float]) {
        var turns: [Int] = []
        var (low, high) = (0, 0)
        /// Nil until the way has gone anywhere.
        var isRising: Bool?
        for index in heights.indices {
            if heights[index] < heights[low] { low = index }
            if heights[index] > heights[high] { high = index }
            if isRising != true, heights[index] - heights[low] >= rise {
                turns.append(low)
                (isRising, high) = (true, index)
            } else if isRising != false, heights[high] - heights[index] >= rise {
                turns.append(high)
                (isRising, low) = (false, index)
            }
        }
        guard let isRising else {
            let none = [Float](repeating: 0, count: heights.count)
            return (none, none)
        }
        turns.append(isRising ? high : low)
        var up = [Float](repeating: 0, count: heights.count)
        var down = up
        for (from, to) in zip(turns, turns.dropFirst()) {
            let goesUp = heights[to] > heights[from]
            var most: Float = 0
            for index in from + 1...to {
                most = max(most, goesUp ? heights[index] - heights[from] : heights[from] - heights[index])
                up[index] = up[from] + (goesUp ? most : 0)
                down[index] = down[from] + (goesUp ? 0 : most)
            }
        }
        for index in turns[turns.count - 1]..<heights.count {
            (up[index], down[index]) = (up[turns[turns.count - 1]], down[turns[turns.count - 1]])
        }
        return (up, down)
    }

    // MARK: What it says

    /// Of the whole way.
    public var change: Change { change(from: 0, to: length) }
    public var climb: Double { change.climb }
    public var descent: Double { change.descent }

    /// The same way walked from its end to its beginning.
    public var reversed: ElevationProfile { ElevationProfile(heights: heights.reversed(), length: length) ?? self }

    /// The height at a distance from the beginning, m. Before the beginning it is that of the beginning, and so at the end.
    public func height(at distance: Double) -> Double { value(heights, at: distance) }

    /// How much it goes up and down from one distance to another. When `to` is the smaller one, for someone who walks the
    /// way backwards. Quick enough for every fix.
    public func change(from: Double, to: Double) -> Change {
        guard from <= to else { return change(from: to, to: from).reversed }
        return Change(
            climb: value(up, at: to) - value(up, at: from), descent: value(down, at: to) - value(down, at: from))
    }

    /// Only the way from one distance to another, such as what is still ahead. When `to` is the smaller one it goes
    /// backwards. What it climbs can differ a little from `change(from:to:)`, as it knows nothing of the rest. Nil when
    /// there is nothing between them.
    public func part(from: Double, to: Double) -> ElevationProfile? {
        let (start, end) = (min(max(min(from, to), 0), length), min(max(from, to), length))
        guard end > start else { return nil }
        let steps = max(Int(((end - start) / Self.step).rounded(.up)), 1)
        let heights = (0...steps).map { Float(height(at: start + (end - start) * Double($0) / Double(steps))) }
        return ElevationProfile(heights: from <= to ? heights : heights.reversed(), length: end - start)
    }

    /// The same walk as somebody walks it.
    ///
    /// - Parameters:
    ///   - start: Where they begin, m. Before the beginning or past the end it goes on from the other one when that is the same
    ///     place, and else begins there.
    ///   - distance: How far they go, m.
    ///   - isForward: Not the other way round.
    ///   - isClosed: It ends where it begins.
    func walked(from start: Double, for distance: Double, isForward: Bool, isClosed: Bool) -> ElevationProfile? {
        guard distance > 0 else { return nil }
        let steps = max(Int((distance / Self.step).rounded(.up)), 1)
        let heights = (0...steps).map { step in
            let gone = distance * Double(step) / Double(steps)
            var place = isForward ? start + gone : start - gone
            if isClosed, !(0...length).contains(place) { place -= (place / length).rounded(.down) * length }
            return Float(height(at: place))
        }
        return ElevationProfile(heights: heights, length: distance)
    }

    /// The steepest stretch about this long, m, up or down. All of a shorter way.
    public func steepest(over stretch: Double = 100) -> Slope {
        let step = length / Double(heights.count - 1)
        let steps = min(max(Int((stretch / step).rounded()), 1), heights.count - 1)
        let first =
            (0..<heights.count - steps).max {
                abs(heights[$0 + steps] - heights[$0]) < abs(heights[$1 + steps] - heights[$1])
            } ?? 0
        return Slope(
            from: Double(first) * step, to: Double(first + steps) * step,
            grade: Double(heights[first + steps] - heights[first]) / (Double(steps) * step))
    }

    /// At most `count` points to draw it with, in order. The beginning, the end and, from four on, the lowest and the
    /// highest are among them.
    public func points(_ count: Int) -> [Point] {
        let step = length / Double(heights.count - 1)
        func point(_ index: Int) -> Point { Point(distance: Double(index) * step, height: Double(heights[index])) }
        guard heights.count > max(count, 2) else { return heights.indices.map(point) }
        let last = heights.count - 1
        // The lowest and the highest of each piece, so that no hill is lost.
        let pieces = max(count - 2, 0) / 2
        var points = [point(0)]
        for piece in 0..<pieces {
            let part = 1 + piece * (last - 1) / pieces..<1 + (piece + 1) * (last - 1) / pieces
            guard let low = part.min(by: { heights[$0] < heights[$1] }),
                let high = part.min(by: { heights[$0] > heights[$1] })
            else { continue }
            points.append(point(min(low, high)))
            if low != high { points.append(point(max(low, high))) }
        }
        return points + [point(last)]
    }

    private func value(_ values: [Float], at distance: Double) -> Double {
        let at = min(max(distance / length, 0), 1) * Double(values.count - 1)
        let index = min(Int(at), values.count - 2)
        return Double(values[index]) + (at - Double(index)) * Double(values[index + 1] - values[index])
    }
}

// MARK: Of a hike

extension Hike {
    /// Along its `course`: the route chosen on it, or its walk when there is only one way to walk that, there and back where
    /// that is the walk. Nil when there is no such walk, or not all of its heights are known. It takes a moment, so not in
    /// the middle of drawing.
    public var elevation: ElevationProfile? { course.flatMap(elevation) }

    /// Along a course on these trails. Its distances are those along the course.
    public func elevation(along course: RouteCourse) -> ElevationProfile? { elevation(along: course.path.points) }

    /// Along a line on these trails, such as each part of `HikeTracker.ahead`. Nil when not all of its heights are known.
    public func elevation(along line: [Coordinate]) -> ElevationProfile? {
        heights.flatMap { ElevationProfile(along: line, over: $0) }
    }

    /// How high and how hilly its trails are, for a hike without one walk. Nil when the height of any of them is not known,
    /// and with a route chosen, as it is about all trails here.
    public var relief: Relief? { route == nil ? heights?.relief : nil }
}

extension TrailNetwork {
    /// Along a line over these trails, such as a route that is being built. Nil when not all of its heights are known.
    public func elevation(along line: [Coordinate]) -> ElevationProfile? {
        TrailHeights(of: hikes).flatMap { ElevationProfile(along: line, over: $0) }
    }
}
