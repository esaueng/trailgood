import Foundation
import WaterKit

/// Where a walk could be left for another trail we know, and what to do there to stay on it. Worked out once for each walk,
/// from the lines alone.
///
/// It looks at a junction as somebody who comes to it does: at the trails that lead away from it, some 100 ft out, and not at
/// the first few feet of their lines, which are no surer than the lines themselves. Whatever isn't clear that way is
/// `look`: a wrong hand sends somebody the wrong way.
public struct Turns: Sendable {
    public enum Way: Sendable, Hashable {
        case left, right, keepLeft, keepRight, straight
        /// Back the same way, where a walk there and back is furthest out.
        case around
        /// The way goes on here, but words could be taken for another one.
        case look

        public enum Hand: Sendable, Hashable { case left, right }
        public var hand: Hand? {
            switch self {
            case .left, .keepLeft: .left
            case .right, .keepRight: .right
            case .straight, .around, .look: nil
            }
        }
    }

    /// Several junctions a few steps apart are one.
    struct Junction: Sendable, Hashable {
        /// Where along the walk it begins and ends, m, in the direction in which that is walked. It can lie over the place where
        /// the walk begins, and then begins below 0.
        var from: Double
        var to: Double
        /// Nil where nobody would leave the walk by mistake, and where a closed part is close.
        var way: Way?
        /// The name of the trail that comes next, where that is another one.
        var onto: String?
        /// Which way the walk comes to it and leaves it, degrees true.
        var comes = 0.0
        var leaves = 0.0
        var place: Coordinate
    }

    /// In the order in which they come, for the walk as it is drawn and for the other way round.
    let forward: [Junction]
    let backward: [Junction]
    private let isThereAndBack: Bool

    /// Degrees, for the squares along the walk in which the trails count: some 500 ft to each side at least.
    static let corridor = 0.002

    /// - Parameters:
    ///   - hikes: All whose trails can come near the walk, with their closures.
    ///   - closed: What else is known to be closed on it.
    init(along course: RouteCourse, among hikes: [Hike], closed: [[Coordinate]] = []) {
        // A trail across the state only matters where it comes by.
        let corridor = Corridor([course.path.points], size: Self.corridor)
        func near(_ lines: [[Coordinate]]) -> [[Coordinate]] {
            lines.flatMap { line in
                zip(line, line.dropFirst()).split { !corridor.meets([$0, $1]) }.compactMap { part in
                    part.first.map { [$0.0] + part.map(\.1) }
                }
            }
        }
        let graph = TrailGraph(
            owned: hikes.enumerated().flatMap { index, hike in near(hike.lines).map { (index, $0) } },
            closed: hikes.enumerated().flatMap { index, hike in
                near(hike.isShut ? hike.lines : hike.lines(.closed)).map { (index, $0) }
            } + near(closed).map { (-1, $0) })
        self.init(along: course, on: graph, names: hikes.map(\.name))
    }

    init(along course: RouteCourse, on graph: TrailGraph, names: [String]) {
        let search = TurnSearch(course, graph, names)
        let places = search.places()
        forward = search.junctions(at: places, isForward: true)
        isThereAndBack = course.kind == .thereAndBack
        backward = isThereAndBack ? [] : search.junctions(at: places, isForward: false)
    }

    /// In the direction in which the hiker walks it. There and back has only one.
    func list(isForward: Bool) -> [Junction] { isForward || isThereAndBack ? forward : backward }
}

/// Finds them. Only while they are worked out.
private struct TurnSearch {
    let course: RouteCourse
    let graph: TrailGraph
    let names: [String]
    /// Every edge near the walk.
    private let near: [Int]
    private let index: AreaIndex
    /// Edges that leave the walk and are soon on it again, never far from it: most often the same path from another map.
    private let beside: Set<Int>

    /// How far out it looks at the trails that lead away, m. One says what to do, and that has to hold at all of them. The
    /// far one only sees two trails that part slowly.
    private static let looks = (all: [20.0, 25, 30, 35, 40, 45], main: 30.0, far: 60.0)
    /// A trail within this of the walk, as a part of how far out it looks, is the walk or the same path drawn again: 23°.
    private static let same = 0.4
    /// This close to the walk a trail comes to it, m, and from this far on it has left it.
    private static let on = 10.0
    private static let off = 25.0
    /// Two lines without a junction cross when they come this close, m. Bends of a winding trail are hardly further apart than
    /// its lines are out.
    private static let touch = 4.0
    /// Another trail this close to a junction can be taken for one that begins there, m.
    private static let isSeen = 20.0
    /// Two junctions closer than this are one, m, and no more of them than this together.
    private static let apart = 25.0
    private static let widest = 35.0
    /// DESIGN.md: no direction within 100 ft of a closed part, m.
    private static let closed = 30.5
    /// So far to the other side of its hand, m, and so soon after the junction, the walk goes another way at first.
    private static let hook = (aside: 4.0, within: 20.0)
    /// A way out and back shorter than this is only how the lines are drawn, m.
    private static let leastSpur = 30.0

    init(_ course: RouteCourse, _ graph: TrailGraph, _ names: [String]) {
        (self.course, self.graph, self.names) = (course, graph, names)
        index = AreaIndex(graph.edges.map(\.bounds))
        let around = Bounds(course.path.points)
        near = graph.edges.indices.filter { graph.edges[$0].bounds.meets(around, margin: Self.looks.far) }
        beside = Set(
            near.filter { i in
                let edge = graph.edges[i]
                guard edge.length <= 500 else { return false }
                let steps = stride(from: 0, through: 1, by: min(10 / edge.length, 0.25))
                func distances(_ from: Double, _ to: Double) -> [Double] {
                    steps.map {
                        edge.point(at: $0 * edge.length).distance(to: course.path.point(at: from + $0 * (to - from)))
                    }
                }
                let (from, to) = (edge.ends[0], edge.ends[1])
                return course.passes(near: from, within: Self.on).contains { from in
                    course.passes(near: to, within: Self.on).contains { to in
                        guard abs(abs(from.offset - to.offset) - edge.length) <= 20 + 0.3 * edge.length else {
                            return false
                        }
                        let away = distances(from.offset, to.offset)
                        return away.allSatisfy { $0 <= 1.4 * Self.off } && away.contains { $0 > Self.touch }
                    }
                }
            })
    }

    // MARK: Where they are

    struct Place { var offset: Double; var isAround = false }

    /// All places along the walk where another trail comes to it, or it turns back.
    func places() -> [Place] {
        var offsets: [Double] = []
        func note(_ place: Coordinate, within reach: Double) {
            offsets += course.passes(near: place, within: reach).map(\.offset)
        }
        let nodes = Set(near.flatMap { [graph.edges[$0].from, graph.edges[$0].to] })
        var isNoted: Set<Int> = []
        for node in nodes where graph.leaving[node].count >= 3 {
            let place = place(of: node)
            if course.passes(near: place, within: Self.on).isEmpty { continue }
            isNoted.insert(node)
            note(place, within: Self.on)
        }
        // Two maps can draw one path a little apart, and then no junction says where one of them leaves it.
        for i in near {
            let edge = graph.edges[i]
            for isForward in [true, false] {
                if let place = parting(from: edge, isForward: isForward, isNoted: isNoted) {
                    note(place, within: Self.on)
                }
            }
        }
        let back = turningBack()
        // Around the far end of there and back it always does.
        for (offset, place) in meetingItself() where !back.contains(where: { abs($0 - offset) < 3 * Self.off }) {
            note(place, within: Self.on)
        }
        return (offsets.map { Place(offset: $0) } + back.map { Place(offset: $0, isAround: true) })
            .sorted { $0.offset < $1.offset }
    }

    private func place(of node: Int) -> Coordinate {
        let stretch = graph.leaving[node][0]
        let edge = graph.edges[stretch.edge]
        return edge.ends[stretch.isForward ? 0 : 1]
    }

    /// Where a trail that has come along the walk, or over it, leaves it for good. Nil when it doesn't, or a junction says so.
    /// One that only comes close is no place to leave the walk.
    private func parting(from edge: TrailGraph.Edge, isForward: Bool, isNoted: Set<Int>) -> Coordinate? {
        let count = max(1, Int((edge.length / 5).rounded(.up)))
        func offset(_ step: Int) -> Double {
            let there = edge.length * Double(step) / Double(count)
            return isForward ? there : edge.length - there
        }
        var beside: [(offset: Double, distance: Double)] = []
        for step in 0...count {
            let place = edge.point(at: offset(step))
            let distance = course.passes(near: place, within: Self.off).map(\.distance).min() ?? .infinity
            if distance <= Self.off {
                beside.append((offset(step), distance))
                continue
            }
            defer { beside = [] }
            guard let least = beside.map(\.distance).min(),
                least <= Self.touch || beside.count { $0.distance <= Self.on } >= 8,
                // The last place where it was as close as before.
                let near = beside.suffix(13).map(\.distance).min(),
                let left = beside.last(where: { $0.distance <= max(near, least) + 2 })
            else { continue }
            let begins = isForward ? edge.from : edge.to
            if abs(left.offset - offset(0)) <= Self.off, isNoted.contains(begins) { continue }
            return edge.point(at: left.offset)
        }
        return nil
    }

    /// Where the walk comes to a part of itself, or leaves that: it can all be one line, and then no junction is there.
    private func meetingItself() -> [(offset: Double, place: Coordinate)] {
        let length = course.length
        var was: Bool?
        return stride(from: 0, through: length, by: 5).compactMap { offset in
            let place = course.path.point(at: offset)
            let isTwice = course.passes(near: place, within: Self.touch).contains {
                let apart = abs($0.offset - offset)
                return (course.isClosed ? min(apart, length - apart) : apart) > 2 * Self.off
            }
            defer { was = isTwice }
            return isTwice == was ?? isTwice ? nil : (offset, place)
        }
    }

    /// Where the walk goes back the way it came.
    private func turningBack() -> [Double] {
        var found: [Double] = []
        let (path, length) = (course.path, course.length)
        for (i, offset) in path.along.enumerated().dropFirst().dropLast() {
            guard offset >= Self.leastSpur, length - offset >= Self.leastSpur else { continue }
            let turn = TrailGraph.turn(
                from: path.points[i - 1].bearing(to: path.points[i]), to: path.points[i].bearing(to: path.points[i + 1])
            )
            guard abs(turn) > 150 else { continue }
            let isSame = [10.0, 20, Self.leastSpur].allSatisfy {
                path.point(at: offset - $0).distance(to: path.point(at: offset + $0)) <= 3
            }
            if isSame { found.append(offset) }
        }
        if course.kind == .thereAndBack, !found.contains(where: { abs($0 - length / 2) < Self.leastSpur }) {
            found.append(length / 2)
        }
        return found
    }

    // MARK: What to do there

    func junctions(at places: [Place], isForward: Bool) -> [Turns.Junction] {
        let length = course.length
        let places =
            isForward ? places : places.reversed().map { Place(offset: length - $0.offset, isAround: $0.isAround) }
        var groups: [[Place]] = []
        for place in places {
            if let last = groups.last?.last, let first = groups.last?.first,
                place.offset - last.offset <= Self.apart, place.offset - first.offset <= Self.widest
            {
                groups[groups.count - 1].append(place)
            } else {
                groups.append([place])
            }
        }
        // Around the place where the line of a loop begins and ends.
        if course.isClosed, groups.count > 1, let first = groups.first?.first, let last = groups.last?.last,
            first.offset + length - last.offset <= Self.apart
        {
            let end = groups.removeLast().map { Place(offset: $0.offset - length, isAround: $0.isAround) }
            groups[0] = end + groups[0]
        }
        let walk = Walk(course: course, isForward: isForward)
        return groups.compactMap { junction(at: $0, on: walk) }
    }

    /// The walk in the direction in which it is walked.
    struct Walk {
        let course: RouteCourse
        let isForward: Bool

        func point(_ offset: Double) -> Coordinate {
            let length = course.length
            var offset = isForward ? offset : length - offset
            if course.isClosed { offset = offset < 0 ? offset + length : offset > length ? offset - length : offset }
            return course.path.point(at: offset)
        }

        /// Where it is so far from `middle` for the first time, m, from `offset` on or back from there, and how far along it that is.
        func leaves(_ middle: Coordinate, by reach: Double, from offset: Double, isBack: Bool) -> (
            place: Coordinate, way: Double
        )? {
            var last: (place: Coordinate, way: Double)?
            for step in stride(from: 0, through: 3 * reach, by: 2) {
                let place = offset + (isBack ? -step : step)
                guard course.isClosed || (0...course.length).contains(place) else { return nil }
                last = (point(place), step)
                if point(place).distance(to: middle) >= reach { break }
            }
            return last
        }
    }

    private func junction(at group: [Place], on walk: Walk) -> Turns.Junction? {
        guard let first = group.first?.offset, let last = group.last?.offset else { return nil }
        if let turn = group.first(where: \.isAround)?.offset {
            // First into another trail, and back out of it.
            let isPlain = group.allSatisfy { $0.isAround || abs($0.offset - turn) <= 12 }
            let place = walk.point(turn)
            let comes = walk.point(turn - Self.looks.main).bearing(to: place)
            return Turns.Junction(
                from: isPlain ? turn : first, to: turn, way: isClosed(near: place) ? nil : isPlain ? .around : .look,
                comes: comes, leaves: place.bearing(to: walk.point(turn + Self.looks.main)), place: place)
        }
        let middle = walk.point((first + last) / 2)
        let half = (last - first) / 2
        // From its middle, and from its edge.
        let sights = (Self.looks.all + (half > 2 ? Self.looks.all.map { $0 + half } : [])).map {
            sight(from: middle, $0, first, last, on: walk)
        }
        // At an end of a walk it doesn't go on.
        guard let main = sight(from: middle, half + Self.looks.main, first, last, on: walk) else { return nil }
        var way = Self.way(main)
        let far = sight(from: middle, half + Self.looks.far, first, last, on: walk)
        if let far {
            // Two that part so slowly that close up they are still one.
            let isSlow =
                far.others.count > main.others.count
                && far.others.contains { b in
                    abs(TrailGraph.turn(from: far.on, to: b)) < 45
                        && !main.others.contains { abs(TrailGraph.turn(from: $0, to: b)) < 40 }
                }
            if isSlow {
                let there = Self.way(far)
                way = (way == nil || way == .straight) && [.keepLeft, .keepRight].contains(there) ? there : .look
            }
        }
        let others = sights.compactMap(\.self) + [far].compactMap(\.self)
        guard others.contains(where: { !$0.others.isEmpty }) else { return nil }
        // Round a bend before the next one is seen, or after it, a hand is soon the other one.
        if way != nil, main.isWinding || sights.contains(where: { $0?.isWinding ?? false }) { way = .look }
        if let word = way, sights.contains(where: { !($0?.fits(word) ?? true) }) { way = .look }
        if let hand = way?.hand, others.contains(where: { Self.way($0)?.hand.map { $0 != hand } ?? false }) {
            way = .look
        }
        if let hand = way?.hand, hooks(away: hand, from: first, to: last, main, on: walk) { way = .look }
        // Not straight from one to the next.
        if last - first > 10, way != nil {
            let (a, b) = (walk.point(first), walk.point(last))
            if stride(from: first, through: last, by: 3).contains(where: { walk.point($0).distance(to: [a, b]) > 8 }) {
                way = .look
            }
        }
        if way != nil, isClosed(near: middle, half) { way = nil }
        return Turns.Junction(
            from: first, to: last, way: way, onto: way == nil ? nil : name(before: first, after: last, on: walk),
            comes: main.comes, leaves: main.comes + main.on, place: middle)
    }

    /// Whether the walk first goes to the other side than its hand, as where a line has a hook at its junction. Some 100 ft out that
    /// isn't seen any more, but whoever stands there does see it.
    private func hooks(
        away hand: Turns.Way.Hand, from first: Double, to last: Double, _ sight: Sight, on walk: Walk
    ) -> Bool {
        let from = walk.point(first)
        // At a fork the way itself can go a little to the other side.
        let aside = hand == .left ? max(sight.on, 0) : min(sight.on, 0)
        // `comes` leads to the middle of the junction, and that can already be on the hook.
        let ahead = aside == 0 ? walk.point(first - Self.looks.main).bearing(to: from) : sight.comes + aside
        return stride(from: first, through: last + Self.hook.within, by: 1).contains { offset in
            let place = walk.point(offset)
            let turn = TrailGraph.turn(from: ahead, to: from.bearing(to: place))
            let right = from.distance(to: place) * sin(turn * .pi / 180)
            return (hand == .left ? right : -right) >= Self.hook.aside
        }
    }

    /// The trails that lead away from a junction, as degrees from straight on.
    struct Sight {
        /// Degrees true.
        var comes: Double
        /// The walk.
        var on: Double
        var others: [Double]
        /// Those that only come by. They may well meet here, and the lines don't say so.
        var strays: [Double]
        /// The walk doesn't go straight out of the circle.
        var isWinding: Bool

        /// Whether who does what the word says is on the walk after that, and on nothing else that is drawn here.
        func fits(_ way: Turns.Way) -> Bool {
            let others = (others + strays).filter { abs($0) < 150 }
            return switch way {
            case .left: on < -25 && !others.contains { $0 < -25 }
            case .right: on > 25 && !others.contains { $0 > 25 }
            case .keepLeft: abs(on) < 65 && !others.contains { $0 < on && $0 > -120 }
            case .keepRight: abs(on) < 65 && !others.contains { $0 > on && $0 < 120 }
            case .straight: abs(on) < 30 && !others.contains { abs($0) < 25 }
            case .around, .look: true
            }
        }
    }

    private static func way(_ sight: Sight) -> Turns.Way? {
        let on = sight.on
        // What joins from behind is no way on.
        let others = sight.others.filter { abs($0) < 150 }
        guard !others.isEmpty else { return abs(on) >= 165 && !sight.others.isEmpty ? .look : nil }
        if abs(on) >= 165 { return .look }
        if abs(on) >= 50 {
            let isLeft = on < 0
            // More than one goes to that side, and nobody can tell which is meant.
            if others.contains(where: { abs($0) >= 25 && ($0 < 0) == isLeft }) { return .look }
            return isLeft ? .left : .right
        }
        // Those that could be taken for the way.
        let like = others.filter { abs($0) < max(60, abs(on) + (abs(on) < 35 ? 40 : 60)) }
        guard !like.isEmpty else { return nil }
        if like.contains(where: { abs($0 - on) < 20 }) { return .look }
        if abs(on) <= 15, like.allSatisfy({ abs($0) >= 40 }) { return .straight }
        // Neither with one more that goes off to that side.
        if others.allSatisfy({ $0 > on || $0 < -120 }) { return on <= 20 ? .keepLeft : .look }
        if others.allSatisfy({ $0 < on || $0 > 120 }) { return on >= -20 ? .keepRight : .look }
        return .look
    }

    /// Nil where the walk ends before that.
    private func sight(
        from middle: Coordinate, _ reach: Double, _ first: Double, _ last: Double, on walk: Walk
    ) -> Sight? {
        guard let from = walk.leaves(middle, by: reach, from: first, isBack: true),
            let to = walk.leaves(middle, by: reach, from: last, isBack: false)
        else { return nil }
        let isWinding = [from.way, to.way].contains { $0 > 1.4 * reach }
        let (start, end) = (from.place, to.place)
        let comes = start.bearing(to: middle)
        func turn(_ place: Coordinate) -> Double { TrailGraph.turn(from: comes, to: middle.bearing(to: place)) }
        func turns(_ exits: [Coordinate]) -> [Double] {
            exits.filter { $0.distance(to: start) > Self.same * reach && $0.distance(to: end) > Self.same * reach }
                .map(turn)
        }
        let exits = exits(from: middle, reach, first, last, on: walk)
        return Sight(
            comes: comes, on: turn(end), others: turns(exits.met), strays: turns(exits.strays), isWinding: isWinding)
    }

    /// Where the trails that meet here are so far away from it, and those that only come by.
    private func exits(
        from middle: Coordinate, _ reach: Double, _ first: Double, _ last: Double, on walk: Walk
    ) -> (met: [Coordinate], strays: [Coordinate]) {
        struct Part {
            var points: [Coordinate]
            var exits: [Coordinate]
            var nodes: [Int]
            var isBeside: Bool
        }
        var parts: [Part] = []
        for i in index.near(Bounds([middle]), margin: reach) {
            let (edge, isBeside) = (graph.edges[i], beside.contains(i))
            var part: Part?
            let inside = edge.points.map { $0.distance(to: middle) <= reach }
            /// Between a place inside and one outside.
            func border(_ a: Coordinate, _ b: Coordinate) -> Coordinate {
                var (a, b) = (a, b)
                for _ in 0..<12 {
                    let half = Coordinate(
                        latitude: (a.latitude + b.latitude) / 2, longitude: (a.longitude + b.longitude) / 2)
                    if half.distance(to: middle) <= reach { a = half } else { b = half }
                }
                return a
            }
            for (j, point) in edge.points.enumerated() {
                if j > 0, !inside[j - 1], !inside[j] {
                    // Both ends of a long straight piece can be outside.
                    let piece = TrailGraph.Edge([edge.points[j - 1], point])
                    if let near = piece.nearest(to: middle, within: reach - 0.5) {
                        let ends = [border(near.point, edge.points[j - 1]), border(near.point, point)]
                        parts.append(
                            Part(points: [ends[0], near.point, ends[1]], exits: ends, nodes: [], isBeside: isBeside))
                    }
                }
                if inside[j] {
                    if part == nil {
                        part = Part(points: [], exits: [], nodes: [], isBeside: isBeside)
                        if j == 0 {
                            part?.nodes.append(edge.from)
                        } else {
                            let exit = border(point, edge.points[j - 1])
                            part?.points.append(exit)
                            part?.exits.append(exit)
                        }
                    }
                    part?.points.append(point)
                    if j == edge.points.count - 1 { part?.nodes.append(edge.to) }
                } else if var done = part {
                    let exit = border(edge.points[j - 1], point)
                    done.points.append(exit)
                    done.exits.append(exit)
                    parts.append(done)
                    part = nil
                }
            }
            if let part { parts.append(part) }
        }
        // Those that touch the walk right here, and what goes on from them, but for the same path from another map. Not over a junction further along the walk.
        let here = stride(from: first - 6, through: last + 6, by: 3).map(walk.point)
        func isHere(_ place: Coordinate) -> Bool { here.contains { $0.distance(to: place) <= Self.on } }
        var isMet = parts.map { part in
            part.points.count > 1 && !part.isBeside ? here.contains { $0.distance(to: part.points) <= Self.on } : false
        }
        var open = Set(parts.indices.filter { isMet[$0] }.flatMap { parts[$0].nodes })
        var done: Set<Int> = []
        while let node = open.popFirst() {
            guard done.insert(node).inserted else { continue }
            let place = place(of: node)
            guard isHere(place) || course.passes(near: place, within: Self.on).isEmpty else { continue }
            for i in parts.indices where !isMet[i] && !parts[i].isBeside && parts[i].nodes.contains(node) {
                isMet[i] = true
                open.formUnion(parts[i].nodes)
            }
        }
        let strays = parts.indices.filter { i in
            !isMet[i] && parts[i].points.count > 1
                && here.contains { $0.distance(to: parts[i].points) <= Self.isSeen }
        }
        return (parts.indices.filter { isMet[$0] }.flatMap { parts[$0].exits }, strays.flatMap { parts[$0].exits })
    }

    private func isClosed(near place: Coordinate, _ half: Double = 0) -> Bool {
        graph.hasClosed && graph.nearest(to: place, closed: true)?.distance ?? .infinity <= Self.closed + half
    }

    /// Whose trail comes next, when it is somebody else's than before, and only one's.
    private func name(before first: Double, after last: Double, on walk: Walk) -> String? {
        func owners(_ offset: Double) -> Set<Int> {
            let place = walk.point(offset)
            return index.near(Bounds([place]), margin: 3).reduce(into: Set()) {
                let edge = graph.edges[$1]
                if edge.nearest(to: place, within: 3) != nil { $0.formUnion(edge.owners) }
            }
        }
        let next = owners(last + 20).intersection(owners(last + 60))
        guard next.count == 1, let one = next.first, names.indices.contains(one),
            !owners(first - 20).contains(one)
        else { return nil }
        return names[one]
    }
}

/// The next turn, for the hiker to see and be told of.
public struct NextTurn: Sendable, Hashable {
    public var way: Turns.Way
    /// Along the walk, m.
    public var distance: Double
    /// The name of the trail that comes next, where that is another one.
    public var onto: String?
    public var place: Coordinate

    public init(way: Turns.Way, distance: Double, onto: String? = nil, place: Coordinate) {
        (self.way, self.distance, self.onto, self.place) = (way, distance, onto, place)
    }

    /// Nearer than this, m, it is here, as far as GPS can tell.
    public static let here = 20.0
    public var isHere: Bool { distance <= Self.here }
    /// Nearer than this, m, it is the next thing to do.
    public static let near = 100.0
    public var isNear: Bool { distance <= Self.near }
}

/// Follows a hiker from turn to turn. It only reads what the tracker knows, and changes nothing there.
public struct TurnGuide: Sendable {
    struct Config: Sendable {
        /// Less accurate fixes give no direction, m.
        var maximumAccuracy = 20.0
        /// It is on the screen from this far on, m: half a mile.
        var shownFrom = 804.7
        /// So long before the turn the hiker is told of it, s, and not nearer or further away than this, m.
        var toldBefore = 20.0
        var toldWithin = 30.0...80.0
        /// The far end of there and back is told this much further before it, m.
        var aroundEarlier = 25.0
        /// A turn so far away, m, that the hiker comes by it again.
        var forgottenAfter = 200.0
        /// While the hiker walks, a fix says for so long, s, where they are. GPS only counts as lost much later.
        var freshFor = 8.0
        /// Facing further than this from the way the walk comes to a junction, degrees, nobody can use a hand there, and from less
        /// than the other one on they can again.
        var facesAway = (from: 60.0, until: 45.0)
        /// The same junction in other `Turns` is no further away than this, m.
        var same = 25.0
    }

    /// What it reads of a tracker. It is small, so that many can be kept.
    fileprivate struct Moment {
        let course: RouteCourse
        let spots: [HikeTracker.Spot]
        let left: Double
        let fix: GPSFix
        let heading: Double?
        let isUnderWay: Bool

        /// How much has to speak against any other place on the walk, m.
        private static let sureBy = 40.0

        /// Nil whenever nobody may be led along the walk.
        /// - Parameter newest: When the last fix was, also when it was too poor for the tracker. The one before says nothing any more then.
        init?(_ tracker: HikeTracker, newest: Double? = nil) {
            guard let walk = tracker.spotsOnWalk(sureBy: Self.sureBy), let fix = tracker.lastFix, let left = walk.left,
                newest ?? fix.t <= fix.t, fix.horizontalAccuracy ?? .infinity <= Config().maximumAccuracy
            else { return nil }
            (course, spots, self.left, self.fix) = (walk.course, walk.spots, left, fix)
            heading = tracker.isWalking ? tracker.heading : nil
            isUnderWay = tracker.progress?.isUnderWay ?? false
        }
    }

    /// The last stretch of a saved hike. Followed again, it says what the hiker has been told: when that was depends on how fast they
    /// were, and the last fix alone no longer knows.
    public struct LastStretch: Sendable {
        /// Far more than a turn is remembered for, and little enough to go through at once.
        private static let most = 1200
        private let start: Double
        fileprivate private(set) var moments: [Moment] = []

        /// - Parameter times: Of all fixes of the hike.
        public init(of times: some BidirectionalCollection<Double>) {
            start = times.suffix(Self.most).first ?? .infinity
        }

        /// Call after each fix.
        public mutating func note(_ tracker: HikeTracker, at time: Double) {
            guard time >= start, let moment = Moment(tracker, newest: time) else { return }
            moments.append(moment)
        }
    }

    /// One of `forward` or `backward`.
    private struct Key: Hashable, Sendable {
        var isForward: Bool
        var index: Int
    }

    /// A turn with how long its junction is, m.
    private typealias Next = (turn: NextTurn, key: Key, wide: Double, comes: Double)

    private let turns: Turns
    private let config = Config()
    /// What to show now.
    public private(set) var next: NextTurn?
    private var nextKey: Key?
    /// Which way the walk comes to it, degrees true.
    private var comes = 0.0
    /// The hiker stands and faces elsewhere, so that they could take a hand there for another trail.
    private var facesAwayFrom: Key?
    /// It is time to tell the hiker of `next`.
    public private(set) var isDue = false
    private var told: Set<Key> = []
    private var toldLast: Key?
    /// The hiker was told of a turn and hasn't come past it yet.
    public var isAwaited: Bool { toldLast != nil }
    private var passed: Set<Key> = []

    /// - Parameters:
    ///   - before: The one until now, when the turns were worked out anew during a hike. What it has told isn't told again.
    ///   - stretch: Of a hike that goes on. The hiker was told of every turn that was due there.
    public init(_ turns: Turns, after before: TurnGuide? = nil, since stretch: LastStretch? = nil) {
        self.turns = turns
        if let before {
            told = Set(before.told.compactMap { same($0, in: before.turns) })
            passed = Set(before.passed.compactMap { same($0, in: before.turns) })
            toldLast = before.toldLast.flatMap { same($0, in: before.turns) }
        }
        for moment in stretch?.moments ?? [] {
            follow(moment)
            if isDue { tell() }
        }
        forgetNext()
    }

    /// The same place on the walk, walked in the same direction.
    private func same(_ key: Key, in old: Turns) -> Key? {
        let (was, list) = (old.list(isForward: key.isForward), turns.list(isForward: key.isForward))
        guard was.indices.contains(key.index) else { return nil }
        let junction = was[key.index]
        func away(_ i: Int) -> Double { abs(list[i].from - junction.from) }
        return list.indices.filter {
            away($0) <= config.same && list[$0].place.distance(to: junction.place) <= config.same
        }.min { away($0) < away($1) }.map { Key(isForward: key.isForward, index: $0) }
    }

    /// The hiker was told, or doesn't want to be.
    public mutating func tell() {
        if let nextKey { (toldLast, _) = (nextKey, told.insert(nextKey)) }
        isDue = false
    }

    /// The hiker couldn't be told of the last one after all. While there still is time they are.
    public mutating func takeBack() {
        if let toldLast { told.remove(toldLast) }
        toldLast = nil
    }

    private mutating func forgetNext() { (next, nextKey, isDue) = (nil, nil, false) }

    /// Call after each fix, and whenever the tracker has noticed something else.
    /// - Parameter newest: When the last fix was, also when it was too poor for the tracker. The one before says nothing any more then.
    public mutating func follow(_ tracker: HikeTracker, newest: Double? = nil) {
        guard let moment = Moment(tracker, newest: newest) else { return forgetNext() }
        follow(moment)
    }

    /// Until when `next` may be shown if no other fix comes: without one a hiker who walks is soon somewhere else. Nil when there is none,
    /// and for who stands still.
    public func isFresh(until tracker: HikeTracker) -> Double? {
        guard next != nil, let fix = tracker.lastFix, tracker.isOnTheMove else { return nil }
        return fix.t + config.freshFor
    }

    /// Call when that time has come, and before anything is shown.
    /// - Returns: Whether there is no turn to show any more.
    @discardableResult
    public mutating func tick(at now: Double, _ tracker: HikeTracker) -> Bool {
        guard let end = isFresh(until: tracker), now > end else { return false }
        forgetNext()
        return true
    }

    /// Which way the hiker faces.
    /// - Parameters:
    ///   - direction: By the compass, degrees true. Nil when that doesn't know, and then the last one counts.
    ///   - isWalking: Then they go along the walk, whatever the compass says.
    public mutating func face(_ direction: Double?, isWalking: Bool) {
        guard !isWalking, let next, let nextKey else { return facesAwayFrom = nil }
        let wasAway = facesAwayFrom == nextKey
        // Nor does it change back and forth where it begins to be near.
        guard next.distance <= NextTurn.near * (wasAway ? 1.2 : 1) else { return facesAwayFrom = nil }
        if let direction {
            let limit = wasAway ? config.facesAway.until : config.facesAway.from
            facesAwayFrom = abs(TrailGraph.turn(from: comes, to: direction)) > limit ? nextKey : nil
        } else if !wasAway {
            facesAwayFrom = nil
        }
    }

    /// `next` for who looks at the screen.
    public var seen: NextTurn? {
        guard var turn = next, let nextKey, facesAwayFrom == nextKey else { return next }
        (turn.way, turn.onto) = (.look, nil)
        return turn
    }

    private mutating func follow(_ walk: Moment) {
        forgetNext()
        let (fix, left, heading) = (walk.fix, walk.left, walk.heading)
        let accuracy = max(fix.horizontalAccuracy ?? 0, 5)
        var found: Next?
        for (i, spot) in walk.spots.enumerated() {
            guard let one = turn(from: spot, on: walk.course, heading: heading, accuracy: accuracy, isFirst: i == 0)
            else {
                return
            }
            // Wherever the hiker may be, they have to do the same.
            if let other = found {
                // Where the walk winds, two places on it lead to the same junction, and only the distance is less sure.
                guard abs(other.turn.distance - one.turn.distance) <= (other.key == one.key ? 40 : 20),
                    other.turn.place.distance(to: one.turn.place) <= 20
                else { return }
                // Where the way to a loop meets it, it goes on to both sides.
                if other.turn.way != one.turn.way {
                    // At the very start of one any way is right.
                    guard walk.isUnderWay else { return }
                    found?.turn.way = .look
                }
                if other.turn.onto != one.turn.onto { found?.turn.onto = nil }
            } else {
                found = one
            }
        }
        // What is at the end of the walk is no turn on it.
        guard var (turn, key, wide, comes) = found, turn.distance <= config.shownFrom, turn.distance + wide < left - 15
        else {
            return
        }
        turn.distance = max(turn.distance, 0)
        // From far away that says nothing.
        if turn.way == .look, !turn.isNear { return }
        (next, nextKey, self.comes) = (turn, key, comes)
        let speed = min(max(fix.speed ?? 1.4, 0.7), 3)
        var within = min(
            max(speed * config.toldBefore + accuracy, config.toldWithin.lowerBound), config.toldWithin.upperBound)
        // Close to where it goes back nobody can tell whether the hiker already has.
        if turn.way == .around { within += config.aroundEarlier }
        isDue = !told.contains(key) && turn.distance <= within
    }

    private mutating func turn(
        from spot: HikeTracker.Spot, on course: RouteCourse, heading: Double?, accuracy: Double, isFirst: Bool
    ) -> Next? {
        let list = turns.list(isForward: spot.isForward)
        guard !list.isEmpty else { return nil }
        let length = course.length
        let here = spot.isForward ? spot.offset : length - spot.offset
        /// How far it is to a junction, m, and less than 0 behind the hiker.
        func distance(_ junction: Turns.Junction) -> Double {
            let way = junction.from - here
            guard course.isClosed else { return way }
            return way < -length / 2 ? way + length : way > length / 2 ? way - length : way
        }
        func key(_ index: Int) -> Key { Key(isForward: spot.isForward, index: index) }
        var nearest: (distance: Double, index: Int)?
        for (i, junction) in list.enumerated() {
            let away = distance(junction)
            if isFirst {
                if abs(away) > config.forgottenAfter {
                    told.remove(key(i))
                    if toldLast == key(i) { toldLast = nil }
                }
                if away > 40 || abs(away) > config.forgottenAfter { passed.remove(key(i)) }
            }
            let wide = junction.to - junction.from
            if away > -wide - 60, !isPassed(junction, by: -away, heading, accuracy), !passed.contains(key(i)) {
                if away < nearest?.distance ?? .infinity { nearest = (away, i) }
            } else if away <= 0, isFirst, away > -config.forgottenAfter {
                passed.insert(key(i))
                if toldLast == key(i) { toldLast = nil }
            }
        }
        guard let nearest else { return nil }
        let junction = list[nearest.index]
        guard let way = junction.way else { return nil }
        // On the way back already.
        if way == .around, nearest.distance <= 60, let heading,
            abs(TrailGraph.turn(from: heading, to: junction.comes)) > 90
        {
            return nil
        }
        if abs(nearest.distance) <= 15 + junction.to - junction.from {
            // Right here on another trail, they have gone the wrong way, and what was right before isn't any more.
            if spot.beside > max(15, accuracy) { return nil }
            if let heading, way != .around,
                [junction.comes, junction.leaves].allSatisfy({ abs(TrailGraph.turn(from: heading, to: $0)) > 60 })
            {
                return nil
            }
        }
        return (
            NextTurn(way: way, distance: nearest.distance, onto: junction.onto, place: junction.place),
            key(nearest.index), junction.to - junction.from, junction.comes
        )
    }

    /// - Parameter way: How far the hiker is past its beginning, m.
    private func isPassed(
        _ junction: Turns.Junction, by way: Double, _ heading: Double?, _ accuracy: Double
    ) -> Bool {
        let past = way - (junction.to - junction.from)
        if past >= max(8, accuracy) { return true }
        // Who walks as the trail goes on has taken the turn.
        guard let heading, past >= -5 else { return false }
        return abs(TrailGraph.turn(from: heading, to: junction.leaves)) <= 40
            && abs(TrailGraph.turn(from: heading, to: junction.comes)) > 40
    }
}

extension HikeTracker {
    /// Where on the walk the hiker can be.
    struct Spot: Sendable {
        /// Along the course as it is drawn, m.
        var offset: Double
        var isForward: Bool
        /// How far from it the last fix is, m.
        var beside: Double
    }

    /// Every place on the walk that isn't out of the question, the one that is believed first. Nil whenever nobody may be led along
    /// it: off the walk or the trail, near a closed part, without GPS, during a break, and at its end.
    func spotsOnWalk(sureBy margin: Double) -> (course: RouteCourse, spots: [Spot], left: Double?)? {
        guard status == .onTrail, !isDriving, !isNearClosed, closedNearby == nil, let progress, progress.hasJoined,
            !progress.isOff, !progress.isBeside, !progress.isFinished, let lastFix
        else { return nil }
        let spots = progress.spots(at: lastFix, sureBy: margin)
        guard let first = spots.first, let place = progress.place else { return nil }
        // The last steps, which don't count there yet.
        let steps = (first.offset - place.offset) * (place.isForward ? 1 : -1)
        return (progress.course, spots, progress.left.map { abs(steps) < 100 ? $0 - steps : $0 })
    }
}
